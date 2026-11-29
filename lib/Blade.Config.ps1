#requires -Version 7.0
# Blade.Config.ps1 - configuration and persisted state: the built-in defaults, the user's overrides in
# config.json (merged on top), the read-only config.defaults.json reference and state.json.

Set-StrictMode -Version Latest

# Schema of config.json: 2 = the file holds only the user's overrides of the built-in defaults.
$script:BladeConfigVersion = 2
$script:BladeConfig = $null
$script:BladeConfigOverrides = $null
$script:BladeConfigError = $null
$script:BladeState = $null

function Get-BladeDefaultConfig {
    <# .SYNOPSIS Built-in configuration. The user's config.json (overrides only) is merged on top of this. #>
    [ordered]@{
        version  = $script:BladeConfigVersion
        profiles = [ordered]@{
            ultra = [ordered]@{
                name        = 'Ultra rendimiento'
                description = 'Renders, compilaciones largas y pruebas de rendimiento: ' +
                    'CPU en Boost, GPU en Alto y ventiladores a tope.'
                settings    = [ordered]@{
                    windowsPowerMode = 'performance'
                    cpuBoost         = 'aggressive'
                    coolingPolicy    = 'active'
                    energySaver      = 20
                    nvidiaPowerMode  = 'max'
                    razerMode        = 'custom'
                    razerCpuLevel    = 'boost'
                    amdVariBright    = 'off'
                    razerGpuLevel    = 'high'
                    fan              = 'max'
                    refreshRate      = 'max'
                }
            }
            gaming = [ordered]@{
                name        = 'Gaming'
                description = 'Jugar: GPU al máximo y CPU en Alto para no recalentar el chasis, ' +
                    'ventiladores a tope, 165 Hz.'
                settings    = [ordered]@{
                    windowsPowerMode = 'performance'
                    cpuBoost         = 'aggressive'
                    coolingPolicy    = 'active'
                    energySaver      = 20
                    nvidiaPowerMode  = 'max'
                    razerMode        = 'custom'
                    razerCpuLevel    = 'high'
                    amdVariBright    = 'off'
                    razerGpuLevel    = 'high'
                    fan              = 'max'
                    refreshRate      = 'max'
                }
            }
            developer = [ordered]@{
                name        = 'Developer'
                description = 'Programar y compilar: CPU ágil para builds, GPU dedicada en reposo, ' +
                    'ventiladores automáticos.'
                settings    = [ordered]@{
                    windowsPowerMode = 'balanced'
                    cpuBoost         = 'efficientAggressive'
                    amdVariBright    = 'off'
                    coolingPolicy    = 'active'
                    energySaver      = 20
                    nvidiaPowerMode  = 'normal'
                    razerMode        = 'custom'
                    razerCpuLevel    = 'high'
                    razerGpuLevel    = 'low'
                    fan              = 'auto'
                    refreshRate      = 'max'
                }
            }
            medio = [ordered]@{
                name        = 'Equilibrado'
                description = 'Punto medio para cualquier uso: turbo eficiente, ventiladores ' +
                    'automáticos, 165 Hz.'
                settings    = [ordered]@{
                    windowsPowerMode = 'balanced'
                    cpuBoost         = 'efficient'
                    coolingPolicy    = 'active'
                    energySaver      = 30
                    nvidiaPowerMode  = 'normal'
                    razerMode        = 'balanced'
                    fan              = 'auto'
                    refreshRate      = 'max'
                }
            }
            daily = [ordered]@{
                name        = 'Daily'
                description = 'Navegar, ofimática y películas: fresco y silencioso, ' +
                    '60 Hz para vídeo sin tirones.'
                settings    = [ordered]@{
                    windowsPowerMode = 'balanced'
                    cpuBoost         = 'efficient'
                    coolingPolicy    = 'passive'
                    energySaver      = 30
                    nvidiaPowerMode  = 'normal'
                    razerMode        = 'balanced'
                    fan              = 'auto'
                    refreshRate      = 'min'
                }
            }
            meeting = [ordered]@{
                name        = 'Meeting'
                description = 'Videollamadas y presentaciones: silencio para el micrófono con ' +
                    'CPU suficiente para transcribir, 60 Hz.'
                settings    = [ordered]@{
                    windowsPowerMode = 'balanced'
                    cpuBoost         = 'efficient'
                    coolingPolicy    = 'passive'
                    energySaver      = 20
                    nvidiaPowerMode  = 'normal'
                    razerMode        = 'custom'
                    razerCpuLevel    = 'medium'
                    razerGpuLevel    = 'low'
                    fan              = 'auto'
                    refreshRate      = 'min'
                }
            }
            eco = [ordered]@{
                name        = 'Ultra ahorro'
                description = 'Máxima batería y mínima temperatura: sin turbo, CPU y GPU en Bajo, ' +
                    '60 Hz y brillo al 50 %.'
                settings    = [ordered]@{
                    windowsPowerMode = 'efficiency'
                    cpuBoost         = 'disabled'
                    coolingPolicy    = 'passive'
                    energySaver      = 100
                    nvidiaPowerMode  = 'normal'
                    razerMode        = 'custom'
                    razerCpuLevel    = 'low'
                    razerGpuLevel    = 'low'
                    fan              = 'auto'
                    refreshRate      = 'min'
                    brightness       = 50
                    amdVariBright    = 'on'
                }
            }
        }
        # The guardian and the automatic switch share one scheduled task (see Blade.Guardian.ps1).
        auto = [ordered]@{
            enabled   = $false
            onAC      = 'medio'
            onBattery = 'eco'
        }
        guardian = [ordered]@{
            enabled         = $false
            intervalMinutes = 5
        }
        razer = [ordered]@{
            # Manual fan range. 5400 is the setpoint Synapse had stored in this machine's
            # controller; open-source drivers list 3500-5000 for the Blade 14 2021.
            fanMinRpm = 3500
            fanMaxRpm = 5400
        }
    }
}

