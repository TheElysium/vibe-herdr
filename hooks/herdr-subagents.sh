#!/usr/bin/env bash
# Herdr app: mirror Vibe subagents as Herdr sub-agent terminals (agent tree).
#
# Wired from the herdr-sub-* hooks in the plugin's ai.mistral.vibe/hooks.toml. App terminals only:
# does nothing inside the Herdr TUI (HERDR_ENV=1). Each agents.spawn reserves
# a mirror; when the subagent's first turn starts (its pre_agent carries the
# spawn message as its prompt), a Herdr terminal is created with `hc run`
# (parented to the Vibe pane, or to the spawning agent's own mirror for
# nested subagents) running herdr-sub-mirror.sh, which turns state-file lines
# into OSC 7501 reports on its own stdout. Subagent hook events (payload has
# parent_session_id set) update the mirror's state file.
#
# State layout under ~/.vibe/herdr/subs/<main session id>/:
#   pending/<mirror>        spawn message, waiting for its subagent to start
#   titles/<mirror>         subagent name (OSC title, kept for reuse)
#   map/<subagent session>  mirror driving that subagent
#   live/<mirror>.state     last state line: state|kind|msg
#
# Telemetry only: never writes stdout, always exits 0.

set -u
action="${1:-}"
input=$(cat)

hooks_dir=$(cd "$(dirname "$0")" && pwd)
subs_root="${VIBE_HERDR_STATE:-${VIBE_HOME:-$HOME/.vibe}/herdr}/subs"

# ---------------------------------------------------------------- helpers

# json_str <key>: first "key": "value" string field of the hook payload.
json_str() {
  printf '%s' "$input" | sed -n "s/.*\"$1\"[[:space:]]*:[[:space:]]*\"\([^\"]*\)\".*/\1/p" | head -n 1
}

# tool_field <key>: string field of the payload's "tool_input" object.
tool_field() {
  printf '%s' "$input" | sed -n 's/.*"tool_input"[[:space:]]*:[[:space:]]*{\(.*\)}.*/\1/p' \
    | sed -n "s/.*\"$1\"[[:space:]]*:[[:space:]]*\"\([^\"]*\)\".*/\1/p" | head -n 1
}

# clean <text>: first line, JSON escapes folded, no control characters,
# bounded length (OSC 7501 messages are one line).
clean() {
  printf '%s' "$1" | sed 's/\\n/ /g; s/\\"/"/g' | head -n 1 \
    | tr -d '\000-\037\177' | cut -c1-100
}

# sanitize <name>: hc terminal names are 1-32 of a-z 0-9 - _
sanitize() {
  printf '%s' "$1" | tr '[:upper:]' '[:lower:]' | tr -c 'a-z0-9_-' '-' | cut -c1-20
}

# run_mirror <mirror> <parent-mirror-or-empty> <state file> <title>:
# start the Herdr terminal for a mirror; prints the name used, empty on
# failure. Retries a suffix when the name is taken.
run_mirror() {
  local mirror="$1" parent="$2" state="$3" title="$4" out i
  [ "${HERDR_ENV:-}" = "1" ] && return 1
  command -v hc >/dev/null 2>&1 || return 1
  local hc bsh script sarg
  hc=$(command -v hc)
  bsh=/usr/bin/bash
  [ -x "$bsh" ] || bsh=bash
  script="$hooks_dir/herdr-sub-mirror.sh"
  if command -v cygpath >/dev/null 2>&1; then
    bsh=$(cygpath -w "$bsh")
    script=$(cygpath -w "$script")
    sarg=$(cygpath -w "$state")
  else
    sarg="$state"
  fi
  local -a parr=()
  [ -n "$parent" ] && parr=(--parent "$parent")
  for i in "" 2 3 4; do
    out=$(MSYS_NO_PATHCONV=1 "$hc" run --bg --rm --no-notify --name "$mirror$i" \
      "${parr[@]}" "$bsh" "$script" "$sarg" "$title" 2>/dev/null) || out=""
    case "$out" in
      *'"error"'*) ;;
      *) printf '%s' "$mirror$i"; return 0 ;;
    esac
  done
  return 1
}

# root session of this event: the session itself, or its parent's root.
base_of_event() {
  local sess parent
  sess=$(json_str session_id)
  parent=$(json_str parent_session_id)
  [ -n "$parent" ] && sess="$parent"
  printf '%s' "$subs_root/$sess"
}

# ---------------------------------------------------------------- actions

case "$action" in

