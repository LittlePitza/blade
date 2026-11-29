#requires -Version 7.0
# Blade.Windows.ps1 — everything Windows itself controls: power mode, processor
# policy, energy saver, display refresh rate, brightness, battery and machine info.
#
# Why these knobs: on this machine the power-mode overlays (efficiency / balanced /
# performance) already carry the EPP, core-parking and minimum-frequency values, but
# they do NOT define the turbo policy, so "processor boost mode" in the base plan is
# the one processor setting that stays effective under every overlay.

Set-StrictMode -Version Latest

$script:BladePower = @{
    BalancedPlan   = [guid]'381b4222-f694-41f0-9685-ff5bb260df2e'
    SubProcessor   = [guid]'54533251-82be-4824-96c1-47b60b740d00'
    BoostMode      = [guid]'be337238-0d82-4146-a960-4f3749d470c7'
    CoolingPolicy  = [guid]'94d3a615-a899-4ac5-ae2b-e4d8f634367f'
    SubEnergySaver = [guid]'de830923-a562-41af-a086-e3a2c6bad2da'
    SaverThreshold = [guid]'e69653ca-cf7f-4f05-aa73-cb833fa90ad4'
    Overlays       = [ordered]@{
        efficiency  = [guid]'961cc777-2547-4f9d-8174-7d86181b8a7a'
        balanced    = [guid]::Empty
        performance = [guid]'ded574b5-45a0-4f42-8737-46345c09c238'
    }
    BoostValues    = [ordered]@{
        disabled = 0; enabled = 1; aggressive = 2; efficient = 3; efficientAggressive = 4
    }
    CoolingValues  = [ordered]@{ passive = 0; active = 1 }
}

function Test-BladeOnBattery {
    <# .SYNOPSIS $true when running from the battery. #>
    [Blade.Native.Power]::GetStatus().ACLineStatus -eq 0
}

function Get-BladePowerIndex {
    <# .SYNOPSIS Reads one value of the active plan for the given power source. #>
    param([Parameter(Mandatory)][guid]$Subgroup, [Parameter(Mandatory)][guid]$Setting, [switch]$Battery)
    [int][Blade.Native.Power]::ReadValue($Subgroup, $Setting, [bool]$Battery)
}

function Set-BladePowerIndex {
    <# .SYNOPSIS Writes one value of the active plan for AC, DC or both, and re-applies the plan. #>
    param(
        [Parameter(Mandatory)][guid]$Subgroup,
        [Parameter(Mandatory)][guid]$Setting,
        [Parameter(Mandatory)][int]$Value,
        [ValidateSet('Both', 'AC', 'DC')][string]$Source = 'Both'
    )
    $raw = [uint32]$Value
    if ($Source -in 'Both', 'AC') { [Blade.Native.Power]::WriteValue($Subgroup, $Setting, $false, $raw) }
    if ($Source -in 'Both', 'DC') { [Blade.Native.Power]::WriteValue($Subgroup, $Setting, $true, $raw) }
}

function Get-BladeNamedPowerValue {
    <# .SYNOPSIS Maps the active-source value of a setting to its name in $Names, or 'unknown:N' when unnamed. #>
    param([guid]$Subgroup, [guid]$Setting, [System.Collections.IDictionary]$Names)
    $raw = Get-BladePowerIndex -Subgroup $Subgroup -Setting $Setting -Battery:(Test-BladeOnBattery)
    Get-BladeNameOfValue -Table $Names -Value $raw
}

function Get-BladePowerBackup {
    param([guid]$Subgroup, [guid]$Setting)
    @{
        ac = Get-BladePowerIndex -Subgroup $Subgroup -Setting $Setting
        dc = Get-BladePowerIndex -Subgroup $Subgroup -Setting $Setting -Battery
    }
}

