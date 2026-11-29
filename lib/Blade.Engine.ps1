#requires -Version 7.0
# Blade.Engine.ps1 — what blade *does*, with no drawing code: profiles, state capture
# and restore, the live snapshot, diagnostics and the self-test.
#
# PUBLIC API (everything the interface layer needs)
#   Initialize-Blade                         load interop, config and state (call once)
#   Get-BladeInfo                            version and file locations
#   Get-BladeControl / Get-BladeControlChoice / Test-BladeControl
#   Get-BladeControlValue / Format-BladeControlValue / Set-BladeControlValue   (Blade.Core.ps1)
#   Get-BladeProfile [-Id]                   profiles: Id, Name, Description, Settings
#   Get-BladeProfileSummary -Id              what a profile sets: objects Id, Label, Text
#   Get-BladeProfileId / Get-BladeLastProfile   profile ids; last applied profile (or $null)
#   Invoke-BladeProfile -Id [-Simulate]      apply a profile -> result objects
#   Get-BladeProfileCheck [-Id]              is the profile really in force? one result per control
#   Get-BladeIntent                          control id -> value the user last asked for (state.json)
#   Get-BladeActiveProfile [-Values]         Id, Name, Exact, Drift (ids that differ)
#   Get-BladeSnapshot [-Light]               live status (see function help)
#   Test-BladeOriginal / Save-BladeOriginal [-Force] / Restore-BladeOriginal [-Simulate]
#   Get-BladeDiagnostic                      health checks -> result objects
#   Invoke-BladeSelfTest [-OnStage]          guided end-to-end test, restores state afterwards
#   Get-BladeResultSummary -Results          counts per status + HasFailure
#   Invoke-BladeControlChange -Id -Value     change one control (saves the original state first)
#   Get-BladeVendorApp / Start-BladeVendorApp -Id   manufacturers' apps (AMD, NVIDIA, Synapse, HWiNFO)
#   Get-BladeGpuProcess, Get-BladeBatteryReport, Get-BladePowerStatus, Get-BladeMachine
#
# GUARDIAN AND AUTOMATIC SWITCH (Blade.Guardian.ps1)
#   Get-BladeGuardian                        Enabled, IntervalMinutes, PausedUntil (datetime|$null), LastRun
#                                            (datetime|$null), Corrections[] (At, Id, Label, From, To text,
#                                            Reason), Conflicts[] (Id, Label, Count, PausedUntil: controls
#                                            paused for fighting something), TaskName, TaskRegistered
#   Enable-BladeGuardian / Disable-BladeGuardian / Resume-BladeGuardian      -> one result each
#   Suspend-BladeGuardian [-Minutes 60]      pause every correction for a while -> one result
#   Get-BladeGuardDrift                      read-only: one result per guarded control the user asked for,
#                                            ok in place / warn drifted (Before current, After target)
#   Invoke-BladeGuardian [-Simulate]         one run (what the scheduled task executes) -> results
#   Get-BladeAuto                            Enabled (from config), OnAC, OnBattery, TaskName
#   Set-BladeAutoProfile / Enable-BladeAuto / Disable-BladeAuto               -> one result each
#
# SYNAPSE AND AMD (Blade.Razer.ps1, Blade.Amd.ps1)
#   Get-BladeSynapse                         Running, WindowOpen
#   Stop-BladeSynapse                        stops the user's RazerAppEngine -> one result
#   Get-BladeAmdSummary                      Available, AdapterName, VariBrightSupported, VariBright
#                                            ('on'|'off'|$null), WizardProfile, DriverFlags (hints)
#   control group 'amd' (amdVariBright); Get-BladeProfileCheck / Get-BladeIntent (see above)
#
# RESULT OBJECT (returned by every action): Id, Label, Status, Detail, Before, After
#   Status: ok | warn | fail | skip | sim | info

Set-StrictMode -Version Latest

function Initialize-Blade {
    <# .SYNOPSIS Loads native interop, configuration and state. Safe to call more than once. #>
    Get-BladeDataDir | Out-Null
    Import-BladeNative
    Get-BladeConfig | Out-Null
    Get-BladeState | Out-Null
    [void][Blade.Native.Cpu]::SampleLoad()
}

function Get-BladeInfo {
    <# .SYNOPSIS Version and file locations, for help and diagnostics screens. #>
    [pscustomobject]@{
        Version    = $script:BladeVersion
        Root       = $script:BladeRoot
        DataDir    = Get-BladeDataDir
        ConfigPath = Get-BladeConfigPath
        LogPath    = Join-Path (Get-BladeDataDir) 'blade.log'
    }
}

function Get-BladeResultSummary {
    <# .SYNOPSIS Counts results per status. HasFailure is $true when anything failed. #>
    param([object[]]$Results)
    $summary = [ordered]@{ ok = 0; warn = 0; fail = 0; skip = 0; sim = 0; info = 0 }
    foreach ($result in @($Results)) {
        if ($result -and $summary.Contains([string]$result.Status)) { $summary[[string]$result.Status]++ }
    }
    $summary['HasFailure'] = $summary['fail'] -gt 0
    [pscustomobject]$summary
}

