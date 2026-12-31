# libfprint for Fedora with Validity 138a:0094 support

Fedora's own libfprint package plus a driver for the **Validity 138a:0094**
fingerprint reader, found in some Lenovo Yoga and Flex laptops. Check yours:

```sh
lsusb -d 138a:0094
```

Unofficial, not affiliated with Fedora or libfprint. Tested on **one laptop**,
a Lenovo FLEX 4-1580 that also runs Windows.

```sh
sudo dnf copr enable ykner/libfprint-vfs0094
sudo dnf distro-sync libfprint
```

Fedora 45, x86_64. Built in Copr:
https://copr.fedorainfracloud.org/coprs/ykner/libfprint-vfs0094/

## Before you install it

- It **replaces Fedora's libfprint**. The repository has a higher priority
  than Fedora's, so that a Fedora update does not remove the driver. Fedora's
  fixes to libfprint therefore reach you through this repository, up to about
  a week later.
- If Windows has paired the reader, Linux may need a copy of the pairing key.
  [rpm/KEY.md](rpm/KEY.md) explains how to tell, and how to get it without
  breaking fingerprint login in Windows.
- The reader sends an image and libfprint compares it. How often this driver
  accepts a wrong finger has **not been measured**. Keep a strong password,
  and do not rely on the finger where a false match would be serious.
- The related readers 138a:0090 and 138a:0097 are not enabled.

## Go back to Fedora's libfprint

```sh
sudo dnf copr remove ykner/libfprint-vfs0094
sudo dnf remove libfprint-vfs0094-tools
sudo dnf distro-sync libfprint
```

Turn off fingerprint login first if you use it, because the reader stops
working: `sudo authselect disable-feature with-fingerprint`

## What is changed

| File | Change |
|---|---|
| `rpm/vfs0090-mr.patch` | The driver, as proposed to libfprint in [merge request 619](https://gitlab.freedesktop.org/libfprint/libfprint/-/merge_requests/619) with [the 138a:0094 changes](https://gitlab.freedesktop.org/14mRh4X0r/libfprint/-/merge_requests/1) |
| `rpm/vfs0090-copr.patch` | Local choices: only 138a:0094, and a stricter match threshold |
| `rpm/71-libfprint-2-vfs0094.rules` | Keeps USB autosuspend off, the reader does not wake up from it |
| `libfprint-vfs0094-tools` | New package with the scripts for the Windows key |

The driver is by Nikita Mikhailov and Marco Trevisan, ported to current
libfprint by Willem Mulder, with 138a:0094 support by Régis Leloup. The
Windows key support, the scripts and this packaging were written with the help
of an AI assistant (Claude) and tested on real hardware by the maintainer.

## How it follows Fedora

- Fedora's `libfprint-V-N.fc45` becomes `libfprint-V-N.fc45.1` here. The last
  number goes up when only our changes change.
- `.github/workflows/watch.yml` looks for a new Fedora version once a week. It
  takes Fedora's signed source RPM, adds our changes (`overlay.py`), builds it
  and runs the tests. Only if all of that works does it push, and the push
  starts the Copr build. Otherwise it opens an issue and changes nothing.
- Only pushes that change something in `rpm/` start a Copr build.
- These checks cannot test a reader.
- `rpm/libfprint.spec` is generated, change `overlay.py` instead and run
  `./update.sh sync --rev N --message "..."`.

When libfprint includes the driver, this repository is no longer needed.

## License

LGPL-2.1-or-later, like libfprint. See `COPYING`.
