# PXDE::X11

Event-driven X11 desktop monitoring and control for PXDE. Uses Linux::Event
and PXDE::XCB, with the existing window manager (for example XFWM4).

## Try the development branch

Install Linux::Event 0.120 and PXDE::XCB 0.001 first (use their GitHub main
branches if the required releases are not yet on CPAN). Then:

```sh
perl Makefile.PL
make
make test
perl -Mblib examples/watch-desktop.pl
```

Open and close applications, change focus, rename a window, and switch
workspaces. The example prints a JSON snapshot when desktop state changes.
Press Ctrl+C to stop. It does not modify any desktop settings.

The module tracks the window manager's EWMH client list, not every X11
child window. The snapshot includes titles, window IDs, desktop assignments,
hidden/skip-taskbar flags, active window, workspace count, names and index.

## Test desktop control

Use the window IDs and zero-based workspace numbers shown by the monitor.

```sh
perl -Mblib examples/desktop-control.pl list
perl -Mblib examples/desktop-control.pl switch 1
perl -Mblib examples/desktop-control.pl activate XID
perl -Mblib examples/desktop-control.pl minimize XID
perl -Mblib examples/desktop-control.pl move XID 0
perl -Mblib examples/desktop-control.pl close XID
```

Replace XID with an actual decimal window ID. Test close on a disposable
window with no unsaved work. The control commands send requests to the
window manager; a successful send is not proof the action was accepted.
The monitor reports actual state changes. Workspace indices start at zero.
Set DISPLAY to choose another X11 display.

## Test the isolated worker

```sh
perl -Mblib examples/watch-worker.pl
```

It prints the worker PID and desktop snapshots. Open applications, change
focus and workspaces as before. Ctrl+C closes the client and waits for the
worker to exit through the event loop.

Applications should use PXDE::X11::Client to keep X11 calls out of their
UI event loop. PXDE::X11 remains the lower-level worker-side monitor.
See perldoc lib/PXDE/X11/Client.pm for the asynchronous request API.
The private Unix socket is framed by Linux::Event. Worker startup or
control timeouts invalidate cached state and terminate the worker; the
caller can explicitly create a replacement after exit. Requests are not
automatically replayed.

## Design

The low-level monitor can run in a caller loop for diagnostics. The Client
starts a fresh Perl worker via Linux::Event::Kernel::Process; only that
worker opens XCB. The parent receives state and control results asynchronously.
Startup, subscriptions, checked messages and flushing can block in the
worker, not the client's event loop. No timer is used to refresh state.

The panel, RmlUi and Linux::Event core are unchanged. This is not a window
manager. See the POD for the temporary monitor API and known limitations.
