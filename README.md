# blade

Console control centre for the **Razer Blade 14 (2021, RZ09-0370)**: performance profiles,
fans, display, Windows power, NVIDIA GPU and battery from `cmd` or PowerShell, without
depending on Razer Synapse. The interface and its messages are in Spanish.

```
blade -config
```

## Installation

Requires PowerShell 7 (`pwsh`). No administrator rights needed.

```powershell
pwsh -File install.ps1
```

Run it from the original blade folder, not from the installed copy (the installer refuses to
run from there, because it would delete itself). It copies the program to
`%LOCALAPPDATA%\Programs\Blade` and leaves a `blade.cmd` launcher in a user folder that is
already on the PATH. To remove it: `pwsh -File install.ps1 -Uninstall` (run `blade -restaurar`
first if you want the machine left as it was). `-Purge` goes with `-Uninstall` and also
deletes the configuration, state and logs; on its own it is a usage error.

## Commands

| Command | What it does |
|---|---|
| `blade -config` | Full interactive menu |
| `blade -ultra` · `-gaming` · `-developer` · `-medio` · `-daily` · `-meeting` · `-eco` | Applies that profile. Every profile id is a command, including your own (`blade -cine`) |
| `blade -perfil <id>` | Applies any profile by id |
| `blade -verificar [id]` | Reads the machine and says, control by control, whether the profile (default: the last applied) is really in force; exit code 1 if anything differs. Changes nothing |
| `blade -estado` (`-json`) | Current state of the machine |
| `blade -monitor` | Live monitor: temperatures, fans, power draw |
| `blade -ventilador auto\|max\|<rpm>` | Fans |
| `blade -hz <n\|max\|min>` · `blade -brillo <0-100>` | Display |
| `blade -carga <off\|50..80>` | Battery charge limit (experimental) |
| `blade -set <control> <value>` · `blade -controles` | Any single setting |
| `blade -guardian` | Shows the guardian: whether it is on, what has drifted from your last profile right now and its latest corrections |
| `blade -guardian on\|off` · `pausa [min]` · `reanudar` | Switches the guardian on or off; pauses it for a while (60 minutes by default) or resumes it |
| `blade -auto on\|off` | Applies a profile of your choice when the charger is plugged or unplugged (see `auto` in `config.json`); without an argument it shows the state |
| `blade -doctor` | Diagnostics of every component (Synapse, AMD, guardian and the scheduled task included) |
| `blade -probar` | Guided self-test: applies each profile, measures, and leaves everything as it was |
| `blade -restaurar` | Goes back to the state the machine had before blade was used |

Add **`-simular`** to any command (also to `-config`) to see what would change without
changing anything. An argument blade does not recognise is a usage error (exit code 2) and
nothing is changed, so a mistyped `-simular` can never turn a simulation into a real change.

Command words win over profile ids: a profile named like a command (`estado`) is applied with `-perfil <id>`. Exit codes: `0` everything went well, `1` a step failed, `2` usage error.

## Profiles

| Id | Name | Windows power | CPU boost | Cooling | Razer mode (CPU / GPU) | NVIDIA | Fans | Display |
|---|---|---|---|---|---|---|---|---|
| `ultra` | Ultra rendimiento | Máximo rendimiento | Agresivo | Activa | Personalizado (Boost / Alto) | Máximo | Máximo | 165 Hz |
| `gaming` | Gaming | Máximo rendimiento | Agresivo | Activa | Personalizado (Alto / Alto) | Máximo | Máximo | 165 Hz |
| `developer` | Developer | Equilibrado | Eficiente agresivo | Activa | Personalizado (Alto / Bajo) | Normal | Automático | 165 Hz |
| `medio` | Equilibrado | Equilibrado | Eficiente | Activa | Equilibrado | Normal | Automático | 165 Hz |
| `daily` | Daily | Equilibrado | Eficiente | Pasiva | Equilibrado | Normal | Automático | 60 Hz |
| `meeting` | Meeting | Equilibrado | Eficiente | Pasiva | Personalizado (Medio / Bajo) | Normal | Automático | 60 Hz |
| `eco` | Ultra ahorro | Máxima eficiencia | Desactivado | Pasiva | Personalizado (Bajo / Bajo) | Normal | Automático | 60 Hz, brillo 50 % |

Energy saver on battery: 20 % for `ultra`, `gaming`, `developer` and `meeting`; 30 % for `medio` and
`daily`; always for `eco`. A setting that a profile does not list is not touched.

AMD Vari-Bright (`amdVariBright`) is off in `ultra`, `gaming` and `developer`, and on in `eco`.
The `medio`, `daily` and `meeting` profiles leave Vari-Bright as it is.

After applying a profile, `blade -verificar` reads every control it sets and compares it with the
target, so you do not need Synapse, AMD Software or Windows Settings to know it is in force.

### Configuration

