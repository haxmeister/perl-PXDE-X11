#!/bin/sh
set -eu
perl Makefile.PL
make
make dist
version=$(perl -MExtUtils::MakeMaker -e 'print MM->parse_version("lib/PXDE/X11.pm")')
archive="PXDE-X11-$version.tar.gz"
test -f "$archive"
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT HUP INT TERM
tar -tzf "$archive" > "$tmp/entries"
# Permit only manifest entries plus standard MakeMaker release metadata.
sed -e 's@^[^/]*/@@' -e '/^$/d' -e '/\/$/d' "$tmp/entries" | sort > "$tmp/actual"
{ cat MANIFEST; printf 'META.json\nMETA.yml\n'; } | sort > "$tmp/expected"
diff -u "$tmp/expected" "$tmp/actual"
tar -xzf "$archive" -C "$tmp"
cd "$tmp/PXDE-X11-$version"
perl Makefile.PL INSTALL_BASE="$tmp/install"
make
make test
make install
perl -I"$tmp/install/lib/perl5" -MPXDE::X11::Client -e 'print "$PXDE::X11::Client::VERSION\n"'
