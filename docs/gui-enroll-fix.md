# GUI 录入按钮无反应诊断 — 根因 GNOME #3208 前端浮层不弹出（cc 50.5）

- 时间：2026-12-31（Asia/Shanghai）
- 主机：192.168.10.151（Fedora Silverblue 44，用户 vybfi，root 经 sudo）
- 设备：`138a:0094 Validity Sensors, Inc.`（libfprint 1.94.100-2.fc44.vfs0090，fprintd 1.94.5-5.fc44，gnome-control-center 50.5-2.fc44，GNOME Shell 50.7）
- 修订：第一版曾把根因判为 polkit enroll 拦截；复测推翻后本轮以录屏帧 + 源码 + 上游 issue/MR 复核，**真根因是 GNOME 50.5 前端手指选择浮层放不下而不弹出**，驱动/polkit/PAM 全部正常。

## 1. 现象

GNOME 设置 → 用户 → 指纹登录对话框能打开，居中显示「＋ 扫描新指纹」按钮；点击后约 10 秒界面无任何变化（无手指选择浮层、无录入引导、无报错弹窗），随后对话框被关闭。用户页指纹登录行显示「已禁用」（无已录指纹，预期）。

## 2. 结论速览

| 项 | 结论 |
|---|---|
| 根因 | **GNOME #3208**：cc 50.5 的手指选择浮层（10 指全列、零已录指纹时）在小屏/缩放环境放不下，GtkPopover 直接不弹出；点击「＋」从未进入 `on_enroll_cb → enroll_finger`，fprintd 侧收不到 `EnrollStart` |
| 驱动 / 传感器 | **正常**：open 通过、Claim/EnrollStart 可达「Waiting for finger」，无 claim 残留 |
| polkit | **正常**：活动本地会话 vybfi 的 enroll/verify 实测放行；仅保留一条 /etc 规则覆盖上游 enroll 自证缺口 |
| PAM / 登录 | **正常**：`with-fingerprint` 已启用，pam_fprintd 走通 |
| 上游修复 | MR !3347「fingerprint: Make select fingerprint popup scroll」已合 main（51 重写），**50.5 无 backport** |
| 本机修复 | 未改 cc 系统包（override replace 属重改动，按约束列为最后手段，未做）；workaround 见第 6 节 |

## 3. 排查过程与排除项

### 3.1 驱动 / 设备 / fprintd 服务端（排除）

- 持久部署已生效：`rpm-ostree status` 仅一条 `LocalOverrides: libfprint 1.94.100-1.fc44 -> 1.94.100-2.fc44.vfs0090`，State idle，无 staged / 分层包，双部署并存（可回滚）。
- 系统库 `/usr/lib64/libfprint-2.so.2.0.0` sha256 `bb1c3c4570f5104d863f16158a0353e104dca36280d24862b86978bdb496c9c7`（RPM brp-strip 剥离调试符号，非故障）。
- root `fprintd-enroll vybfi` 实测：`Enrolling right-index-finger finger.` → fprintd 日志 `Waiting for finger...`（ACTIVATE_STATE completed、SCAN_STATE state 0 等待按压）；9s 超时取消后 `/var/lib/fprint` 为空、无残留模板。
- D-Bus 接口齐全：对象 `/net/reactivated/Fprint/Device/0`，接口 `net.reactivated.Fprint.Device`，`num-enroll-stages=6`、`scan-type=press`、`name=Validity VFS0090`；方法 Claim/ListEnrolledFingers/EnrollStart/EnrollStop/Release/VerifyStart 齐全，信号 EnrollStatus `(sb)` 一致。
- `ListEnrolledFingers` 返回 `NoEnrolledPrints: Failed to discover prints` 是零录指纹的正常状态（空目录亦复现），非故障；cc 源码对该错误显式非致命。

### 3.2 polkit（排除，仅留一条辅助规则）

