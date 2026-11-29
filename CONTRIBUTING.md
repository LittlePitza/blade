# Contributing to Blade

## Architecture

`blade.ps1` loads the modules and dispatches requests parsed by `Blade.Cli.ps1`. Put control behaviour,
verification, and result objects in `Blade.Core.ps1`, `Blade.Engine.ps1`, or `Blade.Guardian.ps1`.
Keep platform and vendor calls in their corresponding modules and native interop in `Blade.Native.cs`.
`Blade.Menu.ps1` drives the interactive flow, and `Blade.UI.ps1` renders it. Keep engine modules independent
of console rendering so the Guardian can run headless. See [Design 1.1](docs/design-1.1.md) for the contracts.

## Coding standards

- Use English for code, identifiers, comments, developer logs, and tests. Use Mexican Spanish for
  interface copy, including labels, confirmations, and messages shown to users.
- Use four spaces for PowerShell and C#, and keep lines at or below 110 characters.
- Keep formatting, mapping, and validation helpers pure where possible. Put I/O at the module boundary.
- Return explicit errors with enough context to diagnose them. Route control writes through the verified
  engine path and preserve simulation behaviour on every side-effecting path.

## Hardware safety

Whenever you exercise `blade.ps1` during development, set `BLADE_SIMULATE=1` and point `BLADE_HOME` at a
fresh temporary directory before launching it. Keep both values set for the entire child process.
Use mocks and fake controls to cover real-write and verification-failure branches. Tests must leave real
hardware, driver settings, vendor processes, and scheduled tasks alone.

## Testing

Run the engine and menu suites from the repository root.

```powershell
pwsh -NoProfile -File tests/engine-tests.ps1
pwsh -NoProfile -File tests/menu-smoke.ps1
```

The engine suite isolates its data and uses fake controls for writes. The menu suite supplies the simulation
flag and a fresh data directory to each child process.

For generic Windows VMs and CI, run `pwsh -NoProfile -File tests/engine-tests.ps1 -NoHardware`.

Run the UI gallery in a fresh PowerShell session. Clear the variant variables between runs so each
invocation exercises one mode.

```powershell
Remove-Item Env:NO_COLOR, Env:BLADE_UI_ASCII, Env:BLADE_UI_WIDTH -ErrorAction SilentlyContinue
pwsh -NoProfile -File tests/ui-demo.ps1

$env:NO_COLOR = '1'
pwsh -NoProfile -File tests/ui-demo.ps1
Remove-Item Env:NO_COLOR

$env:BLADE_UI_ASCII = '1'
pwsh -NoProfile -File tests/ui-demo.ps1
Remove-Item Env:BLADE_UI_ASCII

$env:BLADE_UI_WIDTH = '72'
pwsh -NoProfile -File tests/ui-demo.ps1

$env:BLADE_UI_WIDTH = '110'
pwsh -NoProfile -File tests/ui-demo.ps1
Remove-Item Env:BLADE_UI_WIDTH
```

Check `$LASTEXITCODE` after each suite. A nonzero value means the run failed. Include the runs and outcomes
in the pull request. CI also parses PowerShell scripts with the PowerShell AST parser.

## Commits

Follow [Conventional Commits 1.0](https://www.conventionalcommits.org/en/v1.0.0/).
Use `<type>(<scope>): <description>` with an optional scope and a concise English description.
Use `feat` for a feature and `fix` for a bug. Other types such as `docs`, `test`, and `ci` are valid.
Mark breaking changes with `!` before the colon or a `BREAKING CHANGE:` footer. Omit attribution trailers.

```text
fix(guardian): preserve timer conflict state on resume
docs: describe simulated menu testing
```
