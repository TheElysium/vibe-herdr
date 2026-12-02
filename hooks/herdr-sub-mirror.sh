#!/usr/bin/env bash
# One Vibe subagent's Herdr mirror terminal: turns state-file lines into
# OSC 7501 reports on its own stdout (its terminal's pty).
#
# Usage: herdr-sub-mirror.sh <state file> <title>
#
# State lines, the last one wins: "working|<msg>", "blocked|<kind>|<msg>",
# "done||", "exit||". An empty msg keeps the previous one. After "done" the
# record is shown for 15 s, then cleared and the terminal ends (herdr's
# --rm removes it); a new line within that window resumes mirroring.

set -u
# hc run starts this with a minimal environment: put the shell's own /usr/bin
# (where sleep, head, date, base64 live) back on PATH.
export PATH="/usr/bin:/bin:$PATH"
state="${1:-}"
title="${2:-agent}"

b64() {
  printf '%s' "$1" | base64 2>/dev/null | tr -d '\r\n'
}
tb=$(b64 "$title")

emit() {
  # emit <state> <kind-or-empty> <msg-or-empty>
  local line="state=$1:app=vibe:title=$tb"
  [ -n "$2" ] && line="$line:kind=$2"
  [ -n "$3" ] && line="$line:msg=$(b64 "$3")"
  printf '\033]7501;%s\007' "$line"
}

last=""
msg=""
done_at=0
missing=0

while :; do
  if [ ! -f "$state" ]; then
    missing=$((missing + 1))
    [ "$missing" -gt 12 ] && exit 0
    sleep 0.5
    continue
  fi
  missing=0
  line=$(head -n 1 "$state" 2>/dev/null)
  if [ "$line" != "$last" ]; then
    last="$line"
    st=${line%%|*}
    rest=${line#*|}
    kind=${rest%%|*}
    m=${rest#*|}
    [ -n "$m" ] && msg="$m"
    case "$st" in
      exit) emit clear "" ""; exit 0 ;;
      done) emit done "" "$msg"; done_at=$(date +%s) ;;
      working) emit working "" "$msg"; done_at=0 ;;
      blocked) emit blocked "$kind" "$msg"; done_at=0 ;;
      *) ;;
    esac
  fi
  if [ "$done_at" -gt 0 ] && [ "$(date +%s)" -ge $((done_at + 15)) ]; then
    emit clear "" ""
    exit 0
  fi
  sleep 0.25
done
