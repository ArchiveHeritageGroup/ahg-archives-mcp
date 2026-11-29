#!/bin/bash
# Checks each service's /healthz and raises a Workbench notification when one stops
# answering "ok", and again when it recovers - once per change, not on every run.
# For cron, every 5 minutes:
#   */5 * * * * /home/johanpiet/glam-mcp/hosting/healthcheck.sh
# Services to check: GLAM_HEALTH_URLS (space-separated), default the two on this host
# plus both services of every hosted client (clients/*/.env, made by client.sh).
# State is kept in ~/.cache/glam-mcp-health/.
# Planned downtime: the weekly Heratio demo reset runs Sunday from 02:20 SAST and puts the
# catalogue in maintenance mode. Skip those runs and leave the saved state alone, so a
# reset raises no alert, while a fault still there at 02:30 alerts as normal.
now=$(TZ=Africa/Johannesburg date +%u%H%M)
[ "$now" -ge 70220 ] && [ "$now" -lt 70230 ] && exit 0
if [ -z "${GLAM_HEALTH_URLS:-}" ]; then
  GLAM_HEALTH_URLS="http://127.0.0.1:8031/healthz http://127.0.0.1:8032/healthz"
  for f in "$(dirname "$0")"/../clients/*/.env; do
    [ -f "$f" ] || continue
    for p in $(grep -E '^(SIGNED|PUBLIC)_PORT=' "$f" | cut -d= -f2); do GLAM_HEALTH_URLS+=" http://127.0.0.1:$p/healthz"; done
  done
fi
URLS=$GLAM_HEALTH_URLS
INBOX=${WORKBENCH_NOTIFICATIONS_INBOX:-/var/spool/workbench/notifications}
STATE=${HOME}/.cache/glam-mcp-health
mkdir -p "$STATE"

for url in $URLS; do
  # 50 s: the service itself tries the catalogue twice at up to 20 s each, so a
  # shorter wait here reported "unreachable" for a catalogue that was only slow
  # (CallHub CH-001071 to 001085, 25 and 27 Nov 2026).
  status=$(curl -s -m 50 "$url" | python3 -c "import sys,json; print(json.load(sys.stdin).get('status','?'))" 2>/dev/null || echo unreachable)
  [ -n "$status" ] || status=unreachable
  f="$STATE/$(echo "$url" | tr -c 'a-zA-Z0-9' '_')"
  before=$(cat "$f" 2>/dev/null || echo ok)
  # A fault must be seen on two runs in a row (10 minutes) before it alerts, so
  # one slow moment does not open a call; recovery is reported at once.
  if [ "$status" != ok ] && [ "$before" = ok ]; then
    if [ "$(cat "$f.pending" 2>/dev/null)" != "$status" ]; then echo "$status" > "$f.pending"; continue; fi
  fi
  rm -f "$f.pending"
  echo "$status" > "$f"
  [ "$status" = "$before" ] && continue
  if [ "$status" = ok ]; then title="AHG Archives MCP recovered"; msg="$url answers ok again (was: $before)."
  else title="AHG Archives MCP: $status"; msg="$url answers \"$status\" (was ok). docker compose ps and docker compose logs in ~/glam-mcp."; fi
  [ -d "$INBOX" ] && python3 -c "import json,sys; print(json.dumps({'username':'johan','title':sys.argv[1],'message':sys.argv[2],'eventType':'alert'}))" \
    "$title" "$msg" > "$INBOX/glam-mcp-health-$(date +%s)-$RANDOM.json"
  echo "$title: $msg"
done