function Restore-BladePowerBackup {
    param([guid]$Subgroup, [guid]$Setting, [System.Collections.IDictionary]$Backup)
    Set-BladePowerIndex -Subgroup $Subgroup -Setting $Setting -Value ([int]$Backup['ac']) -Source AC
    Set-BladePowerIndex -Subgroup $Subgroup -Setting $Setting -Value ([int]$Backup['dc']) -Source DC
}

#region Controls: power

Register-BladeControl @{
    Id      = 'windowsPowerMode'
    Label   = 'Modo de energía de Windows'
    Group   = 'windows'
    Kind    = 'choice'
    Note    = 'El ajuste de Configuración > Sistema > Energía y batería. Windows lo recuerda por separado para corriente y para batería.'
    Choices = @(
        @{ Value = 'performance'; Label = 'Máximo rendimiento'; Hint = 'CPU siempre lista: más consumo y más calor' }
        @{ Value = 'balanced';    Label = 'Equilibrado';        Hint = 'Punto medio recomendado por Windows' }
        @{ Value = 'efficiency';  Label = 'Máxima eficiencia';  Hint = 'Prioriza batería y temperatura' }
    )
    Test    = {
        if ([Blade.Native.Power]::GetActiveScheme() -ne $script:BladePower.BalancedPlan) {
            'el plan de energía activo no es «Equilibrado» y los modos de energía de Windows solo funcionan sobre ese plan'
        }
    }
    Get     = {
        $overlay = [Blade.Native.Power]::GetOverlay()
        Get-BladeNameOfValue -Table $script:BladePower.Overlays -Value $overlay
    }
    Set     = { param($Value) [Blade.Native.Power]::SetOverlay($script:BladePower.Overlays[$Value]) }
    UnknownLabel = 'Otro modo'
}

Register-BladeControl @{
    Id      = 'cpuBoost'
    Label   = 'Turbo del procesador'
    Group   = 'windows'
    Kind    = 'choice'
    Note    = 'Sin turbo el Ryzen 9 5900HX se queda en 3,3 GHz: es el ajuste que más baja la temperatura. Se escribe para corriente y batería.'
    Choices = @(
        @{ Value = 'aggressive';          Label = 'Agresivo';           Hint = 'Sube a frecuencia máxima en cuanto hay carga' }
        @{ Value = 'enabled';             Label = 'Activado';           Hint = 'Turbo estándar' }
        @{ Value = 'efficientAggressive'; Label = 'Eficiente agresivo'; Hint = 'Turbo cuando compensa energéticamente' }
        @{ Value = 'efficient';           Label = 'Eficiente';          Hint = 'Turbo moderado, más fresco' }
        @{ Value = 'disabled';            Label = 'Desactivado';        Hint = 'Sin turbo: mínimo calor y consumo' }
    )
    Get     = {
        $power = $script:BladePower
        Get-BladeNamedPowerValue $power.SubProcessor $power.BoostMode $power.BoostValues
    }
    Set     = {
        param($Value)
        $power = $script:BladePower
        Set-BladePowerIndex $power.SubProcessor $power.BoostMode $power.BoostValues[$Value]
    }
    Backup  = { Get-BladePowerBackup $script:BladePower.SubProcessor $script:BladePower.BoostMode }
    Restore = {
        param($Backup)
        Restore-BladePowerBackup $script:BladePower.SubProcessor $script:BladePower.BoostMode $Backup
    }
}

Register-BladeControl @{
    Id      = 'coolingPolicy'
    Label   = 'Directiva de refrigeración'
    Group   = 'windows'
    Kind    = 'choice'
    Note    = 'Qué hace Windows al calentarse: «Activa» sube ventiladores antes de frenar la CPU; «Pasiva» frena la CPU antes de hacer ruido.'
    Choices = @(
        @{ Value = 'active';  Label = 'Activa';  Hint = 'Ventiladores primero' }
        @{ Value = 'passive'; Label = 'Pasiva';  Hint = 'Bajar la CPU primero' }
    )
    Get     = {
        $power = $script:BladePower
        Get-BladeNamedPowerValue $power.SubProcessor $power.CoolingPolicy $power.CoolingValues
    }
    Set     = {
        param($Value)
        $power = $script:BladePower
        Set-BladePowerIndex $power.SubProcessor $power.CoolingPolicy $power.CoolingValues[$Value]
    }
    Backup  = { Get-BladePowerBackup $script:BladePower.SubProcessor $script:BladePower.CoolingPolicy }
    Restore = {
        param($Backup)
        Restore-BladePowerBackup $script:BladePower.SubProcessor $script:BladePower.CoolingPolicy $Backup
    }
}