spawn)
  # pre_tool agents.spawn: reserve a mirror for the subagent about to start.
  base=$(base_of_event)
  # Prune state of sessions that died without a session_end (killed vibe):
  # anything not touched for a week is garbage.
  if [ -d "$subs_root" ]; then
    for d in "$subs_root"/*/; do
      [ -d "$d" ] || continue
      [ -n "$(find "$d" -type f -mmin -10080 -print -quit 2>/dev/null)" ] || rm -rf "$d"
    done
  fi
  name=$(tool_field name)
  [ -n "$name" ] || name=agent
  msg=$(clean "$(tool_field message)")
  mkdir -p "$base/pending" "$base/titles" "$base/map" "$base/live"
  mirror="vsub-$(printf '%s' "$(json_str session_id)" | cut -c1-6)-$(sanitize "$name")"
  [ -n "${mirror#vsub-??????-}" ] || mirror="vsub-$(printf '%s' "$(json_str session_id)" | cut -c1-6)-agent"
  mirror=$(printf '%s' "$mirror" | cut -c1-32)
  i=0; m="$mirror"
  while [ -e "$base/pending/$m" ] || [ -e "$base/live/$m.state" ]; do
    i=$((i+1)); m="$mirror$i"
  done
  printf '%s' "$msg" > "$base/pending/$m"
  printf '%s' "$name" > "$base/titles/$m"
  ;;

spawn-result)
  # post_tool agents.spawn: a failed spawn releases its reservation.
  [ "$(json_str tool_status)" = "failure" ] || exit 0
  base=$(base_of_event)
  [ -d "$base" ] || exit 0
  msg=$(clean "$(tool_field message)")
  for f in "$base"/pending/*; do
    [ -f "$f" ] || continue
    [ "$(cat "$f")" = "$msg" ] || continue
    m=$(basename "$f")
    rm -f "$f" "$base/titles/$m"
    [ -e "$base/live/$m.state" ] && printf 'exit||\n' > "$base/live/$m.state"
    break
  done
  ;;

start)
  # pre_agent of a subagent: claim a reservation, start or refresh its mirror.
  parent=$(json_str parent_session_id)
  [ -n "$parent" ] || exit 0
  base="$subs_root/$parent"
  [ -d "$base" ] || exit 0
  sess=$(json_str session_id)
  prompt=$(clean "$(json_str prompt)")
  mapf="$base/map/$sess"
  m=""
  if [ -f "$mapf" ]; then
    # Known subagent: a later turn (reuse) or a follow-up message.
    m=$(cat "$mapf")
  else
    # Claim the reservation whose message matches this turn's prompt; the
    # oldest one when none matches. The mv is the atomic claim; the map then
    # holds the mirror name (the pending file held the message).
    for f in "$base"/pending/*; do
      [ -f "$f" ] || continue
      [ "$(cat "$f" 2>/dev/null)" = "$prompt" ] || continue
      if mv "$f" "$mapf" 2>/dev/null; then m=$(basename "$f"); printf '%s' "$m" > "$mapf"; break; fi
    done
    if [ -z "$m" ]; then
      for f in "$base"/pending/*; do
        [ -f "$f" ] || continue
        if mv "$f" "$mapf" 2>/dev/null; then m=$(basename "$f"); printf '%s' "$m" > "$mapf"; break; fi
      done
    fi
  fi
  [ -n "$m" ] || exit 0
  state="$base/live/$m.state"
  if [ ! -e "$state" ]; then
    # First turn, or a reuse after the mirror ended: (re)start the terminal.
    printf 'working|%s\n' "$prompt" > "$state"
    parent_mirror=""
    [ -f "$base/map/$parent" ] && parent_mirror=$(cat "$base/map/$parent")
    title=$(cat "$base/titles/$m" 2>/dev/null)
    [ -n "$title" ] || title=agent
    final=$(run_mirror "$m" "$parent_mirror" "$state" "$title")
    if [ -n "$final" ] && [ "$final" != "$m" ]; then
      mv "$state" "$base/live/$final.state"
      mv "$base/titles/$m" "$base/titles/$final" 2>/dev/null
      printf '%s' "$final" > "$mapf"
    fi
  else
    printf 'working|%s\n' "$prompt" > "$state"
  fi
  ;;

end)
  # post_agent of a subagent: its turn is over.
  parent=$(json_str parent_session_id)
  [ -n "$parent" ] || exit 0
  base="$subs_root/$parent"
  m=$(cat "$base/map/$(json_str session_id)" 2>/dev/null)
  [ -n "$m" ] || exit 0
  printf 'done||\n' > "$base/live/$m.state"
  ;;

notify)
  # notification from a subagent: it is waiting on the person.
  parent=$(json_str parent_session_id)
  [ -n "$parent" ] || exit 0
  base="$subs_root/$parent"
  m=$(cat "$base/map/$(json_str session_id)" 2>/dev/null)
  [ -n "$m" ] || exit 0
  case $(json_str notification_type) in
    approval_requested) kind=permission ;;
    question_asked) kind=question ;;
    *) exit 0 ;;
  esac
  printf 'blocked|%s|%s\n' "$kind" "$(clean "$(json_str message)")" > "$base/live/$m.state"
  ;;

tool)
  # post_tool of a subagent: it is working again after a block.
  parent=$(json_str parent_session_id)
  [ -n "$parent" ] || exit 0
  base="$subs_root/$parent"
  m=$(cat "$base/map/$(json_str session_id)" 2>/dev/null)
  [ -n "$m" ] || exit 0
  [ -e "$base/live/$m.state" ] && printf 'working||\n' > "$base/live/$m.state"
  ;;

exit)
  # session_end of the main session: end every mirror, drop the state.
  base="$subs_root/$(json_str session_id)"
  [ -d "$base" ] || exit 0
  for s in "$base"/live/*.state; do
    [ -e "$s" ] && printf 'exit||\n' > "$s"
  done
  rm -rf "$base"
  ;;

esac

exit 0
