# Persistent override-replace RPM for Fedora (Silverblue / Kinoite / dnf).
# Wraps the prebuilt patched VFS0090 .so (Validity 138a:0094) and preserves
# all stock libfprint files so the override does not strip them.
#
# The staging tree (stock files + patched .so + udev rules) is assembled by
# build-persist-rpm.sh before rpmbuild; it lives under rpm/build/staging/.
Name:           libfprint
Version:        1.94.100
Release:        2.fc44.vfs0090
Summary:        Fingerprint reader support (patched VFS0090 build for Validity 138a:0094)
License:        LGPL-2.1-or-later AND NIST-PD
BuildArch:      x86_64

Provides:       libfprint = %{version}-%{release}
Provides:       libfprint(x86-64) = %{version}-%{release}
Provides:       libfprint-2.so.2()(64bit)
Provides:       libfprint-2.so.2(LIBFPRINT_2.0.0)(64bit)
Provides:       metainfo()
Provides:       metainfo(org.freedesktop.libfprint.metainfo.xml)

%description
Patched libfprint 1.94.100 carrying the VFS0090 driver that opens the
Validity 138a:0094 sensor after factory reset + 0094 pairing. The prebuilt
patched .so is wrapped as an override-replace RPM that keeps every stock
libfprint file.

%install
rm -rf $RPM_BUILD_ROOT
cp -a %{_sourcedir}/staging/. $RPM_BUILD_ROOT/

%files
%defattr(-,root,root)
/usr/lib64/libfprint-2.so.2
/usr/lib64/libfprint-2.so.2.0.0
/usr/lib64/girepository-1.0/FPrint-2.0.typelib
/usr/lib/udev/hwdb.d/60-autosuspend-libfprint-2.hwdb
/usr/lib/udev/rules.d/70-libfprint-2.rules
/usr/lib/udev/rules.d/60-libfprint-2-vfs0090.rules
/usr/lib/udev/rules.d/99-validity-0094-no-autosuspend.rules
/usr/share/doc/libfprint/AUTHORS
/usr/share/doc/libfprint/NEWS
/usr/share/doc/libfprint/README.md
/usr/share/doc/libfprint/THANKS
/usr/share/licenses/libfprint/COPYING
/usr/share/metainfo/org.freedesktop.libfprint.metainfo.xml

%changelog
* Thu Dec 31 2026 community - 1.94.100-2.fc44.vfs0090
- Wrapper around the patched VFS0090 .so for 138a:0094; stock files preserved.
