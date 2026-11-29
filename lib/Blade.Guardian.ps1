#requires -Version 7.0
# Blade.Guardian.ps1 — keeps the machine the way the user last asked, and switches profile with the
# power source. No drawing code: the interface and the command line only consume the results.
#
# Why it exists: Razer Synapse keeps one performance mode for AC and another for battery and writes it
# again on every power-source change, so a profile applied by blade can be undone seconds later. The
# guardian re-reads the controls the user asked for (state.json "intent", written by profiles and single
# changes) and re-applies the ones that drifted.
#
# One per-user scheduled task serves both the guardian and the automatic switch. It runs
# "blade -guardian-run" headless (no interface files are loaded) on a power-source change, on resume,
# on unlock, at logon and every few minutes; the run works out for itself why it was started.

Set-StrictMode -Version Latest

# Mirror $taskName and $legacyTaskName in install.ps1, which removes both on uninstall: change together.
$script:BladeTaskName = 'Blade - Guardián de perfil'
$script:BladeLegacyTaskName = 'Blade - Cambio automático de perfil'

$script:BladeGuardianDefaultInterval = 5
$script:BladeGuardianMinInterval = 2
$script:BladeGuardianMaxPauseMinutes = 1440
# Conflict rule: this many timer-run corrections of one control inside the window pause that control.
$script:BladeConflictCount = 3
$script:BladeConflictWindowMinutes = 30
$script:BladeConflictPauseMinutes = 120
$script:BladeCorrectionHistory = 20
$script:BladeGuardianLabel = 'Guardián de perfil'

#region State and configuration helpers

function ConvertTo-BladeDate {
    <# .SYNOPSIS Reads a state.json date as a datetime, or $null when empty or unreadable. #>
    param($Text)
    if ($Text -is [datetime]) { return $Text }
    if ($Text -is [datetimeoffset]) { return $Text.LocalDateTime }
    $date = [datetime]::MinValue
    $culture = [Globalization.CultureInfo]::InvariantCulture
    $style = [Globalization.DateTimeStyles]::None
    if ($Text -and [datetime]::TryParseExact("$Text", 's', $culture, $style, [ref]$date)) { return $date }
    $null
}

function Test-BladeGuardianEnabled {
    <# .SYNOPSIS $true when the guardian is switched on in the configuration. #>
    $section = Get-BladeConfigSection -Name 'guardian'
    [bool]($section.Contains('enabled') -and $section['enabled'])
}

function Get-BladeGuardianInterval {
    <# .SYNOPSIS Minutes between timer runs, from the configuration: at least 2, 5 when unset or invalid. #>
    $section = Get-BladeConfigSection -Name 'guardian'
    $minutes = $script:BladeGuardianDefaultInterval
    $parsed = 0
    $configured = if ($section.Contains('intervalMinutes')) { "$($section['intervalMinutes'])" } else { '' }
    if ([int]::TryParse($configured, [ref]$parsed)) { $minutes = $parsed }
    [math]::Min(1440, [math]::Max($script:BladeGuardianMinInterval, $minutes))
}

function Get-BladePowerSource {
    <# .SYNOPSIS 'battery' or 'ac'. #>
    if (Test-BladeOnBattery) { 'battery' } else { 'ac' }
}

function Get-BladeControlLabel {
    <# .SYNOPSIS The label of a control, or its id when the control is not registered any more. #>
    param([Parameter(Mandatory)][string]$Id)
    if ($script:BladeControls.Contains($Id)) { return [string]$script:BladeControls[$Id]['Label'] }
    $Id
}

function Format-BladeGuardValue {
    <# .SYNOPSIS Display text of a control value; a control that no longer exists shows the raw value. #>
    param([string]$Id, $Value)
    try { Format-BladeControlValue -Id $Id -Value $Value }
    catch {
        # A stored correction can name a control a later version dropped; the raw value still says enough.
        "$Value"
    }
}

#endregion

#region Scheduled task

