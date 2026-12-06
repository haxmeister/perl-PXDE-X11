use v5.36;
use ExtUtils::MakeMaker;
die "PXDE::X11 requires Linux\n" unless $^O eq 'linux';
WriteMakefile(
    NAME => 'PXDE::X11',
    VERSION_FROM => 'lib/PXDE/X11.pm',
    ABSTRACT => 'Event-driven X11 desktop integration for PXDE',
    AUTHOR => 'Joshua S. Day',
    LICENSE => 'mit',
    MIN_PERL_VERSION => '5.036',
    PREREQ_PM => { 'Linux::Event' => '0.120', 'PXDE::XCB' => '0.001' },
    META_MERGE => {
        'meta-spec' => { version => 2 },
        no_index => { package => [qw(PXDE::X11::IPC PXDE::X11::Worker)] },
        resources => {
            repository => {
                type => 'git',
                url => 'https://github.com/haxmeister/perl-PXDE-X11.git',
                web => 'https://github.com/haxmeister/perl-PXDE-X11',
            },
            bugtracker => { web => 'https://github.com/haxmeister/perl-PXDE-X11/issues' },
        },
    },
    TEST_REQUIRES => { 'Test::More' => 0 },
);
