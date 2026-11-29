#requires -Version 7.0
# Blade.Razer.ps1 — the laptop's embedded controller (EC), spoken to directly over
# USB HID feature reports: performance mode, CPU/GPU power levels, fans and the
# battery charge limit. This is the same wire protocol Razer Synapse uses, as
# documented by the open-source razer-ctl, razer-laptop-control and librazerblade
# projects; Synapse does not need to be running.
#
# Packet (90 bytes): status, transaction id, remaining(2), protocol, data size,
# command class, command id, 80 argument bytes, checksum (XOR of bytes 2..87), 0.
# Command ids with bit 7 set are reads. Every write below is followed by a read-back
# in Set-BladeControlValue, so an order the controller ignores is reported as a
# failure rather than assumed to have worked.
#
# Verified by reading on this model (Blade 14 2021, USB 1532:0270): mode, fan
# setpoint, fan tachometer, CPU/GPU level, max-fan flag and charge-limit register
# all answer. If Synapse is open it may re-impose its own mode and fan settings.

Set-StrictMode -Version Latest

$script:BladeEc = @{ Checked = $false; Path = $null; ProductId = 0; Error = $null }
$script:BladeEcTransaction = 0x1F
# While Synapse streams keyboard lighting over the same channel, only about one request in four
# gets its own reply back (measured on this machine), so 30 immediate attempts make a miss a
# one-in-several-thousand event.
$script:BladeEcAttempts = 30
$script:BladeEcModeNames = [ordered]@{ balanced = 0; custom = 4 }
$script:BladeEcModeLabels = @{
    0 = 'Equilibrado'; 1 = 'Juego'; 2 = 'Creador'; 4 = 'Personalizado'; 5 = 'Silencioso'; 6 = 'Batería'; 7 = 'Hyperboost'
}
$script:BladeEcCpuLevels = [ordered]@{ low = 0; medium = 1; high = 2; boost = 3 }
$script:BladeEcGpuLevels = [ordered]@{ low = 0; medium = 1; high = 2 }

#region Transport

function Get-BladeEcDevice {
    <# .SYNOPSIS Locates the EC control interface: the Razer HID collection with a 91-byte feature report. #>
    if (-not $script:BladeEc.Checked) {
        $script:BladeEc.Checked = $true
        try {
            $device = [Blade.Native.Hid]::Enumerate(0x1532) |
                Where-Object { $_.FeatureLength -eq 91 } |
                Select-Object -First 1
            if ($device) {
                $script:BladeEc.Path = $device.Path
                $script:BladeEc.ProductId = [int]$device.ProductId
            }
            else { $script:BladeEc.Error = 'no se encontró el controlador integrado Razer (¿es un portátil Razer Blade?)' }
        }
        catch { $script:BladeEc.Error = "no se pudo enumerar el hardware Razer: $(Get-BladeErrorText $_)" }
    }
    $script:BladeEc
}

function Test-BladeEc {
    <# .SYNOPSIS $null when the EC is reachable, otherwise the reason. #>
    (Get-BladeEcDevice).Error
}

function Test-BladeEcReply {
    <#
    .SYNOPSIS
        $true when a reply packet answers the request that was sent: same transaction id, class
        and command id (class only with -AnyCommandId). A read that sent two or more argument bytes
        must also echo the second one (zone or cluster).
    #>
    param(
        [Parameter(Mandatory)][byte[]]$Reply,
        [Parameter(Mandatory)][byte]$Class,
        [Parameter(Mandatory)][byte]$Command,
        [Parameter(Mandatory)][byte[]]$Data,
        [switch]$AnyCommandId
    )
    $isRead = ($Command -band 0x80) -ne 0
    $mustEchoZone = $isRead -and $Data.Length -ge 2
    $isSameRequest = $Reply[1] -eq $script:BladeEcTransaction -and
        $Reply[6] -eq $Class -and
        ($AnyCommandId -or $Reply[7] -eq $Command)
    # Synapse polls the same registers for the other zone, so a matching class and command is not enough.
    $isSameZone = -not $mustEchoZone -or $Reply[9] -eq $Data[1]
    $isSameRequest -and $isSameZone
}

