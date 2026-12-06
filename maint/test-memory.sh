#!/bin/sh
set -eu
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT HUP INT TERM
status=0
# Test both the caller and exec'd Perl workers, not the unrelated Xvfb server.
# Perl should destroy its interpreter allocations on exit.
PERL_DESTRUCT_LEVEL=2 PXDE_X11_REQUIRE_XVFB=1 \
    PXDE_X11_STRESS_CYCLES="${PXDE_X11_STRESS_CYCLES:-10}" \
    PXDE_X11_STRESS_REQUESTS="${PXDE_X11_STRESS_REQUESTS:-100}" \
    valgrind --trace-children=yes --trace-children-skip='*/Xvfb' \
    --child-silent-after-fork=yes --error-exitcode=99 \
    --leak-check=full --show-leak-kinds=definite,indirect \
    --errors-for-leak-kinds=definite,indirect \
    --log-file="$tmp/memory.%p.log" perl -Mblib xt/worker-stress.t || status=$?
# Check each instrumented process log, not just the parent exit status.
found=0
for log in "$tmp"/memory.*.log; do
    test -f "$log" || continue
    found=$((found + 1))
    printf '\n%s\n' "$log"
    if grep -q 'ERROR SUMMARY:' "$log"; then
        grep -E 'definitely lost:|indirectly lost:|possibly lost:|ERROR SUMMARY:' "$log" || :
        if ! grep -q 'ERROR SUMMARY: 0 errors' "$log"; then
            cat "$log"
            status=1
        fi
    else
        cat "$log"
        status=1
    fi
done
test "$found" -ge 2 || { echo 'Missing parent/worker Valgrind logs' >&2; exit 1; }
exit "$status"