function Merge-BladeTable {
    <# .SYNOPSIS Deep-merges $Override into a copy of $Base (dictionaries merge, everything else replaces). #>
    param(
        [Parameter(Mandatory)][System.Collections.IDictionary]$Base,
        [System.Collections.IDictionary]$Override
    )
    $result = [ordered]@{}
    foreach ($key in $Base.Keys) { $result[$key] = $Base[$key] }
    if ($Override) {
        foreach ($key in $Override.Keys) {
            $value = $Override[$key]
            $bothAreTables = $result.Contains($key) -and
                $result[$key] -is [System.Collections.IDictionary] -and
                $value -is [System.Collections.IDictionary]
            if ($bothAreTables) { $result[$key] = Merge-BladeTable -Base $result[$key] -Override $value }
            else { $result[$key] = $value }
        }
    }
    $result
}

function Read-BladeJsonFile {
    param([Parameter(Mandatory)][string]$Path)
    if (-not (Test-Path -LiteralPath $Path)) { return $null }
    $text = Get-Content -LiteralPath $Path -Raw
    if ([string]::IsNullOrWhiteSpace($text)) { return $null }
    $text | ConvertFrom-Json -AsHashtable
}

function Write-BladeJsonFile {
    <# .SYNOPSIS Writes JSON atomically (temp file + replace) so a crash cannot leave a half-written file. #>
    param(
        [Parameter(Mandatory)][string]$Path,
        [Parameter(Mandatory)]$Data
    )
    $temp = "$Path.tmp"
    $Data | ConvertTo-Json -Depth 10 | Set-Content -LiteralPath $temp -Encoding utf8
    Move-Item -LiteralPath $temp -Destination $Path -Force
}

function Save-BladeInvalidCopy {
    <#
    .SYNOPSIS
        Keeps a copy of an unreadable data file as "<file>.invalido" before the defaults
        replace it, so the user's data is never silently destroyed. Returns the copy's path.
        Never throws: a failed copy is logged.
    #>
    param([Parameter(Mandatory)][string]$Path)
    $backup = "$Path.invalido"
    try { Copy-Item -LiteralPath $Path -Destination $backup -Force -ErrorAction Stop }
    catch { Write-BladeLog WARN "Could not keep a copy of '$Path': $($_.Exception.Message)" }
    $backup
}

function Get-BladeConfigPath   { Join-Path (Get-BladeDataDir) 'config.json' }
function Get-BladeDefaultsPath { Join-Path (Get-BladeDataDir) 'config.defaults.json' }
function Get-BladeStatePath    { Join-Path (Get-BladeDataDir) 'state.json' }