#region Profiles

function Get-BladeProfile {
    <#
    .SYNOPSIS
        Profiles from the configuration, in file order. With -Id returns that profile or throws.
    .OUTPUTS
        Objects with Id, Name, Description and Settings (ordered dictionary control-id -> target).
    #>
    param([string]$Id)
    $presets = (Get-BladeConfig)['profiles']
    if ($presets -isnot [System.Collections.IDictionary] -or $presets.Count -eq 0) {
        throw 'La configuración no define ningún perfil (revisa config.json).'
    }
    $build = {
        param($key)
        $entry = $presets[$key]
        $hasSettings = $entry -is [System.Collections.IDictionary] -and
            $entry['settings'] -is [System.Collections.IDictionary]
        if (-not $hasSettings) {
            throw "El perfil '$key' de config.json no tiene un bloque «settings» válido."
        }
        [pscustomobject]@{
            Id          = [string]$key
            Name        = if ($entry['name']) { [string]$entry['name'] } else { [string]$key }
            Description = [string]$entry['description']
            Settings    = $entry['settings']
        }
    }
    if ($Id) {
        foreach ($key in $presets.Keys) {
            if ("$key" -eq $Id) { return & $build $key }
        }
        throw "Perfil desconocido: '$Id' (disponibles: $(@($presets.Keys) -join ', '))."
    }
    foreach ($key in @($presets.Keys)) { & $build $key }
}

function Get-BladeProfileId {
    <# .SYNOPSIS Ids of the configured profiles. Never throws: the command line needs them first. #>
    $presets = (Get-BladeConfig)['profiles']
    if ($presets -isnot [System.Collections.IDictionary]) { return @() }
    @($presets.Keys | ForEach-Object { [string]$_ })
}

function Get-BladeLastProfile {
    <# .SYNOPSIS The last profile applied with blade, or $null when none was or it no longer exists. #>
    $lastId = (Get-BladeState)['lastProfile']
    if (-not $lastId -or (Get-BladeProfileId) -notcontains [string]$lastId) { return $null }
    Get-BladeProfile -Id ([string]$lastId)
}

function Get-BladeProfileStep {
    <#
    .SYNOPSIS
        The settings of a profile that name a registered control, in application order: objects with
        Id, Control (the definition) and Value (as written in the profile). Null settings and unknown
        control ids are left out.
    #>
    param([Parameter(Mandatory)]$Preset)
    foreach ($control in Get-BladeControl) {
        $key = [string]$control['Id']
        if (-not $Preset.Settings.Contains($key) -or $null -eq $Preset.Settings[$key]) { continue }
        [pscustomobject]@{ Id = $key; Control = $control; Value = $Preset.Settings[$key] }
    }
}

function Resolve-BladeSettingTarget {
    <# .SYNOPSIS The canonical target of a profile setting, or $null when the control rejects the value. #>
    param([Parameter(Mandatory)][string]$Id, [Parameter(Mandatory)]$Value)
    try { Resolve-BladeControlValue -Id $Id -Value $Value }
    catch {
        # Set-BladeControlValue reports an invalid value as a failed step; callers only need "no target".
        $null
    }
}

function Get-BladeProfileSummary {
    <# .SYNOPSIS What a profile will set, in application order: objects with Id, Label, Text. #>
    param([Parameter(Mandatory)][string]$Id)
    foreach ($step in Get-BladeProfileStep -Preset (Get-BladeProfile -Id $Id)) {
        $target = Resolve-BladeSettingTarget -Id $step.Id -Value $step.Value
        $text = "$($step.Value)"
        if ($null -ne $target) { $text = Format-BladeControlValue -Id $step.Id -Value $target }
        [pscustomobject]@{ Id = $step.Id; Label = [string]$step.Control['Label']; Text = $text }
    }
}

