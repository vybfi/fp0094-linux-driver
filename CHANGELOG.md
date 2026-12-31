# Changelog

All notable changes to this community packaging are documented here.

## 1.0.0 — 2026-12-31

### Added
- Generic polkit rule allowing enroll/verify for any local active-session user
  (no fixed account name); inactive and remote sessions keep the upstream
  policy.
- Fixed udev rules replacing the missing `plugdev` group with the systemd
  `uaccess` tag; 0094 autosuspend kept disabled.
- One-key `install.sh` with automatic rpm-ostree vs dnf detection, idempotent
  rule installation, `--dry-run`, `--enable-pam`, and rollback support.
- `uninstall.sh` wrapper.
- Prebuilt patched libfprint RPM (Fedora 44 / x86_64) and source `.so`.
- Pairing tooling: patched python-validity 0094 patch, `pair-sensor.py`,
  firmware fetch and environment setup scripts, patched reference modules.
- Documentation: README, pairing/rollback/udev/troubleshooting notes and the
  original validation reports.
- Container-only RPM rebuild recipe; no host package installation.

### Notes
- Factory reset erases the sensor pairing and stored fingerprints; run after a
  cold boot. Match accuracy is not measured — keep a strong password fallback.
