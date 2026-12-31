#!/bin/bash
# Follow Fedora's libfprint package and add the 138a:0094 driver to it.
#
#   update.sh latest
#       Print the newest libfprint version-release in Fedora.
#   update.sh current
#       Print the Fedora version-release that rpm/ is based on.
#   update.sh check
#       Print the newest version-release if it is newer than the current one.
#   update.sh sync [--srpm FILE] [--rev N] [--message TEXT]
#       Rebuild rpm/libfprint.spec from Fedora's source RPM (downloaded and
#       verified unless given). Use a higher --rev, with a message, to release
#       a change of our own on the same Fedora version.
#   update.sh fetch DIR
#       Put everything needed to build into DIR. Downloads the source archive
#       from Fedora and checks it against rpm/sources.
#   update.sh copr-check [--wait MINUTES]
#       Fail unless Copr has built the spec's version-release, or is still
#       building it. With --wait, wait for that build. Only warns when Copr
#       itself is unreachable.
#
# latest, check and sync need Fedora. The others need only bash, curl,
# coreutils, sed and jq.
set -Eeuo pipefail
trap 'echo "update.sh: stopped at line $LINENO: $BASH_COMMAND" >&2' ERR

PKG=libfprint
FEDORA=45
COPR_OWNER=ykner
COPR_PROJECT=libfprint-vfs0094
COPR_URL=${COPR_URL:-https://copr.fedorainfracloud.org}
COPR_STUCK_HOURS=3
LOOKASIDE=https://src.fedoraproject.org/repo/pkgs/rpms/$PKG
PACKAGER='ykne <6250736+ykne@users.noreply.github.com>'

here=$(cd "$(dirname "$0")" && pwd)
RPM=${RPM:-$here/rpm}
SPEC=$RPM/$PKG.spec

die() { echo "update.sh: $*" >&2; exit 1; }
usage() { sed -n '2,23p' "$0" | sed 's/^# \{0,1\}//'; exit 2; }

work=$(mktemp -d)
trap 'rm -rf "${work:?}"' EXIT

fdnf() {
    dnf -q --releasever=$FEDORA --disablerepo='*' --enablerepo=fedora --enablerepo=updates "$@" </dev/null
}

latest() {
    local v
    v=$(fdnf repoquery --arch=x86_64 --latest-limit=1 --qf '%{version}-%{release}\n' $PKG) || die "cannot read Fedora's repositories"
    [[ $v =~ ^[0-9][0-9a-z.~^]*-[0-9.]+fc$FEDORA[0-9.]*$ ]] || die "unexpected answer from Fedora's repositories: '$v'"
    echo "$v"
}

current() { cat "$RPM/fedora-version"; }

newer() {   # newer A B: is A newer than B
    [ "$(rpm --eval "%{lua: print(rpm.ver('$1') > rpm.ver('$2'))}")" = true ]
}

sync_srpm() {
    local version release name sum f size
    if [ -z "$srpm" ]; then
        (cd "$work" && fdnf --enablerepo=fedora-source --enablerepo=updates-source download --source $PKG) ||
            die "cannot download Fedora's source RPM"
        srpm=$(ls "$work"/$PKG-*.src.rpm)
        # signed by the Fedora release key, not only intact
        mkdir "$work/keys"
        rpmkeys --dbpath "$work/keys" --import "/usr/share/pki/rpm-gpg/RPM-GPG-KEY-fedora-$FEDORA-x86_64"
        sum=$(rpmkeys --dbpath "$work/keys" -K "$srpm") || true
        [[ $sum == *'digests signatures OK' ]] ||
            die "bad signature on $(basename "$srpm")"
    fi
    read -r name version release < <(rpm -qp --qf '%{name} %{version} %{release}\n' "$srpm")
    [ "$name" = $PKG ] || die "$srpm is not $PKG"
    if [ -f "$RPM/fedora-version" ] && newer "$(current)" "$version-$release"; then
        die "$version-$release is older than $(current)"
    fi

    mkdir "$work/src"
    rpm2cpio "$srpm" | (cd "$work/src" && cpio -idm --quiet && cat >/dev/null)   # read to the end: SIGPIPE is an error here
    python3 "$here/overlay.py" "$work/src/$PKG.spec" "$version" "$release" "$rev" \
        "${message:-Rebuild of $version-$release with the Validity 138a:0094 driver}" \
        "$(LC_ALL=C date -u '+%a %b %d %Y')" "$PACKAGER" > "$work/spec"

    # Fedora's own patches go into the repository, large archives only as a checksum
    if [ -f "$RPM/fedora-files" ]; then
        while read -r f; do rm -f "${RPM:?}/${f:?}"; done < "$RPM/fedora-files"
    fi
    : > "$work/files"; : > "$work/sources"
    for f in "$work/src"/*; do
        name=$(basename "$f")
        [ "$name" != $PKG.spec ] || continue
        case $name in
            *.tar.*|*.tgz|*.zip)
                sum=$(sha512sum < "$f"); echo "SHA512 ($name) = ${sum%% *}" >> "$work/sources" ;;
            *)
                size=$(stat -c %s "$f")
                [ "$size" -lt 2000000 ] || die "unexpected large file $name"
                [ ! -e "$RPM/$name" ] || die "Fedora now has a file named $name too"
                cp "$f" "$RPM/$name"; echo "$name" >> "$work/files" ;;
        esac
    done
    cp "$work/files" "$RPM/fedora-files"
    cp "$work/sources" "$RPM/sources"
    cp "$work/spec" "$SPEC"
    echo "$version-$release" > "$RPM/fedora-version"
    echo "rpm/ is now $(want), from Fedora $version-$release"
}

want() {   # our version-release without the dist tag
    local v r
    v=$(sed -n '/^Version:/{s/^[^:]*:[[:space:]]*//p;q}' "$SPEC")
    r=$(sed -n '/^Release:/{s/^[^:]*:[[:space:]]*//p;q}' "$SPEC")
    echo "$v-${r/\%\{?dist\}/}"
}

