#!/usr/bin/env bash
# ~/.gemini/hooks/cmux-notify.sh
#
# Fires a cmux notification via the cmux RPC channel (notification.create_for_surface).
# This targets the exact cmux surface that Gemini is running in, so the pane
# rings and the workspace tab lights up. The Mac-side notification command
# (e.g. Apple `say`) is invoked with the notification text.
#
# Important findings about this remote daemon (cmuxd-remote 0.64.7):
#   * The OSC 9/99/777 escape sequences documented at cmux.com/docs/notifications
#     do NOT work when emitted from inside Gemini CLI's TUI -- Gemini's
#     renderer swallows them before cmux sees them.
#   * `cmux rpc notification.create_for_surface` works, but only honors the
#     `title` field. `subtitle`, `body`, `message`, etc. are silently dropped.
#     So we pack everything into the title.
#
# Usage (from settings.json hooks):
#   cmux-notify.sh <event>
#
# Where <event> is one of:
#   permission   - Gemini is asking for permission / waiting for input
#   turn-end     - Gemini finished its turn without asking anything
#
# Per Gemini hook spec, this script outputs nothing on stdout and exits 0.

set -u

EVENT="${1:-event}"
LOG="${CMUX_NOTIFY_LOG:-/tmp/cmux-notify.log}"
DEBOUNCE_DIR="/tmp/cmux-notify-debounce.$(id -u)"
DEBOUNCE_SECONDS="${CMUX_NOTIFY_DEBOUNCE:-3}"

mkdir -p "$DEBOUNCE_DIR" 2>/dev/null || true

# Read Gemini's JSON payload from stdin.
PAYLOAD=""
if [ ! -t 0 ]; then
  PAYLOAD="$(cat 2>/dev/null || true)"
fi

# Log every invocation. Tail with: tail -f /tmp/cmux-notify.log
{
  printf '[%s] event=%s pid=%s ppid=%s surface=%s payload=%s\n' \
    "$(date -Iseconds 2>/dev/null || date)" \
    "$EVENT" "$$" "$PPID" \
    "${CMUX_SURFACE_ID:-unknown}" \
    "$(printf '%s' "$PAYLOAD" | tr '\n' ' ' | cut -c1-200)"
} >> "$LOG" 2>/dev/null || true

# ------ Extract a short summary from the payload ------
detail=""
case "$EVENT" in
  permission)
    if [ -n "$PAYLOAD" ] && command -v python3 >/dev/null 2>&1; then
      detail="$(PAYLOAD="$PAYLOAD" python3 -c '
import os, json
try:
    d = json.loads(os.environ.get("PAYLOAD","") or "{}")
except Exception:
    d = {}
det = d.get("details") or {}
tool = det.get("tool_name") or det.get("toolName") or ""
ti  = det.get("tool_input") or det.get("toolInput") or {}
extra = ""
if isinstance(ti, dict):
    for k in ("file_path","filePath","path","command"):
        if k in ti and ti[k]:
            extra = str(ti[k])[:80]
            break
parts = [p for p in (tool, extra) if p]
print(" ".join(parts)[:120])
' 2>/dev/null || true)"
    fi
    prefix="Gemini permission needed"
    ;;
  turn-end)
    if [ -n "$PAYLOAD" ] && command -v python3 >/dev/null 2>&1; then
      detail="$(PAYLOAD="$PAYLOAD" python3 -c '
import os, json
try:
    d = json.loads(os.environ.get("PAYLOAD","") or "{}")
except Exception:
    d = {}
r = (d.get("prompt_response") or "").strip()
if not r:
    r = (d.get("prompt") or "").strip()
r = " ".join(r.split())
# Strip markdown bold markers etc. so `say` reads cleanly.
for ch in ("*", "_", "`", "#"):
    r = r.replace(ch, "")
print(r[:120])
' 2>/dev/null || true)"
    fi
    prefix="Gemini turn complete"
    ;;
  *)
    prefix="Gemini $EVENT"
    ;;
esac

# Compose the title -- this is the ONLY field cmux renders on this remote daemon,
# and it's also what `say` reads aloud.
if [ -n "$detail" ]; then
  title="${prefix}: ${detail}"
else
  title="${prefix}"
fi

# Clamp to a sane length so `say` doesn't read War and Peace.
title_max="${CMUX_NOTIFY_TITLE_MAX:-180}"
if [ "${#title}" -gt "$title_max" ]; then
  title="${title:0:$title_max}"
fi

# Strip control chars + collapse whitespace.
clean_title="$(printf '%s' "$title" | tr '\r\n\t' '   ' | tr -d '\033\007' | sed 's/  */ /g')"

# ------ Local-side debounce ------
key="$(printf '%s\n%s' "$EVENT" "$clean_title" \
  | (sha1sum 2>/dev/null || shasum 2>/dev/null) | awk '{print $1}')"
stamp_file="${DEBOUNCE_DIR}/${key}"
now=$(date +%s)
fire=1
if [ -f "$stamp_file" ]; then
  last=$(cat "$stamp_file" 2>/dev/null || echo 0)
  case "$last" in ''|*[!0-9]*) last=0 ;; esac
  age=$((now - last))
  if [ "$age" -lt "$DEBOUNCE_SECONDS" ]; then
    fire=0
    printf '[%s] DEBOUNCED (age=%ss key=%s)\n' \
      "$(date -Iseconds 2>/dev/null || date)" "$age" "$key" \
      >> "$LOG" 2>/dev/null || true
  fi
fi
printf '%s' "$now" > "$stamp_file" 2>/dev/null || true

if [ "$fire" = "1" ]; then
  # JSON-escape the title for the RPC params.
  escaped="$(printf '%s' "$clean_title" \
    | python3 -c 'import sys,json; print(json.dumps(sys.stdin.read()))' \
      2>/dev/null || printf '"%s"' "$clean_title")"

  # Use notification.create_for_surface when we know our surface, so the
  # pane rings + tab badge appear correctly. Fall back to plain
  # notification.create otherwise.
  if [ -n "${CMUX_SURFACE_ID:-}" ]; then
    params="{\"surface_id\":\"${CMUX_SURFACE_ID}\",\"title\":${escaped}}"
    method="notification.create_for_surface"
  else
    params="{\"title\":${escaped}}"
    method="notification.create"
  fi

  if command -v cmux >/dev/null 2>&1; then
    # Send via RPC. We don't care about the response.
    out="$(cmux rpc "$method" "$params" 2>&1)"
    rc=$?
    printf '[%s] FIRED rpc=%s rc=%s title=%q response=%s\n' \
      "$(date -Iseconds 2>/dev/null || date)" \
      "$method" "$rc" "$clean_title" \
      "$(printf '%s' "$out" | tr '\n' ' ' | cut -c1-180)" \
      >> "$LOG" 2>/dev/null || true
  else
    printf '[%s] CMUX_MISSING title=%q\n' \
      "$(date -Iseconds 2>/dev/null || date)" "$clean_title" \
      >> "$LOG" 2>/dev/null || true
  fi
fi

# Best-effort cleanup of stamp files older than 1 hour.
find "$DEBOUNCE_DIR" -maxdepth 1 -type f -mmin +60 -delete 2>/dev/null || true

# Per Gemini hook spec: silence on stdout, exit 0.
exit 0
