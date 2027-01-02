#!/bin/sh
set -eu
state="$(mktemp -d)"
export PBR_TRACKER_STOP_FILE="$state/stop"
trap 'touch "$PBR_TRACKER_STOP_FILE"' TERM INT
trap 'rm -f "$PBR_TRACKER_STOP_FILE"; rmdir "$state"' EXIT
godot --headless --max-fps 60 --path /tracker --script res://tube_tracker.gd &
child=$!
while :; do
  result=0
  wait "$child" || result=$?
  if ! kill -0 "$child" 2>/dev/null; then
    exit "$result"
  fi
done