Register-BladeControl @{
    Id      = 'energySaver'
    Label   = 'Ahorro de energía en batería'
    Group   = 'windows'
    Kind    = 'mixed'
    Min     = 0
    Max     = 100
    Step    = 5
    Unit    = '%'
    Note    = 'Nivel de batería por debajo del cual Windows activa el ahorro de energía. 100 = siempre que funcione con batería.'
    Choices = @(
        @{ Value = 0;   Label = 'Nunca';               Hint = 'El ahorro de energía no se activa solo' }
        @{ Value = 20;  Label = 'Al 20 % de batería';  Hint = 'Valor habitual' }
        @{ Value = 30;  Label = 'Al 30 % de batería';  Hint = '' }
        @{ Value = 100; Label = 'Siempre en batería';  Hint = 'Máxima autonomía' }
    )
    Get     = {
        $power = $script:BladePower
        Get-BladePowerIndex $power.SubEnergySaver $power.SaverThreshold -Battery
    }
    Set     = {
        param($Value)
        $power = $script:BladePower
        Set-BladePowerIndex $power.SubEnergySaver $power.SaverThreshold ([int]$Value) -Source DC
    }
    Format  = {
        param($Value)
        switch ([int]$Value) {
            0 { 'Nunca' }
            100 { 'Siempre en batería' }
            default { "Al $Value % de batería" }
        }
    }
}

#endregion

#region Controls: display

function Get-BladeBrightnessInstance {
    Get-CimInstance -Namespace root/WMI -ClassName WmiMonitorBrightness -ErrorAction Stop |
        Where-Object Active | Select-Object -First 1
}

Register-BladeControl @{
    Id       = 'refreshRate'
    Label    = 'Frecuencia de pantalla'
    Group    = 'display'
    Kind     = 'choice'
    Note     = 'Se cambia en la pantalla principal y se valida antes de aplicar. 60 Hz ahorra batería; 165 Hz da fluidez.'
    SettleMs = 600
    Choices  = {
        $rates = @([Blade.Native.Display]::GetRates())
        foreach ($rate in ($rates | Sort-Object -Descending)) {
            $hint = ''
            if ($rate -eq $rates[-1]) { $hint = 'Máxima fluidez' }
            elseif ($rate -eq $rates[0]) { $hint = 'Menor consumo' }
            @{ Value = $rate; Label = "$rate Hz"; Hint = $hint }
        }
    }
    Test     = { if (-not [Blade.Native.Display]::GetCurrent()) { 'no hay una pantalla activa en esta sesión' } }
    Get      = { [Blade.Native.Display]::GetCurrent()[2] }
    Resolve  = {
        param($Value)
        $rates = @([Blade.Native.Display]::GetRates())
        if ($rates.Count -eq 0) { throw 'No se pudieron leer las frecuencias de la pantalla.' }
        if ("$Value" -eq 'max') { return $rates[-1] }
        if ("$Value" -eq 'min') { return $rates[0] }
        $hz = 0
        if ([int]::TryParse("$Value", [ref]$hz) -and $rates -contains $hz) { return $hz }
        throw "La pantalla no admite '$Value' Hz a esta resolución (admite: $($rates -join ', '))."
    }
    Set      = {
        param($Value)
        $code = [Blade.Native.Display]::SetRate([int]$Value, $false)
        if ($code -ne 0) { throw "Windows rechazó el cambio de frecuencia (código $code)." }
    }
    Format   = { param($Value) "$Value Hz" }
}

