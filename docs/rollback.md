# Rollback and uninstall

## Automated

```bash
sudo ./uninstall.sh
# or:
sudo ./install.sh --uninstall
```

The installer detects the system and performs the matching driver rollback,
then deletes the polkit and udev rule files installed under `/etc`.

## Manual, by system type

### rpm-ostree (Silverblue / Kinoite / Atomic)

The automated uninstall checks the ostree health preflight (two deployments,
State: idle) before resetting the override. Reset the libfprint override to
the stock package:

```bash
rpm-ostree override reset libfprint
```

This is the only local override; no layered package is removed because none was
installed.

To undo every local override at once:

```bash
rpm-ostree override reset -a
```

The stock libfprint returns after your own manual restart. Other options:

- Return to the previous deployment: `rpm-ostree rollback`
- Emergency: choose the older deployment from the boot menu; the stock
  libfprint ships with the base deployment.

### dnf-based Fedora

```bash
dnf downgrade -y libfprint
# if downgrade has no cached base package:
dnf reinstall -y libfprint
```

## Remove the rules

```bash
sudo rm -f /etc/polkit-1/rules.d/40-fprint-active-session.rules
sudo rm -f /etc/udev/rules.d/60-libfprint-2-vfs0090.rules
sudo rm -f /etc/udev/rules.d/99-validity-0094-no-autosuspend.rules
sudo udevadm control --reload
```

polkit reloads rules lazily on the next authorization check; no restart is
required for the polkit rule to stop applying.

## PAM feature restore

If fingerprint login was enabled, disable it through authselect (the core
PAM stack is never edited directly):

```bash
authselect disable-feature with-fingerprint
authselect apply-changes
```

The automated uninstall does this automatically when the feature is currently
enabled.

## Verify rollback

After the driver is back to stock:

```bash
rpm -V libfprint
fprintd-list "$USER"
```

The reader will no longer be claimed by the patched driver; the stock libfprint
does not support `138a:0094`.
