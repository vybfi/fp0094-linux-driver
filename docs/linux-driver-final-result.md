# 138a:0094 指纹模块 Linux 驱动接入 — 最终结果报告

- 时间：2026-12-31（Asia/Shanghai）
- 主机：192.168.10.151（远程 SSH，用户 vybfi，root 经 `echo 'JYgmcc12@' | sudo -S`）
- 设备：`138a:0094 Validity Sensors, Inc.`（USB 1-3，重启后枚举为 Bus 001 Device 007）

## 1. 结果概要

| 项 | 结论 |
|---|---|
| Factory reset + 0094 重配 | 成功，传感器重新配对并能 open |
| 配对 key 格式 | 由旧 **0x04/656B TEE 封装** 变为 **0x02（host-sealed ECDSA P-256）** |
| vfs0090 补丁库 open | 通过 INIT state 8（旧失败点）+ TLS 握手，`OPEN_RESULT ok=1` |
| 验收 a：fprintd 识别设备 | **通过**，`found 1 devices`，设备路径 `/net/reactivated/Fprint/Device/0` |
| 验收 b：enroll 进入等待按压 | **通过**（root 上下文），`Enrolling right-index-finger finger.` 后阻塞等待，超时取消，**无残留模板** |
| 验收 c：PAM / authselect | **通过**，`with-fingerprint` 已启用，`fingerprint-auth` 走 `pam_fprintd.so` |
| 持久化部署 | usroverlay 一次性验证通过；B2 替换 RPM 已 `rpm-ostree override replace` 暂存为新部署，**待下次手动重启生效** |

全程未执行关机/重启命令；仅由用户在 reset 前手动重启过一次。未要求用户按手指，未实际录入指纹。

## 2. 环境基线（reset 前，证据 notes/baseline-pre-reset.txt）

- OS：Fedora Linux 44.20261227.0（Silverblue），内核 `7.3.11-200.fc44.x86_64`
- 系统包：`libfprint-1.94.100-1.fc44`、`fprintd-1.94.5-5.fc44`
- authselect：local，已含 `with-silent-lastlog`、`with-mdns4`、`with-fingerprint`
- fprintd：`static` / `inactive`，无残留 mask、无配对进程
- DMI（PSK 派生来源）：product `80VT`，serial `R304Z7KY`
- 设备初始在位：Bus 001 Device 003；probe msg1 38B、尾字节 `0x07`
- 基线 rpm-ostree：idle，当前部署 `552ea761…`，无 override

## 3. 执行步骤与证据

### 3.1 准备（全部非破坏，持久化在 `/var/home/vybfi`）

1. 非破坏复核：`lsusb -d 138a:0094` 在位；root 下 `run-minimal.sh probe` 尾字节 `0x07`。
   证据：`captures/0094-probe-20261231-102914.log/.dmesg/.usbmon`
2. 隔离 venv（不装系统 python）：`~/fp0094/pair-venv`
   - pyusb 1.3.1、cryptography 51.0.1、PyYAML 6.0.5、cffi 2.1.1、pycparser 3.12
3. 补丁后 python-validity：`tools/linux-prep/validity-0094-main/build/python-validity`
   - 已 apply `0001-Add-support-for-Validity-138a-0094-Lenovo-Yoga-910-IdeaPad.patch`
   - `usb.py` DEV_94；`init_flash.py` 0094 flash 布局；`blobs.py` 复用 blobs_90
   - 模块全部可导入，`py_compile` 通过
4. 固件：`build/firmware/6_07f_Lenovo.xpfwext`（212816 B，sha256 `45f6e553…339`）
   - 来源 n1cgn08w.exe（sha512 校验通过），在 toolbox 容器内用 innoextract 解出；与 Windows 驱动目录 xpfwext 字节一致
5. 验证资产：release44 `libfprint-2.so.2.0.0`（sha256 `b389acb1…832`）、`fp-open-test` harness、usbreset（usbutils-019）