function Invoke-BladeEc {
    <#
    .SYNOPSIS
        Sends one command and returns the 80 argument bytes of the reply.
        Retries when the EC is busy or when the reply belongs to someone else's request
        (Synapse talks to the same controller). Throws on rejection.
    .PARAMETER AnyCommandId
        Accept a reply whose command id differs from the one sent (matched by class only).
    #>
    param(
        [Parameter(Mandatory)][byte]$Class,
        [Parameter(Mandatory)][byte]$Command,
        [Parameter(Mandatory)][byte[]]$Data,
        [switch]$AnyCommandId
    )
    $device = Get-BladeEcDevice
    if (-not $device.Path) { throw $device.Error }

    $packet = [byte[]]::new(90)
    $packet[1] = $script:BladeEcTransaction
    $packet[5] = [byte]$Data.Length
    $packet[6] = $Class
    $packet[7] = $Command
    [Array]::Copy($Data, 0, $packet, 8, $Data.Length)
    $checksum = 0
    for ($i = 2; $i -lt 88; $i++) { $checksum = $checksum -bxor $packet[$i] }
    $packet[88] = [byte]$checksum

    # The EC keeps one reply buffer for every client. Reading it at once and retrying at once
    # is what works when Synapse is talking too: any pause only gives its next packet time to
    # overwrite our reply. The read is delayed only after the EC itself answered "not ready".
    $problem = 'sin respuesta'
    $readDelayMs = 0
    for ($attempt = 1; $attempt -le $script:BladeEcAttempts; $attempt++) {
        $reply = [Blade.Native.Hid]::FeatureExchange($device.Path, $packet, 91, $readDelayMs)
        $isMine = Test-BladeEcReply -Reply $reply -Class $Class -Command $Command -Data $Data `
            -AnyCommandId:$AnyCommandId
        if (-not $isMine) {
            $problem = 'las respuestas eran de otro programa (Razer Synapse está usando el controlador a la vez)'
            continue
        }
        switch ([int]$reply[0]) {
            2 { return , ([byte[]]$reply[8..87]) }
            3 { throw 'El controlador integrado rechazó la orden.' }
            5 { throw 'El controlador integrado no admite esta orden en este modelo.' }
            1 { $problem = 'el controlador estaba ocupado' }
            default { $problem = "estado inesperado $($reply[0])" }
        }
        $readDelayMs = [math]::Min($readDelayMs + 2, 10)
    }
    throw "El controlador integrado no respondió bien tras $script:BladeEcAttempts intentos: $problem."
}

#endregion

#region EC commands

function Get-BladeEcPerformance {
    <# .SYNOPSIS @{ Mode (raw byte); FanManual (bool) } of a zone (1 or 2). #>
    param([ValidateSet(1, 2)][int]$Zone = 1)
    $reply = Invoke-BladeEc -Class 0x0D -Command 0x82 -Data @(0, $Zone, 0, 0)
    @{ Mode = [int]$reply[2]; FanManual = ($reply[3] -eq 1) }
}

function Set-BladeEcPerformance {
    <# .SYNOPSIS Sets the performance mode and the auto/manual fan flag on both zones. #>
    param([Parameter(Mandatory)][int]$Mode, [bool]$FanManual)
    foreach ($zone in 1, 2) {
        Invoke-BladeEc -Class 0x0D -Command 0x02 -Data @(1, $zone, $Mode, [int]$FanManual) | Out-Null
    }
}

function Get-BladeEcFanSetpoint {
    param([ValidateSet(1, 2)][int]$Zone = 1)
    [int](Invoke-BladeEc -Class 0x0D -Command 0x81 -Data @(0, $Zone, 0))[2] * 100
}

function Set-BladeEcFanSetpoint {
    <# .SYNOPSIS Manual fan target for both fans (the EC takes hundreds of RPM). #>
    param([Parameter(Mandatory)][int]$Rpm)
    foreach ($zone in 1, 2) {
        Invoke-BladeEc -Class 0x0D -Command 0x01 -Data @(1, $zone, [int][math]::Round($Rpm / 100)) | Out-Null
    }
}

function Get-BladeFanRpm {
    <# .SYNOPSIS Measured speed of both fans as @(rpm1, rpm2), or $null when unreadable. #>
    if (Test-BladeEc) { return $null }
    try {
        @(foreach ($zone in 1, 2) {
            [int](Invoke-BladeEc -Class 0x0D -Command 0x88 -Data @(0, $zone, 0))[2] * 100
        })
    }
    catch { $null }
}

function Test-BladeFanSpeed {
    <#
    .SYNOPSIS
        $true when both measured fan speeds match a manual target: within 500 rpm of it, or,
        with -AtLeast (used for "max"), no more than 700 rpm below it. Fans never sit exactly
        on the setpoint: this machine reads 5100-5400 rpm for a 5400 setpoint.
    #>
    param([Parameter(Mandatory)][int]$Rpm, [switch]$AtLeast)
    $measured = Get-BladeFanRpm
    if (-not $measured) { return $false }
    foreach ($speed in $measured) {
        if ($AtLeast) { if ($speed -lt $Rpm - 700) { return $false } }
        elseif ([math]::Abs($speed - $Rpm) -gt 500) { return $false }
    }
    $true
}

function Wait-BladeFanSpeed {
    <# .SYNOPSIS Polls the tachometer until the fans reach the target or the timeout passes. Returns $true if they did. #>
    param([Parameter(Mandatory)][int]$Rpm, [switch]$AtLeast, [int]$TimeoutSeconds = 10)
    $deadline = (Get-Date).AddSeconds($TimeoutSeconds)
    do {
        if (Test-BladeFanSpeed -Rpm $Rpm -AtLeast:$AtLeast) { return $true }
        Start-Sleep -Milliseconds 1000
    } while ((Get-Date) -lt $deadline)
    $false
}

function Get-BladeEcLevel {
    param([ValidateSet(1, 2)][int]$Cluster)
    [int](Invoke-BladeEc -Class 0x0D -Command 0x87 -Data @(0, $Cluster, 0))[2]
}

function Set-BladeEcLevel {
    param([ValidateSet(1, 2)][int]$Cluster, [Parameter(Mandatory)][int]$Level)
    Invoke-BladeEc -Class 0x0D -Command 0x07 -Data @(1, $Cluster, $Level) | Out-Null
}

function Get-BladeEcMaxFan {
    <# .SYNOPSIS $true when the EC's own "fans at maximum" override is on. #>
    (Invoke-BladeEc -Class 0x07 -Command 0x8F -Data @(0))[0] -eq 2
}

function Set-BladeEcMaxFan {
    param([Parameter(Mandatory)][bool]$Enabled)
    $value = if ($Enabled) { 2 } else { 0 }
    Invoke-BladeEc -Class 0x07 -Command 0x0F -Data @($value) | Out-Null
}

function Test-BladeEcMaxFan {
    <# .SYNOPSIS $true when the max-fan override is on; $false when it is off or the register cannot be read. #>
    try { Get-BladeEcMaxFan }
    catch {
        # A model without the override has nothing to clear, so "cannot read" is treated as "off".
        $false
    }
}

function Get-BladeEcChargeRegister {
    <# .SYNOPSIS Raw battery-optimizer byte: bit 7 = enabled, bits 0-6 = charge limit in percent. #>
    # The battery-optimizer replies are matched by class only: they do not echo the command id.
    [int](Invoke-BladeEc -Class 0x07 -Command 0x92 -Data @(0) -AnyCommandId)[0]
}

function Get-BladeEcSummary {
    <# .SYNOPSIS Raw EC state for diagnostics. Each field is $null if its read failed. #>
    $read = { param([scriptblock]$Action) try { & $Action } catch { $null } }
    $performance = & $read { Get-BladeEcPerformance -Zone 1 }
    [pscustomobject]@{
        ProductId   = '0x{0:x4}' -f (Get-BladeEcDevice).ProductId
        Mode        = if ($performance) { $performance.Mode } else { $null }
        FanManual   = if ($performance) { $performance.FanManual } else { $null }
        SetpointRpm = & $read { Get-BladeEcFanSetpoint -Zone 1 }
        FanRpm      = Get-BladeFanRpm
        CpuLevel    = & $read { Get-BladeEcLevel -Cluster 1 }
        GpuLevel    = & $read { Get-BladeEcLevel -Cluster 2 }
        MaxFan      = & $read { Get-BladeEcMaxFan }
        ChargeByte  = & $read { Get-BladeEcChargeRegister }
    }
}

function Get-BladeEcModeLabel {
    param([int]$Mode)
    if ($script:BladeEcModeLabels.ContainsKey($Mode)) { return $script:BladeEcModeLabels[$Mode] }
    "Modo $Mode"
}

function Get-BladeSynapseProcess {
    <# .SYNOPSIS The RazerAppEngine processes of this user's session (Synapse starts hidden at logon). #>
    $sessionId = (Get-Process -Id $PID).SessionId
    @(Get-Process -Name RazerAppEngine -ErrorAction SilentlyContinue | Where-Object SessionId -eq $sessionId)
}

function Test-BladeSynapseRunning {
    <# .SYNOPSIS $true while Razer Synapse's engine process is running. #>
    [bool](Get-BladeSynapseProcess)
}

function Get-BladeSynapse {
    <#
    .SYNOPSIS
        Running: any RazerAppEngine of this session (true almost always: closing the window does not
        stop it). WindowOpen: one of them has a main window. Synapse keeps one performance mode for
        AC and another for battery and re-applies it on every power-source change.
    #>
    $processes = @(Get-BladeSynapseProcess)
    $windows = @($processes | Where-Object { $_.MainWindowHandle -ne 0 })
    [pscustomobject]@{ Running = $processes.Count -gt 0; WindowOpen = $windows.Count -gt 0 }
}

function Stop-BladeSynapse {
    <#
    .SYNOPSIS
        Stops the current user's RazerAppEngine processes, which ends Synapse's re-application of its
        own mode until the next logon. Never touches services, the autostart entry or Synapse's files;
        keyboard lighting effects stop with it. Returns one result (ok / skip / sim / fail).
    #>
    $label = 'Razer Synapse'
    $processes = @(Get-BladeSynapseProcess)
    if ($processes.Count -eq 0) {
        return New-BladeResult -Id 'synapse' -Label $label -Status skip -Detail 'No estaba abierto'
    }
    if (Test-BladeSimulation) {
        $plan = 'Se cerraría hasta el próximo inicio de sesión'
        return New-BladeResult -Id 'synapse' -Label $label -Status sim -Detail $plan
    }
    try {
        foreach ($process in $processes) { Stop-Process -Id $process.Id -Force -ErrorAction Stop }
        Write-BladeLog INFO "Synapse stopped ($($processes.Count) process(es))."
        $done = 'Cerrado hasta el próximo inicio de sesión'
        New-BladeResult -Id 'synapse' -Label $label -Status ok -Detail $done
    }
    catch {
        Write-BladeLog WARN "Could not stop Synapse: $(Get-BladeErrorText $_)"
        New-BladeResult -Id 'synapse' -Label $label -Status fail -Detail (Get-BladeErrorText $_)
    }
}

function Set-BladeFanIntent {
    <#
    .SYNOPSIS
        Remembers what blade last asked of the fans ('auto', 'max' or an rpm) in state.json.
        The fan Get uses it only as a fallback, for firmware that does not report the manual flag.
    #>
    param([Parameter(Mandatory)]$Intent)
    (Get-BladeState)['fanIntent'] = $Intent
    Save-BladeState
}

function Assert-BladeCustomMode {
    <# .SYNOPSIS Throws unless the EC is in Razer's custom mode, where the CPU/GPU levels have effect. #>
    param([Parameter(Mandatory)][string]$Subject)
    if ((Get-BladeEcPerformance -Zone 1).Mode -ne $script:BladeEcModeNames['custom']) {
        throw "$Subject solo se aplica con el modo Razer en «Personalizado»."
    }
}

#endregion

#region Controls

Register-BladeControl @{
    Id      = 'razerMode'
    Label   = 'Modo de rendimiento Razer'
    Group   = 'razer'
    Kind    = 'choice'
    Note    = 'Equivale al modo de Synapse. Al cambiarlo los ventiladores vuelven a automático. Con Synapse abierto, este puede volver a imponer el suyo.'
    Choices = @(
        @{ Value = 'balanced'; Label = 'Equilibrado';   Hint = 'Razer reparte la potencia; admite ventilador manual' }
        @{ Value = 'custom';   Label = 'Personalizado'; Hint = 'Tú eliges el nivel de CPU y de GPU' }
    )
    Test    = { Test-BladeEc }
    Get     = { Get-BladeNameOfValue $script:BladeEcModeNames (Get-BladeEcPerformance -Zone 1).Mode }
    Set     = {
        param($Value)
        # The max-fan override only exists in custom mode; clear it before leaving.
        try { if (Test-BladeEcMaxFan) { Set-BladeEcMaxFan -Enabled $false } }
        catch { Write-BladeLog WARN "Could not clear the max-fan override: $(Get-BladeErrorText $_)" }
        Set-BladeEcPerformance -Mode $script:BladeEcModeNames[$Value] -FanManual $false
        # The mode change hands the fans back to the EC, so a manual intent is now stale.
        Set-BladeFanIntent 'auto'
    }
    Format  = {
        param($Value)
        if ("$Value" -match '^unknown:(\d+)$') { return Get-BladeEcModeLabel ([int]$Matches[1]) }
        Get-BladeEcModeLabel $script:BladeEcModeNames["$Value"]
    }
}

Register-BladeControl @{
    Id       = 'razerCpuLevel'
    Label    = 'Nivel de CPU (Razer)'
    Group    = 'razer'
    Kind     = 'choice'
    Note     = 'Límite de potencia de la CPU. Solo actúa con el modo Razer en «Personalizado».'
    OnlyWhen = @{ Control = 'razerMode'; Value = 'custom' }
    Choices  = @(
        @{ Value = 'boost';  Label = 'Boost'; Hint = 'Máxima potencia de CPU' }
        @{ Value = 'high';   Label = 'Alto';  Hint = '' }
        @{ Value = 'medium'; Label = 'Medio'; Hint = '' }
        @{ Value = 'low';    Label = 'Bajo';  Hint = 'Menos calor y consumo' }
    )
    Test     = { Test-BladeEc }
    Get      = { Get-BladeNameOfValue $script:BladeEcCpuLevels (Get-BladeEcLevel -Cluster 1) }
    Set      = {
        param($Value)
        Assert-BladeCustomMode -Subject 'El nivel de CPU'
        try { Set-BladeEcLevel -Cluster 1 -Level $script:BladeEcCpuLevels[$Value] }
        catch {
            if ($Value -ne 'boost') { throw }
            # Some Blades have no "Boost" step; fall back to the highest one they accept.
            Set-BladeEcLevel -Cluster 1 -Level $script:BladeEcCpuLevels['high']
            return @{ Accept = 'high'; Note = 'este modelo no admite «Boost»; se aplicó «Alto»' }
        }
    }
}

Register-BladeControl @{
    Id       = 'razerGpuLevel'
    Label    = 'Nivel de GPU (Razer)'
    Group    = 'razer'
    Kind     = 'choice'
    Note     = 'Límite de potencia de la GPU dedicada. Solo actúa con el modo Razer en «Personalizado».'
    OnlyWhen = @{ Control = 'razerMode'; Value = 'custom' }
    Choices  = @(
        @{ Value = 'high';   Label = 'Alto';  Hint = 'Máxima potencia de GPU' }
        @{ Value = 'medium'; Label = 'Medio'; Hint = '' }
        @{ Value = 'low';    Label = 'Bajo';  Hint = 'Menos calor y consumo' }
    )
    Test     = { Test-BladeEc }
    Get      = { Get-BladeNameOfValue $script:BladeEcGpuLevels (Get-BladeEcLevel -Cluster 2) }
    Set      = {
        param($Value)
        Assert-BladeCustomMode -Subject 'El nivel de GPU'
        Set-BladeEcLevel -Cluster 2 -Level $script:BladeEcGpuLevels[$Value]
    }
}

function Get-BladeFanLimit {
    <# .SYNOPSIS Manual fan range from config, clamped to sane bounds so a typo cannot ask the EC for nonsense. #>
    $razer = (Get-BladeConfig)['razer']
    $min = 3500
    $max = 5400
    if ($razer -is [System.Collections.IDictionary]) {
        $parsed = 0
        if ([int]::TryParse("$($razer['fanMinRpm'])", [ref]$parsed)) { $min = $parsed }
        if ([int]::TryParse("$($razer['fanMaxRpm'])", [ref]$parsed)) { $max = $parsed }
    }
    $min = [math]::Max(2000, [math]::Min(5000, $min))
    $max = [math]::Max($min, [math]::Min(5500, $max))
    @{ Min = $min; Max = $max }
}

function Undo-BladeFanChange {
    <#
    .SYNOPSIS
        Puts the EC's fan state back after a failed manual attempt: the manual flag goes back to
        automatic and the max-fan override back on when it was on. The override is not touched
        otherwise: a model without that register cannot be written. A failure here is logged, not
        thrown, because the caller is already reporting the original failure.
    #>
    param([Parameter(Mandatory)][int]$Mode, [Parameter(Mandatory)][bool]$MaxFanWasOn)
    try {
        Set-BladeEcPerformance -Mode $Mode -FanManual $false
        if ($MaxFanWasOn) { Set-BladeEcMaxFan -Enabled $true }
    }
    catch { Write-BladeLog WARN "Could not roll back the fan change: $(Get-BladeErrorText $_)" }
}

Register-BladeControl @{
    Id       = 'fan'
    Label    = 'Ventiladores'
    Group    = 'razer'
    Kind     = 'mixed'
    Min      = (Get-BladeFanLimit).Min
    Max      = (Get-BladeFanLimit).Max
    Step     = 100
    Unit     = 'rpm'
    SettleMs = 150
    Note     = 'Automático deja decidir a Razer. Manual fija las rpm de ambos ventiladores; «Máximo» los pone a tope.'
    Choices  = @(
        @{ Value = 'auto'; Label = 'Automático'; Hint = 'Según temperatura' }
        @{ Value = 'max';  Label = 'Máximo';     Hint = 'Refrigeración a tope, más ruido' }
    )
    # Fans are always (re)written: the read-back of the manual flag is the check, and a stale
    # reading must never make blade skip a write.
    AlwaysWrite = $true
    Test     = { Test-BladeEc }
    Get      = {
        if (Test-BladeEcMaxFan) { return 'max' }
        $limit = Get-BladeFanLimit
        if ((Get-BladeEcPerformance -Zone 1).FanManual) {
            $rpm = Get-BladeEcFanSetpoint -Zone 1
            if ($rpm -ge $limit.Max) { return 'max' } else { return $rpm }
        }
        # Fallback for firmware that does not report the manual flag (this Blade 14 2021 does).
        # If blade asked for a manual speed and the setpoint still holds it and the tachometer
        # agrees, report that speed instead of 'auto'.
        $intent = (Get-BladeState)['fanIntent']
        if (-not $intent -or "$intent" -eq 'auto') { return 'auto' }
        $isMaxIntent = "$intent" -eq 'max'
        $intentRpm = if ($isMaxIntent) { $limit.Max } else { [int]$intent }
        if ((Get-BladeEcFanSetpoint -Zone 1) -eq $intentRpm) {
            if (Test-BladeFanSpeed -Rpm $intentRpm -AtLeast:$isMaxIntent) {
                if ($isMaxIntent) { return 'max' } else { return $intentRpm }
            }
        }
        'auto'
    }
    Resolve  = {
        param($Value)
        if ("$Value" -in 'auto', 'max') { return "$Value" }
        $limit = Get-BladeFanLimit
        $rpm = 0
        if (-not [int]::TryParse("$Value", [ref]$rpm) -or $rpm -lt $limit.Min -or $rpm -gt $limit.Max) {
            throw "Valor de ventilador no válido '$Value' (auto, max o $($limit.Min)–$($limit.Max) rpm)."
        }
        $rpm = [int]([math]::Round($rpm / 100.0) * 100)
        if ($rpm -ge $limit.Max) { 'max' } else { $rpm }
    }
    Set      = {
        param($Value)
        $mode = (Get-BladeEcPerformance -Zone 1).Mode
        $maxFanWasOn = Test-BladeEcMaxFan

        if ($Value -eq 'auto') {
            if ($maxFanWasOn) { Set-BladeEcMaxFan -Enabled $false }
            Set-BladeEcPerformance -Mode $mode -FanManual $false
            Set-BladeFanIntent 'auto'
            return
        }

        $isMax = $Value -eq 'max'
        $rpm = if ($isMax) { (Get-BladeFanLimit).Max } else { [int]$Value }

        # Route 1: manual flag + setpoint (what Synapse sends). Success is what reads back;
        # if the controller does not confirm the flag, the tachometer is the fallback judge.
        try {
            if ($maxFanWasOn) { Set-BladeEcMaxFan -Enabled $false }
            Set-BladeEcPerformance -Mode $mode -FanManual $true
            Set-BladeEcFanSetpoint -Rpm $rpm
            if ((Get-BladeEcPerformance -Zone 1).FanManual) {
                Set-BladeFanIntent $Value
                return
            }
            if (Wait-BladeFanSpeed -Rpm $rpm -AtLeast:$isMax) {
                Set-BladeFanIntent $Value
                $measured = (Get-BladeFanRpm) -join ' / '
                return @{ Verified = $true; Note = "confirmado con el tacómetro ($measured rpm)" }
            }
        }
        catch { Write-BladeLog WARN "Manual fan: $(Get-BladeErrorText $_)" }

        # Route 2 (only for "max"): the EC's own max-fan override, which newer Blades use in custom mode.
        if ($isMax) {
            try {
                Set-BladeEcMaxFan -Enabled $true
                if (Get-BladeEcMaxFan) {
                    Set-BladeFanIntent 'max'
                    return 'modo «ventiladores al máximo» del controlador'
                }
            }
            catch { Write-BladeLog WARN "Fan max-fan route: $(Get-BladeErrorText $_)" }
        }
        Undo-BladeFanChange -Mode $mode -MaxFanWasOn $maxFanWasOn
        $modeLabel = Get-BladeEcModeLabel $mode
        $measured = (Get-BladeFanRpm) -join ' / '
        throw "El controlador no confirmó el ventilador manual en modo Razer «$modeLabel» (ventiladores a $measured rpm). Prueba con el modo Razer en «Equilibrado»."
    }
    Format   = {
        param($Value)
        switch ("$Value") {
            'auto'  { 'Automático' }
            'max'   { "Máximo ($((Get-BladeFanLimit).Max) rpm)" }
            default { "Manual $Value rpm" }
        }
    }
}

Register-BladeControl @{
    Id           = 'chargeLimit'
    Guard        = $false
    Label        = 'Límite de carga de batería'
    Group        = 'battery'
    Kind         = 'choice'
    Experimental = $true
    Note         = 'Optimizador de salud de batería de Razer: deja de cargar al porcentaje elegido, lo que alarga la vida de la batería si el equipo vive enchufado. Sin confirmar en el Blade 14 2021: blade lo comprueba leyendo el valor después de escribirlo.'
    Choices      = @(
        @{ Value = 'off'; Label = 'Sin límite (100 %)'; Hint = 'Carga completa' }
        foreach ($percent in 80, 75, 70, 65, 60, 55, 50) {
            $hint = if ($percent -eq 80) { 'Recomendado si pasa mucho tiempo enchufado' } else { '' }
            @{ Value = $percent; Label = "Cargar hasta $percent %"; Hint = $hint }
        }
    )
    Test         = { Test-BladeEc }
    Get          = {
        $raw = Get-BladeEcChargeRegister
        if ($raw -band 0x80) { $raw -band 0x7F } else { 'off' }
    }
    Set          = {
        param($Value)
        $raw = if ("$Value" -eq 'off') {
            $threshold = (Get-BladeEcChargeRegister) -band 0x7F
            if ($threshold -lt 50 -or $threshold -gt 80) { 80 } else { $threshold }
        }
        else { 0x80 -bor [int]$Value }
        # Same as the read above: the battery-optimizer reply does not echo the command id.
        Invoke-BladeEc -Class 0x07 -Command 0x12 -Data @($raw) -AnyCommandId | Out-Null
    }
    Format       = {
        param($Value)
        if ("$Value" -eq 'off') { return 'Sin límite (100 %)' }
        "Hasta $Value %"
    }
}

#endregion