`%LOCALAPPDATA%\Blade\config.json` holds **only what you change**; it starts as
`{ "version": 2, "profiles": {} }`. It is deep-merged over the built-in defaults, so a profile or
setting you do not mention follows the built-in one, including the changes of later blade versions.
`config.defaults.json` next to it is a full read-only reference (regenerated when blade is updated):
copy a profile from there to change it.

```json
{ "profiles": {
    "eco":   { "settings": { "brightness": null } },
    "daily": null,
    "cine":  { "name": "Cine", "settings": { "refreshRate": "min", "fan": "auto" } } } }
```

A setting set to `null` means "this profile does not touch it"; a profile set to `null` is removed
(hidden). A `config.json` written by blade 1.0 (`"version": 1`, a full copy of the old defaults) is
moved to `config.v1.json` the first time 1.1 runs, and `blade -doctor` tells you about it; nothing
is carried over automatically.
## How it works

| Component | Mechanism |
|---|---|
| Windows power | Power API (`powrprof.dll`): power mode and values of the active plan |
| Display | `ChangeDisplaySettingsEx` (validated before applying) and WMI for brightness |
| NVIDIA | NVAPI: the same global "Power management mode" setting as the NVIDIA panel (saving it needs an administrator console) |
| Razer | Embedded controller over USB HID, with the protocol Synapse uses |
| AMD | ADL (`atiadlxx.dll`): Vari-Bright of the panel; the rest of AMD Software does not matter on this laptop |

Every change follows the same path: read, write, read back and compare. If the machine does
not confirm the value, the step is reported as a failure. Restoring a saved state is verified
the same way. For fans, the tachometer is the fallback check when the controller does not
confirm the manual flag.

### Razer Synapse and the guardian

Razer Synapse keeps one performance mode for AC and another for battery and writes it again every time
the charger is plugged or unplugged, so a profile can be undone seconds later. Synapse starts hidden at
logon, so it is almost always running even with its window closed, and its window shows its own stored
profile, never what is really in the controller: use `blade -verificar` instead.

The **guardian** (`blade -guardian on`) fixes that. It remembers what you last asked blade for (a profile,
or a single change) and, on every power-source change, on resume, on unlock, at logon and every few
minutes (`guardian.intervalMinutes` in `config.json`, 5 by default, at least 2), re-reads those controls
and puts back the ones that drifted. Brightness and the charge limit are not guarded: you change them by
hand. If something reverts the same control on three timer runs within 30 minutes, the guardian leaves
that control alone for two hours and says so. It is one scheduled task for your user (no administrator
rights) that runs `blade -guardian-run` without opening a window; `blade -auto on` uses the same task.

In `blade -config`, **Guardián de perfil** replaces the old automatic-switch screen. It shows drift,
conflicts and recent corrections, lets you pause or resume the guardian, and includes the automatic
switch controls for choosing the AC and battery profiles.

The **Cerrar Synapse** menu action closes the `RazerAppEngine` processes until the next logon. This
also stops keyboard lighting effects until the next logon.

### AMD

On this laptop the Radeon only drives the screen and the RTX draws the games, so the Adrenalin graphics
profile does not change performance. The one AMD setting that matters is **Vari-Bright** (adaptive
backlight: image and battery life, not speed); blade reads and sets it through AMD's ADL library
(`blade -set amdVariBright on|off`). In `blade -config`, the **AMD Radeon** group lets you change
Vari-Bright, and the **AMD** row in the status panel shows its current state.

## Files

```
blade.ps1            entry point and command dispatch
blade.cmd            launcher for cmd.exe
install.ps1          installer / uninstaller
lib/Blade.Core.ps1   log, results and the control registry with the read/write/verify cycle
lib/Blade.Config.ps1 defaults, user overrides, config.defaults.json and state.json
lib/Blade.Windows.ps1, Blade.Nvidia.ps1, Blade.Razer.ps1, Blade.Amd.ps1   one file per vendor
lib/Blade.Engine.ps1 profiles, verification, restore, diagnostics, self-test
lib/Blade.Guardian.ps1 guardian, automatic switch and their scheduled task
lib/Blade.Cli.ps1    command-line grammar (aliases, modifiers, operand counts)
lib/Blade.UI.ps1, Blade.Menu.ps1   console interface
lib/Blade.Native.cs  native calls (compiled once and cached)
docs/design-1.1.md   blade 1.1 design and engine interfaces
tests/engine-tests.ps1   engine and command-line tests: reads and simulation only
tests/ui-demo.ps1, menu-smoke.ps1   interface checks
```

User data is in `%LOCALAPPDATA%\Blade`: `config.json` (your overrides), `config.defaults.json` (reference), `state.json` (last profile, original state and what you last asked for), `blade.log`. A
`config.json` or `state.json` that cannot be read is kept next to the original as
`<file>.invalido` before the defaults take over.

## Tests

```powershell
pwsh -NoProfile -File tests\engine-tests.ps1
```

They never change the machine: hardware is read or simulated, writes are exercised on dummy
controls, and the fan routes run against a fake embedded controller. Test data goes to a
`blade-tests-*` folder under `%TEMP%`; the next run removes the ones earlier runs left.