Register-BladeControl @{
    Id       = 'brightness'
    Guard    = $false
    Label    = 'Brillo de pantalla'
    Group    = 'display'
    Kind     = 'range'
    Min      = 0
    Max      = 100
    Step     = 5
    Unit     = '%'
    Note     = 'Brillo del panel integrado. La pantalla es uno de los mayores consumos en batería.'
    SettleMs = 400
    Test     = { if (-not (Get-BladeBrightnessInstance)) { 'la pantalla no admite control de brillo por software' } }
    Get      = { [int](Get-BladeBrightnessInstance).CurrentBrightness }
    Set      = {
        param($Value)
        $methods = Get-CimInstance -Namespace root/WMI -ClassName WmiMonitorBrightnessMethods `
            -ErrorAction Stop | Where-Object Active | Select-Object -First 1
        $arguments = @{ Timeout = [uint32]1; Brightness = [byte]$Value }
        Invoke-CimMethod -InputObject $methods -MethodName WmiSetBrightness -Arguments $arguments | Out-Null
    }
    Equals   = { param($Current, $Target) [math]::Abs([int]$Current - [int]$Target) -le 2 }
    Format   = { param($Value) "$Value %" }
}

#endregion

#region Power, battery and machine information

function Get-BladePowerStatus {
    <#
    .SYNOPSIS
        Live power picture: source, battery level, charge/discharge rate, time left.
        RateWatts is positive while charging and negative while discharging.
    #>
    $status = [Blade.Native.Power]::GetStatus()
    $percent = if ($status.BatteryLifePercent -le 100) { [int]$status.BatteryLifePercent } else { $null }
    $minutesLeft = $null
    if ($status.BatteryLifeTime -gt 0) { $minutesLeft = [int][math]::Round($status.BatteryLifeTime / 60) }
    $info = [ordered]@{
        OnBattery     = $status.ACLineStatus -eq 0
        HasBattery    = ($status.BatteryFlag -band 128) -eq 0
        Percent       = $percent
        MinutesLeft   = $minutesLeft
        EnergySaverOn = $status.SystemStatusFlag -eq 1
        RateWatts     = $null
        RemainingWh   = $null
        FullWh        = $null
    }
    try {
        $battery = Get-CimInstance -Namespace root/WMI -ClassName BatteryStatus -ErrorAction Stop |
            Select-Object -First 1
        if ($battery) {
            $info.RateWatts   = [math]::Round(($battery.ChargeRate - $battery.DischargeRate) / 1000.0, 1)
            $info.RemainingWh = [math]::Round($battery.RemainingCapacity / 1000.0, 1)
        }
        $full = Get-CimInstance -Namespace root/WMI -ClassName BatteryFullChargedCapacity -ErrorAction Stop |
            Select-Object -First 1
        if ($full) { $info.FullWh = [math]::Round($full.FullChargedCapacity / 1000.0, 1) }
    }
    catch {
        # Some firmware has no battery WMI classes: the Win32 status above is still correct.
    }
    [pscustomobject]$info
}

function Get-BladeBatteryReport {
    <#
    .SYNOPSIS
        Battery health from Windows' own battery report: design vs. full-charge capacity,
        cycle count and wear. Takes a second or two; returns $null if no battery data.
    #>
    $file = Join-Path ([IO.Path]::GetTempPath()) ("blade-battery-{0}.xml" -f [guid]::NewGuid().ToString('N'))
    try {
        & powercfg.exe /batteryreport /xml /output $file 2>&1 | Out-Null
        if (-not (Test-Path -LiteralPath $file)) { return $null }
        [xml]$xml = Get-Content -LiteralPath $file -Raw
        $battery = $xml.SelectSingleNode("//*[local-name()='Battery']")
        if (-not $battery) { return $null }
        $read = {
            param($name)
            $node = $battery.SelectSingleNode("*[local-name()='$name']")
            if ($node) { $node.InnerText }
        }
        $design = [double](& $read 'DesignCapacity')
        $full = [double](& $read 'FullChargeCapacity')
        $cycles = & $read 'CycleCount'
        $health = if ($design -gt 0) { [math]::Round(100.0 * $full / $design, 1) } else { $null }
        $wear = if ($design -gt 0) { [math]::Round(100.0 - 100.0 * $full / $design, 1) } else { $null }
        [pscustomobject]@{
            Manufacturer  = & $read 'Manufacturer'
            Chemistry     = & $read 'Chemistry'
            DesignWh      = [math]::Round($design / 1000.0, 1)
            FullWh        = [math]::Round($full / 1000.0, 1)
            HealthPercent = $health
            WearPercent   = $wear
            CycleCount    = if ($cycles -and $cycles -ne '0') { [int]$cycles } else { $null }
        }
    }
    catch {
        Write-BladeLog WARN "Battery report unavailable: $(Get-BladeErrorText $_)"
        $null
    }
    finally { Remove-Item -LiteralPath $file -Force -ErrorAction SilentlyContinue }
}

function Get-BladeMachine {
    <#
    .SYNOPSIS
        Static machine description (cached in state.json because the WMI queries are slow).
        -Refresh re-reads it.
    #>
    param([switch]$Refresh)
    $state = Get-BladeState
    $isCached = $state.Contains('machine') -and $state['machine']
    if (-not $Refresh -and $isCached) { return [pscustomobject]$state['machine'] }
    $machine = [ordered]@{
        Model = 'Equipo desconocido'; Sku = ''; Cpu = ''; Gpu = ''; RamGb = 0; Bios = ''; Summary = ''
    }
    try {
        $system = Get-CimInstance Win32_ComputerSystem -ErrorAction Stop
        $cpu = Get-CimInstance Win32_Processor -ErrorAction Stop | Select-Object -First 1
        $gpus = @(Get-CimInstance Win32_VideoController -ErrorAction Stop)
        $bios = Get-CimInstance Win32_BIOS -ErrorAction Stop
        $dedicated = $gpus | Where-Object { $_.Name -match 'NVIDIA|GeForce|RTX|GTX' } | Select-Object -First 1
        if (-not $dedicated) { $dedicated = $gpus | Select-Object -First 1 }
        $machine.Model = ('{0} {1}' -f $system.Manufacturer, $system.Model).Trim()
        $machine.Sku   = [string]$system.SystemSKUNumber
        $cpuName = $cpu.Name -replace '\s+with Radeon Graphics', '' -replace '^(AMD|Intel\(R\))\s+', ''
        $machine.Cpu   = ($cpuName -replace '\s+', ' ').Trim()
        $gpuName = if ($dedicated) { $dedicated.Name } else { '' }
        $gpuName = $gpuName -replace '^NVIDIA GeForce\s+', '' -replace '\s+Laptop GPU$', ''
        $machine.Gpu   = $gpuName.Trim()
        $machine.RamGb = [int][math]::Round($system.TotalPhysicalMemory / 1GB)
        $machine.Bios  = [string]$bios.SMBIOSBIOSVersion
    }
    catch { Write-BladeLog WARN "Could not read the machine description: $(Get-BladeErrorText $_)" }
    $machine.Summary = (@($machine.Model, $machine.Cpu, $machine.Gpu) | Where-Object { $_ }) -join ' · '
    $state['machine'] = $machine
    Save-BladeState
    [pscustomobject]$machine
}

function Get-BladeCpuTelemetry {
    <# .SYNOPSIS CPU load since the previous call and the current average frequency. #>
    $frequency = [Blade.Native.Cpu]::GetFrequency()
    [pscustomobject]@{
        LoadPercent = [math]::Round([Blade.Native.Cpu]::SampleLoad(), 0)
        CurrentMhz  = if ($frequency) { $frequency[0] } else { $null }
        MaxMhz      = if ($frequency) { $frequency[1] } else { $null }
    }
}

#endregion
