<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/assets/banner-dark.svg">
    <source media="(prefers-color-scheme: light)" srcset="docs/assets/banner-light.svg">
    <img src="docs/assets/banner-light.svg" width="1200" alt="BLADE v1.1 · Console Control Centre for Razer Blade 14">
  </picture>
</p>

<p align="center"><strong>Switch profiles, tune hardware, and verify what the machine actually applied.</strong></p>

<p align="center">
  <img alt="Platform: Windows 10/11" src="https://img.shields.io/badge/Windows-10%2F11-8DB9DA?style=flat-square">
  <img alt="Runtime: PowerShell 7+" src="https://img.shields.io/badge/PowerShell-7%2B-8DB9DA?style=flat-square">
  <img alt="Hardware: Razer Blade 14 RZ09-0370"
    src="https://img.shields.io/badge/Razer%20Blade%2014-RZ09--0370-44D62C?style=flat-square">
  <img alt="Version: v1.1.0" src="https://img.shields.io/badge/blade-v1.1.0-44D62C?style=flat-square">
  <img alt="Privileges: No Admin Required"
    src="https://img.shields.io/badge/Privileges-No%20Admin%20Required-6FD35B?style=flat-square">
  <img alt="Tests: 842+ automated checks"
    src="https://img.shields.io/badge/Tests-842%2B%20automated%20checks-6FD35B?style=flat-square">
</p>

<p align="center">
  <a href="#quick-start--installation">Quick Start</a> ·
  <a href="#profiles">Profiles</a> ·
  <a href="#razer-synapse-guardian--amd">Guardian &amp; Synapse</a> ·
  <a href="#architecture">Architecture</a> ·
  <a href="#configuration-v2">Configuration</a> ·
  <a href="#testing">Testing</a> ·
  <a href="#documentation">Docs</a>
</p>

<p align="center">
  <img src="docs/assets/tui-preview.svg" width="960" alt="Spanish blade menu with Gaming and Profile Guardian active">
</p>

## Highlights

- **Read, write, verify.** Every control write is checked against a fresh reading. `blade -verificar` checks the
  selected profile without applying it.
- **Independent of Synapse.** Blade talks to the embedded controller over USB HID. The Profile Guardian
  restores settings that drift after a power-source change or resume.
- **Per-user operation.** Installation, normal operation, and the Guardian run without elevation or direct
  registry edits. Windows can persist display changes through its display API, and saving the global NVIDIA
  power setting may require elevation.
- **Preview with `-simular`.** Exercise any CLI command or the interactive menu without changing hardware or tasks.

## Quick Start & Installation

Use Windows 10 or 11 with PowerShell 7 or newer on a Razer Blade 14 (2021, RZ09-0370).
Run from the source checkout in PowerShell.

```powershell
pwsh -File install.ps1
blade -config
```

The installer copies Blade to `%LOCALAPPDATA%\Programs\Blade` and puts `blade.cmd` in an existing user folder on
`PATH`. Use `blade` from PowerShell or Command Prompt. The interactive interface is in Spanish.

Run `blade -gaming` to apply Gaming, then `blade -verificar` to confirm the live settings.

> [!TIP]
> Try `blade -gaming -simular` or `blade -config -simular` to preview changes. An unrecognised flag exits with
> code 2 before applying any control changes.

> [!NOTE]
> To restore the original hardware settings, run `blade -restaurar` before uninstalling. Then run
> `pwsh -File install.ps1 -Uninstall` from the source checkout. Add `-Purge` to also delete configuration,
> state, and logs. `-Purge` requires `-Uninstall`.

## Profiles

| ID | Menu name | Windows power | CPU boost | Cooling | Razer CPU / GPU | NVIDIA | Fans | Display |
| --- | --- | --- | --- | --- | --- | --- | --- | --- |
| `ultra` | Ultra rendimiento | Máximo rendimiento | Agresivo | Activa | Boost / Alto | Máximo | Máximo | 165 Hz |
| `gaming` | Gaming | Máximo rendimiento | Agresivo | Activa | Alto / Alto | Máximo | Máximo | 165 Hz |
| `developer` | Developer | Equilibrado | Eficiente agresivo | Activa | Alto / Bajo | Normal | Automático | 165 Hz |
| `medio` | Equilibrado | Equilibrado | Eficiente | Activa | Equilibrado | Normal | Automático | 165 Hz |
| `daily` | Daily | Equilibrado | Eficiente | Pasiva | Equilibrado | Normal | Automático | 60 Hz |
| `meeting` | Meeting | Equilibrado | Eficiente | Pasiva | Medio / Bajo | Normal | Automático | 60 Hz |
| `eco` | Ultra ahorro | Máxima eficiencia | Desactivado | Pasiva | Bajo / Bajo | Normal | Automático | 60 Hz · 50% |