- 策略默认值 `/usr/share/polkit-1/actions/net.reactivated.fprint.device.policy`：verify `allow_active=yes`；enroll `auth_self_keep`；setusername `auth_admin_keep`（仅在录入他人账号时才校验，自录跳过，源码 `device.c: _fprint_device_check_for_username`）。
- 实测活动会话 cc 进程 PID 12614（:1.300，session 2 / seat0 / tty2 / wayland）：`pkcheck` enroll=yes rc0、verify=yes rc0；setusername=auth_admin_keep rc2（自录不触发）。
- 15:47 录屏时段 polkitd 无 denied 记录；`15:38:42 :1.285` 那条 verify 拒绝是我方 SSH inactive 会话的 fprintd-list，早于该 cc 进程（15:47:11 启动），与 GUI 无关。
- 经 machinectl shell（inactive subject）复现 Claim/List/EnrollStart 被拒，属预期（规则 active-only），不代表活动 GUI。

### 3.3 PAM（排除）

authselect local 已含 `with-fingerprint`，`fingerprint-auth` 走 `pam_fprintd.so`；本轮未改 PAM 核心栈。

## 4. 根因证据

### 4.1 录屏帧分析（浮层从未弹出）

`/var/home/vybfi/视频/录屏/录屏 2026-12-31 15-47-52.webm`（副本 `/tmp/rec.webm`，13.6s）抽帧 2fps 共 27 帧，存 `captures/rec-frames/rec-01..27.png`：

- rec-01/10/24：停在「指纹登录」prints_manager 页，居中「＋ 扫描新指纹」；rec-10 按钮仅 hover 高亮，**手指选择浮层从头到尾没有弹出**；rec-25（0:12）对话框已关闭，回到用户页「指纹登录 已禁用」。
- 对照 cc 50.5 源码 `cc-fingerprint-dialog.c`：
  - `populate_add_print_popover()`（973-990）在建对话框时即把 10 个手指按钮加入浮层，不依赖 D-Bus；
  - 手指按钮 `clicked → on_enroll_cb()`（963-970）→ `enroll_finger()`（905-934），后者先 `gtk_stack_set_visible_child(enrollment_view)` 再调 `EnrollStart`；
  - 浮层没弹 = 点击没到 `on_enroll_cb`，更没到 `EnrollStart`。与录屏「无录入引导、无视图切换」一致。

### 4.2 上游 issue / 修复

- GNOME #3208：*The fingerprint enroll selection menu does not fit when display scaling is above 100%, when all fingerprints are available to select (none have been enrolled yet).* 报告者为 14″ 1366×768 笔记本，点「Scan new fingerprint」无反应；外接 1920×1080 正常；「录入两根手指后按钮开始可用——下拉列表变短，能放下屏幕」。
- 修复 MR !3347：把 enroll 手指列表包进可滚动窗口，零录指纹 10 指全列时浮层可滚动而不再溢出。已合 main（51 重写），50.5 无 backport。
- 链接：
  - https://gitlab.gnome.org/GNOME/gnome-control-center/-/issues/3208
  - https://gitlab.gnome.org/GNOME/gnome-control-center/-/merge_requests/3347

### 4.3 本机环境佐证

- 显示器：HDMI-1 1920×1080 `scale=1`；eDP-1 1366×768 `scale=1`（`~/.config/monitors.xml`）。
- gsettings `org.gnome.desktop.interface`：`scaling-factor=0`（跟随显示器）、`text-scaling-factor=1.0`；mutter `experimental-features` 含 `scale-monitor-framebuffer`，未设分数缩放。
- 即本机实际为 100% 缩放，但录屏用的是 1366×768 笔记本屏，768 高度容纳不下「描述 + 10 指浮层」，与 #3208 报告者的小屏情形同构；上游 MR 的「可滚动」修复正是消除该溢出。

## 5. 已落地的 /etc 规则（保留，辅助）