function Get-BladeProfileCheck {
    <#
    .SYNOPSIS
        Reads every control the profile sets (default: the last applied profile) and says whether
        the machine matches the profile's resolved target. Changes nothing. One result per control,
        in application order: ok (Detail = current text), fail ("Esperado … · el equipo tiene …",
        also for a value that is invalid or cannot be read) or skip (unavailable, does not apply now,
        or unknown setting). Before = what the machine has, After = the profile's target.
        With no profile to check, returns a single info result.
    #>
    param([string]$Id)
    $preset = if ($Id) { Get-BladeProfile -Id $Id } else { Get-BladeLastProfile }
    if (-not $preset) {
        New-BladeResult -Id 'check' -Label 'Verificación' -Status info `
            -Detail 'Aún no has aplicado ningún perfil: indica cuál verificar (blade -verificar <perfil>).'
        return
    }
    foreach ($step in Get-BladeProfileStep -Preset $preset) {
        $label = [string]$step.Control['Label']
        $reason = Test-BladeControl -Id $step.Id
        if ($reason) {
            New-BladeResult -Id $step.Id -Label $label -Status skip -Detail "No disponible: $reason"
            continue
        }
        if (-not (Test-BladeControlApplies -Id $step.Id)) {
            New-BladeResult -Id $step.Id -Label $label -Status skip `
                -Detail "No aplica ahora: $(Get-BladeOnlyWhenText -Id $step.Id)"
            continue
        }
        try { $target = Resolve-BladeControlValue -Id $step.Id -Value $step.Value }
        catch {
            New-BladeResult -Id $step.Id -Label $label -Status fail -Detail (Get-BladeErrorText $_)
            continue
        }
        $current = Get-BladeControlValue -Id $step.Id
        if ($null -eq $current) {
            New-BladeResult -Id $step.Id -Label $label -Status fail -After $target `
                -Detail 'No se pudo leer el valor actual (detalle en blade.log)'
            continue
        }
        $currentText = Format-BladeControlValue -Id $step.Id -Value $current
        if (Test-BladeControlEqual -Id $step.Id -Current $current -Target $target) {
            New-BladeResult -Id $step.Id -Label $label -Status ok -Detail $currentText `
                -Before $current -After $target
            continue
        }
        $targetText = Format-BladeControlValue -Id $step.Id -Value $target
        New-BladeResult -Id $step.Id -Label $label -Status fail -Before $current -After $target `
            -Detail "Esperado $targetText · el equipo tiene $currentText"
    }
    foreach ($key in $preset.Settings.Keys) {
        if ($null -ne $preset.Settings[$key] -and -not $script:BladeControls.Contains([string]$key)) {
            New-BladeResult -Id ([string]$key) -Label ([string]$key) -Status skip `
                -Detail 'Ajuste desconocido en config.json; se ignora'
        }
    }
}