- **Energy Saver on battery** turns on at 20% for `ultra`, `gaming`, `developer`, and `meeting`, and at 30%
  for `medio` and `daily`. It is always on for `eco`.
- **AMD Vari-Bright** is off in `ultra`, `gaming`, and `developer`, and on in `eco`. `medio`, `daily`, and
  `meeting` preserve the current value. Each profile applies only the settings it defines.

## Commands

| Everyday command | Action |
| --- | --- |
| `blade -config` | Open the interactive menu |
| `blade -gaming` | Apply Gaming |
| `blade -estado` | Read current settings |
| `blade -verificar` | Compare live settings with the last applied profile |
| `blade -guardian` | Inspect the Guardian, current drift, and recent corrections |

<details>
<summary><b>Full CLI Command Reference</b></summary>

| Command | Action |
| --- | --- |
| `blade -config` | Open the interactive menu |
| `blade -ultra`, `-gaming`, `-developer`, `-medio`, `-daily`, `-meeting`, `-eco` | Apply a built-in profile |
| `blade -perfil <id>` | Apply a built-in or custom profile by ID |
| `blade -verificar [id]` | Compare each profile control with live state. Defaults to the last applied profile. Exit 1 on a mismatch |
| `blade -estado [-json]` | Read current settings and telemetry |
| `blade -monitor` | Stream temperatures, fan speeds, and power draw |
| `blade -ventilador auto\|max\|<rpm>` | Set fan mode or speed |
| `blade -hz <n\|max\|min>` | Set display refresh rate |
| `blade -brillo <0-100>` | Set display brightness |
| `blade -carga <off\|50..80>` | Set the experimental battery charge limit |
| `blade -set <control> <value>` | Apply one control, for example `blade -set amdVariBright off` |
| `blade -controles` | List control IDs and values |
| `blade -guardian` | Show Guardian state, drift, and the latest corrections |
| `blade -guardian on\|off` | Enable or disable the Guardian |
| `blade -guardian pausa [min]` | Pause for 1–1440 minutes. Defaults to 60 |
| `blade -guardian reanudar` | Resume the Guardian |
| `blade -auto [on\|off]` | Inspect or toggle automatic profile switching. Choose profiles in `config.json` or the Guardian menu |
| `blade -doctor [-json]` | Diagnose components, including AMD, Synapse, the Guardian, and its task |
| `blade -probar [-confirmar]` | Apply and measure each profile, then restore the starting settings. `-confirmar` skips confirmation |
| `blade -restaurar` | Restore the saved original settings |
| `blade -version` | Print the Blade version |
| `blade -ayuda` | Show command help |

Append `-simular` to preview changes. Custom profile IDs also work as commands, for example `blade -cine`.
Command names take precedence over profile IDs. Use `blade -perfil <id>` when names collide.

Exit codes are `0` for success, `1` for a failed operation or failed verification, and `2` for a usage error.

</details>

## Razer Synapse, Guardian & AMD

**Synapse** runs in the background even when its window is closed. It reapplies its saved performance mode
on AC/battery transitions, and its window displays that saved mode. Use `blade -verificar` to read back the
live settings. The menu's confirmed **Cerrar Synapse** action stops the current user's `RazerAppEngine`
processes and keyboard lighting effects until the next logon.

**Profile Guardian** (`blade -guardian on`) reads the controls in `state.json` intent and repairs drift using one
per-user scheduled task shared with `blade -auto`. Power-source and resume triggers wait 8 seconds. Unlock,
logon when available, and periodic runs also check the state. The interval is 5 minutes by default (minimum 2).
A control corrected three times within 30 minutes on timer runs is paused for two hours. Brightness and
charge limit are outside Guardian scope. The Guardian screen shows drift, conflicts, and recent corrections,
and provides pause, resume, and AC/battery profile selection.

**AMD Vari-Bright** adjusts the panel backlight through ADL (`atiadlxx.dll`). On this hybrid configuration, the
Radeon drives the panel and the RTX renders games. Use **AMD Radeon** in the menu or
`blade -set amdVariBright on|off`. See the evidence and implementation contracts in [Design 1.1](docs/design-1.1.md).

## Architecture

```mermaid
%%{init: {"theme":"base","themeVariables":{"background":"#0B0F0D","primaryColor":"#111915","primaryTextColor":"#F3F6F4","primaryBorderColor":"#44D62C","lineColor":"#8DB9DA","fontFamily":"Consolas, monospace"}}}%%
flowchart TD
    entry["blade.ps1"]
    cli["Blade.Cli"]
    menu["Blade.Menu"]
    ui["Blade.UI"]
    engine["Blade.Engine"]
    guardian["Blade.Guardian"]
    windows["Blade.Windows"]
    nvidia["Blade.Nvidia"]
    razer["Blade.Razer"]
    amd["Blade.Amd"]
    native["Blade.Native.cs"]

    entry --> cli & menu
    menu --> ui
    cli & menu --> engine & guardian
    guardian --> engine
    engine --> windows & nvidia & razer & amd
    windows & nvidia & razer & amd --> native

    classDef default fill:#111915,stroke:#44D62C,color:#F3F6F4
    classDef boundary fill:#0B0F0D,stroke:#44D62C,stroke-width:2px,color:#F3F6F4
    class entry,native boundary
```