- 路径：`/etc/polkit-1/rules.d/40-fprint-active-session.rules`
- 作用域：仅 `subject.local && subject.active` 且 `subject.user == "vybfi"`，对 enroll/verify 直接 YES。
- 存在意义：上游 enroll 默认 `auth_self_keep`，而 cc 50.5 的 D-Bus 调用未带 `G_DBUS_CALL_FLAGS_ALLOW_INTERACTIVE_AUTHORIZATION`（上游 2026-12-02 commit 13c4cb16 才补），活动会话自证对话框可能弹不出；本规则在活动本地会话绕开该缺口。verify 上游本就放行。
- 回滚：`sudo rm /etc/polkit-1/rules.d/40-fprint-active-session.rules`，无需重启（下次授权检查重载）。

## 6. Workaround（用户最后录入用）

### 6.1 首选：CLI 先录一指（零系统改动，上游报告者实证录 1-2 指后 GUI 浮层列表变短、加号恢复可用）

在活动 GNOME 会话打开终端（不要用 SSH），执行：

```bash
fprintd-enroll            # 为当前用户 vybfi 录入，跟随屏幕提示反复按压传感器
```

- 选手指（默认右手食指，`right-index-finger`）；录满 6 个阶段后模板写入 `/var/lib/fprint/vybfi/vfs0090/0/`。
- 录完验证：`fprintd-verify`，按压后应显示 `verify-match`。
- 第一根录入后，回 GUI 设置 → 用户 → 指纹登录，加号浮层列表只剩其余手指、能放下，GUI 即可继续录入。
- 实测佐证：root `fprintd-enroll vybfi` 已进 `Waiting for finger`，存储路径按 `vybfi/vfs0090/0/7`（finger 7=right-index）；本轮测试均超时取消，未留模板。

### 6.2 备选：临时降缩放（若浮层仍弹不出）

用户级 gsettings，可逆：

```bash
gsettings set org.gnome.desktop.interface text-scaling-factor 1.0
# 录入完成后恢复原值（本机原值即 1.0；如之前被改过）
# gsettings reset org.gnome.desktop.interface text-scaling-factor
```

可能影响桌面观感，需在 GUI 内复核；录完按需恢复。

## 7. 未做的重改动（按约束）

- 未对 gnome-control-center 做 `rpm-ostree override replace` / 分层打包：cc 50.5 无上游 backport，替换上游 cc 属重改动，且需重启生效；列为最后手段，未执行。
- 未新增系统包、未在宿主装编译依赖；未写 `/usr`、未用持久 usroverlay。

## 8. 本轮临时诊断改动与收尾（均已清理）

| 临时改动 | 位置 | 处理 / 回滚 |
|---|---|---|
| fprintd 调试 drop-in（G_MESSAGES_DEBUG=all / LIBFPRINT_DEBUG=1） | `/run/systemd/system/fprintd.service.d/10-debug.conf` | 已删除，`daemon-reload` + restart fprintd；/run 重启亦失 |
| 诊断存储目录 `/var/lib/fprint/vybfi/...` | `/var/lib/fprint` | 已清空；fprintd 录入时自建 |
| busctl 抓包进程 | pid 16194（`busctl --system monitor net.reactivated.Fprint`） | 已停止 |
| 抓包/抽帧证据 | `~/fp0094/captures/`、本地 `captures/rec-frames/` | 保留归档 |

收尾复核：fprintd PID 22044，无调试环境变量，`finger-present=false`（设备无主），`/var/lib/fprint` 为空，无残留 enroll/verify/monitor 进程；rpm-ostree State idle，仅 libfprint override，双部署可回滚。

## 9. 用户下一步

1. 打开活动 GNOME 终端，跑 `fprintd-enroll` 按手指录入第一根（实际按压由用户本人完成）。
2. `fprintd-verify` 确认 verify-match；再回 GUI 录入其余手指（可选）。
3. 保留强密码作为误识兜底；若后续为其他用户开放，需在第 5 节规则中补充对应用户。
