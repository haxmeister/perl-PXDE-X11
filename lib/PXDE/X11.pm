package PXDE::X11;
use v5.36;
use Linux::Event 0.120;
use PXDE::XCB 0.001 qw(PROPERTY_CHANGE STRUCTURE_NOTIFY);
use Encode qw(decode FB_DEFAULT);
use Scalar::Util qw(weaken);
use Storable qw(dclone);
use JSON::PP ();
our $VERSION = '0.001';

my @root_keys = qw(_NET_CLIENT_LIST _NET_ACTIVE_WINDOW _NET_NUMBER_OF_DESKTOPS
    _NET_CURRENT_DESKTOP _NET_DESKTOP_NAMES);
my @window_keys = qw(_NET_WM_NAME WM_NAME _NET_WM_DESKTOP _NET_WM_STATE
    _NET_WM_WINDOW_TYPE);
my @extra_atoms = qw(UTF8_STRING STRING WINDOW CARDINAL ATOM
    _NET_WM_STATE_HIDDEN _NET_WM_STATE_SKIP_TASKBAR);
my $json = JSON::PP->new->canonical;

sub new ($class, %args) {
    my $loop = delete $args{loop} // die "loop is required\n";
    my $change = delete $args{on_change} // sub {};
    my $error = delete $args{on_error} // sub ($self, $error) { die $error };
    my $display = delete $args{display};
    die "Unknown option: $_\n" for keys %args;
    die "Callbacks must be code references\n"
        unless ref($change) eq 'CODE' && ref($error) eq 'CODE';
    my $x = PXDE::XCB->new(display => $display);
    my $self = bless {
        loop => $loop, x => $x, root => $x->screen->{root},
        change => $change, error => $error, dirty => 1,
        pending => [], subscribed => {}, stage => 'idle',
    }, $class;
    # Startup is deliberately synchronous; the eventual worker owns this.
    for my $name (@root_keys, @window_keys, @extra_atoms) {
        $self->{atoms}{$name} = $x->intern_atom($name);
    }
    $self->{root_atoms} = { map { $self->{atoms}{$_} => 1 } @root_keys };
    $self->{window_atoms} = { map { $self->{atoms}{$_} => 1 } @window_keys };
    $x->select_input($self->{root}, PROPERTY_CHANGE);
    my $weak = $self;
    weaken($weak);
    $self->{watch} = $loop->watch(
        fd => $x->file_descriptor,
        read => sub ($watch) { $weak->_pump if $weak },
        error => sub ($watch) { $weak->_fail("X11 connection lost\n") if $weak },
    );
    $self->_schedule;
    return $self;
}

sub snapshot ($self) {
    return defined $self->{snapshot} ? dclone($self->{snapshot}) : undef;
}

sub close ($self) {
    return unless $self->{x};
    my $watch = delete $self->{watch};
    $watch->cancel if $watch;
    my $deferred = delete $self->{deferred};
    $deferred->cancel if $deferred;
    my $x = delete $self->{x};
    $x->close;
    $self->{pending} = [];
}

sub DESTROY ($self) {
    local $@;
    eval { $self->close };
}

sub _fail ($self, $error) {
    return unless $self->{x};
    $self->close;
    $self->{error}->($self, $error);
}

sub _schedule ($self) {
    return if !$self->{x} || $self->{deferred};
    my $weak = $self;
    weaken($weak);
    $self->{deferred} = $self->{loop}->defer(sub {
        return unless $weak;
        delete $weak->{deferred};
        $weak->_pump;
    });
}

sub _event ($self, $e) {
    if ($e->{name} eq 'Error') {
        # This monitor sends checked requests; unexpected protocol errors
        # are not silently swallowed.
        die "Unexpected X11 error $e->{error_code}\n";
    }
    if ($e->{name} eq 'PropertyNotify') {
        if ($e->{window} == $self->{root}) {
            $self->{dirty} = 1 if $self->{root_atoms}{$e->{atom}};
        } elsif ($self->{subscribed}{$e->{window}}) {
            $self->{dirty} = 1 if $self->{window_atoms}{$e->{atom}};
        }
    } elsif ($e->{name} eq 'DestroyNotify') {
        $self->{dirty} = 1 if delete $self->{subscribed}{$e->{window}};
    }
}

sub _request ($self, $window, $key) {
    my $request = $self->{x}->request('get_property',
        $window, $self->{atoms}{$key}, 0, 0, 1048576);
    push @{$self->{pending}}, [$window, $key, $request];
}