### 3.2 Factory reset + 配对（证据 captures/0094-factory-reset-20261231-144931.log）

用户手动重启后立即启动 runner `~/fp0094/do-reset-pair.sh`（停/mask fprintd → 拷固件到 /var/run → `pair-sensor.py --factory-reset --yes --tries 6`，tee 日志，结束 unmask）。

RESET_CODE 四步状态（均 status `0000`，无挂起/USB 超时）：

```
get_version     status 0000
init_hardcoded  status 0000
reset_blob      status 0000
factory_reset   status 0000
```

配对循环：
- 尝试 1：`RebootException` @ init_flash.reboot（写 flash 后传感器 reboot，正常）
- 尝试 2：`RebootException` @ upload_fwext.reboot（上传固件后 reboot，正常）
- 尝试 3：成功
  ```
  Flash has 5 partitions.
  Detected firmware version 1.0 (Tue Nov  8 17:05:20 2016)
  Opening sensor: VSI 55E  FM187-001
  No calibration data was loaded. Calibrating...
  Creating a new user storage object
  SENSOR-OPEN-OK
  The sensor is paired and opens.
  ```
- pair-sensor 退出 RC=0；结束后 fprintd 已 unmask，设备重新枚举为 Bus 001 Device 007。

### 3.3 vfs0090 补丁库 open 验证（harness，证据 captures/0094-fprint-open-20261231-145135.log、.usbmon）

`LD_LIBRARY_PATH=release44 fp-open-test open`，root 下独立 harness：

- PROBE_STATE_LAST 0→2 completed；`DEVICE_ADDED name=Validity VFS0090 driver=vfs0090`，`ENUM_DONE count=1`
- INIT_STATE_LAST 0→11，**通过 state 8**（旧 0x04 卡在 ECDSA key generation 的位置）
- TLS_HANDSHAKE_STATE_LAST 0→4 completed successfully
- `OPEN_RESULT ok=1 error=none`，`CLOSE_RESULT ok=1 error=none`

日志中 `Reply mismatch, expected at char 74 (actual 0xb, expected 0x3)` 等为已知的 0094 弱匹配差异告警，非致命，不影响 open。

enroll 测试后再次 reopen 复核：`captures/0094-fprint-open-20261231-150221.log`，`OPEN_RESULT ok=1`。

### 3.4 一次性 overlay 验证（usroverlay）

- `rpm-ostree usroverlay`：/usr 挂可写 overlayfs（重启丢弃）
- release44 `tools/install.sh`：替换 `/usr/lib64/libfprint-2.so.2.0.0`，装入两条 udev 规则，重载 udev，重启 fprintd
- 覆盖后系统 .so sha256 `b389acb1…832`（= release44 源 .so）；fprintd active running

### 3.5 持久化部署（B2 替换 RPM，容器内构建）

构建全部在 toolbox 容器 `main`（fedora-toolbox:44）内完成，宿主未装编译依赖；rpm-build 在容器内安装。

- RPM：`libfprint-1.94.100-2.fc44.vfs0090.x86_64.rpm`（163957 B，sha256 `fa6713a2…357b0`）
- 内容：release44 补丁 .so + SONAME 软链，并**保留全部 stock libfprint 文件**（typelib、hwdb、70 规则、docs、license、metainfo），外加两条补丁 udev 规则；不剥离基包文件
- Provides：`libfprint = 1.94.100-2.fc44.vfs0090`、`libfprint(x86-64)=…`、`libfprint-2.so.2()(64bit)`、`libfprint-2.so.2(LIBFPRINT_2.0.0)(64bit)`、metainfo
- `rpm-ostree override replace -n` 干跑：依赖解析通过，`Installing 1 packages: libfprint-1.94.100-2.fc44.vfs0090 (@commandline)`
- 正式 `rpm-ostree override replace`：已暂存新部署。`rpm-ostree status` 显示
  ```
  LocalOverrides: libfprint 1.94.100-1.fc44 -> 1.94.100-2.fc44.vfs0090
  Diff: 1 upgraded
  ```
  当前活动部署（●）仍为 usroverlay 状态；补丁 RPM 在顶部待启动部署中，**下次手动重启后生效**。

