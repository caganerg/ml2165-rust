#!/bin/bash
# Build the ml2165-rust RPM package for Fedora.
#
#   packaging/build-rpm.sh
#
# Writes dist/ml2165-rust-<version>-<release>.<dist>.<arch>.rpm for the build
# machine's own architecture (x86_64 or aarch64). Nothing here runs as root or
# touches the system; installing the result is a separate, deliberate step
# (`sudo dnf install ./dist/...`).
#
# The version comes from the first line of packaging/debian/changelog, exactly
# as for the .deb: "1.2.1-1" becomes Version 1.2.1, Release 1%{?dist}. The
# script refuses to build if Cargo.toml or the PPD's *FileVersion disagree.
# The RPM %changelog is generated from the same file.
#
# Unlike the .deb, the glibc/libgcc_s requirements need no hand-written floor:
# rpmbuild reads them off the binary (libc.so.6(GLIBC_2.34)(64bit), ...).
#
# Packages are reproducible: every timestamp, including the build time, is set
# to the last commit's date (SOURCE_DATE_EPOCH), the build host is not
# recorded, and ownership is root:root, so the same commit and toolchain give a
# byte-identical .rpm whoever builds it and whatever their umask.
set -euo pipefail
umask 022
# Tool output (readelf, rpm) is parsed below and must not be localised.
export LC_ALL=C

die() { echo "build-rpm: error: $*" >&2; exit 1; }
cd "$(dirname "$0")/.."

PKG=ml2165-rust
for tool in rpmbuild readelf; do
    command -v "$tool" >/dev/null || die "$tool not found; install rpm-build and binutils (see README)"
done
[ $# -eq 0 ] || die "no arguments expected; the package is built for this machine's architecture"

ARCH=$(rpm --eval '%{_arch}')
case "$ARCH" in
    x86_64)  want_machine='X86-64' ;;
    aarch64) want_machine='AArch64' ;;
    *) die "unsupported architecture '$ARCH' (expected x86_64 or aarch64)" ;;
esac

