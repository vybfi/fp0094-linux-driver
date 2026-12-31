# fp0094-linux-driver

**[中文文档（默认）](README.md)** | English

Linux driver support for the **Validity Sensors, Inc. `138a:0094`** fingerprint
reader (Lenovo Yoga 910 / 720, IdeaPad Air 13 Pro, IdeaPad FLEX 4 and related
models). It brings up the reader under the standard `libfprint`/`fprintd` stack
with a patched VFS0090 driver, and ships generic polkit + udev rules that work
for **any local active-session user** (not tied to a particular account).

> Status: validated on Fedora Silverblue 44 with a `138a:0094` reader. The
> device opens, fprintd lists it, enroll reaches the wait-for-finger state, and
> PAM/fprintd integration is enabled. Real fingerprint enrollment and the
> false-reject / false-accept rates were **not** measured — keep a strong
> password as fallback (see [Risks](#risks-and-warnings)).

---

## Supported device

| Field | Detail |
| :--- | :--- |
| USB ID | `138a:0094` |
| Vendor | Validity Sensors, Inc. (Synaptics) |
| Driver | `vfs0090` (patched libfprint 1.94.100) |
| ROM / firmware | `v6.7 (build 164)`; extension `6_07f_Lenovo.xpfwext` |
| Mode | Match-on-host (144×144 8 bpp raw frame, host matching) |

### About the 0x04 → 0x02 sealing change

Out of the box (or after being paired by Windows), this sensor may hold a
**0x04 / 656B TEE-sealed** pairing block. Every ready-made driver fails at
init state 8 (ECDSA key generation) against that sealing. The one-time
factory-reset + pairing in this repository re-provisions the sensor to a
**0x02 host-sealed (ECDSA P-256)** block, which the patched libfprint driver
can open and complete the TLS handshake with.

If the sensor was never paired by another OS or driver, you may not need the
factory reset; use the pairing step first and only add `--factory-reset` if
open fails.

---

## Repository layout

```
.
├── README.md                  # Chinese (default)
├── README.en.md               # English (this file)
├── install.sh                 # one-key install / uninstall (ostree + dnf)
├── uninstall.sh               # wrapper for install.sh --uninstall
├── LICENSE
├── CHANGELOG.md
├── .gitignore
├── rules/
│   ├── polkit/
│   │   └── 40-fprint-active-session.rules   # generic active-local-session rule
│   └── udev/
│       ├── 60-libfprint-2-vfs0090.rules     # uaccess, no missing plugdev group
│       └── 99-validity-0094-no-autosuspend.rules
├── rpm/
│   ├── libfprint-1.94.100-2.fc44.vfs0090.x86_64.rpm.b64  # prebuilt RPM (base64; installer decodes + verifies)
│   ├── fetch-patched-so.sh               # fetch patched .so from upstream release on demand (SHA-256 verified)
│   ├── libfprint-vfs0090.spec
│   ├── build-persist-rpm.sh              # container-only rebuild recipe (auto-fetches .so if missing)
│   └── alt/                              # alternative build references (ykne, …)
├── pairing/
│   ├── pair-sensor.py         # flash partitioning, crypto init, calibration
│   ├── setup-pairing-env.sh   # clone python-validity, apply patch, fetch firmware
│   ├── fetch-firmware.sh      # extract Lenovo firmware from official package
│   ├── patches/0001-...138a-0094.patch
│   └── python-validity-patched/pv/  # patched reference python-validity modules
└── docs/
    ├── linux-driver-final-result.md   # full validation report
    ├── gui-enroll-fix.md              # GNOME #3208 enroll-button diagnosis & workaround
    ├── pairing.md                     # pairing step-by-step notes
    ├── rollback.md                    # rollback / uninstall details
    ├── udev-notes.md                  # plugdev → uaccess rationale
    └── troubleshooting.md
```

---

## Two phases

1. **One-time pairing** (optional unless the sensor is already paired by
   Windows / another driver): provision flash layout, certificate store and
   Lenovo extension firmware, and set up the 0x02 host-sealed pairing.
2. **Driver deployment**: install the patched libfprint RPM plus the polkit and
   udev rules, then enable PAM if you want fingerprint login/unlock.

Pairing state lives in the sensor flash; the running system only needs the
patched libfprint.

---

## Quick start: deploy the driver

From the repository root:

```bash
# Dry run first: prints every action, changes nothing
sudo bash ./install.sh --dry-run

# Real install (auto-detects rpm-ostree vs dnf)
sudo bash ./install.sh

# Also enable the fprintd PAM feature (login/unlock)
sudo bash ./install.sh --enable-pam
```

If the script lacks an execute bit, invoke it with `bash` as shown; `./install.sh`
works once the file is executable (`chmod +x install.sh uninstall.sh`).

What the installer does:

- **Decodes the bundled RPM**: the prebuilt RPM ships as base64 text; the
  installer decodes and SHA-256-verifies it on first run (no network needed).
- **Detects the system**:
  - rpm-ostree (Silverblue / Kinoite / Atomic): `rpm-ostree override replace`
    the patched RPM.
  - Plain Fedora / dnf: `dnf install` the local RPM.
- Installs the generic polkit rule to `/etc/polkit-1/rules.d/`.
- Installs the fixed udev rules to `/etc/udev/rules.d/`, reloads udev and
  triggers the 138a device.
- Restarts `fprintd`.
- Is idempotent; running it again does not duplicate rules or overrides.

> **No reboot is performed by any script.** On ostree systems the staged
> deployment activates only after your own manual restart.

### Verify

```bash
# fprintd should list one device
fprintd-list "$USER"

# From your graphical session, enroll a finger
fprintd-enroll
```

The `fprintd-list` output should show `found 1 devices` and a device under
`/net/reactivated/Fprint/Device/0`.

---

## Known issue: GNOME "Scan new fingerprint" button does nothing

On **GNOME 50.x** (gnome-control-center 50.5) with a small screen (e.g.
1366×768) or fractional scaling, the finger-selection popover does not fit
when **no fingerprint is enrolled yet** (all 10 fingers listed), so GtkPopover
silently refuses to pop up — the click never reaches `EnrollStart`. This is
upstream [GNOME #3208](https://gitlab.gnome.org/GNOME/gnome-control-center/-/issues/3208),
fixed by [MR !3347](https://gitlab.gnome.org/GNOME/gnome-control-center/-/merge_requests/3347)
in GNOME 51; **50.x has no backport**. The driver, polkit and PAM are all fine.

Workarounds (pick one):

1. **Recommended:** open a terminal *inside your active graphical session*
   (not SSH) and run `fprintd-enroll`; press your finger as prompted. After
   1–2 fingers are enrolled the popover list becomes short enough to fit and
   the GUI "+" button works again for the remaining fingers. Verify with
   `fprintd-verify` (`verify-match`).
2. Temporarily set text scaling to 1.0:
   `gsettings set org.gnome.desktop.interface text-scaling-factor 1.0`
   (restore afterwards), or use an external larger display.

Full diagnosis: [docs/gui-enroll-fix.md](docs/gui-enroll-fix.md).

---

## One-time pairing (factory reset + 0094 provisioning)

> ⚠️ **Destructive.** `--factory-reset` erases the sensor flash: the existing
> pairing block and any fingerprints stored by Windows or another driver are
> lost. Windows can re-pair later, but fingerprints must be enrolled again
> there. See [Risks](#risks-and-warnings).

### Prerequisites

- `git`, `python3` (or `uv`), `usbutils` (`usbreset`), `innoextract`,
  `curl`, `sha512sum`.
- Run the pairing right after a **cold boot** (power off, then on). Resetting
  a warm sensor can hang it.

### Steps

```bash
# 1. Prepare the isolated python-validity checkout + venv + firmware
cd pairing
./setup-pairing-env.sh

# 2. Stop fprintd so it cannot grab the sensor, then pair.
#    Omit --factory-reset if the sensor was never paired elsewhere.
sudo /tmp/venv-validity/bin/python3 ./pair-sensor.py \
    --python-validity ./build/python-validity --factory-reset --yes
```

Expected success output:

```
Flash has 5 partitions.
Detected firmware version 1.0 (Tue Nov  8 17:05:20 2016)
Opening sensor: VSI 55E  FM187-001
No calibration data was loaded. Calibrating...
Creating a new user storage object
SENSOR-OPEN-OK
The sensor is paired and opens.
```

The sensor reboots and re-enumerates between attempts; the script retries up to
6 times by default.

### Firmware

`fetch-firmware.sh` downloads the official Lenovo driver package
`n1cgn08w.exe` from Lenovo's CDN, verifies its SHA-512, and extracts
`6_07f_Lenovo.xpfwext`; proprietary blobs are not redistributed in this repo.

---

## PAM / login integration

### Fedora / dnf / Silverblue

```bash
sudo authselect enable-feature with-fingerprint
sudo authselect apply-changes
```

(Or pass `--enable-pam` to `install.sh`.) This wires `pam_fprintd.so` into the
fingerprint auth stack; enrollment still happens from the graphical session.

### Debian / Ubuntu

```bash
sudo pam-auth-update --enable fprintd
```

---

## Atomic-system safety (Silverblue / Kinoite / rpm-ostree)

The installer is designed to stay reversible on immutable/atomic systems:

- **Single override only.** On ostree systems the driver is deployed solely as
  an `rpm-ostree override replace` of the patched RPM. No `rpm-ostree install`
  layered package is added, so the base image and its update path stay intact.
- **Rollback deployment preserved.** Before any rpm-ostree mutation the script
  checks that a second (rollback) deployment exists and the ostree state is
  idle; it refuses to proceed otherwise, so a bad or half-staged deployment
  cannot be left behind.
- **Rules live in `/etc`.** The polkit and udev rules are installed under
  `/etc/polkit-1/rules.d` and `/etc/udev/rules.d`. `/etc` is persisted across
  ostree deployments, so the rules survive base updates and rollbacks; nothing
  is written to `/usr` and no persistent `usroverlay` is created.
- **Boot-safe changes.** Only polkit/udev access rules are installed. PAM
  integration goes through `authselect enable-feature with-fingerprint`; the
  core `/etc/pam.d` stack, `fstab` and the bootloader are never edited
  directly.
- **Boot-menu rollback stays available.** With two deployments kept side by
  side, you can return to the clean baseline from the boot menu, via
  `rpm-ostree rollback`, or with `rpm-ostree override reset libfprint`.
- The script never reboots; on ostree systems the staged deployment activates
  only after your own manual restart.

### Why no layered packages

Layered (`rpm-ostree install`) packages live outside the base image and must be
re-applied after every rebase or update, and they can block updates. Replacing
only the single `libfprint` package as an override keeps the footprint minimal
and the update/rollback surface small.

---

## Rollback / uninstall

```bash
# One command: reset the driver override and remove installed rules
sudo bash ./uninstall.sh

# Equivalent:
sudo bash ./install.sh --uninstall
```

- **ostree**: `rpm-ostree override reset libfprint` returns the stock
  libfprint after your own manual restart; `rpm-ostree rollback` can also
  return to the previous deployment.
- **dnf**: falls back to `dnf downgrade libfprint`, then `dnf reinstall
  libfprint` if downgrade is unavailable.
- The polkit and udev rule files installed under `/etc` are deleted; polkit
  reloads rules lazily on the next check (no restart needed for the rule).
- The fprintd PAM feature is disabled via `authselect disable-feature
  with-fingerprint` if it was enabled; the core PAM stack is never edited.

Detailed notes: [docs/rollback.md](docs/rollback.md).

---

## Risks and warnings

- **Factory reset is irreversible.** It wipes the sensor pairing and stored
  fingerprints; a Windows pairing is lost and must be redone.
- **Cold boot required.** Pairing/reset should run right after a power cycle;
  a warm sensor can hang on reset.
- **FRR/FAR not measured.** Enrollment and the wait-for-finger path are
  validated, but real match accuracy was not tested. **Keep a strong password
  or other fallback** for unlocking and `sudo`.
- **Inactive / remote sessions are restricted.** Per the upstream fprintd
  policy, verify/enroll are refused for inactive and SSH sessions; enroll from
  the active graphical seat. The bundled polkit rule only relaxes the active
  local session.
- **`Reply mismatch` log warnings** from the 0094 driver are known weak-match
  differences and are non-fatal.
- The shipped prebuilt RPM targets the Fedora 44 / x86_64 ABI. For another
  release, rebuild inside a matching Fedora container (see
  `rpm/build-persist-rpm.sh`); the library links the OpenSSL of the release it
  was built on.
- This project never reboots, shuts down, or halts the machine, and builds do
  not install packages on the host.

---

## Upstream references

- Flash layout and empty-signature fix: [uunicorn/python-validity#72](https://github.com/uunicorn/python-validity/issues/72)
- Driver base: [3v1n0/libfprint-tod-vfs0090](https://github.com/3v1n0/libfprint-tod-vfs0090)
- [Neonunux](https://github.com/Neonunux): 0094 empty-signature discovery and flash layout
- [nmikhailov](https://github.com/nmikhailov): Validity90 protocol reverse engineering
- [uunicorn](https://github.com/uunicorn): python-validity stack
- GNOME enroll-popover bug: [#3208](https://gitlab.gnome.org/GNOME/gnome-control-center/-/issues/3208) / [MR !3347](https://gitlab.gnome.org/GNOME/gnome-control-center/-/merge_requests/3347)

## Checksums (shipped binaries)

| Artifact | SHA-256 |
| :--- | :--- |
| `rpm/libfprint-1.94.100-2.fc44.vfs0090.x86_64.rpm` (decoded from `.b64`) | `fa6713a2ad6a8a352851f62ed26fb60ca9077ffa52f41704836e1c11977357b0` |
| `libfprint-2.so.2.0.0.release44` (fetched from upstream) | `b389acb1593cabb951f61c05755cd8b19d1eabc1ee0cc23cf86db8fb2b674832` |

**Binary distribution:** the prebuilt RPM ships as base64 text
(`rpm/*.rpm.b64`); `install.sh` decodes and SHA-256-verifies it on first
install (no network needed). The patched `.so` is not stored in git; when
rebuilding the RPM, `rpm/fetch-patched-so.sh` downloads it from the upstream
[jtbrough/validity-0094 v0.2.0](https://github.com/jtbrough/validity-0094/releases/tag/v0.2.0)
release and verifies the digest. Full validation records:
`docs/linux-driver-final-result.md`.