The entry point parses and dispatches CLI requests. The menu and renderer consume engine results. The
engine applies profiles through the control registry and the Guardian uses the same verified write path.
Headless Guardian runs skip the UI modules.

| Integration | Local interface |
| --- | --- |
| Windows power | Windows Power API (`powrprof.dll`) |
| Display | `ChangeDisplaySettingsEx` with preflight validation, plus WMI for brightness |
| NVIDIA | NVAPI global power management and local GPU telemetry |
| Razer | Embedded controller over USB HID, with fan tachometer fallback for verification |
| AMD | ADL for Vari-Bright |

## Configuration (v2)

Data lives in `%LOCALAPPDATA%\Blade`.

| File | Purpose |
| --- | --- |
| `config.json` | User overrides merged over the built-in defaults |
| `config.defaults.json` | Full generated reference, refreshed when Blade is updated |
| `state.json` | Last profile, original settings, requested control values (intent), and Guardian state |
| `blade.log` | Local diagnostic log |

A new file starts with `{"version": 2, "profiles": {}}`. Copy only the fields you want to override.

```json
{
  "version": 2,
  "profiles": {
    "eco": { "settings": { "brightness": null } },
    "daily": null,
    "cine": { "name": "Cine", "settings": { "refreshRate": "min", "fan": "auto" } }
  }
}
```

A `null` setting removes it from the profile's writes. A `null` profile hides it. Unspecified fields inherit
current defaults. The first 1.1 run archives a v1 file as `config.v1.json` and starts with fresh v2 defaults.
`blade -doctor` reports the migration. Reapply any wanted overrides manually. Unreadable config or state is
kept as `<file>.invalido` before defaults take over.

## Testing

```powershell
pwsh -NoProfile -File tests/engine-tests.ps1
pwsh -NoProfile -File tests/ui-demo.ps1
pwsh -NoProfile -File tests/menu-smoke.ps1
```

CI runs the UI suite in five variants, each in its own invocation.

| Variant | Environment override |
| --- | --- |
| Default | Clear `NO_COLOR`, `BLADE_UI_ASCII`, and `BLADE_UI_WIDTH` |
| No colour | `NO_COLOR=1` |
| ASCII | `BLADE_UI_ASCII=1` |
| Narrow | `BLADE_UI_WIDTH=72` |
| Wide | `BLADE_UI_WIDTH=110` |

Engine tests read hardware or use dummy controls and a fake EC. Menu smoke tests launch isolated
simulated sessions. See [Testing in the contributor guide](CONTRIBUTING.md#testing) for the full local matrix.

## Repository Layout

| Path | Responsibility |
| --- | --- |
| `blade.ps1`, `blade.cmd`, `install.ps1` | Entry point, Command Prompt launcher, installer and uninstaller |
| `lib/Blade.Cli.ps1`, `lib/Blade.Menu.ps1`, `lib/Blade.UI.ps1` | CLI grammar, interactive actions, terminal rendering |
| `lib/Blade.Core.ps1`, `lib/Blade.Config.ps1` | Control registry, verified writes, native loader, config and state |
| `lib/Blade.Engine.ps1`, `lib/Blade.Guardian.ps1` | Profiles, verification, diagnostics, restoration, and scheduled reconciliation |
| `lib/Blade.Windows.ps1`, `lib/Blade.Nvidia.ps1`, `lib/Blade.Razer.ps1`, `lib/Blade.Amd.ps1` | Platform and vendor controls |
| `lib/Blade.Native.cs` | Native interop, compiled once and cached |
| `tests/` | Engine, UI gallery, and menu smoke suites |
| `docs/`, `.github/` | Design, maintenance, assets, and repository workflows |

## Documentation

| Document | Scope |
| --- | --- |
| [Changelog](CHANGELOG.md) | Release history |
| [Contributing](CONTRIBUTING.md) | Architecture boundaries, coding standards, and test workflow |
| [Security](SECURITY.md) | Hardware safety, privilege boundaries, and private reporting |
| [Design 1.1](docs/design-1.1.md) | Guardian, Synapse behaviour, and AMD implementation |
| [Blade 14 maintenance](docs/mantenimiento-blade14.md) | Hardware maintenance notes |