# ---- Version: one source, two cross-checks ---------------------------------
DEB_VERSION=$(sed -n "1s/^$PKG (\([^)]*\)).*/\1/p" packaging/debian/changelog)
[ -n "$DEB_VERSION" ] || die "cannot read '$PKG (<version>)' from the first line of packaging/debian/changelog"
UPSTREAM=${DEB_VERSION%-*}
RELEASE=${DEB_VERSION##*-}
[ "$UPSTREAM" != "$DEB_VERSION" ] || die "changelog version $DEB_VERSION has no '-<revision>'"
CARGO_VERSION=$(sed -n 's/^version = "\(.*\)"$/\1/p' Cargo.toml | head -1)
PPD_VERSION=$(sed -n 's/^\*FileVersion: "\(.*\)"$/\1/p' ppd/samsung-ml2165.ppd)
[ "$CARGO_VERSION" = "$UPSTREAM" ] || die "Cargo.toml says $CARGO_VERSION, changelog says $UPSTREAM"
[ "$PPD_VERSION" = "$UPSTREAM" ] || die "PPD *FileVersion says $PPD_VERSION, changelog says $UPSTREAM"

# Checked before the build: the package timestamps come from the last commit.
SOURCE_DATE_EPOCH=$(git log -1 --format=%ct) ||
    die "cannot read the last commit; build from a git clone with git installed"
export SOURCE_DATE_EPOCH
if [ -n "$(git status --porcelain)" ]; then
    echo "build-rpm: warning: uncommitted changes; this package does not match any commit" >&2
fi

# ---- Test and build ---------------------------------------------------------
cargo test --release --locked
cargo build --release --locked
BIN=target/release/rastertospl-rust

machine=$(readelf -h "$BIN" | sed -n 's/^ *Machine: *//p')
[[ "$machine" == *"$want_machine"* ]] || die "$BIN is a '$machine' binary, not $ARCH"

if command -v cupstestppd >/dev/null; then
    # -I filters: the filter is not necessarily installed on the build machine.
    cupstestppd -q -I filters ppd/samsung-ml2165.ppd || die "cupstestppd rejected the PPD"
fi

# ---- %changelog from the Debian changelog ----------------------------------
# "pkg (ver) dist; urgency"  -> remembered version
# "  * text" / "    text"     -> "- text" / "  text"
# " -- Name <mail>  Sat, 14 Nov 2026 14:39:56 +0300"
#                             -> "* Sat Nov 14 2026 Name <mail> - ver" + items
# The date is taken apart as text rather than through date(1), so the result
# does not depend on the build machine's time zone.
rpm_changelog() {
    local line ver="" items=""
    while IFS= read -r line; do
        line=${line//%/%%}
        if [[ $line =~ ^[a-z0-9][a-z0-9.+-]*\ \(([^\)]+)\) ]]; then
            ver=${BASH_REMATCH[1]}
            items=""
        elif [[ $line =~ ^\ --\ (.+)\ \ ([A-Z][a-z]{2}),\ ([0-9]{1,2})\ ([A-Z][a-z]{2})\ ([0-9]{4})\  ]]; then
            local who=${BASH_REMATCH[1]} dow=${BASH_REMATCH[2]} day=${BASH_REMATCH[3]}
            local mon=${BASH_REMATCH[4]} year=${BASH_REMATCH[5]}
            printf '* %s %s %02d %s %s - %s\n%s\n' "$dow" "$mon" "$((10#$day))" "$year" "$who" "$ver" "$items"
        elif [[ $line =~ ^\ \ \*\ (.*)$ ]]; then
            items+="- ${BASH_REMATCH[1]}"$'\n'
        elif [[ $line =~ ^\ \ \ \ (.*)$ ]]; then
            items+="  ${BASH_REMATCH[1]}"$'\n'
        elif [[ -n $line ]]; then
            die "unrecognised changelog line: $line"
        fi
    done < packaging/debian/changelog
}

# ---- Assemble the spec and sources -----------------------------------------
STAGE=$PWD/target/rpm/$ARCH
rm -rf "$STAGE"
mkdir -p "$STAGE/SOURCES" "$STAGE/SPECS" "$STAGE/RPMS"

install -m 755 "$BIN" "$STAGE/SOURCES/rastertospl-rust"
install -m 644 ppd/samsung-ml2165.ppd README.md LICENSE "$STAGE/SOURCES/"

SPEC=$STAGE/SPECS/$PKG.spec
{
    sed -e "s/@VERSION@/$UPSTREAM/" -e "s/@RELEASE@/$RELEASE/" packaging/fedora/$PKG.spec.in
    rpm_changelog
} > "$SPEC"
if grep '@[A-Z]*@' "$SPEC"; then die "unfilled placeholder in the spec"; fi

# ---- Build ------------------------------------------------------------------
rpmbuild -bb --quiet \
    --define "_topdir $STAGE" \
    --define "_rpmdir $STAGE/RPMS" \
    --define "_build_name_fmt %%{NAME}-%%{VERSION}-%%{RELEASE}.%%{ARCH}.rpm" \
    --define "source_date_epoch_from_changelog 0" \
    --define "use_source_date_epoch_as_buildtime 1" \
    --define "clamp_mtime_to_source_date_epoch 1" \
    --define "_buildhost reproducible" \
    "$SPEC"

RPMS=("$STAGE"/RPMS/*.rpm)
[ ${#RPMS[@]} -eq 1 ] && [ -f "${RPMS[0]}" ] || die "expected exactly one RPM in $STAGE/RPMS"
mkdir -p dist
OUT=dist/$(basename "${RPMS[0]}")
cp "${RPMS[0]}" "$OUT"

echo
rpm -qip "$OUT"
echo
rpm -qp --requires "$OUT"
echo
rpm -qlvp "$OUT"
echo
sha256sum "$OUT"
