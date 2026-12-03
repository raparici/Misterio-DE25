#!/bin/sh
# bm25-main-run.sh -- what mister.service runs: MiSTer Main, once the FPGA holds a core that answers.
#
# Main talks to the core through the lightweight bridge from its first instruction, and on Agilex 5 a bridge access
# with an empty fabric is a fatal SError, so this waits (bm25-core-ready.py --wait) before it starts Main. It then
# replaces itself with Main, so systemd supervises Main directly (Restart=always brings a new Main up after Main
# exits, which is also how Main finishes a core switch).
#
# Ruben Aparicio (@raparici). GPL-2.0-or-later.

/usr/local/bin/bm25-core-ready.py --wait || exit 1

# One Main at a time: a Main started by hand would fight this one over the core.
if pidof MiSTer >/dev/null 2>&1; then
    echo "bm25-main-run: stopping a Main that is already running ($(pidof MiSTer))"
    # shellcheck disable=SC2046  # one word per pid, on purpose
    kill -9 $(pidof MiSTer) 2>/dev/null
    sleep 1
fi

# /dev/fb0 is part of the memory the scaler shows: the kernel's text console must not draw on it. Detach every
# framebuffer console (vtcon entries whose name says "frame buffer"); the serial console is unaffected.
for vt in /sys/class/vtconsole/vtcon*; do
    [ -w "$vt/bind" ] || continue
    case "$(cat "$vt/name" 2>/dev/null)" in
        *"frame buffer"*) echo 0 > "$vt/bind" 2>/dev/null ;;
    esac
done

cd /media/fat || exit 1
echo "bm25-main-run: starting Main"
exec ./MiSTer