function New-BladeEmptyOverrides {
    <# .SYNOPSIS The minimal config.json: a version and no overrides. #>
    [ordered]@{ version = $script:BladeConfigVersion; profiles = [ordered]@{} }
}

function Move-BladeConfigV1 {
    <#
    .SYNOPSIS
        Version 1 wrote the whole configuration into config.json, which froze the built-in profiles.
        Moves that file to config.v1.json and starts a minimal overrides file. Returns the notice.
    #>
    param([Parameter(Mandatory)][string]$Path)
    $backup = Join-Path (Split-Path -Parent $Path) 'config.v1.json'
    Move-Item -LiteralPath $Path -Destination $backup -Force
    Write-BladeJsonFile -Path $Path -Data (New-BladeEmptyOverrides)
    Write-BladeLog INFO 'config.json was version 1: moved to config.v1.json, new overrides file created.'
    'Tu config.json era de la versión 1: se guardó como config.v1.json. El config.json nuevo solo ' +
        'contiene tus cambios sobre los perfiles integrados; copia ahí lo que quieras conservar ' +
        '(referencia completa en config.defaults.json).'
}

function Read-BladeConfigOverrides {
    <#
    .SYNOPSIS
        The user's overrides from config.json, or $null when there are none. Creates the minimal
        file on the first run and migrates a version 1 file. A file that cannot be read is kept
        as "<file>.invalido" and reported through Get-BladeConfigError.
    #>
    $path = Get-BladeConfigPath
    try {
        if (-not (Test-Path -LiteralPath $path)) {
            Write-BladeJsonFile -Path $path -Data (New-BladeEmptyOverrides)
            return $null
        }
        $user = Read-BladeJsonFile -Path $path
        if ($null -ne $user -and $user -isnot [System.Collections.IDictionary]) {
            throw 'se esperaba un objeto JSON'
        }
        $isVersion1 = $user -and $user.Contains('version') -and "$($user['version'])" -eq '1'
        if ($isVersion1) {
            # Kept in state.json: a headless run may do the migration, and the user sees it later.
            (Get-BladeState)['configNotice'] = Move-BladeConfigV1 -Path $path
            Save-BladeState
            return $null
        }
        return $user
    }
    catch {
        $backup = Save-BladeInvalidCopy -Path $path
        Write-BladeLog ERROR "config.json could not be used ($($_.Exception.Message)); copy in $backup."
        $script:BladeConfigError = 'config.json tiene un error de sintaxis; se usan los valores ' +
            "por defecto (copia guardada en $backup)."
        return $null
    }
}

function Remove-BladeHiddenProfile {
    <# .SYNOPSIS Drops the profiles set to null in config.json (how a built-in one is hidden). #>
    param([Parameter(Mandatory)][System.Collections.IDictionary]$Config)
    $presets = $Config['profiles']
    if ($presets -isnot [System.Collections.IDictionary]) { return }
    foreach ($key in @($presets.Keys)) {
        if ($null -eq $presets[$key]) { $presets.Remove($key) }
    }
}

function Test-BladeDefaultsCurrent {
    <# .SYNOPSIS $true when config.defaults.json exists and was written by this program version. #>
    param([Parameter(Mandatory)][string]$Path)
    try { $existing = Read-BladeJsonFile -Path $Path }
    catch {
        # An unreadable reference file is simply written again by the caller.
        Write-BladeLog WARN "config.defaults.json unreadable ($($_.Exception.Message)); regenerating."
        return $false
    }
    $isTable = $existing -is [System.Collections.IDictionary]
    $isTable -and "$($existing['bladeVersion'])" -eq $script:BladeVersion
}

function Write-BladeDefaultsReference {
    <#
    .SYNOPSIS
        Writes config.defaults.json, the full built-in configuration for the user to copy from, when
        it is missing or was written by another program version. Never throws: it is only a reference.
    #>
    $path = Get-BladeDefaultsPath
    if (Test-BladeDefaultsCurrent -Path $path) { return }
    $header = [ordered]@{
        bladeVersion = $script:BladeVersion
        note         = 'Referencia de solo lectura: blade la regenera con cada versión. ' +
            'Copia a config.json solo lo que quieras cambiar.'
    }
    $reference = Merge-BladeTable -Base $header -Override (Get-BladeDefaultConfig)
    try { Write-BladeJsonFile -Path $path -Data $reference }
    catch { Write-BladeLog WARN "Could not write config.defaults.json: $($_.Exception.Message)" }
}

