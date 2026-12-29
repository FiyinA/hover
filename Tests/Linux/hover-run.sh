#!/bin/bash
# WINDOW=app|normal|private: how the page is open. A private one must stay hidden from Holo, with HOVER_AX=on.
# EFFECT=delete: the click needs a yes, which only YES=1 gives.
# hover-run on a page of Chromium, with a stand-in for Holo: HOVER_AX=on|off CHROME=... scripts/linux/desk.sh Tests/Linux/hover-run.sh PATH/TO/hover-run
set -u
here=$(cd "$(dirname "$0")" && pwd) work=$(mktemp -d) port=${PORT:-18863}
flags=(--user-data-dir="$work/profile" --no-first-run --no-default-browser-check --disable-gpu --no-sandbox --start-maximized)
[ "${HOVER_AX:-off}" = on ] && flags+=(--force-renderer-accessibility)
[ -n "${FORCE:-}" ] || flags=("${flags[@]/--force-renderer-accessibility/}")
page="file://$here/page.html"
case ${WINDOW:-app} in app) flags+=(--app="$page") ;; private) flags+=(--incognito "$page") ;; *) flags+=("$page") ;; esac
"${CHROME:-chromium}" "${flags[@]}" >"$work/chrome.log" 2>&1 &
chrome=$!
python3 "$here/fake_holo.py" "$port" "${EFFECT:-none}" 2>"$work/fake.log" &
fake=$!
trap 'kill $chrome $fake 2>/dev/null; wait $chrome 2>/dev/null; [ -n "${KEEP:-}" ] && cp -r "$work"/{logs,fake.log,chrome.log} "$KEEP"; rm -rf "$work"' EXIT
sleep 5
[ -n "${KEEP:-}" ] && import -window root "$KEEP/before.png"
HOLO_BASE_URL=http://127.0.0.1:$port/v1 timeout 60 "$1" --task "Click the big button and write in the field" --seconds 40 --log-dir "$work/logs" ${YES:+--yes}
code=$?
title=$(xdotool search --name '^(waiting|clicked|not clicked)' getwindowname 2>/dev/null | head -1)
echo "HOVER_AX=${HOVER_AX:-off}, ${WINDOW:-app} window: exit $code, the page says: $title"
if [ $code -gt 128 ]; then false  # a crash, even with the work done
elif [ "${WINDOW:-app}" = private ]; then [[ $title == waiting* ]]
elif [ "${EFFECT:-none}" != none ] && [ -z "${YES:-}" ]; then [[ $title == "not clicked, déjà vu"* ]]
else [ $code = 0 ] && [[ $title == "clicked, déjà vu"* ]]
fi