function Invoke-BladeProfile {
    <#
    .SYNOPSIS
        Applies a profile control by control, in registry order (Razer mode before levels and fans).
        The first real application also saves the machine's original state for "restore".
    .PARAMETER Simulate
        Changes nothing; results say what would change.
    .PARAMETER NoRecord
        Do not remember this as the last applied profile (used by the self-test).
    #>
    param(
        [Parameter(Mandatory)][string]$Id,
        [switch]$Simulate,
        [switch]$NoRecord
    )
    $preset = Get-BladeProfile -Id $Id
    if (Test-BladeSimulation) { $Simulate = $true }
    if (-not $Simulate) { Save-BladeOriginal }

    $results = [System.Collections.Generic.List[object]]::new()
    $asked = [ordered]@{}
    foreach ($step in Get-BladeProfileStep -Preset $preset) {
        $results.Add((Set-BladeControlValue -Id $step.Id -Value $step.Value -Simulate:$Simulate))
        $target = Resolve-BladeSettingTarget -Id $step.Id -Value $step.Value
        if ($null -ne $target) { $asked[$step.Id] = $target }
    }
    foreach ($key in $preset.Settings.Keys) {
        if (-not $script:BladeControls.Contains([string]$key)) {
            $unknown = New-BladeResult -Id ([string]$key) -Label ([string]$key) -Status warn `
                -Detail 'Ajuste desconocido en config.json; se ignora'
            $results.Add($unknown)
        }
    }

    if (-not $Simulate -and -not $NoRecord) {
        $state = Get-BladeState
        $state['lastProfile'] = $preset.Id
        $state['lastApplied'] = (Get-Date).ToString('s')
        # A profile replaces what was asked before: the guardian enforces this profile, not a mix.
        Set-BladeIntent -Values $asked -Replace
        $summary = Get-BladeResultSummary -Results $results
        $counts = "$($summary.ok) ok, $($summary.warn) warnings, " +
            "$($summary.fail) failed, $($summary.skip) unchanged"
        Write-BladeLog INFO "Profile '$($preset.Id)' applied: $counts."
        $notice = Get-BladeSynapseNotice
        if ($notice) { $results.Add($notice) }
    }
    $results.ToArray()
}

function Get-BladeSynapseNotice {
    <# .SYNOPSIS An info result when Synapse runs and the guardian is off (it will undo the profile), else $null. #>
    if (Test-BladeGuardianEnabled) { return $null }
    if (-not (Get-BladeSynapse).Running) { return $null }
    $detail = 'Synapse está en marcha y volverá a poner su propio modo cuando enchufes o desenchufes ' +
        'el cargador: activa el guardián (blade -guardian on) o ciérralo.'
    New-BladeResult -Id 'synapse' -Label 'Razer Synapse' -Status info -Detail $detail
}

function Invoke-BladeControlChange {
    <#
    .SYNOPSIS
        Changes a single control from a menu or the command line. Same as Set-BladeControlValue,
        but saves the machine's original state first, like profiles do. Returns one result.
    #>
    param(
        [Parameter(Mandatory)][string]$Id,
        [Parameter(Mandatory)]$Value,
        [switch]$Simulate
    )
    $isReal = -not $Simulate -and -not (Test-BladeSimulation)
    if ($isReal) { Save-BladeOriginal }
    $result = Set-BladeControlValue -Id $Id -Value $Value -Simulate:$Simulate
    $target = if ($isReal) { Resolve-BladeSettingTarget -Id $Id -Value $Value }
    if ($null -ne $target) { Set-BladeIntent -Values @{ $Id = $target } }
    $result
}

#region Intent

function Get-BladeIntent {
    <# .SYNOPSIS control id -> the canonical value the user last asked blade for (a copy). #>
    $copy = [ordered]@{}
    $intent = (Get-BladeState)['intent']
    foreach ($key in $intent.Keys) { $copy[[string]$key] = $intent[$key] }
    $copy
}

function Set-BladeIntent {
    <#
    .SYNOPSIS
        Remembers what the user asked for (control id -> canonical value) and saves state.json.
        With -Replace the whole map is replaced (a profile); otherwise entries are added or updated.
    #>
    param([Parameter(Mandatory)][System.Collections.IDictionary]$Values, [switch]$Replace)
    $intent = (Get-BladeState)['intent']
    if ($Replace) { $intent.Clear() }
    foreach ($key in $Values.Keys) { $intent[[string]$key] = $Values[$key] }
    Save-BladeState
}

function Clear-BladeIntent {
    <# .SYNOPSIS Forgets what the user asked for the given controls (back to their original value). #>
    param([Parameter(Mandatory)][string[]]$Id)
    $intent = (Get-BladeState)['intent']
    foreach ($key in $Id) { $intent.Remove($key) }
    Save-BladeState
}

#endregion

function Get-BladeControlValues {
    <# .SYNOPSIS Ordered dictionary control-id -> current value ($null when unavailable). #>
    $values = [ordered]@{}
    foreach ($control in Get-BladeControl) {
        $values[[string]$control['Id']] = Get-BladeControlValue -Id $control['Id']
    }
    $values
}

function Get-BladeActiveProfile {
    <#
    .SYNOPSIS
        Which profile the machine is in right now, judged from the real settings rather than
        from memory. Exact = every setting of that profile matches. Otherwise it reports the
        last applied profile with the list of settings that have drifted, or Id = $null.
    #>
    param([System.Collections.IDictionary]$Values)
    if (-not $Values) { $Values = Get-BladeControlValues }
    $lastId = (Get-BladeState)['lastProfile']
    $candidates = [ordered]@{}
    foreach ($preset in Get-BladeProfile) {
        $drift = [System.Collections.Generic.List[string]]::new()
        $compared = 0
        foreach ($key in $preset.Settings.Keys) {
            $key = [string]$key
            $target = $preset.Settings[$key]
            if ($null -eq $target -or -not $script:BladeControls.Contains($key)) { continue }
            if (-not $Values.Contains($key) -or $null -eq $Values[$key]) { continue }
            try { $resolved = Resolve-BladeControlValue -Id $key -Value $target } catch { continue }
            $compared++
            $isSame = Test-BladeControlEqual -Id $key -Current $Values[$key] -Target $resolved
            if (-not $isSame) { $drift.Add($key) }
        }
        $candidates[$preset.Id] = @{ Name = $preset.Name; Drift = $drift.ToArray(); Compared = $compared }
    }
    $exact = @($candidates.Keys | Where-Object {
        $candidates[$_].Compared -gt 0 -and $candidates[$_].Drift.Count -eq 0
    })
    if ($exact.Count -gt 0) {
        $id = if ($lastId -and $exact -contains $lastId) { $lastId } else { $exact[0] }
        return [pscustomobject]@{ Id = $id; Name = $candidates[$id].Name; Exact = $true; Drift = @() }
    }
    if ($lastId -and $candidates.Contains([string]$lastId)) {
        $last = $candidates[[string]$lastId]
        return [pscustomobject]@{
            Id = [string]$lastId; Name = $last.Name; Exact = $false; Drift = $last.Drift
        }
    }
    [pscustomobject]@{ Id = $null; Name = 'Personalizado'; Exact = $false; Drift = @() }
}

#endregion

#region Capture and restore

function Get-BladeCapture {
    <#
    .SYNOPSIS
        Everything needed to put the machine back as it is now: canonical values, plus raw
        AC/DC pairs for the power-plan settings so both sides are restored exactly.
        A control is left out when it is unavailable, when its OnlyWhen condition does not
        hold right now (it could not be written back), or when its value has no name.
    #>
    $capture = [ordered]@{ savedAt = (Get-Date).ToString('s'); values = [ordered]@{}; raw = [ordered]@{} }
    foreach ($control in Get-BladeControl) {
        $id = [string]$control['Id']
        if (Test-BladeControl -Id $id) { continue }
        if (-not (Test-BladeControlApplies -Id $id)) { continue }
        if ($control.Contains('Backup')) {
            try { $capture.raw[$id] = & $control['Backup'] }
            catch { Write-BladeLog WARN "Could not capture '$id': $(Get-BladeErrorText $_)" }
            continue
        }
        $value = Get-BladeControlValue -Id $id
        # Unnamed vendor states ("unknown:5") cannot be written back, so they are not captured.
        if ($null -ne $value -and "$value" -notmatch '^unknown:') { $capture.values[$id] = $value }
    }
    $capture
}

function Format-BladeBackupText {
    <# .SYNOPSIS Display text of a raw AC/DC backup pair. #>
    param([Parameter(Mandatory)]$Backup)
    "corriente=$($Backup['ac']) · batería=$($Backup['dc'])"
}

function Restore-BladeRawControl {
    <#
    .SYNOPSIS
        Restores a control that has a Backup/Restore pair, then reads it back with Backup and
        compares, like Set-BladeControlValue does. Returns one result.
    #>
    param([Parameter(Mandatory)]$Control, [Parameter(Mandatory)]$Backup)
    $id = [string]$Control['Id']
    $label = [string]$Control['Label']
    $requested = Format-BladeBackupText $Backup
    try {
        & $Control['Restore'] $Backup | Out-Null
        $actual = Format-BladeBackupText (& $Control['Backup'])
    }
    catch { return New-BladeResult -Id $id -Label $label -Status fail -Detail (Get-BladeErrorText $_) }
    if ($actual -ne $requested) {
        Write-BladeLog ERROR "'$id': restore asked for '$requested' but the machine reports '$actual'."
        $mismatch = "Se pidió $requested pero el equipo informa $actual"
        return New-BladeResult -Id $id -Label $label -Status fail -Detail $mismatch
    }
    New-BladeResult -Id $id -Label $label -Status ok -Detail "Restaurado ($requested)"
}

function Restore-BladeCapture {
    <# .SYNOPSIS Writes a capture back and verifies it. Returns one result per control. #>
    param(
        [Parameter(Mandatory)][System.Collections.IDictionary]$Capture,
        [switch]$Simulate
    )
    if (Test-BladeSimulation) { $Simulate = $true }
    $values = if ($Capture['values'] -is [System.Collections.IDictionary]) { $Capture['values'] } else { @{} }
    $raw = if ($Capture['raw'] -is [System.Collections.IDictionary]) { $Capture['raw'] } else { @{} }
    foreach ($control in Get-BladeControl) {
        $id = [string]$control['Id']
        if ($raw.Contains($id) -and $control.Contains('Restore')) {
            if ($Simulate) {
                $text = Format-BladeBackupText $raw[$id]
                $plan = "Volvería a los valores guardados ($text)"
                New-BladeResult -Id $id -Label ([string]$control['Label']) -Status sim -Detail $plan
                continue
            }
            Restore-BladeRawControl -Control $control -Backup $raw[$id]
        }
        elseif ($values.Contains($id)) {
            if (-not (Test-BladeCaptureApplies -Id $id -Values $values)) {
                $reason = "No se restaura: $(Get-BladeOnlyWhenText -Id $id)"
                New-BladeResult -Id $id -Label ([string]$control['Label']) -Status skip -Detail $reason
                continue
            }
            Set-BladeControlValue -Id $id -Value $values[$id] -Simulate:$Simulate
        }
    }
}

function Test-BladeCaptureApplies {
    <#
    .SYNOPSIS
        $true unless the control's OnlyWhen condition will not hold once the capture is restored.
        The condition is judged on the captured value of the control it names (restore runs that
        control first), or on the live value when the capture does not hold it. This also holds in
        simulation, where nothing is written.
    #>
    param(
        [Parameter(Mandatory)][string]$Id,
        [Parameter(Mandatory)][System.Collections.IDictionary]$Values
    )
    $control = Get-BladeControl -Id $Id
    if (-not $control.Contains('OnlyWhen')) { return $true }
    $condition = $control['OnlyWhen']
    if (-not $Values.Contains($condition['Control'])) { return Test-BladeControlApplies -Id $Id }
    Test-BladeControlEqual -Id $condition['Control'] -Current $Values[$condition['Control']] `
        -Target $condition['Value']
}

function Test-BladeOriginal {
    <# .SYNOPSIS $true when an original state has been saved. #>
    [bool](Get-BladeState)['original']
}

function Save-BladeOriginal {
    <# .SYNOPSIS Saves the current state as "original" (only the first time unless -Force). #>
    param([switch]$Force)
    if (Test-BladeSimulation) { return }
    $state = Get-BladeState
    if ($state['original'] -and -not $Force) { return }
    $state['original'] = Get-BladeCapture
    Save-BladeState
    Write-BladeLog INFO 'Original state saved.'
}

function Restore-BladeOriginal {
    <# .SYNOPSIS Puts the machine back to the state saved before blade first changed anything. #>
    param([switch]$Simulate)
    if (Test-BladeSimulation) { $Simulate = $true }
    $state = Get-BladeState
    if (-not $state['original']) {
        return New-BladeResult -Id 'original' -Label 'Estado original' -Status info `
            -Detail 'Aún no hay nada que restaurar: blade no ha cambiado ningún ajuste.'
    }
    $results = @(Restore-BladeCapture -Capture $state['original'] -Simulate:$Simulate)
    if (-not $Simulate) {
        $state['lastProfile'] = $null
        $restoredIds = @($results | Where-Object { $_.Status -notin 'fail', 'sim' } | ForEach-Object Id)
        if ($restoredIds) { Clear-BladeIntent -Id $restoredIds }
        Save-BladeState
        Write-BladeLog INFO 'Original state restored.'
    }
    $results
}

#endregion

#region Snapshot

function Get-BladeSnapshot {
    <#
    .SYNOPSIS
        Live picture of the machine for status panels and the monitor.
    .PARAMETER Light
        Telemetry only (power, CPU, GPU, fans): skips control values and profile detection,
        which is what makes the full snapshot slower. Values, Text and Profile are $null.
    .OUTPUTS
        Time, Machine (Model, Cpu, Gpu, Summary...), Profile (Id, Name, Exact, Drift),
        Values (id -> canonical value), Text (id -> display text),
        Power (OnBattery, Percent, MinutesLeft, EnergySaverOn, RateWatts, RemainingWh, FullWh),
        Cpu (LoadPercent, CurrentMhz, MaxMhz),
        Gpu (TemperatureC, PowerWatts, LoadPercent, MemoryUsedMb, MemoryTotalMb, ClockMhz) or $null,
        FanRpm (@(rpm1, rpm2)) or $null, SynapseRunning (bool), Synapse (Running, WindowOpen),
        Amd (Get-BladeAmdSummary; $null in the light snapshot).
    #>
    param([switch]$Light)
    $values = $null
    $text = $null
    $preset = $null
    if (-not $Light) {
        $values = Get-BladeControlValues
        $text = [ordered]@{}
        foreach ($id in $values.Keys) { $text[$id] = Format-BladeControlValue -Id $id -Value $values[$id] }
        $preset = Get-BladeActiveProfile -Values $values
    }
    [pscustomobject]@{
        Time           = Get-Date
        Machine        = Get-BladeMachine
        Profile        = $preset
        Values         = $values
        Text           = $text
        Power          = Get-BladePowerStatus
        Cpu            = Get-BladeCpuTelemetry
        Gpu            = Get-BladeGpuTelemetry
        FanRpm         = Get-BladeFanRpm
        SynapseRunning = Test-BladeSynapseRunning
        Synapse        = Get-BladeSynapse
        Amd            = if ($Light) { $null } else { Get-BladeAmdSummary }
    }
}

function Format-BladeTelemetry {
    <# .SYNOPSIS One-line summary of a snapshot's telemetry (for logs and the self-test report). #>
    param([Parameter(Mandatory)]$Snapshot)
    $parts = @()
    if ($Snapshot.FanRpm) { $parts += "ventiladores $($Snapshot.FanRpm -join '/') rpm" }
    if ($Snapshot.Gpu) {
        $gpu = $Snapshot.Gpu
        $parts += "GPU $($gpu.TemperatureC) °C, $($gpu.PowerWatts) W, $($gpu.ClockMhz) MHz"
    }
    if ($Snapshot.Cpu.CurrentMhz) {
        $parts += "CPU $($Snapshot.Cpu.CurrentMhz) MHz, carga $($Snapshot.Cpu.LoadPercent) %"
    }
    if ($null -ne $Snapshot.Power.RateWatts) { $parts += "batería $($Snapshot.Power.RateWatts) W" }
    $parts -join ' · '
}

#endregion

#region Diagnostics

function Get-BladeDiagnostic {
    <# .SYNOPSIS Health checks of every backend, as result objects (Status ok / warn / fail / info). #>
    $checks = [System.Collections.Generic.List[object]]::new()
    $add = {
        param($label, $status, $detail)
        $checks.Add((New-BladeResult -Id 'diag' -Label $label -Status $status -Detail $detail))
    }

    & $add 'PowerShell' 'ok' "$($PSVersionTable.PSVersion)"
    if ('Blade.Native.Power' -as [type]) { & $add 'Capa nativa' 'ok' 'Compilada y cargada' }
    else { & $add 'Capa nativa' 'fail' 'No se pudo cargar Blade.Native.cs' }

    $configError = Get-BladeConfigError
    if ($configError) {
        & $add 'Configuración' 'warn' $configError
        # The migration notice is shown once, whichever run did the migration.
        if (-not (Test-BladeSimulation)) { Clear-BladeConfigNotice }
    }
    else { & $add 'Configuración' 'ok' (Get-BladeConfigPath) }

    try {
        $presetIds = @(Get-BladeProfile | ForEach-Object Id)
        & $add 'Perfiles' 'ok' ($presetIds -join ', ')
    }
    catch { & $add 'Perfiles' 'fail' (Get-BladeErrorText $_) }

    foreach ($control in Get-BladeControl) {
        $id = [string]$control['Id']
        $reason = Test-BladeControl -Id $id
        if ($reason) {
            & $add $control['Label'] 'warn' "No disponible: $reason"
            continue
        }
        $value = Get-BladeControlValue -Id $id
        if ($null -eq $value) {
            & $add $control['Label'] 'fail' 'Disponible, pero la lectura falló (detalle en blade.log)'
            continue
        }
        $text = Format-BladeControlValue -Id $id -Value $value
        if ($control.Contains('Experimental') -and $control['Experimental']) {
            & $add $control['Label'] 'info' "$text · escritura sin confirmar en este modelo"
        }
        else { & $add $control['Label'] 'ok' $text }
    }

    if (-not (Test-BladeEc)) {
        $ec = Get-BladeEcSummary
        $fans = if ($ec.FanRpm) { "$($ec.FanRpm -join ' / ') rpm" } else { 'sin lectura' }
        $productId = $ec.ProductId.Substring(2)
        $ecText = "USB 1532:$productId · ventiladores $fans · consigna $($ec.SetpointRpm) rpm"
        & $add 'Controlador Razer' 'ok' $ecText
    }
    $synapse = Get-BladeSynapse
    if (-not $synapse.Running) {
        & $add 'Razer Synapse' 'ok' 'No está en marcha: nada pisa lo que aplique blade'
    }
    elseif (Test-BladeGuardianEnabled) {
        $detail = 'En marcha: pone su modo al enchufar o desenchufar y el guardián lo corrige'
        & $add 'Razer Synapse' 'info' $detail
    }
    else {
        $detail = 'En marcha: pondrá su propio modo al enchufar o desenchufar el cargador. ' +
            'Activa el guardián (blade -guardian on) o ciérralo'
        & $add 'Razer Synapse' 'warn' $detail
    }

    $amd = Get-BladeAmdSummary
    if ($amd.Available) {
        $variBright = 'sin Vari-Bright'
        if ($amd.VariBrightSupported) { $variBright = "Vari-Bright $($amd.VariBright)" }
        & $add 'AMD Radeon' 'ok' "$($amd.AdapterName) · $variBright · perfil Adrenalin $($amd.WizardProfile)"
    }
    else { & $add 'AMD Radeon' 'warn' (Test-BladeAmd) }

    $gpu = Get-BladeGpuTelemetry
    if ($gpu) {
        $gpuText = "$($gpu.TemperatureC) °C · $($gpu.PowerWatts) W · $($gpu.LoadPercent) % de carga"
        & $add 'Telemetría GPU' 'ok' $gpuText
    }
    else {
        & $add 'Telemetría GPU' 'warn' 'nvidia-smi no está disponible: sin temperatura ni consumo de la GPU'
    }

    $power = Get-BladePowerStatus
    if ($power.HasBattery) {
        $source = if ($power.OnBattery) { 'batería' } else { 'corriente' }
        & $add 'Batería' 'ok' "$($power.Percent) % · $source · $($power.RemainingWh) de $($power.FullWh) Wh"
    }
    else { & $add 'Batería' 'warn' 'No se detecta batería' }

    $guardian = Get-BladeGuardian
    & $add 'Guardián de perfil' 'info' (Format-BladeGuardianText -Guardian $guardian)
    $auto = Get-BladeAuto
    $autoText = 'Desactivado'
    if ($auto.Enabled) { $autoText = "Activo: corriente → $($auto.OnAC), batería → $($auto.OnBattery)" }
    & $add 'Cambio automático' 'info' $autoText
    if ($guardian.LegacyTaskRegistered) {
        $legacy = 'La tarea del cambio automático de la versión 1.0 sigue registrada pero ya no hace nada; ' +
            'se elimina al activar o desactivar el guardián o el cambio automático'
        & $add 'Tarea antigua' 'warn' $legacy
    }
    if ($guardian.Enabled -or $auto.Enabled) {
        if (-not $guardian.TaskRegistered) {
            $missing = 'Está activado pero la tarea no está registrada: vuelve a activarlo'
            & $add 'Tarea programada' 'warn' $missing
        }
    }

    $command = Get-Command blade -CommandType Application -ErrorAction SilentlyContinue |
        Select-Object -First 1
    if ($command) { & $add 'Comando blade' 'ok' $command.Source }
    else {
        & $add 'Comando blade' 'warn' 'No está en el PATH: ejecuta install.ps1 para poder escribir «blade» desde cmd'
    }

    & $add 'Registro' 'info' (Get-BladeInfo).LogPath
    $checks.ToArray()
}

#endregion

#region Vendor applications

function Get-BladeVendorApp {
    <#
    .SYNOPSIS
        The manufacturers' own applications, for what blade does not cover (keyboard lighting, per-game
        graphics settings, sensors). Objects: Id, Name, Hint, Available, Target.
    #>
    $definitions = @(
        @{ Id = 'amd';     Name = 'AMD Software: Adrenalin'; Hint = 'Su perfil gráfico no cambia el rendimiento aquí: la RTX es la que dibuja los juegos'
           Path = Join-Path $env:ProgramFiles 'AMD\CNext\CNext\RadeonSoftware.exe' }
        @{ Id = 'nvidia';  Name = 'NVIDIA App';              Hint = 'Ajustes por juego y controladores de la RTX'
           Path = Join-Path $env:ProgramFiles 'NVIDIA Corporation\NVIDIA App\CEF\NVIDIA App.exe' }
        @{ Id = 'synapse'; Name = 'Razer Synapse';           Hint = 'Iluminación del teclado y macros'
           Path = "shell:AppsFolder\Razer.Synapse.4"; Shell = $true }
        @{ Id = 'hwinfo';  Name = 'HWiNFO64';                Hint = 'Temperatura de la CPU y todos los sensores (pide permiso de administrador)'
           Path = Join-Path $env:ProgramFiles 'HWiNFO64\HWiNFO64.EXE' }
    )
    foreach ($definition in $definitions) {
        $isShell = $definition.ContainsKey('Shell')
        $available = if ($isShell) {
            $engineFolder = Join-Path $env:ProgramFiles 'Razer\RazerAppEngine'
            (Test-BladeSynapseRunning) -or (Test-Path -LiteralPath $engineFolder)
        }
        else { Test-Path -LiteralPath $definition['Path'] }
        [pscustomobject]@{
            Id        = $definition['Id']
            Name      = $definition['Name']
            Hint      = $definition['Hint']
            Available = $available
            Target    = $definition['Path']
        }
    }
}

function Start-BladeVendorApp {
    <# .SYNOPSIS Opens one of the vendor applications. Returns a result. #>
    param([Parameter(Mandatory)][string]$Id)
    $app = Get-BladeVendorApp | Where-Object Id -eq $Id | Select-Object -First 1
    if (-not $app) {
        return New-BladeResult -Id 'app' -Label $Id -Status fail -Detail 'Aplicación desconocida'
    }
    if (-not $app.Available) {
        return New-BladeResult -Id 'app' -Label $app.Name -Status skip -Detail 'No está instalada'
    }
    if (Test-BladeSimulation) {
        return New-BladeResult -Id 'app' -Label $app.Name -Status sim -Detail 'Se abriría la aplicación'
    }
    try {
        if ($app.Target -like 'shell:*') { Start-Process -FilePath 'explorer.exe' -ArgumentList $app.Target }
        else { Start-Process -FilePath $app.Target }
        New-BladeResult -Id 'app' -Label $app.Name -Status ok -Detail 'Abierta'
    }
    catch { New-BladeResult -Id 'app' -Label $app.Name -Status fail -Detail (Get-BladeErrorText $_) }
}

#endregion

#region Self-test

function Invoke-BladeSelfTest {
    <#
    .SYNOPSIS
        End-to-end check on the real hardware: applies every profile in turn, lets it settle,
        records what the machine reports, then puts everything back exactly as it was.
        A plain-text report is saved in the data folder.
    .PARAMETER OnStage
        Scriptblock called after each stage with an object: Title, Results, Telemetry (text).
    .OUTPUTS
        Object with Stages and ReportPath.
    #>
    param(
        [scriptblock]$OnStage,
        [ValidateRange(0, 30)][int]$SettleSeconds = 5
    )
    $stages = [System.Collections.Generic.List[object]]::new()
    $emit = {
        param($title, $results, $telemetry)
        $stage = [pscustomobject]@{ Title = $title; Results = @($results); Telemetry = $telemetry }
        $stages.Add($stage)
        if ($OnStage) { & $OnStage $stage }
    }
    $capture = Get-BladeCapture
    if (Test-BladeSimulation) { $SettleSeconds = 0 }
    Write-BladeLog INFO 'Self-test started.'
    try {
        foreach ($preset in Get-BladeProfile) {
            $results = Invoke-BladeProfile -Id $preset.Id -NoRecord
            Start-Sleep -Seconds $SettleSeconds
            $telemetry = Format-BladeTelemetry (Get-BladeSnapshot -Light)
            if (-not (Test-BladeEc)) {
                # Raw controller registers: what tells apart "accepted" from "really applied".
                $ec = Get-BladeEcSummary
                $telemetry += " · EC modo=$($ec.Mode) manual=$($ec.FanManual) consigna=$($ec.SetpointRpm)"
                $telemetry += " maxfan=$($ec.MaxFan) cpu=$($ec.CpuLevel) gpu=$($ec.GpuLevel)"
            }
            & $emit "Perfil «$($preset.Name)»" $results $telemetry
        }
    }
    finally {
        & $emit 'Vuelta al estado anterior a la prueba' (Restore-BladeCapture -Capture $capture) $null
        Write-BladeLog INFO 'Self-test finished.'
    }

    $report = [System.Collections.Generic.List[string]]::new()
    $report.Add("blade $script:BladeVersion · autoprueba · $((Get-Date).ToString('s'))")
    $report.Add((Get-BladeMachine).Summary)
    foreach ($stage in $stages) {
        $report.Add('')
        $report.Add("== $($stage.Title)")
        foreach ($result in $stage.Results) {
            $report.Add(('[{0,-4}] {1}: {2}' -f $result.Status, $result.Label, $result.Detail))
        }
        if ($stage.Telemetry) { $report.Add("       $($stage.Telemetry)") }
    }
    $path = Join-Path (Get-BladeDataDir) ("autoprueba-{0:yyyyMMdd-HHmmss}.txt" -f (Get-Date))
    try { Set-Content -LiteralPath $path -Value $report -Encoding utf8 }
    catch {
        Write-BladeLog WARN "Could not save the self-test report: $(Get-BladeErrorText $_)"
        $path = $null
    }
    [pscustomobject]@{ Stages = $stages.ToArray(); ReportPath = $path }
}

#endregion