function Get-BladeConfig {
    <#
    .SYNOPSIS
        Effective configuration: the built-in defaults deep-merged with the user's overrides in
        config.json. A profile set to null there is removed; a setting set to null stays null (the
        profile does not touch it).
    #>
    if ($script:BladeConfig) { return $script:BladeConfig }
    $overrides = Read-BladeConfigOverrides
    $config = Merge-BladeTable -Base (Get-BladeDefaultConfig) -Override $overrides
    Remove-BladeHiddenProfile -Config $config
    $script:BladeConfigOverrides = if ($overrides) { $overrides } else { New-BladeEmptyOverrides }
    $script:BladeConfig = $config
    Write-BladeDefaultsReference
    $script:BladeConfig
}

function Get-BladeConfigSection {
    <# .SYNOPSIS A top-level table of the effective configuration, or an empty one when it is not a table. #>
    param([Parameter(Mandatory)][string]$Name)
    $section = (Get-BladeConfig)[$Name]
    if ($section -is [System.Collections.IDictionary]) { return $section }
    @{}
}

function Set-BladeConfigOverride {
    <#
    .SYNOPSIS
        Saves values into one section of config.json (an override) and into the effective
        configuration. The file is written first: when that fails, nothing in memory changes and the
        error propagates to the caller.
    #>
    param(
        [Parameter(Mandatory)][string]$Section,
        [Parameter(Mandatory)][System.Collections.IDictionary]$Values
    )
    $config = Get-BladeConfig
    $updated = Merge-BladeTable -Base $script:BladeConfigOverrides -Override @{ $Section = $Values }
    Write-BladeJsonFile -Path (Get-BladeConfigPath) -Data $updated
    $script:BladeConfigOverrides = $updated
    $config[$Section] = Merge-BladeTable -Base $config[$Section] -Override $Values
}

function Get-BladeConfigError {
    <#
    .SYNOPSIS
        Notice about config.json, or $null: it was unreadable, or it was migrated from version 1 and
        nobody has been told yet. The notice stays until Clear-BladeConfigNotice (the diagnostic calls it).
    #>
    Get-BladeConfig | Out-Null
    if ($script:BladeConfigError) { return $script:BladeConfigError }
    (Get-BladeState)['configNotice']
}

function Clear-BladeConfigNotice {
    <# .SYNOPSIS Forgets the pending migration notice once the user has seen it. #>
    $state = Get-BladeState
    if (-not $state['configNotice']) { return }
    $state['configNotice'] = $null
    Save-BladeState
}

function Get-BladeState {
    <# .SYNOPSIS Persisted runtime state: last applied profile and the pre-blade "original" values. #>
    if ($script:BladeState) { return $script:BladeState }
    $path = Get-BladeStatePath
    $state = $null
    try { $state = Read-BladeJsonFile -Path $path }
    catch {
        $backup = Save-BladeInvalidCopy -Path $path
        Write-BladeLog WARN "state.json unreadable ($($_.Exception.Message)); copy in $backup."
    }
    # intent: control id -> canonical value the user last asked blade for (see Set-BladeIntent).
    # configNotice: pending message about a migrated config.json, shown once by the diagnostic.
    # guard: guardian bookkeeping (pause, last run, per-control conflicts, recent corrections).
    $empty = [ordered]@{
        lastProfile = $null; lastApplied = $null; original = $null; fanIntent = $null
        intent = [ordered]@{}; configNotice = $null
        guard = [ordered]@{
            pausedUntil = $null; lastRun = $null; lastSource = $null
            conflicts = [ordered]@{}; corrections = @()
        }
    }
    $script:BladeState = Merge-BladeTable -Base $empty -Override $state
    foreach ($key in 'intent', 'guard') {
        if ($script:BladeState[$key] -isnot [System.Collections.IDictionary]) {
            $script:BladeState[$key] = $empty[$key]
        }
    }
    if ($script:BladeState['guard']['conflicts'] -isnot [System.Collections.IDictionary]) {
        $script:BladeState['guard']['conflicts'] = [ordered]@{}
    }
    $script:BladeState
}

function Save-BladeState {
    try { Write-BladeJsonFile -Path (Get-BladeStatePath) -Data (Get-BladeState) }
    catch { Write-BladeLog WARN "Could not save state.json: $($_.Exception.Message)" }
}
