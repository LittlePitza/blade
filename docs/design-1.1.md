# blade 1.1 — batch 2 design (Foreman's decisions on top of Vane's research)

Goal, in the user's words: after picking a profile they must be able to TRUST that every setting is
really in force **without opening Razer Synapse, AMD Software or Windows Settings**.

## Evidence that drives the design
- **Synapse keeps one performance mode for AC and another for battery and re-applies it on every
  power-source change** (its own log, `%LOCALAPPDATA%\Razer\RazerAppEngine\User Data\Logs\background-manager*.log`:
  263 `changePerformanceMode` events, each within the same second as an `on-ac` / `on-battery` event).
  No periodic re-application was found. Its window draws from its own stored profile, never from the
  EC, so it does not show what blade wrote.
- `RazerAppEngine` starts hidden at logon (HKCU Run), so "Synapse running" is true almost always;
  closing the window does not stop it. Stopping the user's `RazerAppEngine` processes needs no admin
  and ends the re-application until next logon; Chroma lighting effects stop with it.
- **AMD:** the Adrenalin profile only toggles features the Radeon applies to programs it renders
  itself. On this hybrid laptop the Radeon only drives the panel and the RTX renders games, so the
  profile has no effect on performance. The one AMD setting with a real effect is **Vari-Bright**
  (adaptive panel backlight: image and battery, not speed). `atiadlxx.dll` (ADL, flat C exports) is
  present; ADLX is rejected (vtable slots from C# are fragile).

## A. Profile guardian — new file `lib\Blade.Guardian.ps1` (engine layer, no drawing code)

What it does: re-reads the guarded controls and re-applies the ones that drifted from what the user
last asked blade for (`state.intent`, added in batch 1).

- **Guarded controls:** every control except the ones the user legitimately changes by hand. Add an
  optional control-definition key `Guard` (default `$true`); declare `Guard = $false` on `brightness`
  and `chargeLimit`. Document it in `Register-BladeControl`.
- **One scheduled task** (per user, no admin) named in ONE constant, built as XML and registered with
  `Register-ScheduledTask -Xml` (`LogonType InteractiveToken`, `RunLevel LeastPrivilege`). It replaces
  the auto-switch task: the old task name must be removed on enable/disable and by `install.ps1 -Uninstall`.
  - Action: the existing headless pattern (`conhost.exe --headless <pwsh> -NoLogo -NoProfile -NonInteractive -File <blade.ps1> -guardian-run <reason>`).
    One action cannot carry the reason per trigger, so register **one task per reason is NOT wanted**;
    instead the run works out the reason itself: compare the current power source with the one stored
    at the previous run (`state.guard.lastSource`) → `power` when it changed, otherwise `timer`.
  - Triggers: event `Microsoft-Windows-Kernel-Power` 105 (power source) and
    `Microsoft-Windows-Power-Troubleshooter` 1 (resume), each with `<Delay>PT8S</Delay>` so the run
    lands after Synapse's own write; session unlock for this user; a time trigger repeating every
    `guardian.intervalMinutes` (default 5, minimum 2) indefinitely. Try a logon trigger; if the
    registration is refused, register again without it (log which).
  - Settings: allowed on battery, not stopped when going on battery, `IgnoreNew`, 2-minute limit,
    start when available.
  - The task exists when the guardian OR the automatic switch is enabled; removed when both are off.
- **Config** (user overrides file): `guardian = { enabled = $false; intervalMinutes = 5 }`,
  `auto = { enabled = $false; onAC; onBattery }`. **State**: `guard = { pausedUntil; lastRun;
  lastSource; conflicts = { <id> = { count; firstAt; pausedUntil } }; corrections = [ last 20:
  { at; id; from; to; reason } ] }`.
- **A run (`Invoke-BladeGuardian [-Simulate]`):**
  1. Globally paused → one `info` result, nothing else.
  2. Reason `power` (source changed since last run) and automatic switch enabled → apply that
     source's profile with `Invoke-BladeProfile` (this resets `intent`). A profile chosen by hand is
     respected until the next power-source change.
  3. For each guarded control present in `intent` and not paused: read it; when it differs, write it
     through `Set-BladeControlValue` and record a correction.
  4. **Conflict rule — only timer runs count.** A correction on a `power` run is the expected answer
     to Synapse and is never a conflict. When the same control has to be corrected on timer runs 3
     times within 30 minutes, pause that control for 2 hours and say why (something keeps reverting it).
  5. Save state; one log line per run that did something.
  Must be light: the headless run should not load the interface files (`Blade.UI.ps1`, `Blade.Menu.ps1`).
- **Functions (results follow the existing result-object shape):**
  `Get-BladeGuardian` → `Enabled, IntervalMinutes, PausedUntil, LastRun, Corrections[], Conflicts[] (Id, Label, Count, PausedUntil), TaskName`;
  `Enable-BladeGuardian`, `Disable-BladeGuardian`, `Suspend-BladeGuardian -Minutes <n>` (pause, default 60), `Resume-BladeGuardian` → one result each;
  `Get-BladeGuardDrift` → one result per guarded intent control: `ok` in place / `warn` drifted (`Before` current, `After` target) — read-only;
  `Invoke-BladeGuardian`; `New-BladeGuardianTaskXml` (pure: returns the XML string, testable without registering).
  `Get-BladeAuto` / `Set-BladeAutoProfile` / `Enable-BladeAuto` / `Disable-BladeAuto` keep their names and
  result shapes but now only flip `auto.enabled` and call the shared task sync. `Invoke-BladeAuto` and the
  `-auto-aplicar` command go away (the guardian run covers them).
  Everything honours `Test-BladeSimulation` (no task registered, no state written, results `sim`).
- **CLI:** `blade -guardian` (status), `blade -guardian on|off|pausa [minutos]|reanudar`, internal
  `blade -guardian-run`. Unknown operand → usage error (exit 2), same rule as `-auto`.

## B. Synapse
- `Get-BladeSynapse` → `Running` (any `RazerAppEngine`), `WindowOpen` (one of them has a main window).
- `Stop-BladeSynapse` → stops the current user's `RazerAppEngine` processes only (never services, never
  the Run key, never Synapse's files); result `ok` with "hasta el próximo inicio de sesión", `skip` when
  it is not running, `sim` in simulation.
- Diagnostics text: when Synapse runs and the guardian is OFF → `warn`: it will put its own mode back
  when the charger is plugged or unplugged; turn the guardian on or close Synapse. When the guardian
  is ON → `info`: the guardian corrects it. Never say "open/closed" based on the process alone.
- After a profile is applied while Synapse runs and the guardian is off, the profile results get one
  extra `info` row with the same warning (engine side, so CLI and menu both show it).

## C. AMD — new file `lib\Blade.Amd.ps1` + a small ADL block in `Blade.Native.cs`
Keep the native surface minimal and exact. Only these exports (all confirmed present):
```csharp
[UnmanagedFunctionPointer(CallingConvention.StdCall)] public delegate IntPtr AdlMalloc(int size);
[DllImport("atiadlxx.dll")] static extern int ADL2_Main_Control_Create(AdlMalloc callback, int enumConnectedAdapters, out IntPtr context);
[DllImport("atiadlxx.dll")] static extern int ADL2_Main_Control_Destroy(IntPtr context);
[DllImport("atiadlxx.dll")] static extern int ADL2_Adapter_NumberOfAdapters_Get(IntPtr context, out int count);
[DllImport("atiadlxx.dll")] static extern int ADL2_Adapter_AdapterInfo_Get(IntPtr context, IntPtr info, int inputSize);
[DllImport("atiadlxx.dll")] static extern int ADL2_Adapter_Active_Get(IntPtr context, int adapterIndex, out int status);
[DllImport("atiadlxx.dll")] static extern int ADL2_Adapter_VariBright_Caps(IntPtr context, int adapterIndex, out int supported, out int enabled, out int version);
[DllImport("atiadlxx.dll")] static extern int ADL2_Adapter_VariBrightEnable_Set(IntPtr context, int adapterIndex, int enabled);
```
- `AdapterInfo` is 1572 bytes on Windows: `iAdapterIndex` @4, `iVendorID` @276, `strAdapterName` @280 (256 ANSI),
  `iPresent` @792. Read it from a raw buffer by offset (no struct marshalling). AMD's vendor id shows up as
  decimal `1002` in ADL's own samples: accept `1002` or `0x1002`. Pick the first present, active AMD adapter.
- The malloc callback delegate lives in a static field. One short-lived context per call, destroyed in `finally`.
  Catch `DllNotFoundException` / `EntryPointNotFoundException` → "AMD no disponible". `ADL_OK = 0`, `ADL_ERR_NOT_SUPPORTED = -8`.
- Do NOT call Chill / Anti-Lag / RIS / FreeSync exports (their struct signatures are not confirmed and they change nothing here).
- `Test-BladeAmd` (reason or `$null`), `Get-BladeAmdSummary` → `Available, VariBrightSupported, VariBright ('on'|'off'|$null),
  WizardProfile, DriverFlags` (the last two are plain registry reads: `HKCU\Software\AMD\CN\WizardProfile`, and
  `KMD_ChillEnabled`, `KMD_DeLagEnabled`, `KMD_RadeonBoostEnabled` under the AMD adapter's class key; hints only).
- Control `amdVariBright` (`Group = 'amd'`, choice `on` / `off`, `SettleMs 300`), unavailable with a clear reason when
  ADL is missing or the panel does not support it. Profiles: `ultra`, `gaming`, `developer` → `off`; `eco` → `on`; the rest untouched.
- Diagnostics and snapshot gain an AMD line. `Get-BladeVendorApp`'s `amd` hint must stop implying the profile matters:
  say the Adrenalin profile does not change performance on this laptop because the RTX renders the games.

## D. Tests (`tests\engine-tests.ps1`; nothing real is written)
Guardian against dummy controls and a throwaway `BLADE_HOME`: drift detection, correction, `Guard = $false` ignored,
pause/resume, the timer-only conflict rule (3 timer corrections in 30 min → paused, power corrections never count),
automatic profile on a simulated source change (inject the source through a parameter or a small seam, do not fake
Windows), simulation writes nothing. Task XML: parse it and assert triggers, the 8-second delay, battery flags,
`IgnoreNew`, the interval from config and that it is never registered by the suite. Synapse and AMD: result shapes,
simulation, AdapterInfo parsing on a fake 1572-byte buffer, the control skipped when ADL is unavailable.
Real READ-only checks allowed on this machine: `Get-BladeAmdSummary` (does Vari-Bright report as supported?), `Get-BladeSynapse`.

## E. Cannot be confirmed without the user (say so in the report, do not attempt)
Registering the task for real; Synapse really rewriting the EC on plug/unplug and the guardian winning 8 s later;
resume; whether keyboard lighting survives `Stop-BladeSynapse`; ADL Vari-Bright Set without admin.

## F. Contracts the interface (Neon) will consume
`Get-BladeGuardian`, `Get-BladeGuardDrift`, `Enable/Disable/Suspend/Resume-BladeGuardian`, `Get-BladeAuto`
(now with `Enabled` from config), `Get-BladeSynapse`, `Stop-BladeSynapse`, `Get-BladeAmdSummary`, control group `amd`,
`Get-BladeProfileCheck` (batch 1). Keep these names and shapes stable and documented in the `Blade.Engine.ps1` header.
