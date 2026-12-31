#!/usr/bin/env bash
#
# fetch-patched-so.sh — fetch the patched libfprint VFS0090 shared library from
# the upstream jtbrough/validity-0094 v0.2.0 Fedora 44 release and verify its
# SHA-256. Called automatically by build-persist-rpm.sh when the local .so is
# absent (the binary is not redistributed in this repository).
#
# Requires: curl, tar, sha256sum.
#
set -euo pipefail

RPM_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
OUT="$RPM_DIR/libfprint-2.so.2.0.0.release44"
URL="https://github.com/jtbrough/validity-0094/releases/download/v0.2.0/validity-0094-fedora44-x86_64.tar.gz"
SHA256="b389acb1593cabb951f61c05755cd8b19d1eabc1ee0cc23cf86db8fb2b674832"

if [ -f "$OUT" ]; then
    echo "Already present: $OUT"
    exit 0
fi

command -v curl >/dev/null 2>&1 || { echo "curl is required" >&2; exit 1; }

TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT

echo "Downloading upstream Fedora 44 package..."
curl -fL --retry 3 -o "$TMP/pkg.tar.gz" "$URL"
tar -xzf "$TMP/pkg.tar.gz" -C "$TMP"

SO="$(find "$TMP" -type f -name 'libfprint-2.so.2.0.0' | head -n 1)"
if [ -z "$SO" ]; then
    echo "libfprint-2.so.2.0.0 not found in the upstream package" >&2
    exit 1
fi

echo "$SHA256  $SO" | sha256sum -c -
cp -f "$SO" "$OUT"
echo "Fetched and verified: $OUT"