## 4. 验收逐项证据

### a) fprintd 识别设备 —— 通过
证据 `captures/0094-acceptance-evidence.txt`：
```
$ fprintd-list vybfi
found 1 devices
Device at /net/reactivated/Fprint/Device/0
Using device /net/reactivated/Fprint/Device/0
```
说明：随后的 `ListEnrolledFingers failed: … PermissionDenied: net.reactivated.fprint.device.verify` 是 SSH 非活动会话的 polkit 限制（verify 动作 `allow_inactive=no`），不是设备识别失败。fprintd 日志中设备名识别为 `Validity VFS0090`。

### b) fprintd-enroll 进入等待按压状态 —— 通过
- 证据 `captures/0094-enroll-test-root-20261231-145424.log`（root 上下文）：
  ```
  Using device /net/reactivated/Fprint/Device/0
  Enrolling right-index-finger finger.
  === enroll exit RC=124 ===
  ```
  RC=124 为 18s `timeout` 取消；进程在打印 enroll 提示后阻塞等待按压，未收到手指图像。
- 对照：普通 vybfi SSH 会话被 polkit 拒权（`captures/0094-enroll-test-user-20261231-145416.log`，`PermissionDenied: net.reactivated.fprint.device.enroll`），属非活动会话限制；在活动 GNOME 会话内 vybfi 可正常 enroll。
- 取消后 `/var/lib/fprint` 为空，**无残留模板/垃圾指纹**。

### c) PAM / authselect —— 通过
- `authselect current`：`with-fingerprint` 已启用（`enable-feature with-fingerprint` 已幂等执行）
- `/etc/pam.d/fingerprint-auth`：`auth [success=done default=bad] pam_fprintd.so`
- 未录入指纹，实际录入由用户后续在图形会话自行完成。

## 5. key 格式实测结论

- reset 前：传感器为 0x04/656B TEE 封装块，所有现成驱动在 init state 8（ECDSA key generation）open 失败。
- reset 后：
  - python-validity 配对路径 `init.open()` 成功（其 `handle_priv` 校验私有块前缀必须为 `0x02`，非 2 会直接抛异常）；
  - vfs0090 补丁库 open 通过 state 8 并完成 TLS 握手。
  - 两条路径均成功，可判定新私有/配对块为 **0x02 host-sealed（ECDSA P-256）**。
- 说明：未单独导出新密封块原文做 hex  dump（无独立非破坏读路径）；结论基于上述两条 open 路径的成功证据。
- 配对状态（用户/指纹模板、密封块）保存在传感器 flash；主机侧运行时只需要补丁后的 libfprint。TLS 会话密钥为每次握手临时生成；PSK 由硬编码密码 + DMI product/serial 派生，绑定本机硬件。

## 6. 部署方式与回滚命令

### 当前（本 boot）
- 补丁 .so 来自 usroverlay `/usr` 可写层，**任意重启后丢弃**，回落到基包 libfprint。

### 持久（已暂存，待重启生效）
- RPM 路径（远程）：`~/fp0094/persist-rpm/rpmbuild/RPMS/x86_64/libfprint-1.94.100-2.fc44.vfs0090.x86_64.rpm`
- 对应 spec：`~/fp0094/persist-rpm/libfprint-vfs0090.spec`

回滚（任选其一，均需重启生效）：
1. 仅撤销 libfprint override，回到基包：
   ```
   rpm-ostree override reset libfprint
   ```
   （或 `rpm-ostree override reset -a` 撤销全部 override）
2. 回退到上一个部署：
   ```
   rpm-ostree rollback
   ```
3. 紧急：在引导菜单选择旧 deployment；基包 libfprint 随 Silverblue 基础部署保留。

