#!/bin/bash
# On a bare Ubuntu 24.04 or Debian 13, as root: installs the package with only what it asks for, and opens Hover on a desktop without a screen.
# Usage: docker run --rm -v "$PWD":/src:ro ubuntu:24.04 /src/Tests/Linux/installed.sh /src/build/linux/hover_VERSION_ARCH.deb
set -eu
here=$(cd "$(dirname "$0")" && pwd)
export DEBIAN_FRONTEND=noninteractive
apt-get update -q >/dev/null
apt-get install -y -q --no-install-recommends "$1" >/tmp/apt.log 2>&1 || { tail -20 /tmp/apt.log; exit 1; }
missing=$(ldd /opt/hover/Hover /opt/hover/HoverSandbox /opt/hover/libonnxruntime.so | grep 'not found' || true)
[ -z "$missing" ] || { echo "the package does not ask for: $missing"; exit 1; }
apt-get install -y -q --no-install-recommends xvfb openbox picom dbus-x11 xdotool gnome-keyring >/tmp/apt.log 2>&1 || { tail -20 /tmp/apt.log; exit 1; }
"$here/../../scripts/linux/desk.sh" bash -c '
    hover >/tmp/hover.log 2>&1 & hover=$!
    for _ in $(seq 60); do
        kill -0 $hover 2>/dev/null || break
        window=$(xdotool search --onlyvisible --pid $hover 2>/dev/null | head -1)
        [ -n "$window" ] && break
        sleep 0.5
    done
    sleep 3
    if [ -n "${window:-}" ] && kill -0 $hover 2>/dev/null; then echo "Hover is open: $(xdotool getwindowname $window)"; kill $hover; exit 0; fi
    echo "Hover did not open"; tail -30 /tmp/hover.log; exit 1'
