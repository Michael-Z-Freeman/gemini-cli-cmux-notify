#!/usr/bin/env bash
# ~/.gemini/hooks/cmux-notify-test.sh
#
# Run this directly from inside the cmux SSH terminal to figure out which
# notification protocol actually works. Sends three notifications, one
# using each OSC protocol cmux supports. Whichever one(s) you see on the
# Mac is what cmux is honoring through your current PTY path.
#
# Usage:
#   bash ~/.gemini/hooks/cmux-notify-test.sh
#
# Then watch your Mac for notifications titled "cmux-test-9", "cmux-test-99",
# and "cmux-test-777".

set -u

ESC=$'\033'
BEL=$'\007'
ST=$'\033\\'

echo "Sending OSC 9..."
printf '%s]9;cmux-test-9: OSC 9 iTerm growl style%s' "$ESC" "$BEL"
sleep 1

echo "Sending OSC 99..."
printf '%s]99;i=99001;e=1;d=0;p=title:cmux-test-99%s'        "$ESC" "$ST"
printf '%s]99;i=99001;e=1;d=0;p=subtitle:OSC 99 Kitty rich%s' "$ESC" "$ST"
printf '%s]99;i=99001;e=1;d=1;p=body:hello from OSC 99%s'     "$ESC" "$ST"
sleep 1

echo "Sending OSC 777..."
printf '%s]777;notify;cmux-test-777;OSC 777 RXVT style%s' "$ESC" "$BEL"
sleep 1

echo "Sending cmux notify CLI (likely a no-op on the remote daemon)..."
if command -v cmux >/dev/null 2>&1; then
  cmux notify --title "cmux-test-cli" --body "via cmux notify CLI" \
    && echo "  cmux notify returned OK" \
    || echo "  cmux notify returned non-zero"
else
  echo "  cmux command not found"
fi

echo
echo "Done. Check the Mac side. Whichever banner(s) you saw is the protocol cmux honors."
echo "If you saw none, the OSC stream isn't reaching cmux at all (probably a tmux/screen/multiplexer in between)."
