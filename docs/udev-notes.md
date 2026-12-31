# udev rule notes: plugdev → uaccess

## The problem

The upstream/downstream vfs0090 rule set used:

```
MODE="0660", GROUP="plugdev"
```

On Fedora and most systemd-based desktops the `plugdev` group does not exist.
When udev cannot match the group, the device node stays restricted to root, so
the desktop session user gets permission errors when fprintd (or the pairing
tool) opens the reader.

## The fix

The fixed rule in `rules/udev/60-libfprint-2-vfs0090.rules` uses the systemd
built-in `uaccess` tag instead:

```
MODE="0660", TAG+="uaccess"
```

`TAG+="uaccess"` marks the device so the active local session user (and root)
is granted access via the seat mechanism; no group has to be created. This is
the same mechanism other fingerprint-reader packages rely on.

## Alternative: classic group model

If you prefer the group approach, create the group and add your user:

```bash
sudo groupadd -r plugdev
sudo gpasswd -a "$USER" plugdev
```

then in the rule replace `TAG+="uaccess"` with `GROUP="plugdev"`. The member
change applies to new sessions; log out and back in.

## 0094 autosuspend

The `138a:0094` reader does not wake up cleanly from USB autosuspend. The
rules keep its `power/control` set to `on` (the `99-validity-0094-no-autosuspend.rules`
file duplicates this as a standalone override for other base rule sets).

## Rule precedence

- `60-*.rules` sets the access model and `LIBFPRINT_DRIVER` tag.
- `70-libfprint-2.rules` (stock, shipped by libfprint) handles other readers.
- `99-*.rules` runs last and only pins power management for 0094.
