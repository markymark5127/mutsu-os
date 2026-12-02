#!/usr/bin/env bash
# Build Mutsu's GNOME Settings: the exact gnome-control-center this image
# ships, rebuilt with Mutsu's pages added (see apply-mutsu-panels.py).
#
#   build-gnome-settings.sh <output dir>
#
# Runs in a throwaway build stage of the same base image, so the version and
# build dependencies match what the final image has. Leaves the RPMs in the
# output dir; the final stage installs them over the stock package.
set -euxo pipefail
out="${1:?output dir}"
here="$(cd "$(dirname "$0")" && pwd)"
top=/tmp/mutsu-gcc-rpmbuild
mkdir -p "$out" "$top"

dnf5 -y install rpm-build rpmdevtools python3 'dnf5-command(builddep)' 'dnf5-command(download)'

srpm_name="$(rpm -q --qf '%{SOURCERPM}' gnome-control-center)"   # gnome-control-center-51.1-1.fc45.src.rpm
nvr="${srpm_name%.src.rpm}"
work="$(mktemp -d)"
cd "$work"

# Fetch the source RPM. `dnf5 download` exits 0 even when it downloads
# nothing (the exact build is gone from the source repos once Fedora ships a
# newer update), so check for the file after every attempt instead of trusting
# the exit status. Koji keeps the source of every Fedora build, so it is the
# reliable place to get the exact version this image ships.
have_srpm() { compgen -G "$work/*.src.rpm" >/dev/null; }
dnf5 download --source --destdir "$work" "$nvr" || true
if ! have_srpm; then
  ver="$(rpm -q --qf '%{VERSION}' gnome-control-center)"
  rel="$(rpm -q --qf '%{RELEASE}' gnome-control-center)"
  koji_url="https://kojipkgs.fedoraproject.org/packages/gnome-control-center/${ver}/${rel}/src/${srpm_name}"
  echo "dnf5 found no ${srpm_name}; fetching it from Koji: ${koji_url}"
  curl -fL --retry 3 --retry-delay 10 -o "$work/$srpm_name" "$koji_url" || rm -f "$work/$srpm_name"
fi
if ! have_srpm; then
  # Last resort: the newest source the repos have. It may be a newer version
  # than the one installed; the build still works, but say so loudly.
  echo "WARNING: exact source ${srpm_name} unavailable; using the newest gnome-control-center source" >&2
  dnf5 download --source --destdir "$work" gnome-control-center || true
fi
if ! have_srpm; then
  echo "ERROR: could not get any gnome-control-center source RPM (wanted ${srpm_name})" >&2
  exit 1
fi
srpm="$(compgen -G "$work/*.src.rpm" | head -1)"
echo "Rebuilding $srpm (installed: $nvr)"

rpm -i --define "_topdir $top" "$srpm"
spec="$top/SPECS/gnome-control-center.spec"
# Mark it as Mutsu's build, a release above the stock one: 1.fc45 becomes
# 1.mutsu1.fc45 (Fedora's spec says %autorelease, so set it outright).
stock_release="$(rpm -q --qf '%{RELEASE}' gnome-control-center)"
dist="$(rpm --eval '%{?dist}')"
base="${stock_release%"$dist"}"
sed -i -E "s/^Release:.*/Release:        ${base}.mutsu1%{?dist}/" "$spec"
grep -E '^Release:' "$spec"
dnf5 -y builddep "$spec"

rpmbuild --define "_topdir $top" -bp "$spec"
src="$(dirname "$(find "$top/BUILD" -path '*/shell/cc-panel-loader.c' | head -1)")/.."
python3 "$here/apply-mutsu-panels.py" "$src"
rpmbuild --define "_topdir $top" --noprep --nocheck -bb "$spec"

find "$top/RPMS" -name '*.rpm' ! -name '*debug*' -exec cp -v {} "$out/" \;
ls -l "$out"
