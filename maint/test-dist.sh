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
for doc in LICENSE SECURITY.md CONTRIBUTING.md; do
    test -s "$doc"
done
perl -MCPAN::Meta -e '
    for my $file (qw(META.json META.yml)) {
        my $meta = CPAN::Meta->load_file($file);
        my $provides = $meta->provides;
        for my $name (qw(PXDE::X11 PXDE::X11::Client)) {
            die "$file: missing $name metadata\n" unless $provides->{$name};
            die "$file: wrong $name version\n"
                unless $provides->{$name}{version} eq $meta->version;
            die "$file: missing $name file\n" unless -f $provides->{$name}{file};
        }
        for my $name (qw(PXDE::X11::IPC PXDE::X11::Worker)) {
            die "$file: private package advertised: $name\n" if $provides->{$name};
        }
    }
'
perl Makefile.PL INSTALL_BASE="$tmp/install"
make
make test
make install
perl -I"$tmp/install/lib/perl5" -MPXDE::X11::Client -e 'print "$PXDE::X11::Client::VERSION\n"'
