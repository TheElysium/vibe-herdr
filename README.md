# vibe-herdr

[Mistral Vibe](https://github.com/mistralai/mistral-vibe) integration for the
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

Requirements: Vibe (`~/.vibe`), Git Bash on Windows (hooks run there), and on
Windows the .NET Framework C# compiler (`csc.exe`, ships with Windows) for the
10-line `herdr-osc.exe` helper. Nothing else; there is no npm/pip package.

```bash
git clone <this repo> && cd vibe-herdr
bash install.sh
```

`install.sh` copies the hooks into `~/.vibe/hooks/`, compiles `herdr-osc.exe`
with `csc` (skipped on non-Windows, where hooks write to `/dev/tty`), backs up
your `~/.vibe/hooks.toml`, and appends the six `herdr-*` hook entries if they
are not already there. Restart any running Vibe session to pick them up.

Uninstall: remove the `herdr-*` entries from `~/.vibe/hooks.toml` and the files
`~/.vibe/hooks/herdr-agent-state.sh`, `herdr-osc.exe` (and `.cs`).

## Sidebar icon (Mistral logo)

The hooks report `app=vibe`; `install.sh` also installs a Herdr app program
entry so panes running Vibe show the Mistral logo instead of the generic
robot:

- `~/.config/herdr-app/icons-user/mistral-vibe.svg` — the Mistral mark
- `~/.config/herdr-app/programs.json` — the `vibe` entry (name
  "Mistral Vibe", `tint: false` since the logo is multicolor, `tile: #101014`)

Herdr applies `programs.json` live, no restart needed. If you already have a
`programs.json`, merge the `vibe` entry from `config/programs.json` by hand
(install.sh prints a note). Any SVG works: put it in `icons-user/` and point
the entry's `icon` at it.

## How it works (Windows detail)

Herdr core parses OSC 7501 sequences from a terminal's output stream. Vibe
hook processes have no MSYS controlling tty, so the obvious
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
- `herdr-osc.exe` must be recompiled after editing `herdr-osc.cs` (see
  `install.sh`); the binary is deliberately not committed.

## Trademark

The Mistral logo (`config/mistral-vibe.svg`) is © Mistral AI, used here solely
to identify the Mistral Vibe tool.
