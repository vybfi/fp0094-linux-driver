# Troubleshooting

## "Enroll" button does nothing in Settings (no finger popover appears)

Symptom: GNOME Settings shows the fingerprint entry and the "+ Scan new
fingerprint" button, but clicking it does nothing — no finger-selection
popover, no enrollment guide, no error popup.

Cause (upstream GNOME bug #3208, present in gnome-control-center 50.5): with
zero enrolled fingers the popover lists all 10 fingers; on a small /
low-resolution screen (e.g. 1366x768) or at >100% display scaling the popover
does not fit and GtkPopover simply never appears, so the click never reaches
`EnrollStart`. The driver, fprintd, polkit and PAM are all fine — this is
purely a Settings UI bug. Fixed upstream by MR !3347 (scrollable finger list)
and the GNOME 51 redesign; there is no backport to 50.5.

Workaround (no system / deployment-tree change):

1. Enroll the first finger from a terminal in the ACTIVE graphical session
   (not SSH): run `fprintd-enroll` and press the sensor as prompted; verify
   with `fprintd-verify` (expect `verify-match`). After 1-2 fingers are
   enrolled the popover list shrinks and fits, so the GUI "+" button works
   for the remaining fingers.
2. Or temporarily lower text scaling (user-level, reversible):
   `gsettings set org.gnome.desktop.interface text-scaling-factor 1.0`
   (restore the original value afterwards).
3. Or open Settings on a larger / higher-resolution display.

References:
- https://gitlab.gnome.org/GNOME/gnome-control-center/-/issues/3208
- https://gitlab.gnome.org/GNOME/gnome-control-center/-/merge_requests/3347

See `docs/gui-enroll-fix.md` for the full diagnosis and evidence.

Secondary note (separate gap): upstream fprintd sets `enroll` to
`allow_active=auth_self_keep`, and cc 50.5 omits
`G_DBUS_CALL_FLAGS_ALLOW_INTERACTIVE_AUTHORIZATION` on its D-Bus calls. The
bundled polkit rule (`rules/polkit/40-fprint-active-session.rules`) grants
enroll/verify for the active local session to cover that gap. Confirm it
applies (from the active graphical session, with the session shell PID):

```bash
pkcheck -a net.reactivated.fprint.device.enroll -p <session-shell-pid>
pkcheck -a net.reactivated.fprint.device.verify -p <session-shell-pid>
```

Both should return `yes`.

## `PermissionDenied: net.reactivated.fprint.device.verify/enroll`

You are in an inactive or remote (SSH) session. The upstream policy denies
verify/enroll there by design; enroll and test from the active graphical seat.

## `fprintd-list` finds no device

- Check the reader is present: `lsusb -d 138a:0094`.
- Re-read udev rules: `sudo udevadm control --reload && sudo udevadm trigger --subsystem-match=usb --attr-match=idVendor=138a`.
- Restart fprintd: `systemctl restart fprintd`.
- Check the driver claimed the device in `journalctl -u fprintd`.
- If the sensor was paired by Windows/another driver, repeat the pairing step
  with `--factory-reset` after a cold boot.

## Device access denied / device node restricted

The udev rule did not apply. Ensure `rules/udev/60-libfprint-2-vfs0090.rules`
is installed to `/etc/udev/rules.d/` and reload udev. See `docs/udev-notes.md`.

## Sensor hangs during reset/pairing

Run the pairing right after a cold boot (power off, then on). A warm sensor
can hang on the reset step. Disconnect/reconnect or power cycle if needed.

## `Reply mismatch` warnings in fprintd log

These are known weak-match differences on the 0094 and are non-fatal.

## Wrong ABI after install

The shipped RPM targets the Fedora 44 x86_64 / OpenSSL build ABI. On another
release, rebuild inside a matching Fedora container using
`rpm/build-persist-rpm.sh`. A mismatched library usually shows as a failed
open or missing symbol on load.
