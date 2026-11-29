#requires -Version 7.0
# Blade.Nvidia.ps1 — NVIDIA dedicated GPU: the global "Power management mode" driver
# setting (through NVAPI, the same database the NVIDIA panel edits) and telemetry
# from nvidia-smi.

Set-StrictMode -Version Latest

$script:BladeNvidia = @{ Checked = $false; Available = $false; SmiPath = $null }

# Driver values of the "Power management mode" setting.
$script:BladeNvidiaPStateNames = @{
    0 = 'Adaptable'
    1 = 'Máximo rendimiento'
    2 = 'Controlado por el controlador'
    3 = 'Rendimiento constante'
    4 = 'Mínimo consumo'
    5 = 'Normal'
}

function Test-BladeNvidia {
    <# .SYNOPSIS $true when the NVIDIA driver API is usable (checked once per run). #>
    if (-not $script:BladeNvidia.Checked) {
        $script:BladeNvidia.Checked = $true
        try { $script:BladeNvidia.Available = [Blade.Native.Nvidia]::IsAvailable() }
        catch { $script:BladeNvidia.Available = $false }
        $command = Get-Command nvidia-smi.exe -ErrorAction SilentlyContinue | Select-Object -First 1
        $script:BladeNvidia.SmiPath = if ($command) { $command.Source } else { $null }
    }
    $script:BladeNvidia.Available
}

Register-BladeControl @{
    Id      = 'nvidiaPowerMode'
    Label   = 'Modo de energía NVIDIA'
    Group   = 'nvidia'
    Kind    = 'choice'
    Note    = 'Ajuste global «Modo de control de energía» del panel NVIDIA. Afecta a los programas abiertos después del cambio. En «Máximo rendimiento» la GPU no baja de frecuencia ni en reposo.'
    Choices = @(
        @{ Value = 'max';    Label = 'Máximo rendimiento'; Hint = 'GPU siempre a tope: más FPS estables, más calor en reposo' }
        @{ Value = 'normal'; Label = 'Normal';             Hint = 'Valor del controlador: la GPU descansa cuando no se usa' }
    )
    Test    = { if (-not (Test-BladeNvidia)) { 'no se encontró el controlador NVIDIA (nvapi64.dll)' } }
    Get     = {
        $value = [Blade.Native.Nvidia]::GetGlobalDword([Blade.Native.Nvidia]::PreferredPState)
        if ($null -eq $value) { return 'normal' }
        switch ([int]$value) {
            1 { 'max' }
            { $_ -in 0, 5 } { 'normal' }
            default { "unknown:$value" }
        }
    }
    Set     = {
        param($Value)
        $id = [Blade.Native.Nvidia]::PreferredPState
        $raw = if ($Value -eq 'max') { [uint32]1 } else { [Blade.Native.Nvidia]::GetDefaultDword($id) }
        [Blade.Native.Nvidia]::SetGlobalDword($id, $raw)
    }
    Format  = {
        param($Value)
        switch -Regex ("$Value") {
            '^max$'    { 'Máximo rendimiento'; break }
            '^normal$' { 'Normal'; break }
            '^unknown:(\d+)$' {
                $name = $script:BladeNvidiaPStateNames[[int]$Matches[1]]
                if ($name) { $name } else { "Valor $($Matches[1])" }
                break
            }
            default    { "$Value" }
        }
    }
}

function ConvertTo-BladeNumber {
    <#
    .SYNOPSIS
        Parses nvidia-smi numbers (invariant culture); $null for "[N/A]" and friends.
        -Whole rounds to an integer, for readings shown without decimals.
    #>
    param([string]$Text, [switch]$Whole)
    $number = 0.0
    $styles = [Globalization.NumberStyles]::Float
    $culture = [Globalization.CultureInfo]::InvariantCulture
    $digits = $Text -replace '[^\d\.\-]', ''
    if (-not [double]::TryParse($digits, $styles, $culture, [ref]$number)) { return $null }
    if ($Whole) { [math]::Round($number) } else { $number }
}

function Get-BladeGpuTelemetry {
    <#
    .SYNOPSIS
        Dedicated-GPU readings from nvidia-smi, or $null when it is not installed.
        Temperature and power are whole numbers. Note that asking keeps the dedicated GPU
        awake, so poll it sparingly on battery.
    #>
    Test-BladeNvidia | Out-Null
    if (-not $script:BladeNvidia.SmiPath) { return $null }
    $query = 'temperature.gpu,power.draw,utilization.gpu,memory.used,memory.total,clocks.gr'
    try {
        $line = & $script:BladeNvidia.SmiPath "--query-gpu=$query" --format=csv,noheader,nounits 2>$null |
            Select-Object -First 1
        if (-not $line) { return $null }
        $parts = @($line -split ',' | ForEach-Object { $_.Trim() })
        if ($parts.Count -lt 6) { return $null }
        [pscustomobject]@{
            TemperatureC  = ConvertTo-BladeNumber $parts[0] -Whole
            PowerWatts    = ConvertTo-BladeNumber $parts[1] -Whole
            LoadPercent   = ConvertTo-BladeNumber $parts[2]
            MemoryUsedMb  = ConvertTo-BladeNumber $parts[3]
            MemoryTotalMb = ConvertTo-BladeNumber $parts[4]
            ClockMhz      = ConvertTo-BladeNumber $parts[5]
        }
    }
    catch {
        Write-BladeLog WARN "nvidia-smi failed: $(Get-BladeErrorText $_)"
        $null
    }
}

function Get-BladeGpuProcess {
    <#
    .SYNOPSIS
        Processes that currently hold the dedicated GPU (they keep it awake and drawing
        power even when idle). Returns objects with Id, Name, Path, RamMb.
        RamMb is the process's system memory: on Windows the driver does not report
        per-process GPU memory (nvidia-smi answers "[N/A]").
    #>
    Test-BladeNvidia | Out-Null
    if (-not $script:BladeNvidia.SmiPath) { return @() }
    try {
        $query = '--query-compute-apps=pid,process_name,used_memory'
        $lines = & $script:BladeNvidia.SmiPath $query --format=csv,noheader,nounits 2>$null
        @(foreach ($line in $lines) {
            $parts = @("$line" -split ',', 3 | ForEach-Object { $_.Trim() })
            $processId = 0
            if ($parts.Count -lt 2 -or -not [int]::TryParse($parts[0], [ref]$processId)) { continue }
            $process = Get-Process -Id $processId -ErrorAction SilentlyContinue
            [pscustomobject]@{
                Id    = $processId
                Name  = [IO.Path]::GetFileNameWithoutExtension($parts[1])
                Path  = $parts[1]
                RamMb = if ($process) { [int][math]::Round($process.WorkingSet64 / 1MB) } else { $null }
            }
        })
    }
    catch {
        Write-BladeLog WARN "Could not list the GPU processes: $(Get-BladeErrorText $_)"
        @()
    }
}
