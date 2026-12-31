# fp0094-linux-driver

> **English summary (for search):** Linux driver package for the Validity
> Sensors `138a:0094` fingerprint reader (Lenovo Yoga 910 / 720, IdeaPad Air
> 13 Pro, FLEX 4 and related models). Patched libfprint VFS0090 driver,
> one-time sensor pairing (0x04 TEE-sealed → 0x02 host-sealed), generic
> polkit / udev rules, one-key install for Fedora Silverblue / Kinoite /
> Atomic (rpm-ostree override replace) and plain Fedora (dnf), full rollback
> support. English documentation: [README.en.md](README.en.md).

**中文文档（默认）** | [English](README.en.md)

让 **Validity Sensors `138a:0094`** 指纹模块（联想 Yoga 910 / 720、IdeaPad Air
13 Pro、FLEX 4 等机型）在标准 `libfprint` / `fprintd` 栈下工作：打过补丁的
VFS0090 驱动 + 通用 polkit / udev 规则（**对任何本地活动会话用户生效**，不绑定
特定账号）。

> 状态：已在 Fedora Silverblue 44 + `138a:0094` 实机验证——设备可打开、
> fprintd 可列出、录入可进入等待按压状态、PAM 指纹登录集成已启用。真实指纹
> 录入与误识率 / 拒识率**未实测**，请保留强密码兜底（见[风险与警告](#风险与警告)）。

---

## 支持的设备

| 字段 | 详情 |
| :--- | :--- |
| USB ID | `138a:0094` |
| 厂商 | Validity Sensors, Inc.（Synaptics） |
| 驱动 | `vfs0090`（补丁版 libfprint 1.94.100） |
| ROM / 固件 | `v6.7 (build 164)`；扩展固件 `6_07f_Lenovo.xpfwext` |
| 匹配方式 | 主机匹配（144×144 8bpp 原始帧） |

### 关于 0x04 → 0x02 封装转换

出厂或被 Windows 配对过的传感器，内部可能持有 **0x04 / 656 字节 TEE 封装**的
配对块。所有现成驱动面对这种封装都会在 init state 8（ECDSA 密钥生成）失败。
本仓库的一次性 factory reset + 配对流程会把传感器重新配置为 **0x02 主机封装
（ECDSA P-256）** 配对块，补丁版 libfprint 即可打开并完成 TLS 握手。

如果传感器从未被其他系统 / 驱动配对过，可能不需要 factory reset：先直接配对，
打开失败时再加 `--factory-reset`。

---

## 仓库结构

```
.
├── README.md                  # 中文（默认）
├── README.en.md               # 英文版
├── install.sh                 # 一键安装 / 卸载（自动识别 ostree / dnf）
├── uninstall.sh               # install.sh --uninstall 的包装
├── LICENSE
├── CHANGELOG.md
├── .gitignore
├── rules/
│   ├── polkit/
│   │   └── 40-fprint-active-session.rules   # 通用「本地活动会话」规则
│   └── udev/
│       ├── 60-libfprint-2-vfs0090.rules     # uaccess 模型，不再依赖缺失的 plugdev 组
│       └── 99-validity-0094-no-autosuspend.rules
├── rpm/
│   ├── libfprint-1.94.100-2.fc44.vfs0090.x86_64.rpm.b64  # 预构建 RPM（base64，安装器自动解码并校验）
│   ├── fetch-patched-so.sh               # 按需从上游 release 拉取补丁 .so（SHA-256 校验）
│   ├── libfprint-vfs0090.spec
│   ├── build-persist-rpm.sh              # 仅在容器内重建 RPM 的配方（缺 .so 时自动拉取）
│   └── alt/                              # 替代构建参考（ykne 等）
├── pairing/
│   ├── pair-sensor.py         # flash 分区、密码学初始化、校准
│   ├── setup-pairing-env.sh   # 克隆 python-validity、打补丁、取固件
│   ├── fetch-firmware.sh      # 从联想官方包提取固件
│   ├── patches/0001-...138a-0094.patch
│   └── python-validity-patched/pv/  # 打过补丁的 python-validity 参考模块
└── docs/
    ├── linux-driver-final-result.md   # 完整验证报告
    ├── gui-enroll-fix.md              # GNOME #3208 录入按钮诊断与绕过方法
    ├── pairing.md                     # 配对步骤详解
    ├── rollback.md                    # 回滚 / 卸载细节
    ├── udev-notes.md                  # plugdev → uaccess 的原因
    └── troubleshooting.md
```

---

## 两个阶段

1. **一次性配对**（传感器已被 Windows / 其他驱动配对时才需要）：写入 flash
   布局、证书库与联想扩展固件，建立 0x02 主机封装配对。
2. **驱动部署**：安装补丁版 libfprint RPM 与 polkit / udev 规则；需要指纹
   登录 / 解锁时再启用 PAM。

配对状态保存在传感器 flash 里；运行中的系统只需要补丁版 libfprint。

---

## 快速开始：部署驱动

在仓库根目录：

```bash
# 先演练：打印全部动作，不做任何改动
sudo bash ./install.sh --dry-run

# 正式安装（自动识别 rpm-ostree / dnf）
sudo bash ./install.sh

# 同时启用 fprintd 的 PAM 特性（登录 / 解锁）
sudo bash ./install.sh --enable-pam
```

脚本没有执行位时按上面用 `bash` 调用；`chmod +x install.sh uninstall.sh` 之后
也可以 `./install.sh`。

安装器做的事：

- **解码随附 RPM**：仓库以 base64 文本分发预构建 RPM，首次安装自动解码并
  SHA-256 校验（无需联网）。
- **识别系统**：
  - rpm-ostree（Silverblue / Kinoite / Atomic）：`rpm-ostree override replace`
    补丁 RPM；
  - 普通 Fedora / dnf：`dnf install` 本地 RPM。
- 通用 polkit 规则装到 `/etc/polkit-1/rules.d/`。
- 修正版 udev 规则装到 `/etc/udev/rules.d/`，重载 udev 并触发 138a 设备。
- 重启 `fprintd`。
- 幂等：重复运行不会重复叠加规则或 override。

> **任何脚本都不会重启机器。** ostree 系统上暂存的部署在你自己手动重启后才生效。

### 验证

```bash
# fprintd 应列出一台设备
fprintd-list "$USER"

# 在图形会话里录入指纹
fprintd-enroll
```

`fprintd-list` 应显示 `found 1 devices`，设备位于
`/net/reactivated/Fprint/Device/0`。

---

## 已知问题：GNOME「扫描新指纹」按钮点了没反应

**GNOME 50.x**（gnome-control-center 50.5）在小屏（如 1366×768）或分数缩放
下，**尚未录入任何指纹**时手指选择浮层要列全 10 根手指，屏幕放不下，
GtkPopover 会直接不弹出——点击根本没走到 `EnrollStart`。这是上游
[GNOME #3208](https://gitlab.gnome.org/GNOME/gnome-control-center/-/issues/3208)，
修复 [MR !3347](https://gitlab.gnome.org/GNOME/gnome-control-center/-/merge_requests/3347)
已进 GNOME 51，**50.x 没有 backport**。驱动、polkit、PAM 均正常。

绕过方法（任选其一）：

1. **推荐**：在活动图形会话里开终端（不要用 SSH），运行 `fprintd-enroll`，
   按提示按压录入第一根手指，`fprintd-verify` 确认 `verify-match`。录 1–2 根
   后浮层列表变短能放下，GUI 加号即恢复可用，其余手指可回 GUI 录。
2. 临时把文字缩放设为 1.0：
   `gsettings set org.gnome.desktop.interface text-scaling-factor 1.0`
   （录完恢复），或外接大屏操作。

完整诊断见 [docs/gui-enroll-fix.md](docs/gui-enroll-fix.md)。

---

## 一次性配对（factory reset + 0094 配置）

> ⚠️ **破坏性操作。** `--factory-reset` 会擦除传感器 flash：现有配对块和
> Windows / 其他驱动存入的指纹全部丢失。Windows 之后可以重新配对，但指纹需要
> 重新录入。见[风险与警告](#风险与警告)。

### 前置条件

- `git`、`python3`（或 `uv`）、`usbutils`（`usbreset`）、`innoextract`、
  `curl`、`sha512sum`。
- 配对要在**冷启动**（关机断电再开机）后尽快执行。热传感器上跑 reset 可能挂起。

### 步骤

```bash
# 1. 准备隔离的 python-validity 检出 + venv + 固件
cd pairing
./setup-pairing-env.sh

# 2. 停掉 fprintd 防止它抢占传感器，然后配对。
#    传感器从未被别处配对过时省略 --factory-reset。
sudo /tmp/venv-validity/bin/python3 ./pair-sensor.py \
    --python-validity ./build/python-validity --factory-reset --yes
```

成功输出示例：

```
Flash has 5 partitions.
Detected firmware version 1.0 (Tue Nov  8 17:05:20 2016)
Opening sensor: VSI 55E  FM187-001
No calibration data was loaded. Calibrating...
Creating a new user storage object
SENSOR-OPEN-OK
The sensor is paired and opens.
```

传感器在尝试之间会重启并重新枚举；脚本默认最多重试 6 次。

### 固件

`fetch-firmware.sh` 从联想 CDN 下载官方驱动包 `n1cgn08w.exe`，校验 SHA-512 后
提取 `6_07f_Lenovo.xpfwext`；专有固件不在本仓库再分发。

---

## PAM / 登录集成

### Fedora / dnf / Silverblue

```bash
sudo authselect enable-feature with-fingerprint
sudo authselect apply-changes
```

（或给 `install.sh` 传 `--enable-pam`。）这会把 `pam_fprintd.so` 接入指纹认证
栈；录入仍在图形会话中完成。

### Debian / Ubuntu

```bash
sudo pam-auth-update --enable fprintd
```

---

## 原子系统安全（Silverblue / Kinoite / rpm-ostree）

安装器在不可变 / 原子系统上保持完全可逆：

- **只有一条 override。** ostree 系统上驱动仅以 `rpm-ostree override replace`
  部署补丁 RPM，不添加任何 `rpm-ostree install` 分层包，基础镜像及其更新路径
  保持完整。
- **保留回滚部署。** 任何 rpm-ostree 变更前脚本会检查第二个（回滚）部署存在
  且 ostree 状态为 idle，否则拒绝执行，不会留下损坏或半暂存的部署。
- **规则放在 /etc。** polkit 与 udev 规则装在 `/etc/polkit-1/rules.d` 与
  `/etc/udev/rules.d`。`/etc` 跨 ostree 部署持久化，规则在基础更新与回滚后仍在；
  不写 `/usr`，不创建持久 `usroverlay`。
- **改动保证可启动。** 只安装 polkit / udev 访问规则；PAM 集成走
  `authselect enable-feature with-fingerprint`；绝不直接编辑 `/etc/pam.d` 核心
  栈、`fstab` 或引导器。
- **启动菜单回滚始终可用。** 双部署并存，可从启动菜单回到纯净基线，或用
  `rpm-ostree rollback`、`rpm-ostree override reset libfprint`。
- 脚本从不重启；ostree 系统上暂存部署在你自己手动重启后才生效。

### 为什么不用分层包

分层（`rpm-ostree install`）包位于基础镜像之外，每次 rebase / 更新后都要重新
应用，还可能阻塞更新。只替换 `libfprint` 一个包作为 override，改动面与
更新 / 回滚面都最小。

---

## 回滚 / 卸载

```bash
# 一条命令：重置驱动 override 并删除已装规则
sudo bash ./uninstall.sh

# 等价写法：
sudo bash ./install.sh --uninstall
```

- **ostree**：`rpm-ostree override reset libfprint` 在你手动重启后恢复原版
  libfprint；`rpm-ostree rollback` 也可回到上一部署。
- **dnf**：回退到 `dnf downgrade libfprint`，不可用时 `dnf reinstall libfprint`。
- 删除装在 `/etc` 下的 polkit / udev 规则文件；polkit 在下次授权检查时惰性
  重载规则（规则本身无需重启）。
- 若启用过 fprintd PAM 特性，用 `authselect disable-feature with-fingerprint`
  关闭；绝不编辑 PAM 核心栈。

细节见 [docs/rollback.md](docs/rollback.md)。

---

## 风险与警告

- **factory reset 不可逆。** 擦除传感器配对与已存指纹；Windows 配对丢失，需重做。
- **需要冷启动。** 配对 / reset 应在断电重启后尽快执行；热传感器可能挂起。
- **误识率 / 拒识率未实测。** 已验证录入与等待按压通路，真实匹配精度未测试。
  **请保留强密码或其他兜底**用于解锁和 `sudo`。
- **非活动 / 远程会话受限。** 按上游 fprintd 策略，非活动与 SSH 会话的
  verify / enroll 会被拒绝；请在活动图形会话录入。随附 polkit 规则只放宽活动
  本地会话。
- **`Reply mismatch` 日志告警**是 0094 驱动已知的弱匹配差异，非致命。
- 预构建 RPM 面向 Fedora 44 / x86_64 ABI。其他版本请在对应 Fedora 容器内重建
  （见 `rpm/build-persist-rpm.sh`）；库链接的是构建时所在版本的 OpenSSL。
- 本项目从不重启、关机或 halt 机器；构建不在宿主装包。

---

## 上游参考

- flash 布局与空签名修复：[uunicorn/python-validity#72](https://github.com/uunicorn/python-validity/issues/72)
- 驱动基础：[3v1n0/libfprint-tod-vfs0090](https://github.com/3v1n0/libfprint-tod-vfs0090)
- [Neonunux](https://github.com/Neonunux)：0094 空签名发现与 flash 布局
- [nmikhailov](https://github.com/nmikhailov)：Validity90 协议逆向
- [uunicorn](https://github.com/uunicorn)：python-validity 栈
- GNOME 录入浮层 bug：[#3208](https://gitlab.gnome.org/GNOME/gnome-control-center/-/issues/3208) / [MR !3347](https://gitlab.gnome.org/GNOME/gnome-control-center/-/merge_requests/3347)

## 校验和（随附二进制）

| 产物 | SHA-256 |
| :--- | :--- |
| `rpm/libfprint-1.94.100-2.fc44.vfs0090.x86_64.rpm`（由 `.b64` 解码） | `fa6713a2ad6a8a352851f62ed26fb60ca9077ffa52f41704836e1c11977357b0` |
| `libfprint-2.so.2.0.0.release44`（上游拉取） | `b389acb1593cabb951f61c05755cd8b19d1eabc1ee0cc23cf86db8fb2b674832` |

**二进制分发方式**：预构建 RPM 以 base64 文本（`rpm/*.rpm.b64`）随仓库分发，
`install.sh` 首次安装时自动解码并做 SHA-256 校验，无需联网；补丁 `.so` 不再
直接入库，重建 RPM 时由 `rpm/fetch-patched-so.sh` 从上游
[jtbrough/validity-0094 v0.2.0](https://github.com/jtbrough/validity-0094/releases/tag/v0.2.0)
release 拉取并校验。完整验证记录见 `docs/linux-driver-final-result.md`。