sub _collect ($self) {
    # X11 replies on a connection arrive in request order. Stop at the
    # first pending reply: polling a later cookie could otherwise read an
    # earlier reply into XCB's private queue without another fd notification.
    while (@{$self->{pending}}) {
        my ($window, $key, $request) = @{$self->{pending}[0]};
        my $result = $request->poll;
        last unless defined $result;
        shift @{$self->{pending}};
        if ($result->{status} eq 'connection_error') {
            die "X11 connection lost ($result->{connection_error})\n";
        }
        if ($result->{status} eq 'error') {
            my $code = $result->{error}{error_code};
            if ($window != $self->{root} && $code == 3) {
                $self->{gone}{$window} = 1;
                delete $self->{subscribed}{$window};
                next;
            }
            die "X11 property $key on $window failed ($code)\n";
        }
        $self->{properties}{$window}{$key} = $result->{reply};
    }
}

sub _property ($self, $window, $key, $type, $format) {
    my $p = $self->{properties}{$window}{$key};
    return undef unless $p && $p->{type} == $self->{atoms}{$type}
        && $p->{format} == $format;
    # Do not silently interpret incomplete window lists or other properties.
    die "X11 property $key exceeds supported read length\n" if $p->{bytes_after};
    return $p->{value};
}

sub _numbers ($self, $window, $key, $type) {
    my $bytes = $self->_property($window, $key, $type, 32);
    return defined($bytes) ? [unpack('L*', $bytes)] : undef;
}

