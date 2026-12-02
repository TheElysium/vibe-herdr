---
name: setup
description: One-time setup of the vibe-herdr plugin — compile the Windows OSC 7501 helper, install the Herdr app icon and program entry, and remove any legacy install.sh-based setup. Use when the user asks to set up, install, repair, or refresh vibe-herdr.
user-invocable: true
---

# vibe-herdr setup

Make the vibe-herdr plugin work on this machine. Every step is idempotent;
this skill is safe to re-run to repair or refresh.

The session's `PLUGIN_ROOT` is a read-only copy: every file written below
goes to the *installed* plugin directory, never to `PLUGIN_ROOT`.

## 1. Locate the installed plugin

```bash
PLUGIN="${VIBE_HOME:-$HOME/.vibe}/plugins/vibe-herdr"
[ -f "$PLUGIN/plugin.json" ] && echo "found: $PLUGIN" || echo "not found"
```

If that path misses, check `<project>/.vibe/plugins/vibe-herdr`. If it is
still missing, ask the user where the plugin is installed and stop there.

## 2. Compile the OSC helper (Windows only)

`hooks/herdr-osc.cs` must be compiled into `hooks/herdr-osc.exe` inside the
installed plugin folder. On non-Windows, skip this step (the hooks fall back
to writing OSC 7501 to `/dev/tty`).

```bash
cd "$PLUGIN/hooks"
case "$(uname -s)" in
  MINGW* | MSYS* | CYGWIN*)
    csc=""
    for c in /c/Windows/Microsoft.NET/Framework64/v4.0.30319/csc.exe \
             /c/Windows/Microsoft.NET/Framework/v4.0.30319/csc.exe; do
      [ -f "$c" ] && csc="$c" && break
    done
    if [ -n "$csc" ]; then
      # Compile from the hooks dir with bare filenames: csc chokes on
      # MSYS-converted relative paths like "hooks/herdr-osc.cs".
      "$csc" -nologo -optimize+ -out:herdr-osc.exe herdr-osc.cs &&
        echo "compiled hooks/herdr-osc.exe"
    else
      echo "WARNING: csc.exe not found; OSC 7501 reports to the Herdr app will not work on Windows." >&2
    fi
    ;;
  *) echo "not Windows: compile skipped" ;;
esac
```

## 3. Herdr app: program entry and icon

```bash
cfg="${HERDR_APP_HOME:-$HOME/.config/herdr-app}"
mkdir -p "$cfg/icons-user"
cp "$PLUGIN/config/mistral-vibe.svg" "$cfg/icons-user/"
```

Then `programs.json`:

- If `$cfg/programs.json` does not exist, copy `$PLUGIN/config/programs.json`
  there.
- If it exists, merge: read it, set its `programs.vibe` key to the
  `programs.vibe` object from `$PLUGIN/config/programs.json`, keep every other
  entry, write it back. Herdr applies the change live.

## 4. Remove a legacy install

Skip the whole step when `~/.vibe/hooks.toml` has no `herdr-` hooks and the
files below are gone. Otherwise, back up `~/.vibe/hooks.toml` to
`hooks.toml.bak`, remove every `[[hooks]]` block whose `name` starts with
`herdr-`, and delete the legacy `herdr-*` files from `~/.vibe/hooks/`
(`herdr-agent-state.sh` and any `.ps1` variant, `herdr-subagents.sh`,
`herdr-sub-mirror.sh`, `herdr-osc.cs`, `herdr-osc.exe`), plus the stale
state files `~/.vibe/hooks/.herdr-*` and the `~/.vibe/hooks/.herdr-subs/`
directory. Never touch the other hooks (`shunt`, agent-workflow, etc.).

Deterministic block removal (Git Bash, needs python):

```bash
python - "$HOME/.vibe/hooks.toml" <<'EOF'
import re, sys, shutil
p = sys.argv[1]
shutil.copy(p, p + ".bak")
s = open(p, encoding="utf-8").read()
head, *blocks = re.split(r'(?m)(?=^\[\[hooks\]\][ \t]*$)', s)
kept = [head] + [b for b in blocks
                 if not re.search(r'(?m)^name = "herdr-', b)]
s = re.sub(r'\n{3,}', '\n\n', ''.join(kept))
open(p, 'w', encoding='utf-8', newline='').write(s)
EOF
```

Removing the old entries matters: plugin hooks run *after* the user's
`~/.vibe/hooks.toml` hooks, so a leftover legacy install would double-report
every event to Herdr.

## 5. Report

Summarize what was done: helper compiled or not (and why), icon and
`programs.json` installed or merged, legacy install removed or absent. End
with: "Restart any running Vibe session — plugin hooks load at session start."
