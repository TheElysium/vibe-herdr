#!/usr/bin/env bash
# Install the vibe-herdr integration into ~/.vibe.
# Idempotent: safe to re-run. Backs up hooks.toml before touching it.
set -euo pipefail

src_dir=$(cd "$(dirname "$0")" && pwd)
vibe_home="${VIBE_HOME:-$HOME/.vibe}"
hooks_dir="$vibe_home/hooks"
hooks_toml="$vibe_home/hooks.toml"

echo "Installing vibe-herdr into $hooks_dir"
mkdir -p "$hooks_dir"
cp "$src_dir/hooks/herdr-agent-state.sh" "$hooks_dir/"
cp "$src_dir/hooks/herdr-osc.cs" "$hooks_dir/"
chmod +x "$hooks_dir/herdr-agent-state.sh" 2>/dev/null || true

# Windows: compile the CONOUT$ OSC writer with the .NET Framework csc.
case "$(uname -s)" in
  MINGW* | MSYS* | CYGWIN*)
    csc=""
    for c in "/c/Windows/Microsoft.NET/Framework64/v4.0.30319/csc.exe" \
             "/c/Windows/Microsoft.NET/Framework/v4.0.30319/csc.exe"; do
      [ -f "$c" ] && csc="$c" && break
    done
    if [ -n "$csc" ]; then
      (cd "$hooks_dir" && "$csc" -nologo -optimize+ -out:herdr-osc.exe herdr-osc.cs)
      echo "Compiled herdr-osc.exe"
    else
      echo "WARNING: csc.exe not found; herdr-osc.exe not built." \
           "OSC 7501 reports to the Herdr app will not work on Windows." >&2
    fi
    ;;
esac

# Herdr app: custom program entry (Mistral Vibe with the Mistral logo).
herdr_app_cfg="${HERDR_APP_HOME:-$HOME/.config/herdr-app}"
mkdir -p "$herdr_app_cfg/icons-user"
cp "$src_dir/config/mistral-vibe.svg" "$herdr_app_cfg/icons-user/"
if [ -f "$herdr_app_cfg/programs.json" ]; then
  if grep -q '"vibe"' "$herdr_app_cfg/programs.json"; then
    echo "programs.json already has a vibe entry; icon refreshed"
  else
    echo "NOTE: $herdr_app_cfg/programs.json exists; merge in the \"vibe\"" \
         "entry from config/programs.json (icon is already installed)." >&2
  fi
else
  cp "$src_dir/config/programs.json" "$herdr_app_cfg/"
  echo "Installed programs.json (Mistral Vibe entry, applied live)"
fi

# Append the hook entries once (they carry the name herdr-session-start).
if [ -f "$hooks_toml" ] && grep -q 'name = "herdr-session-start"' "$hooks_toml"; then
  echo "hooks.toml already has the herdr-* hooks; nothing to add"
else
  [ -f "$hooks_toml" ] && cp "$hooks_toml" "$hooks_toml.bak"
  cat >>"$hooks_toml" <<'EOF'

[[hooks]]
name = "herdr-session-start"
type = "session_start"
match = "re:startup|resume|clear|fork"
command = "bash ~/.vibe/hooks/herdr-agent-state.sh session"
timeout = 10.0
description = "Report the Vibe session identity and resume command to Herdr"

[[hooks]]
name = "herdr-working"
type = "pre_agent"
match = "main"
command = "bash ~/.vibe/hooks/herdr-agent-state.sh working"
timeout = 10.0
description = "Report Vibe as working to Herdr"

[[hooks]]
name = "herdr-turn-end"
type = "post_agent"
match = "main"
command = "bash ~/.vibe/hooks/herdr-agent-state.sh turn-end"
timeout = 10.0
description = "Report Vibe's turn as done to the Herdr app (idle for the Herdr TUI)"

[[hooks]]
name = "herdr-notifications"
type = "notification"
match = "re:approval_requested|question_asked|turn_completed|turn_failed"
command = "bash ~/.vibe/hooks/herdr-agent-state.sh notify"
timeout = 10.0
description = "Report Vibe blocked on approvals and questions to Herdr, done when a turn completes or fails"

[[hooks]]
name = "herdr-resume-working"
type = "post_tool"
command = "bash ~/.vibe/hooks/herdr-agent-state.sh tool-done"
timeout = 10.0
description = "Report Vibe as working again once a blocked approval or question is answered"

[[hooks]]
name = "herdr-exit"
type = "session_end"
match = "exit"
command = "bash ~/.vibe/hooks/herdr-agent-state.sh exit"
timeout = 10.0
description = "Release the Herdr pane when Vibe quits"
EOF
  echo "Appended the herdr-* hooks to $hooks_toml (backup: hooks.toml.bak)"
fi

echo "Done. Restart any running Vibe session to activate the hooks."
