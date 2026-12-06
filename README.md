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

## Design

This checkpoint runs the monitor in the caller's loop to validate the XCB
readiness and reply-handling path. Property reads use asynchronous batches;
startup, subscriptions, checked control messages and flushing can still block. No timer is used to
refresh state. A dedicated worker process and asynchronous IPC will be
added before integrating it into the panel. The eventual worker will open
its own XCB connection after fork.

The panel, RmlUi and Linux::Event core are unchanged. This is not a window
manager. See the POD for the temporary monitor API and known limitations.
