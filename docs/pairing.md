# Pairing notes (one-time)

This document captures the validated pairing flow for the `138a:0094` reader.
For the operational commands see the repository README; this file records the
observed behavior, state machine and evidence.

## Environment baseline (pre-reset)

- Fedora Silverblue 44, kernel `7.3.11-200.fc44.x86_64`
- Stock packages: `libfprint-1.94.100-1.fc44`, `fprintd-1.94.5-5.fc44`
- authselect: local, with `with-fingerprint`
- DMI product/serial are used as PSK derivation material; the TLS session key
  is generated per handshake.

## Preparation (non-destructive, kept in home / tmp)

1. Isolated venv (no system Python packages): `pyusb 1.3.1`, `cryptography`,
   `PyYAML`, `cffi`, `pycparser`.
2. Patched python-validity with the 0094 patch applied: `usb.py DEV_94`,
   `init_flash.py` 0094 flash layout, `blobs.py` reuses 0090 blobs.
3. Firmware `6_07f_Lenovo.xpfwext` (212816 B) extracted from the official
   Lenovo package; matches the Windows driver blob byte-for-byte.

## Factory reset sequence

`pair-sensor.py --factory-reset --yes --tries 6` masks fprintd for the duration,
copies firmware to `/var/run/python-validity`, then runs the reset code. The
four RESET_CODE steps all returned status `0000`:

```
get_version     status 0000
init_hardcoded  status 0000
reset_blob      status 0000
factory_reset   status 0000
```

The pairing loop:

- Attempt 1: `RebootException` after writing flash (normal: sensor reboots).
- Attempt 2: `RebootException` after firmware upload (normal).
- Attempt 3: success — open, calibration, new user storage object,
  `SENSOR-OPEN-OK`.

## Key format after reset

- Before reset: `0x04/656B` TEE-sealed block; drivers failed at init state 8.
- After reset: the python-validity path validates the private block prefix as
  `0x02`, and the patched vfs0090 library passes state 8 and completes the TLS
  handshake. The new block is **0x02 host-sealed (ECDSA P-256)**.

Pairing state (templates, sealed block) persists in sensor flash; the host only
needs the patched libfprint at runtime.

## Evidence

- `docs/linux-driver-final-result.md` §3.1–3.3
- Captured logs and usbmon traces are kept in the original diagnostic
  `captures/` directory of the parent workspace (not copied into this repo).
