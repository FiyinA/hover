#!/bin/bash
# In the container: a desktop without a screen, then the command. Usage: desk.sh [-s 1600x1000] command...
size=1600x1000
[ "$1" = -s ] && { size=$2; shift 2; }
export XDG_RUNTIME_DIR=${XDG_RUNTIME_DIR:-/tmp/run-$$} HOVER_SIZE=$size
mkdir -p -m 700 "$XDG_RUNTIME_DIR"
exec dbus-run-session -- bash -c '
    mkfifo /tmp/xvfb-$$; exec 9<>/tmp/xvfb-$$; Xvfb -displayfd 9 -screen 0 ${HOVER_SIZE}x24 +extension Composite >/dev/null 2>&1 &
    read -r n <&9; export DISPLAY=:$n
    openbox >/dev/null 2>&1 & picom --backend xrender >/dev/null 2>&1 &
    printf hover | gnome-keyring-daemon --unlock --components=secrets >/dev/null 2>&1
    sleep 1; "$@"; code=$?; kill $(jobs -p) 2>/dev/null; rm -f /tmp/xvfb-$$; exit $code' desk "$@"