function New-BladeGuardianTaskXml {
    <#
    .SYNOPSIS
        The task definition as XML text (pure: nothing is registered). Triggers: power-source change and
        resume (each delayed 8 s so the run lands after Synapse's own write), session unlock, logon
        (unless -NoLogonTrigger) and a repetition every IntervalMinutes. Allowed on battery, one instance
        at a time, 2-minute limit, runs as the user without elevation.
    #>
    param(
        [Parameter(Mandatory)][string]$PwshPath,
        [Parameter(Mandatory)][string]$ScriptPath,
        [Parameter(Mandatory)][string]$UserId,
        [ValidateRange(2, 1440)][int]$IntervalMinutes = 5,
        [switch]$NoLogonTrigger
    )
    $escape = { param($text) [Security.SecurityElement]::Escape($text) }
    $query = {
        param($provider, $eventId)
        $select = "*[System[Provider[@Name='$provider'] and EventID=$eventId]]"
        "<QueryList><Query Id=`"0`" Path=`"System`">" +
            "<Select Path=`"System`">$select</Select></Query></QueryList>"
    }
    $arguments = "--headless `"$PwshPath`" -NoLogo -NoProfile -NonInteractive " +
        "-File `"$ScriptPath`" -guardian-run"
    $user = & $escape $UserId
    $power = & $escape (& $query 'Microsoft-Windows-Kernel-Power' 105)
    $resume = & $escape (& $query 'Microsoft-Windows-Power-Troubleshooter' 1)
    $logon = if ($NoLogonTrigger) { '' } else {
        "<LogonTrigger><Enabled>true</Enabled><UserId>$user</UserId><Delay>PT30S</Delay></LogonTrigger>"
    }
    @"
<?xml version="1.0" encoding="UTF-16"?>
<Task version="1.2" xmlns="http://schemas.microsoft.com/windows/2004/02/mit/task">
  <RegistrationInfo>
    <Description>Mantiene el perfil de blade que elegiste y aplica el del cambio automático
    al enchufar o desenchufar.</Description>
  </RegistrationInfo>
  <Triggers>
    <EventTrigger>
      <Enabled>true</Enabled><Subscription>$power</Subscription><Delay>PT8S</Delay>
    </EventTrigger>
    <EventTrigger>
      <Enabled>true</Enabled><Subscription>$resume</Subscription><Delay>PT8S</Delay>
    </EventTrigger>
    <SessionStateChangeTrigger>
      <Enabled>true</Enabled><StateChange>SessionUnlock</StateChange><UserId>$user</UserId>
    </SessionStateChangeTrigger>
    $logon
    <TimeTrigger>
      <Enabled>true</Enabled><StartBoundary>2020-01-01T00:00:00</StartBoundary>
      <Repetition>
        <Interval>PT${IntervalMinutes}M</Interval><StopAtDurationEnd>false</StopAtDurationEnd>
      </Repetition>
    </TimeTrigger>
  </Triggers>
  <Principals>
    <Principal id="Author">
      <UserId>$user</UserId><LogonType>InteractiveToken</LogonType><RunLevel>LeastPrivilege</RunLevel>
    </Principal>
  </Principals>
  <Settings>
    <MultipleInstancesPolicy>IgnoreNew</MultipleInstancesPolicy>
    <DisallowStartIfOnBatteries>false</DisallowStartIfOnBatteries>
    <StopIfGoingOnBatteries>false</StopIfGoingOnBatteries>
    <AllowHardTerminate>true</AllowHardTerminate>
    <StartWhenAvailable>true</StartWhenAvailable>
    <RunOnlyIfNetworkAvailable>false</RunOnlyIfNetworkAvailable>
    <AllowStartOnDemand>true</AllowStartOnDemand>
    <Enabled>true</Enabled>
    <Hidden>false</Hidden>
    <ExecutionTimeLimit>PT2M</ExecutionTimeLimit>
  </Settings>
  <Actions Context="Author">
    <Exec><Command>conhost.exe</Command><Arguments>$(& $escape $arguments)</Arguments></Exec>
  </Actions>
</Task>
"@
}

function Test-BladeTaskRegistered {
    <# .SYNOPSIS $true when a scheduled task with that name exists (read-only). #>
    param([Parameter(Mandatory)][string]$Name)
    [bool](Get-ScheduledTask -TaskName $Name -ErrorAction SilentlyContinue)
}

function Sync-BladeGuardianTask {
    <#
    .SYNOPSIS
        Makes the scheduled task match what is wanted: registered when the guardian or the automatic
        switch is on, removed when both are off. The version 1.0 task is always removed. Does nothing
        in simulation; throws when the task cannot be registered or removed.
    #>
    param([Parameter(Mandatory)][bool]$Wanted)
    if (Test-BladeSimulation) { return }
    if ($Wanted) {
        $pwsh = (Get-Process -Id $PID).Path
        $script = Join-Path $script:BladeRoot 'blade.ps1'
        $user = [Security.Principal.WindowsIdentity]::GetCurrent().Name
        $interval = Get-BladeGuardianInterval
        $xml = New-BladeGuardianTaskXml -PwshPath $pwsh -ScriptPath $script -UserId $user `
            -IntervalMinutes $interval
        $name = $script:BladeTaskName
        try { Register-ScheduledTask -TaskName $name -Xml $xml -Force -ErrorAction Stop | Out-Null }
        catch {
            $refusal = Get-BladeErrorText $_
            Write-BladeLog WARN "Task refused with a logon trigger ($refusal); registering without it."
            $plain = New-BladeGuardianTaskXml -PwshPath $pwsh -ScriptPath $script -UserId $user `
                -IntervalMinutes $interval -NoLogonTrigger
            Register-ScheduledTask -TaskName $name -Xml $plain -Force -ErrorAction Stop | Out-Null
        }
        Write-BladeLog INFO "Guardian task registered (every $interval min)."
    }
    elseif (Test-BladeTaskRegistered -Name $script:BladeTaskName) {
        Unregister-ScheduledTask -TaskName $script:BladeTaskName -Confirm:$false -ErrorAction Stop
        Write-BladeLog INFO 'Guardian task removed.'
    }
    if (Test-BladeTaskRegistered -Name $script:BladeLegacyTaskName) {
        Unregister-ScheduledTask -TaskName $script:BladeLegacyTaskName -Confirm:$false -ErrorAction Stop
        Write-BladeLog INFO 'Version 1.0 automatic-switch task removed.'
    }
}

#endregion

#region Guardian status and switches

function Get-BladeGuardian {
    <#
    .SYNOPSIS
        Enabled, IntervalMinutes, PausedUntil (datetime or $null when not paused), LastRun (datetime or
        $null), Corrections (the last 20: At, Id, Label, From, To as display text, Reason 'power'|'timer'),
        Conflicts (controls paused for fighting something: Id, Label, Count, PausedUntil), TaskName,
        TaskRegistered and LegacyTaskRegistered (the version 1.0 task, read-only checks).
    #>
    $guard = (Get-BladeState)['guard']
    $now = Get-Date
    $pausedUntil = ConvertTo-BladeDate $guard['pausedUntil']
    if ($pausedUntil -and $pausedUntil -le $now) { $pausedUntil = $null }
    $corrections = foreach ($entry in @($guard['corrections'])) {
        $id = [string]$entry['id']
        [pscustomobject]@{
            At     = ConvertTo-BladeDate $entry['at']
            Id     = $id
            Label  = Get-BladeControlLabel -Id $id
            From   = Format-BladeGuardValue -Id $id -Value $entry['from']
            To     = Format-BladeGuardValue -Id $id -Value $entry['to']
            Reason = [string]$entry['reason']
        }
    }
    $conflicts = foreach ($id in @($guard['conflicts'].Keys)) {
        $until = ConvertTo-BladeDate $guard['conflicts'][$id]['pausedUntil']
        if (-not $until -or $until -le $now) { continue }
        [pscustomobject]@{
            Id          = [string]$id
            Label       = Get-BladeControlLabel -Id ([string]$id)
            Count       = [int]$guard['conflicts'][$id]['count']
            PausedUntil = $until
        }
    }
    [pscustomobject]@{
        Enabled              = Test-BladeGuardianEnabled
        IntervalMinutes      = Get-BladeGuardianInterval
        PausedUntil          = $pausedUntil
        LastRun              = ConvertTo-BladeDate $guard['lastRun']
        Corrections          = @($corrections)
        Conflicts            = @($conflicts)
        TaskName             = $script:BladeTaskName
        TaskRegistered       = Test-BladeTaskRegistered -Name $script:BladeTaskName
        LegacyTaskRegistered = Test-BladeTaskRegistered -Name $script:BladeLegacyTaskName
    }
}

function Format-BladeGuardianText {
    <# .SYNOPSIS One-line Spanish summary of a Get-BladeGuardian object (diagnostics and status screens). #>
    param([Parameter(Mandatory)]$Guardian)
    if (-not $Guardian.Enabled) { return 'Desactivado' }
    $parts = @("Activo: cada $($Guardian.IntervalMinutes) min y al cambiar de corriente")
    if ($Guardian.PausedUntil) { $parts += "en pausa hasta las $($Guardian.PausedUntil.ToString('HH:mm'))" }
    $paused = $Guardian.Conflicts.Count
    if ($paused -gt 0) { $parts += "$paused control(es) en pausa por conflicto" }
    $parts -join ' · '
}

function Set-BladeGuardState {
    <# .SYNOPSIS Updates fields of state.guard (pausedUntil, lastSource...) and saves state.json. #>
    param([Parameter(Mandatory)][System.Collections.IDictionary]$Values)
    $guard = (Get-BladeState)['guard']
    foreach ($key in $Values.Keys) { $guard[$key] = $Values[$key] }
    Save-BladeState
}

function Enable-BladeGuardian {
    <# .SYNOPSIS Switches the guardian on and registers the scheduled task. Returns one result. #>
    $label = $script:BladeGuardianLabel
    $detail = "Activado: revisa cada $(Get-BladeGuardianInterval) min y al enchufar o desenchufar, " +
        'y corrige lo que se desvíe de lo que pediste'
    if (Test-BladeSimulation) {
        return New-BladeResult -Id 'guardian' -Label $label -Status sim -Detail "Se activaría. $detail"
    }
    try {
        Sync-BladeGuardianTask -Wanted $true
        Set-BladeConfigOverride -Section 'guardian' -Values ([ordered]@{ enabled = $true })
        Set-BladeGuardState -Values @{ pausedUntil = $null; lastSource = (Get-BladePowerSource) }
        Write-BladeLog INFO 'Guardian enabled.'
        New-BladeResult -Id 'guardian' -Label $label -Status ok -Detail $detail
    }
    catch {
        Write-BladeLog ERROR "Could not enable the guardian: $(Get-BladeErrorText $_)"
        New-BladeResult -Id 'guardian' -Label $label -Status fail -Detail (Get-BladeErrorText $_)
    }
}

function Disable-BladeGuardian {
    <# .SYNOPSIS Switches the guardian off; the task stays only while the automatic switch needs it. #>
    $label = $script:BladeGuardianLabel
    if (Test-BladeSimulation) {
        return New-BladeResult -Id 'guardian' -Label $label -Status sim -Detail 'Se desactivaría'
    }
    if (-not (Test-BladeGuardianEnabled)) {
        return New-BladeResult -Id 'guardian' -Label $label -Status skip -Detail 'Ya estaba desactivado'
    }
    try {
        Set-BladeConfigOverride -Section 'guardian' -Values ([ordered]@{ enabled = $false })
        Sync-BladeGuardianTask -Wanted ([bool](Get-BladeAuto).Enabled)
        Write-BladeLog INFO 'Guardian disabled.'
        New-BladeResult -Id 'guardian' -Label $label -Status ok -Detail 'Desactivado'
    }
    catch {
        Write-BladeLog ERROR "Could not disable the guardian: $(Get-BladeErrorText $_)"
        New-BladeResult -Id 'guardian' -Label $label -Status fail -Detail (Get-BladeErrorText $_)
    }
}

function Suspend-BladeGuardian {
    <# .SYNOPSIS Pauses every correction for a while (default 60 min, at most a day). Returns one result. #>
    param([ValidateRange(1, 1440)][int]$Minutes = 60)
    $label = $script:BladeGuardianLabel
    if (-not (Test-BladeGuardianEnabled)) {
        $off = 'El guardián está desactivado'
        return New-BladeResult -Id 'guardian' -Label $label -Status skip -Detail $off
    }
    $until = (Get-Date).AddMinutes($Minutes)
    $detail = "En pausa $Minutes min, hasta las $($until.ToString('HH:mm'))"
    if (Test-BladeSimulation) {
        $plan = "Se pondría $($detail.ToLower())"
        return New-BladeResult -Id 'guardian' -Label $label -Status sim -Detail $plan
    }
    Set-BladeGuardState -Values @{ pausedUntil = $until.ToString('s') }
    Write-BladeLog INFO "Guardian paused for $Minutes min."
    New-BladeResult -Id 'guardian' -Label $label -Status ok -Detail $detail
}

function Resume-BladeGuardian {
    <# .SYNOPSIS Ends the global pause and any per-control conflict pause. Returns one result. #>
    $label = $script:BladeGuardianLabel
    $guard = (Get-BladeState)['guard']
    $hasPause = [bool]$guard['pausedUntil'] -or $guard['conflicts'].Count -gt 0
    if (-not $hasPause) {
        return New-BladeResult -Id 'guardian' -Label $label -Status skip -Detail 'No estaba en pausa'
    }
    if (Test-BladeSimulation) {
        return New-BladeResult -Id 'guardian' -Label $label -Status sim -Detail 'Se reanudaría'
    }
    # The power source is noted now so that resuming never looks like a power-source change.
    $guard['conflicts'] = [ordered]@{}
    Set-BladeGuardState -Values @{ pausedUntil = $null; lastSource = (Get-BladePowerSource) }
    Write-BladeLog INFO 'Guardian resumed.'
    New-BladeResult -Id 'guardian' -Label $label -Status ok -Detail 'Reanudado'
}

#endregion

#region Drift and the run

function Test-BladeGuardCandidate {
    <# .SYNOPSIS $true when the guardian may enforce the control: asked for, guarded, usable now. #>
    param([Parameter(Mandatory)][string]$Id, [Parameter(Mandatory)][System.Collections.IDictionary]$Intent)
    $isAsked = $Intent.Contains($Id) -and (Test-BladeControlGuarded -Id $Id)
    $isAsked -and -not (Test-BladeControl -Id $Id) -and (Test-BladeControlApplies -Id $Id)
}

function Get-BladeGuardDrift {
    <#
    .SYNOPSIS
        Read-only: one result per guarded control the user asked for. ok = in place, warn = drifted
        (Before = what the machine has, After = what was asked). A single info result when there is
        nothing to compare.
    #>
    $intent = Get-BladeIntent
    $found = $false
    foreach ($control in Get-BladeControl) {
        $id = [string]$control['Id']
        if (-not (Test-BladeGuardCandidate -Id $id -Intent $intent)) { continue }
        $current = Get-BladeControlValue -Id $id
        if ($null -eq $current) { continue }
        $found = $true
        $label = [string]$control['Label']
        $target = $intent[$id]
        $currentText = Format-BladeControlValue -Id $id -Value $current
        if (Test-BladeControlEqual -Id $id -Current $current -Target $target) {
            New-BladeResult -Id $id -Label $label -Status ok -Detail $currentText `
                -Before $current -After $target
            continue
        }
        $targetText = Format-BladeControlValue -Id $id -Value $target
        New-BladeResult -Id $id -Label $label -Status warn -Before $current -After $target `
            -Detail "Pediste $targetText · el equipo tiene $currentText"
    }
    if (-not $found) {
        New-BladeResult -Id 'guardian' -Label $script:BladeGuardianLabel -Status info `
            -Detail 'Todavía no hay nada que vigilar: aplica un perfil o cambia un ajuste con blade'
    }
}

function Test-BladeConflictPaused {
    <# .SYNOPSIS $true while a control is paused for conflicting; an expired pause is forgotten. #>
    param(
        [Parameter(Mandatory)]$Guard,
        [Parameter(Mandatory)][string]$Id,
        [Parameter(Mandatory)][datetime]$Now
    )
    $entry = $Guard['conflicts'][$Id]
    $until = if ($entry) { ConvertTo-BladeDate $entry['pausedUntil'] } else { $null }
    if (-not $until) { return $false }
    if ($until -gt $Now) { return $true }
    $Guard['conflicts'].Remove($Id)
    $false
}

function Add-BladeConflict {
    <#
    .SYNOPSIS
        Counts one timer-run correction of a control. The third inside 30 minutes pauses that control
        for 2 hours: something keeps reverting it and fighting it would only waste writes.
        Returns the pause end time, or $null when the control was not paused.
    #>
    param(
        [Parameter(Mandatory)]$Guard,
        [Parameter(Mandatory)][string]$Id,
        [Parameter(Mandatory)][datetime]$Now
    )
    $entry = $Guard['conflicts'][$Id]
    $firstAt = if ($entry) { ConvertTo-BladeDate $entry['firstAt'] } else { $null }
    $isOpen = $firstAt -and ($Now - $firstAt).TotalMinutes -le $script:BladeConflictWindowMinutes
    $count = if ($isOpen) { [int]$entry['count'] + 1 } else { 1 }
    $first = if ($isOpen) { $firstAt } else { $Now }
    $pausedUntil = $null
    if ($count -ge $script:BladeConflictCount) {
        $pausedUntil = $Now.AddMinutes($script:BladeConflictPauseMinutes)
    }
    $Guard['conflicts'][$Id] = [ordered]@{
        count = $count; firstAt = $first.ToString('s')
        pausedUntil = if ($pausedUntil) { $pausedUntil.ToString('s') } else { $null }
    }
    $pausedUntil
}

function Add-BladeCorrection {
    <# .SYNOPSIS Appends a correction to state.guard.corrections, keeping the last 20. #>
    param([Parameter(Mandatory)]$Guard, [Parameter(Mandatory)][System.Collections.IDictionary]$Entry)
    $list = [System.Collections.Generic.List[object]]::new(@($Guard['corrections']))
    $list.Add($Entry)
    $skip = [math]::Max(0, $list.Count - $script:BladeCorrectionHistory)
    $Guard['corrections'] = @($list | Select-Object -Skip $skip)
}

function Invoke-BladeGuardPass {
    <#
    .SYNOPSIS
        Re-applies, in registry order, every guarded control that drifted from what the user asked.
        Reason 'timer' corrections count towards the conflict rule; 'power' ones are the expected answer
        to Synapse and never do. Returns the write results (and a warning for each control it pauses).
    #>
    param([Parameter(Mandatory)][string]$Reason, [Parameter(Mandatory)][datetime]$Now, [switch]$Simulate)
    $guard = (Get-BladeState)['guard']
    $intent = Get-BladeIntent
    foreach ($control in Get-BladeControl) {
        $id = [string]$control['Id']
        if (-not (Test-BladeGuardCandidate -Id $id -Intent $intent)) { continue }
        if (Test-BladeConflictPaused -Guard $guard -Id $id -Now $Now) { continue }
        $current = Get-BladeControlValue -Id $id
        $target = $intent[$id]
        if ($null -eq $current) { continue }
        if (Test-BladeControlEqual -Id $id -Current $current -Target $target) { continue }

        $result = Set-BladeControlValue -Id $id -Value $target -Simulate:$Simulate
        $result
        if ($Simulate) { continue }
        if ($result.Status -in 'ok', 'warn') {
            $entry = [ordered]@{
                at = $Now.ToString('s'); id = $id; from = $current; to = $target; reason = $Reason
            }
            Add-BladeCorrection -Guard $guard -Entry $entry
        }
        if ($Reason -ne 'timer') { continue }
        $pausedUntil = Add-BladeConflict -Guard $guard -Id $id -Now $Now
        if ($pausedUntil) {
            $until = $pausedUntil.ToString('s')
            Write-BladeLog WARN "Guardian: '$id' paused until $until (something keeps reverting it)."
            $why = 'Algo la devuelve una y otra vez: se deja en paz hasta las ' +
                $pausedUntil.ToString('HH:mm')
            New-BladeResult -Id $id -Label ([string]$control['Label']) -Status warn -Detail $why
        }
    }
}

function Invoke-BladeAutoProfile {
    <# .SYNOPSIS Applies the profile configured for a power source ('ac' or 'battery'). #>
    param([Parameter(Mandatory)][string]$Source, [switch]$Simulate)
    $auto = (Get-BladeConfig)['auto']
    $id = if ($Source -eq 'battery') { [string]$auto['onBattery'] } else { [string]$auto['onAC'] }
    Write-BladeLog INFO "Automatic switch: power source $Source -> profile '$id'."
    try { Invoke-BladeProfile -Id $id -Simulate:$Simulate }
    catch {
        New-BladeResult -Id 'auto' -Label 'Cambio automático' -Status fail -Detail (Get-BladeErrorText $_)
    }
}

function Invoke-BladeGuardian {
    <#
    .SYNOPSIS
        One guardian run (what the scheduled task executes). Paused: a single info result and nothing
        else. Otherwise: when the power source changed since the last run and the automatic switch is on,
        apply that source's profile; then, when the guardian is on, correct what drifted. Returns results.
    .PARAMETER Source
        Power source to assume ('ac' or 'battery') instead of reading Windows; used by tests.
    .PARAMETER Now
        Clock to use instead of the current time; used by tests.
    #>
    param(
        [switch]$Simulate,
        [ValidateSet('ac', 'battery')][string]$Source,
        [datetime]$Now = (Get-Date)
    )
    $label = $script:BladeGuardianLabel
    if (Test-BladeSimulation) { $Simulate = $true }
    $isGuardianOn = Test-BladeGuardianEnabled
    $isAutoOn = [bool](Get-BladeAuto).Enabled
    if (-not $isGuardianOn -and -not $isAutoOn) {
        return New-BladeResult -Id 'guardian' -Label $label -Status info -Detail 'Desactivado'
    }
    $guard = (Get-BladeState)['guard']
    $pausedUntil = ConvertTo-BladeDate $guard['pausedUntil']
    if ($pausedUntil -and $pausedUntil -gt $Now) {
        $paused = "En pausa hasta las $($pausedUntil.ToString('HH:mm'))"
        return New-BladeResult -Id 'guardian' -Label $label -Status info -Detail $paused
    }

    if (-not $Source) { $Source = Get-BladePowerSource }
    $previous = $guard['lastSource']
    $reason = if ($previous -and "$previous" -ne $Source) { 'power' } else { 'timer' }
    $results = [System.Collections.Generic.List[object]]::new()
    if ($reason -eq 'power' -and $isAutoOn) {
        $applied = @(Invoke-BladeAutoProfile -Source $Source -Simulate:$Simulate)
        foreach ($result in $applied) { $results.Add($result) }
    }
    if ($isGuardianOn) {
        foreach ($result in @(Invoke-BladeGuardPass -Reason $reason -Now $Now -Simulate:$Simulate)) {
            $results.Add($result)
        }
    }

    if (-not $Simulate) {
        $guard['lastRun'] = $Now.ToString('s')
        $guard['lastSource'] = $Source
        Save-BladeState
        $changed = @($results | Where-Object { $_.Status -in 'ok', 'warn' }).Count
        if ($results.Count -gt 0) {
            Write-BladeLog INFO "Guardian run ($reason, $Source): $changed change(s)."
        }
    }
    if ($results.Count -eq 0) {
        $inPlace = New-BladeResult -Id 'guardian' -Label $label -Status ok -Detail 'Todo está en su sitio'
        $results.Add($inPlace)
    }
    $results.ToArray()
}

#endregion

#region Automatic switch

function Get-BladeAuto {
    <# .SYNOPSIS State of the automatic profile switch: Enabled (from config), OnAC, OnBattery, TaskName. #>
    $auto = Get-BladeConfigSection -Name 'auto'
    [pscustomobject]@{
        Enabled   = [bool]($auto.Contains('enabled') -and $auto['enabled'])
        OnAC      = [string]$auto['onAC']
        OnBattery = [string]$auto['onBattery']
        TaskName  = $script:BladeTaskName
    }
}

function Set-BladeAutoProfile {
    <#
    .SYNOPSIS
        Saves which profile the automatic switch applies on AC and on battery. It only writes
        the configuration: the scheduled task is not created, changed or removed. Returns a result.
    #>
    param([string]$OnAC, [string]$OnBattery)
    $label = 'Perfiles del cambio automático'
    try {
        $auto = Get-BladeAuto
        $acProfile = Get-BladeProfile -Id $(if ($OnAC) { $OnAC } else { $auto.OnAC })
        $batteryProfile = Get-BladeProfile -Id $(if ($OnBattery) { $OnBattery } else { $auto.OnBattery })
        $detail = "Con corriente → $($acProfile.Name) · con batería → $($batteryProfile.Name)"
        if (Test-BladeSimulation) {
            return New-BladeResult -Id 'auto' -Label $label -Status sim -Detail "Se guardaría: $detail"
        }
        # Set-BladeConfigOverride writes the file before touching memory, so a failed save changes nothing.
        $chosen = [ordered]@{ onAC = $acProfile.Id; onBattery = $batteryProfile.Id }
        Set-BladeConfigOverride -Section 'auto' -Values $chosen
        Write-BladeLog INFO "Automatic profiles saved: AC '$($chosen.onAC)', battery '$($chosen.onBattery)'."
        New-BladeResult -Id 'auto' -Label $label -Status ok -Detail $detail
    }
    catch { New-BladeResult -Id 'auto' -Label $label -Status fail -Detail (Get-BladeErrorText $_) }
}

function Enable-BladeAuto {
    <# .SYNOPSIS Chooses the profiles for AC and battery, switches the automatic switch on, syncs the task. #>
    param([string]$OnAC, [string]$OnBattery)
    $label = 'Cambio automático'
    $saved = Set-BladeAutoProfile -OnAC $OnAC -OnBattery $OnBattery
    if ($saved.Status -eq 'fail') {
        return New-BladeResult -Id 'auto' -Label $label -Status fail -Detail $saved.Detail
    }
    if (Test-BladeSimulation) {
        $plan = $saved.Detail -replace '^Se guardaría', 'Se activaría'
        return New-BladeResult -Id 'auto' -Label $label -Status sim -Detail $plan
    }
    try {
        Sync-BladeGuardianTask -Wanted $true
        Set-BladeConfigOverride -Section 'auto' -Values ([ordered]@{ enabled = $true })
        Set-BladeGuardState -Values @{ lastSource = (Get-BladePowerSource) }
        Write-BladeLog INFO "Automatic switch enabled: $($saved.Detail)"
        New-BladeResult -Id 'auto' -Label $label -Status ok -Detail $saved.Detail
    }
    catch {
        Write-BladeLog ERROR "Could not enable the automatic switch: $(Get-BladeErrorText $_)"
        New-BladeResult -Id 'auto' -Label $label -Status fail -Detail (Get-BladeErrorText $_)
    }
}

function Disable-BladeAuto {
    <# .SYNOPSIS Switches the automatic switch off; the task stays only while the guardian needs it. #>
    $label = 'Cambio automático'
    if (Test-BladeSimulation) {
        return New-BladeResult -Id 'auto' -Label $label -Status sim -Detail 'Se desactivaría'
    }
    if (-not (Get-BladeAuto).Enabled) {
        return New-BladeResult -Id 'auto' -Label $label -Status skip -Detail 'Ya estaba desactivado'
    }
    try {
        Set-BladeConfigOverride -Section 'auto' -Values ([ordered]@{ enabled = $false })
        Sync-BladeGuardianTask -Wanted (Test-BladeGuardianEnabled)
        Write-BladeLog INFO 'Automatic switch disabled.'
        New-BladeResult -Id 'auto' -Label $label -Status ok -Detail 'Desactivado'
    }
    catch {
        Write-BladeLog ERROR "Could not disable the automatic switch: $(Get-BladeErrorText $_)"
        New-BladeResult -Id 'auto' -Label $label -Status fail -Detail (Get-BladeErrorText $_)
    }
}

#endregion
