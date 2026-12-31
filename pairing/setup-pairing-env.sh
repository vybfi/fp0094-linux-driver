#!/usr/bin/env bash
#
# setup-pairing-env.sh — prepare an isolated patched python-validity checkout
# and virtualenv for pairing the 138a:0094 sensor. Does not touch system Python.
#
# Layout assumed (this repository):
#   pairing/
#     setup-pairing-env.sh
#     fetch-firmware.sh
#     pair-sensor.py
#     patches/0001-...-138a-0094.patch
#     build/                      (created here: cloned tree, firmware)
#
set -euo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT="$HERE"
PATCH="$ROOT/patches/0001-Add-support-for-Validity-138a-0094-Lenovo-Yoga-910-IdeaPad.patch"

echo "--> 1. Fetching python-validity..."
if [ ! -d "$ROOT/build/python-validity/.git" ]; then
    mkdir -p "$ROOT/build"
    git clone https://github.com/uunicorn/python-validity.git "$ROOT/build/python-validity"
    ( cd "$ROOT/build/python-validity" && git apply "$PATCH" )
    echo "    Patches applied successfully."
else
    echo "    Already cloned at build/python-validity."
fi

echo "--> 2. Fetching Lenovo firmware..."
"$ROOT/fetch-firmware.sh" "$ROOT/build/firmware"

echo "--> 3. Python virtualenv check..."
VENV_PATH="${VENV_PATH:-/tmp/venv-validity}"
if [ ! -f "$VENV_PATH/bin/python3" ]; then
    # Prefer uv if available; otherwise fall back to the stdlib venv.
    if command -v uv >/dev/null 2>&1; then
        uv venv "$VENV_PATH" >/dev/null
        VENV_PIP="$VENV_PATH/bin/python"
        "$VENV_PIP" -m ensurepip >/dev/null 2>&1 || true
        uv pip install --python "$VENV_PIP" --quiet pyusb cryptography pyyaml
    else
        python3 -m venv "$VENV_PATH"
        "$VENV_PATH/bin/pip" install --quiet pyusb cryptography pyyaml
    fi
    echo "    Created venv at $VENV_PATH."
fi

echo
echo "--> Ready to pair! Run:"
echo "    sudo $VENV_PATH/bin/python3 $ROOT/pair-sensor.py \\"
echo "        --python-validity $ROOT/build/python-validity --factory-reset"
