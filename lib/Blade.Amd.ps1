#requires -Version 7.0
# Blade.Amd.ps1 — the Radeon that drives the laptop panel, through AMD's ADL library (atiadlxx.dll).
#
# On this hybrid laptop the Radeon only drives the screen and the RTX renders the games, so the
# Adrenalin graphics profile (Chill, Anti-Lag, Boost...) changes nothing that matters. The one AMD
# setting with a real effect is Vari-Bright, the adaptive backlight: it changes image and battery
# life, not speed. That is the only thing blade reads or writes here. The other ADL features are
# deliberately not called: their signatures are unconfirmed and they change nothing on this machine.

Set-StrictMode -Version Latest

# Adapter picked once per process: ADL's own samples print AMD's vendor id as decimal 1002.
$script:BladeAmd = @{ Checked = $false; Adapter = $null; VariBrightSupported = $false; Error = $null }
$script:BladeAmdVendorIds = 0x1002, 1002
$script:BladeAmdClassKey = 'HKLM:\SYSTEM\CurrentControlSet\Control\Class\' +
    '{4d36e968-e325-11ce-bfc1-08002be10318}'

#region Detection

function Select-BladeAmdAdapter {
    <# .SYNOPSIS The first present, active adapter whose vendor id is AMD's, or $null. Pure. #>
    param([object[]]$Adapter)
    @($Adapter) |
        Where-Object { $_.Present -and $_.Active -and $script:BladeAmdVendorIds -contains $_.VendorId } |
        Select-Object -First 1
}

function Get-BladeAmdErrorText {
    <# .SYNOPSIS Spanish reason for a failed ADL call; a missing library or export means AMD is not usable. #>
    param([Parameter(Mandatory)]$ErrorRecord)
    $inner = $ErrorRecord.Exception
    while ($inner.InnerException) { $inner = $inner.InnerException }
    $isMissing = $inner -is [System.DllNotFoundException] -or $inner -is [System.EntryPointNotFoundException]
    if ($isMissing) { return 'AMD no disponible: no se encontró la biblioteca ADL del controlador' }
    "AMD no disponible: $($inner.Message)"
}

function Get-BladeAmdState {
    <# .SYNOPSIS @{ Adapter; VariBrightSupported; Error } for this process (ADL is queried once). #>
    if (-not $script:BladeAmd.Checked) {
        $script:BladeAmd.Checked = $true
        try {
            $adapter = Select-BladeAmdAdapter -Adapter ([Blade.Native.Adl]::GetAdapters())
            if ($adapter) {
                $script:BladeAmd.Adapter = $adapter
                $caps = [Blade.Native.Adl]::GetVariBright($adapter.Index)
                $script:BladeAmd.VariBrightSupported = $caps.Supported
            }
            else { $script:BladeAmd.Error = 'AMD no disponible: no hay ninguna GPU Radeon activa' }
        }
        catch {
            $script:BladeAmd.Error = Get-BladeAmdErrorText $_
            Write-BladeLog INFO "ADL query failed: $(Get-BladeErrorText $_)"
        }
    }
    $script:BladeAmd
}

function Test-BladeAmd {
    <# .SYNOPSIS $null when an AMD adapter answers through ADL, otherwise the reason. #>
    (Get-BladeAmdState).Error
}

function Test-BladeAmdVariBright {
    <# .SYNOPSIS $null when Vari-Bright can be read and changed on this panel, otherwise the reason. #>
    $state = Get-BladeAmdState
    if ($state.Error) { return $state.Error }
    if (-not $state.VariBrightSupported) { return 'el panel no admite Vari-Bright' }
}

#endregion

#region Read-only hints

function Get-BladeAmdDriverFlag {
    <#
    .SYNOPSIS
        Chill, Anti-Lag and Radeon Boost flags as the driver stores them for the AMD adapter
        (registry, read-only; hints only). Returns an ordered table name -> value, or $null.
    #>
    $names = 'KMD_ChillEnabled', 'KMD_DeLagEnabled', 'KMD_RadeonBoostEnabled'
    try {
        foreach ($key in Get-ChildItem -LiteralPath $script:BladeAmdClassKey -ErrorAction Stop) {
            $properties = Get-ItemProperty -LiteralPath $key.PSPath -ErrorAction SilentlyContinue
            $isAmd = $properties -and $properties.PSObject.Properties['ProviderName'] -and
                "$($properties.ProviderName)" -match 'AMD|Advanced Micro Devices'
            if (-not $isAmd) { continue }
            $flags = [ordered]@{}
            foreach ($name in $names) {
                if ($properties.PSObject.Properties[$name]) { $flags[$name] = $properties.$name }
            }
            return $flags
        }
    }
    catch {
        # The class key is a hint, not a requirement: without it the summary just has no flags.
        Write-BladeLog INFO "AMD driver flags unreadable: $(Get-BladeErrorText $_)"
    }
    $null
}

function Get-BladeAmdWizardProfile {
    <# .SYNOPSIS The Adrenalin profile name stored for the current user, or $null. #>
    try { (Get-ItemProperty -LiteralPath 'HKCU:\Software\AMD\CN' -Name WizardProfile -EA Stop).WizardProfile }
    catch { $null }
}

function Get-BladeAmdSummary {
    <#
    .SYNOPSIS
        What blade knows about the Radeon. Available, AdapterName, VariBrightSupported,
        VariBright ('on' | 'off' | $null when it cannot be read), WizardProfile and DriverFlags
        (table or $null; the last two are plain registry reads and only hints).
    #>
    $state = Get-BladeAmdState
    $variBright = $null
    if (-not (Test-BladeAmdVariBright)) { $variBright = Get-BladeControlValue -Id amdVariBright }
    [pscustomobject]@{
        Available           = -not $state.Error
        AdapterName         = if ($state.Adapter) { [string]$state.Adapter.Name } else { $null }
        VariBrightSupported = [bool]$state.VariBrightSupported
        VariBright          = $variBright
        WizardProfile       = Get-BladeAmdWizardProfile
        DriverFlags         = Get-BladeAmdDriverFlag
    }
}

#endregion

#region Controls

Register-BladeControl @{
    Id          = 'amdVariBright'
    Label       = 'Vari-Bright (retroiluminación AMD)'
    Group       = 'amd'
    Kind        = 'choice'
    Note        = 'Retroiluminación adaptativa de la Radeon: ajusta el brillo según la imagen para ' +
        'ahorrar batería, a costa de algo de contraste. No cambia el rendimiento.'
    Choices     = @(
        @{ Value = 'off'; Label = 'Desactivado'; Hint = 'Imagen fiel, sin ajustes automáticos de brillo' }
        @{ Value = 'on';  Label = 'Activado';    Hint = 'Menos consumo en batería' }
    )
    SettleMs    = 300
    Test        = { Test-BladeAmdVariBright }
    Get         = {
        $caps = [Blade.Native.Adl]::GetVariBright((Get-BladeAmdState).Adapter.Index)
        if ($caps.Enabled) { 'on' } else { 'off' }
    }
    Set         = {
        param($Value)
        [Blade.Native.Adl]::SetVariBright((Get-BladeAmdState).Adapter.Index, $Value -eq 'on')
    }
}

#endregion
