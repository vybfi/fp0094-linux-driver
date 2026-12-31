#!/usr/bin/env bash
#
# build-persist-rpm.sh — assemble the staging tree and build the override-replace
# RPM for the patched VFS0090 libfprint (Validity 138a:0094).
#
# Run this INSIDE a matching Fedora container (so the stock libfprint files and
# rpm-build are available); it does not install anything on the host.
#
# Example (from the repository root):
#   podman run --rm -v "$PWD/rpm:/work:Z" -v "$PWD/rules:/rules:Z" \
#       fedora:44 bash /work/build-persist-rpm.sh
#
# The prebuilt RPM shipped in this directory can be used directly; building is
# only needed if you want to re-pack the .so for a different Fedora release.
#
set -euo pipefail

RPM_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_DIR="$(cd "$RPM_DIR/.." && pwd)"
BUILD_DIR="$RPM_DIR/build"
STAGE="$BUILD_DIR/staging"
TOP="$BUILD_DIR/rpmbuild"

PATCHED_SO="$RPM_DIR/libfprint-2.so.2.0.0.release44"
UDEV_SRC="$REPO_DIR/rules/udev"

command -v rpmbuild >/dev/null 2>&1 || {
    echo "rpm-build not found. Install it inside the build container first." >&2
    exit 1
}
if [ ! -f "$PATCHED_SO" ]; then
    # Binary not redistributed in the repo; fetch from upstream release.
    bash "$RPM_DIR/fetch-patched-so.sh"
fi
[ -f "$PATCHED_SO" ] || { echo "Patched .so missing: $PATCHED_SO" >&2; exit 1; }

rm -rf "$BUILD_DIR"
mkdir -p "$STAGE"/{usr/lib64/girepository-1.0,usr/lib/udev/hwdb.d,usr/lib/udev/rules.d,usr/share/doc/libfprint,usr/share/licenses/libfprint,usr/share/metainfo}

# 1) Patched prebuilt .so (replaces the stock .so) + SONAME symlink.
cp -f "$PATCHED_SO" "$STAGE/usr/lib64/libfprint-2.so.2.0.0"
ln -s libfprint-2.so.2.0.0 "$STAGE/usr/lib64/libfprint-2.so.2"

# 2) Stock files preserved so override replace does not strip them.
cp -f /usr/lib64/girepository-1.0/FPrint-2.0.typelib "$STAGE/usr/lib64/girepository-1.0/"
cp -f /usr/lib/udev/hwdb.d/60-autosuspend-libfprint-2.hwdb "$STAGE/usr/lib/udev/hwdb.d/"
cp -f /usr/lib/udev/rules.d/70-libfprint-2.rules "$STAGE/usr/lib/udev/rules.d/"
cp -f /usr/share/doc/libfprint/AUTHORS /usr/share/doc/libfprint/NEWS \
      /usr/share/doc/libfprint/README.md /usr/share/doc/libfprint/THANKS \
      "$STAGE/usr/share/doc/libfprint/"
cp -f /usr/share/licenses/libfprint/COPYING "$STAGE/usr/share/licenses/libfprint/"
cp -f /usr/share/metainfo/org.freedesktop.libfprint.metainfo.xml "$STAGE/usr/share/metainfo/"

# 3) Patched udev rules (uaccess model).
cp -f "$UDEV_SRC/60-libfprint-2-vfs0090.rules" "$STAGE/usr/lib/udev/rules.d/"
cp -f "$UDEV_SRC/99-validity-0094-no-autosuspend.rules" "$STAGE/usr/lib/udev/rules.d/"

# 4) Copy spec into the rpmbuild tree and build.
mkdir -p "$TOP/SPECS" "$TOP/SOURCES"
cp -f "$RPM_DIR/libfprint-vfs0090.spec" "$TOP/SPECS/"
cp -a "$STAGE" "$TOP/SOURCES/staging"

rpmbuild --bb --define "_topdir $TOP" "$TOP/SPECS/libfprint-vfs0090.spec"

echo "=== built RPMs ==="
find "$TOP/RPMS" -type f -name '*.rpm' -exec ls -l {} \;