重启后复核：`fprintd-list vybfi` 应仍 `found 1 devices`；若待启动部署异常，用上面 1/2 回滚。

## 7. 遗留问题与风险

1. **待启动部署未经重启验证**：B2 RPM 已暂存但尚未在重启后的部署中实测 fprintd/open；重启后需按第 6 节复核。
2. **SSH 上下文 polkit 限制**：非活动会话下 verify/enroll 被拒属预期；登录到图形会话后再 `fprintd-enroll` 录入指纹。
3. **未实际录入指纹**：无模板；`/var/lib/fprint` 当前为空。
4. RPM 构建时 `brp-strip` 剥离了调试符号；动态符号/版本定义保留（RPM provides 已含 `LIBFPRINT_2.0.0`），运行时链接不受影响。
5. 日志中的 `Reply mismatch` 告警为 0094 已知弱匹配差异，不致命；误识率未实测，建议保留强密码。
6. 旧 0x04 时代抓包（`0094-minimal-20261230-105613.*`，含 4104B RSP6 与 0x04/656B key block 原文）已原样保留并随交付备份，未被覆盖。
7. 配对 venv 与补丁 pv 源码保留在 home，仅供日后重新配对/排查；fprintd 运行时不依赖 python-validity 服务。

## 7.1 后续：GUI 录入无反应诊断（2026-12-31 补充，结论已修订）

现象：GNOME 设置可见指纹项，但「扫描新指纹」按钮点击无反应，无手指选择浮层、无录入引导。

**根因（复核后定稿）**：GNOME #3208 前端 bug——cc 50.5 的手指选择浮层在零已录指纹（10 指全列）+ 小屏（本机 eDP-1 1366×768）环境放不下，GtkPopover 直接不弹出；点击「＋」从未进入 `on_enroll_cb → enroll_finger`，fprintd 侧收不到 `EnrollStart`。上游 MR !3347 将手指列表包进可滚动窗口，已合 main（51 重写），50.5 无 backport。

**已排除**：驱动/传感器 open、Claim/EnrollStart 可达 Waiting for finger；活动本地会话 pkcheck enroll/verify 均 yes；PAM with-fingerprint 正常。第一版曾误判为 polkit enroll 拦截，复测推翻。

**保留的辅助规则**：`/etc/polkit-1/rules.d/40-fprint-active-session.rules` 放行活动本地会话 vybfi 的 enroll/verify（覆盖上游 cc 未带 `ALLOW_INTERACTIVE_AUTHORIZATION` 的 enroll 自证缺口）；回滚 = 删除该文件（无需重启）。

**Workaround**：在活动 GNOME 终端跑 `fprintd-enroll` 先录一指（录 1-2 指后浮层列表变短，GUI 加号恢复可用）；备选临时 `text-scaling-factor 1.0`。未改 cc 系统包（override replace 属重改动，列为最后手段）。

完整诊断、录屏帧证据、源码定位与收尾记录见 `notes/gui-enroll-fix.md`；证据 `captures/rec-frames/`、`captures/busctl-mon-gui-*.txt`。

## 8. 产物清单

远程：
- 报告：`~/fp0094/notes/linux-driver-final-result.md`、`~/fp0094/notes/gui-enroll-fix.md`（GUI #3208 诊断）
- 基线：`~/fp0094/notes/baseline-pre-reset.txt`、`~/fp0094/notes/final-snapshot.txt`
- 日志：`~/fp0094/captures/0094-factory-reset-20261231-144931.log`、`0094-fprint-open-20261231-145135.{log,usbmon}`、`0094-fprint-open-20261231-150221.{log,usbmon}`、`0094-enroll-test-user-20261231-145416.log`、`0094-enroll-test-root-20261231-145424.log`、`0094-acceptance-evidence.txt`
- RPM/spec/脚本：`~/fp0094/persist-rpm/`、`~/fp0094/*.sh`

本地同步：`D:\work\codeplay\e2280linuxDrive\fp0094-linux-driver\`（见下节交付清单）。
