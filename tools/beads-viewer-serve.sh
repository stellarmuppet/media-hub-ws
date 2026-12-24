#!/usr/bin/env bash
# Keep the media-hub-ws beads_viewer static dashboard refreshed and serve it
# on loopback. bv's preview server picks the first free port from 9000 upward;
# the machine ~/workspace viewer holds 9000, so this service binds 127.0.0.1:9001.
set -euo pipefail

WORKSPACE=/home/stella/media-hub-ws
BUNDLE="$WORKSPACE/scratch/beads-pages"
BV=/home/stella/.local/bin/bv

cd "$WORKSPACE"
export BEADS_DIR="$WORKSPACE/.beads"
mkdir -p "$BUNDLE"

# Fail fast if the initial export cannot read the tracker.
"$BV" --export-pages "$BUNDLE" --pages-title "Media Hub Tasks" --no-hooks

"$BV" --export-pages "$BUNDLE" --pages-title "Media Hub Tasks" --no-hooks --watch-export &
watch_pid=$!
preview_pid=""

cleanup() {
  trap - EXIT INT TERM
  if [ -n "$preview_pid" ]; then
    kill "$preview_pid" 2>/dev/null || true
    wait "$preview_pid" 2>/dev/null || true
  fi
  kill "$watch_pid" 2>/dev/null || true
  wait "$watch_pid" 2>/dev/null || true
}
trap cleanup EXIT INT TERM

"$BV" --preview-pages "$BUNDLE" &
preview_pid=$!

wait "$preview_pid"