sub _first ($self, $window, $key, $type) {
    return ($self->_numbers($window, $key, $type) // [])->[0];
}

sub _title ($self, $window) {
    my $bytes = $self->_property($window, '_NET_WM_NAME', 'UTF8_STRING', 8);
    return decode('UTF-8', $bytes, FB_DEFAULT) if defined $bytes;
    $bytes = $self->_property($window, 'WM_NAME', 'STRING', 8);
    return defined($bytes) ? decode('ISO-8859-1', $bytes) : '';
}

sub _subscribe ($self, $window, $mask) {
    my $ok = eval { $self->{x}->select_input($window, $mask); 1 };
    return 1 if $ok;
    my $error = $@;
    return 0 if $error =~ /X11 protocol error 3 \(/;
    die $error;
}

sub _advance ($self) {
    my $x = $self->{x};
    my $root = $self->{root};
    if ($self->{stage} eq 'idle') {
        return (0, undef) unless $self->{dirty};
        $self->{dirty} = 0;
        $self->{properties} = {};
        $self->{gone} = {};
        $self->{stage} = 'root';
        $self->_request($root, $_) for @root_keys;
        die "X11 flush failed\n" unless $x->flush > 0;
        return (1, undef);
    }
    return (0, undef) if @{$self->{pending}};
    if ($self->{stage} eq 'root') {
        my $list = $self->_numbers($root, '_NET_CLIENT_LIST', 'WINDOW');
        $self->{managed} = defined($list) ? 1 : 0;
        my %seen;
        my @ids = grep { $_ && $_ != $root && !$seen{$_}++ } @{$list // []};
        $self->{ids} = \@ids;
        $self->{todo} = [@ids];
        my %keep = map { $_ => 1 } @ids;
        $self->{unsubscribe} = [grep { !$keep{$_} } keys %{$self->{subscribed}}];
        $self->{stage} = 'windows';
    }
    # Limit subscriptions and queries per loop turn; subscriptions are checked
    # XCB operations and can block. The eventual worker isolates that latency.
    if (@{$self->{unsubscribe}}) {
        for (splice @{$self->{unsubscribe}}, 0, 8) {
            $self->_subscribe($_, 0);
            delete $self->{subscribed}{$_};
        }
        return (1, undef);
    }
    if (@{$self->{todo}}) {
        for my $id (splice @{$self->{todo}}, 0, 8) {
            if (!$self->{subscribed}{$id}) {
                unless ($self->_subscribe($id, PROPERTY_CHANGE | STRUCTURE_NOTIFY)) {
                    $self->{gone}{$id} = 1;
                    next;
                }
                $self->{subscribed}{$id} = 1;
            }
            $self->_request($id, $_) for @window_keys;
        }
        die "X11 flush failed\n" unless $x->flush > 0;
        return (1, undef);
    }
    my @windows;
    for my $id (@{$self->{ids}}) {
        next if $self->{gone}{$id};
        my %states = map { $_ => 1 } @{
            $self->_numbers($id, '_NET_WM_STATE', 'ATOM') // []};
        push @windows, {
            xid => $id, title => $self->_title($id),
            workspace => $self->_first($id, '_NET_WM_DESKTOP', 'CARDINAL'),
            hidden => $states{$self->{atoms}{_NET_WM_STATE_HIDDEN}} ? 1 : 0,
            skip_taskbar => $states{$self->{atoms}{_NET_WM_STATE_SKIP_TASKBAR}} ? 1 : 0,
            window_types => $self->_numbers($id, '_NET_WM_WINDOW_TYPE', 'ATOM') // [],
        };
    }
    my $names = $self->_property($root, '_NET_DESKTOP_NAMES', 'UTF8_STRING', 8);
    my @names = defined($names) ? split(/\0/, $names, -1) : ();
    pop @names if @names && $names[-1] eq '';
    my $snapshot = {
        managed => $self->{managed}, windows => \@windows,
        active_window => $self->_first($root, '_NET_ACTIVE_WINDOW', 'WINDOW'),
        current_workspace => $self->_first($root, '_NET_CURRENT_DESKTOP', 'CARDINAL'),
        workspace_count => $self->_first($root, '_NET_NUMBER_OF_DESKTOPS', 'CARDINAL'),
        workspace_names => [map { decode('UTF-8', $_, FB_DEFAULT) } @names],
    };
    $self->{stage} = 'idle';
    delete @{$self}{qw(properties gone ids todo unsubscribe)};
    my $encoded = $json->encode($snapshot);
    return (0, undef) if defined($self->{encoded}) && $encoded eq $self->{encoded};
    $self->{encoded} = $encoded;
    $self->{snapshot} = $snapshot;
    return (0, dclone($snapshot));
}

sub _pump ($self) {
    return unless $self->{x};
    my $snapshot;
    my $ok = eval {
        my $x = $self->{x};
        my $count = 0;
        while ($count < 64 && (my $event = $x->poll_event)) {
            $count++;
            $self->_event($event);
        }
        $self->_collect;
        my ($more, $next) = $self->_advance;
        $snapshot = $next;
        # Reply polling and checked operations can move events into XCB's
        # private queue even when the descriptor is no longer readable.
        while ($count < 64 && (my $event = $x->poll_queued_event)) {
            $count++;
            $self->_event($event);
        }
        $self->_schedule if $count == 64 || $more
            || ($self->{stage} eq 'idle' && $self->{dirty});
        1;
    };
    return $self->_fail($@) unless $ok;
    $self->{change}->($self, $snapshot) if defined $snapshot && $self->{x};
}

1;

__END__

=head1 NAME

PXDE::X11 - Watch desktop state on an X11 display

=head1 SYNOPSIS

 use Linux::Event::Loop;
 use PXDE::X11;
 my $loop = Linux::Event::Loop->new;
 my $desktop = PXDE::X11->new(
     loop => $loop,
     on_change => sub ($desktop, $state) {
         say "Windows: ", scalar @{$state->{windows}};
     },
 );
 $loop->run;

=head1 METHODS

=head2 new(loop => $loop, display => $display, on_change => $callback, on_error => $callback)

Watch the selected display. Omit display to use DISPLAY. The first snapshot
arrives through on_change after the loop runs. The callback receives the
monitor and a copy of the new state. on_error receives the monitor and error
text after the connection is closed; the default throws.

=head2 snapshot

Return a copy of the most recent state, or undef before the first snapshot.
Fields: managed (whether the EWMH client list exists), windows (ordered
array of hashes), active_window, current_workspace, workspace_count and
workspace_names. Missing numeric properties are undef. Workspace numbers
start at zero. A window has xid, title, workspace (0xffffffff means all
workspaces), hidden, skip_taskbar, and window_types (atom IDs).
Hidden is the EWMH hidden flag, not an independent minimized-state test.

=head2 close

Stop watching and release the connection. Safe to call again. The caller
owns the Linux::Event loop. Do not use this object across a fork.

=head1 LIMITATIONS

This is the initial read-only monitor, not the final worker or IPC client.
It uses X11 notifications to refresh state, batches asynchronous property
reads, and does not periodically poll the desktop. Startup, event-mask
changes and flushing can block. Snapshots are eventually consistent, not
atomic; changes during collection trigger another refresh. It refreshes
the complete client list on relevant changes, so very busy desktops may
require more granular updates later. Legacy COMPOUND_TEXT titles are not
decoded. It does not implement window-manager operations, RandR or IPC yet.

=cut
