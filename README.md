# vibe-herdr

[Mistral Vibe](https://github.com/mistralai/mistral-vibe) plugin for the
[Herdr app](https://herdr.dev/): Vibe sessions running in a Herdr terminal
(herdr-core) report their status to Herdr via [OSC 7501](https://control-codes.page/proposals/osc-7501/),
so they show up in Herdr's sidebar and get the usual `working / blocked / done`
treatment.

Also supports the Herdr TUI (optional): when Vibe runs inside a Herdr TUI
pane (`HERDR_ENV=1`), the same hooks drive Herdr's pane CLI
(`pane report-agent` / `report-agent-session` / `release-agent`) with a resume
command, following Herdr's third-party agent contract.

## Status mapping

| Vibe event | OSC 7501 report (Herdr app) | Herdr TUI CLI |
|---|---|---|
| session start | `state=idle:app=vibe` | `pane report-agent` (idle, + resume cmd) |
| turn starts (`pre_agent`) | `state=working` + msg = prompt | working |
| approval requested | `state=blocked:kind=permission` | blocked |
| question asked | `state=blocked:kind=question` | blocked |
| tool call ends a block | `state=working` | working |
| turn ends | `state=done` ("Turn finished"/"Turn failed") | idle |
| Vibe exits | `state=clear` | `pane release-agent` |

Messages are base64 (UTF-8), single line, control characters stripped, cut to
100 chars. The `<hc from=...>...</hc>` note herdr-core prepends to `hc send`
messages is stripped from the working status.

## Install

A Vibe plugin (Agent Plugins 1.0). Requirements: Vibe (`~/.vibe`) and, on
Windows, Git Bash (hooks run there). Nothing else; there is no npm/pip
package.

```bash
git clone <this repo> "${VIBE_HOME:-$HOME/.vibe}/plugins/vibe-herdr"
```

Restart Vibe (or run `/reload`), then ask the agent to run the bundled setup
skill (`vibe-herdr:setup`). It is idempotent — re-run it any time to repair
or refresh. It:

1. Windows: compiles `hooks/herdr-osc.exe` from `hooks/herdr-osc.cs` with the
   .NET Framework `csc` (skipped elsewhere, where hooks write to `/dev/tty`).
2. Installs the Herdr app program entry so panes running Vibe show the
   Mistral logo, merging the `vibe` entry into `programs.json`.
3. Removes a previous `install.sh`-based install (the `herdr-*` entries in
   `~/.vibe/hooks.toml` and the files in `~/.vibe/hooks/`), which would
   otherwise double-report every event.

Plugin hooks load at session start: restart any running Vibe session to pick
them up.

Uninstall: delete the plugin folder
(`${VIBE_HOME:-$HOME/.vibe}/plugins/vibe-herdr`) and, if you want, the Herdr
config bits (`~/.config/herdr-app/icons-user/mistral-vibe.svg` and the `vibe`
entry in `programs.json`).

## Subagents in the agents tree

Vibe subagents appear in Herdr's agents list nested under their parent agent,
tree lines included, and mirror its state. Each `agents.spawn` reserves a
mirror; when the subagent's first turn starts (its `pre_agent` event carries
the spawn message), the hook starts a small Herdr terminal via `hc run`
(`--bg --rm --no-notify`) parented to the Vibe pane — or to the spawning
agent's own mirror for nested subagents — running `herdr-sub-mirror.sh`, which
turns a state file into OSC 7501 reports (`app=vibe`, title = the subagent
name). After the subagent's turn ends the mirror shows `done` for 15 s, then
clears and the terminal removes itself; a follow-up turn recreates it
(reuse). Spawns that are denied or fail leave no terminal behind.

State lives under `~/.vibe/herdr/subs/<session id>/` (pending reservations,
session-to-mirror map, live state files) and is deleted when the session
ends. Mirrors only exist for the Herdr app: inside the TUI (`HERDR_ENV=1`)
the hooks do nothing.

| Subagent event | Mirror state |
|---|---|
| `agents.spawn` (`pre_tool`) | reservation (no terminal yet) |
| turn starts (`pre_agent`, payload has `parent_session_id`) | `working`, msg = prompt |
| approval requested / question asked | `blocked` (permission/question) |
| tool call ends a block | `working` |
| turn ends (`post_agent`) | `done`, removed 15 s later |
| spawn failed or denied | reservation released |
| session ends | all mirrors end, state deleted |

## Sidebar icon (Mistral logo)

The hooks report `app=vibe`; the setup skill also installs a Herdr app program
entry so panes running Vibe show the Mistral logo instead of the generic
robot:

- `~/.config/herdr-app/icons-user/mistral-vibe.svg` — the Mistral mark
- `~/.config/herdr-app/programs.json` — the `vibe` entry (name
  "Mistral Vibe", `tint: false` since the logo is multicolor, `tile: #101014`)

Herdr applies `programs.json` live, no restart needed. Any SVG works: put it
in `icons-user/` and point the entry's `icon` at it.

## How it works

The 13 hooks live in `ai.mistral.vibe/hooks.toml`; Vibe runs each command
with the plugin root as working directory (and `PLUGIN_ROOT` in the
environment), so the commands reference `hooks/...` relative paths.

Windows detail: Herdr core parses OSC 7501 sequences from a terminal's output
stream. Vibe hook processes have no MSYS controlling tty, so the obvious
`printf '\033]7501;...\a' > /dev/tty` fails silently in a Vibe hook. The
bundled `herdr-osc.exe` helper instead opens the pane's console with
`CreateFile("CONOUT$")` — Vibe's children inherit the herdr-core ConPTY console,
so the report lands in the exact stream herdr-core watches. Unknown OSC is
ignored by other terminals, so the emission is unconditional and harmless
outside Herdr.

## Known limitations

- Interrupting a turn (Esc) emits nothing in Vibe, so the status stays
  `working` until the next event.
- Reports are per-terminal, not per-session: a `vibe -p` run inside a Herdr
  pane reports to that pane too.
- `herdr-osc.exe` is compiled into the installed plugin folder by the setup
  skill and deliberately not committed; re-run the skill after editing
  `herdr-osc.cs`.

## Trademark

The Mistral logo (`config/mistral-vibe.svg`) is © Mistral AI, used here solely
to identify the Mistral Vibe tool.