fetch() {
    local sum name
    mkdir -p "$1"
    cp -p "$RPM"/* "$1/"
    while read -r _ name _ sum; do
        name=${name#(}; name=${name%)}
        curl -fsSL --retry 4 "$LOOKASIDE/$name/sha512/$sum/$name" -o "$1/$name.part"
        echo "$sum  $1/$name.part" | sha512sum -c --quiet - || die "$name checksum mismatch"
        mv "$1/$name.part" "$1/$name"
        echo "Downloaded and verified $name"
    done < "$RPM/sources"
}

copr_state() {   # returns 0 when built, 1 while building, dies otherwise
    local want http built id state submitted last age url
    want=$(want)
    http=$(curl -sS --retry 4 --max-time 60 -o "$work/copr.json" -w '%{http_code}' \
        "$COPR_URL/api_3/package?ownername=$COPR_OWNER&projectname=$COPR_PROJECT&packagename=$PKG&with_latest_build=True&with_latest_succeeded_build=True") || http=000
    case $http in
        200) ;;
        4??) die "Copr API returned HTTP $http for $COPR_OWNER/$COPR_PROJECT/$PKG" ;;
        *)  # an outage on Copr's side is not a packaging problem
            echo "${GITHUB_ACTIONS:+::warning::}Copr API unreachable (HTTP $http), $want not checked"
            return 0 ;;
    esac
    jq -e '.builds | has("latest") and has("latest_succeeded")' "$work/copr.json" >/dev/null 2>&1 ||
        die "unexpected Copr API response"

    # the dist tag in a source RPM is that of Copr's builder, so leave it out
    built=$(jq -r '.builds.latest_succeeded.source_package.version // "none"' "$work/copr.json" | sed 's/\.fc[0-9]*//')
    if [ "$built" = "$want" ]; then
        echo "Copr has built $want"
        return 0
    fi
    read -r id state submitted last < <(jq -r '.builds.latest // {} |
        "\(.id // "-") \(.state // "none") \(.submitted_on // 0) \(.source_package.version // "-")"' "$work/copr.json")
    last=$(sed 's/\.fc[0-9]*//' <<< "$last")
    age=$(( $(date +%s) - submitted ))
    url=$COPR_URL/coprs/build/$id
    case $state in
        pending|starting|importing|waiting|running)
            [ "$age" -lt $((COPR_STUCK_HOURS * 3600)) ] || die "Copr build of $want stuck in $state, see $url"
            echo "Copr build in progress ($state): $url"
            return 1 ;;
    esac
    # right after a push, the last build is still the one of an older version
    if [ -n "$wait_min" ] && [ "$last" != "$want" ] && { [ "$last" != - ] || [ "$age" -gt 3600 ]; }; then
        echo "Waiting for Copr to start the build of $want"
        return 1
    fi
    die "Copr has not built $want (latest success: $built); last build $state: $url -- rebuild: copr-cli build-package $COPR_OWNER/$COPR_PROJECT --name $PKG"
}

copr_check() {
    local end
    end=$(( $(date +%s) + ${wait_min:-0} * 60 ))
    until copr_state; do
        if [ -z "$wait_min" ]; then echo "Will check again next time"; return; fi
        [ "$(date +%s)" -lt "$end" ] || die "Copr did not build $(want) within $wait_min minutes"
        sleep 60
    done
}

cmd=${1:-}; shift || true
srpm="" rev=1 message="" wait_min="" dir=""
while [ $# -gt 0 ]; do
    case $1 in
        --srpm) srpm=${2:?}; shift 2 ;;
        --rev) rev=${2:?}; shift 2 ;;
        --message) message=${2:?}; shift 2 ;;
        --wait) wait_min=${2:?}; shift 2 ;;
        -*) usage ;;
        *) dir=$1; shift ;;
    esac
done

case $cmd in
latest)     latest ;;
current)    current ;;
check)      l=$(latest); c=$(current); if newer "$l" "$c"; then echo "$l"; fi ;;
sync)       sync_srpm ;;
fetch)      [ -n "$dir" ] || usage; fetch "$dir" ;;
copr-check) copr_check ;;
*)          usage ;;
esac
