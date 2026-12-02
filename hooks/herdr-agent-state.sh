#!/usr/bin/env bash
# Herdr integration for Mistral Vibe (https://herdr.dev).
#
# Wired from the herdr-* hooks in the plugin's ai.mistral.vibe/hooks.toml.
# Two channels:
#
#  - Herdr app (herdr-core terminals): OSC 7501 reports written to /dev/tty,
#    per https://control-codes.page/proposals/osc-7501/. Terminals that do
#    not know OSC 7501 ignore it, so this is emitted unconditionally and
#    fails silently when no controlling terminal exists (piped runs, CI).
#    States: idle at rest, working during a turn, blocked (kind permission/
#    question) while waiting on the user, done when a turn finishes.
#
#  - Herdr TUI (optional): pane reports through "$HERDR_BIN_PATH" following
#    Herdr's "Add Herdr support to your agent" contract, active only inside
#    a Herdr TUI pane (HERDR_ENV=1).
#
# Never writes stdout (Vibe parses hook stdout as a structured response)
# and always exits 0: telemetry must never fail a turn.

set -u

action="${1:-}"
input=$(cat)

# ---------------------------------------------------------------- helpers

# json_str <key>: first "key": "value" string field of the hook payload.
json_str() {
  printf '%s' "$input" | sed -n "s/.*\"$1\"[[:space:]]*:[[:space:]]*\"\([^\"]*\)\".*/\1/p" | head -n 1
}

# Monotonic report sequence: milliseconds since the epoch. Herdr ignores a
# report whose --seq is not higher than the last accepted one.
now_ms() {
  local t
  t=$(date +%s%3N 2>/dev/null || true)
  case "$t" in
    '' | *[!0-9]*) ;;
    *) printf '%s' "$t"; return 0 ;;
  esac
  t=$(perl -MTime::HiRes -e 'printf "%d", Time::HiRes::time()*1000' 2>/dev/null || true)
  case "$t" in
    '' | *[!0-9]*) ;;
    *) printf '%s' "$t"; return 0 ;;
  esac
  date +%s
}

# clean <text>: first line, JSON escapes folded, no control characters,
# bounded length. OSC 7501 msg must be a single line without control chars.
clean() {
  printf '%s' "$1" | sed 's/\\n/ /g; s/\\"/"/g' | head -n 1 \
    | tr -d '\000-\037\177' | cut -c1-100
}

# b64 <text>: base64 of UTF-8 text on one line, empty if base64 is missing.
b64() {
  printf '%s' "$1" | base64 2>/dev/null | tr -d '\r\n'
}

# osc <payload>: write an OSC 7501 report to the terminal, best effort.
# On Windows, hook processes have no MSYS controlling tty but inherit the
# Vibe console (the herdr-core ConPTY pane): herdr-osc.exe writes the report
# to CONOUT$. Elsewhere, plain /dev/tty.
osc() {
  # herdr-osc.exe is compiled by the vibe-herdr:setup skill into the installed
  # plugin folder. PLUGIN_ROOT (the session's read-only copy) has it when the
  # skill ran before the session started; otherwise fall back to the installed
  # copy, which also covers the session that ran the skill.
  local exe pids
  exe="${PLUGIN_ROOT:-}/hooks/herdr-osc.exe"
  [ -x "$exe" ] || exe="${VIBE_HOME:-$HOME/.vibe}/plugins/vibe-herdr/hooks/herdr-osc.exe"
  if [ -x "$exe" ]; then
    pids="$(cat /proc/$PPID/winpid 2>/dev/null) $(cat /proc/$$/winpid 2>/dev/null)"
    # shellcheck disable=SC2086  # the two pids are separate args on purpose
    "$exe" "$1" $pids 2>/dev/null || true
  else
    printf '\033]7501;%s\a' "$1" >/dev/tty 2>/dev/null || true
  fi
}

# osc_state <state> [kind] [msg]: emit an OSC 7501 report for app=vibe.
osc_state() {
  local payload="state=$1" kind="${2:-}" msg
  [ -n "$kind" ] && payload="$payload:kind=$kind"
  payload="$payload:app=vibe"
  if [ -n "${3:-}" ]; then
    msg=$(b64 "$(clean "$3")")
    [ -n "$msg" ] && payload="$payload:msg=$msg"
  fi
  osc "$payload"
}

# ------------------------------------------------------------ state files

# Per-terminal last reported state, to recover blocked -> working. In a
# Herdr TUI pane the pane id is authoritative; herdr-core app terminals set
# HC_TERMINAL_ID instead.
# Plugin state root (cross-session, unlike the per-session PLUGIN_DATA):
# the subagent mirrors reuse state across sessions and prune it themselves.
state_root="${VIBE_HERDR_STATE:-${VIBE_HOME:-$HOME/.vibe}/herdr}"
mkdir -p "$state_root" 2>/dev/null || true
state_key=$(printf '%s' "${HERDR_PANE_ID:-${HC_TERMINAL_ID:-default}}" | tr -c 'A-Za-z0-9' '-')
cli_state_file="$state_root/cli-$state_key"
osc_state_file="$state_root/osc-$state_key"

remember_cli_state() { printf '%s' "$1" >"$cli_state_file" 2>/dev/null || true; }
read_cli_state() { cat "$cli_state_file" 2>/dev/null || true; }
remember_osc_state() { printf '%s' "$1" >"$osc_state_file" 2>/dev/null || true; }
read_osc_state() { cat "$osc_state_file" 2>/dev/null || true; }

# ------------------------------------------------- Herdr TUI (optional)

herdr_enabled=0
if [ "${HERDR_ENV:-}" = "1" ] && [ -n "${HERDR_PANE_ID:-}" ]; then
  herdr_enabled=1
  herdr_bin="${HERDR_BIN_PATH:-herdr}"
  [ -n "$herdr_bin" ] || herdr_bin="herdr"
fi

report_state() { # <state> [message]
  [ "$herdr_enabled" = "1" ] || return 0
  local state="$1" message="${2:-}" seq
  seq=$(now_ms)
  local args=(
    pane report-agent "$HERDR_PANE_ID"
    --source mistral-vibe --agent vibe
    --state "$state" --seq "$seq"
  )
  [ -n "$message" ] && args+=(--message "$message")
  "$herdr_bin" "${args[@]}" >/dev/null 2>&1 || true
  remember_cli_state "$state"
}

# Session ids reach the resume command Herdr stores and replays as a shell
# line: attach one only when it is plain [A-Za-z0-9._-].
safe_session_id() {
  case "$1" in
    '' | *[!A-Za-z0-9._-]*) return 1 ;;
    *) return 0 ;;
  esac
}

# ----------------------------------------------------------------- main

case "$action" in

  session)
    osc_state idle
    remember_osc_state idle
    [ "$herdr_enabled" = "1" ] || exit 0
    session_id=$(json_str session_id)
    [ -n "$session_id" ] || exit 0
    transcript_path=$(json_str transcript_path)
    resume_argv=()
    if safe_session_id "$session_id"; then
      resume_argv=(-- vibe --resume "$session_id")
    fi
    seq=$(now_ms)
    args=(
      pane report-agent "$HERDR_PANE_ID"
      --source mistral-vibe --agent vibe
      --state idle --seq "$seq"
      --agent-session-id "$session_id"
    )
    [ -n "$transcript_path" ] && args+=(--agent-session-path "$transcript_path")
    args+=("${resume_argv[@]}")
    "$herdr_bin" "${args[@]}" >/dev/null 2>&1 || true
    remember_cli_state idle

    args=(
      pane report-agent-session "$HERDR_PANE_ID"
      --source mistral-vibe --agent vibe
      --seq "$((seq + 1))"
      --agent-session-id "$session_id"
    )
    [ -n "$transcript_path" ] && args+=(--agent-session-path "$transcript_path")
    start_source=$(json_str source)
    [ -n "$start_source" ] && args+=(--session-start-source "$start_source")
    args+=("${resume_argv[@]}")
    "$herdr_bin" "${args[@]}" >/dev/null 2>&1 || true
    ;;

  working)
    # Drop the <hc from=...>...</hc> note herdr-core prepends to messages
    # typed through `hc send`; keep the user's own prompt text as msg.
    prompt=$(printf '%s' "$input" | sed 's/<hc from=[^>]*>//; s|</hc>||' \
      | sed -n "s/.*\"prompt\"[[:space:]]*:[[:space:]]*\"\([^\"]*\)\".*/\1/p" | head -n 1)
    osc_state working "" "$prompt"
    remember_osc_state working
    report_state working
    ;;

  turn-end)
    # The Herdr app wants "done" when a turn finishes while the user is not
    # looking; it flips done back to idle once they do. The TUI contract has
    # no done state, so it still reports idle.
    osc_state done "" "Turn finished"
    remember_osc_state done
    report_state idle
    ;;

  tool-done)
    # A finished tool call ends a pending approval or question: if Herdr
    # currently sees the agent as blocked, it is working again.
    [ "$(read_cli_state)" = "blocked" ] && report_state working
    [ "$(read_osc_state)" = "blocked" ] && {
      osc_state working
      remember_osc_state working
    }
    ;;

  notify)
    ntype="$(json_str notification_type)"
    case "$ntype" in
      approval_requested)
        tool_name=$(json_str tool_name)
        msg="Approval needed${tool_name:+: $tool_name}"
        osc_state blocked permission "$msg"
        remember_osc_state blocked
        report_state blocked "$msg"
        ;;
      question_asked)
        osc_state blocked question "Waiting for your answer"
        remember_osc_state blocked
        report_state blocked "Waiting for your answer"
        ;;
      turn_completed)
        osc_state done "" "Turn finished"
        remember_osc_state done
        report_state idle
        ;;
      turn_failed)
        osc_state done "" "Turn failed"
        remember_osc_state done
        report_state idle "Turn failed"
        ;;
    esac
    ;;

  exit)
    osc 'state=clear'
    rm -f "$cli_state_file" "$osc_state_file" 2>/dev/null || true
    if [ "$herdr_enabled" = "1" ]; then
      "$herdr_bin" pane release-agent "$HERDR_PANE_ID" \
        --source mistral-vibe --agent vibe \
        --seq "$(now_ms)" >/dev/null 2>&1 || true
    fi
    ;;

esac

exit 0
