#requires -Version 7.0
# Blade.Core.ps1 — foundation shared by every other file: data directory, logging,
# native interop loader, results and the "control" registry. Configuration and persisted state
# live in Blade.Config.ps1, which is loaded right after this file.
#
# A *control* is one tunable thing on the machine (Windows power mode, fan, refresh
# rate...). Each backend file registers its controls here; profiles, the fine-tuning
# menus, "restore original" and the status snapshot are all built on that registry,
# so every change goes through the same read -> write -> read-back-and-verify path.

Set-StrictMode -Version Latest

$script:BladeVersion  = '1.1.0'
$script:BladeRoot     = Split-Path -Parent $PSScriptRoot
$script:BladeDataDir  = $null
$script:BladeControls = [ordered]@{}

#region Data directory and logging

function Get-BladeDataDir {
    <# .SYNOPSIS Folder for config, state, log and the compiled interop cache (override with BLADE_HOME). #>
    if (-not $script:BladeDataDir) {
        $dir = if ($env:BLADE_HOME) { $env:BLADE_HOME } else { Join-Path $env:LOCALAPPDATA 'Blade' }
        if (-not (Test-Path -LiteralPath $dir)) { New-Item -ItemType Directory -Path $dir -Force | Out-Null }
        $script:BladeDataDir = $dir
    }
    $script:BladeDataDir
}

function Write-BladeLog {
    <# .SYNOPSIS Appends one line to blade.log. Logging never throws: a full disk must not break a profile switch. #>
    param(
        [ValidateSet('INFO', 'WARN', 'ERROR')][string]$Level = 'INFO',
        [Parameter(Mandatory)][string]$Message
    )
    try {
        $file = Join-Path (Get-BladeDataDir) 'blade.log'
        if ((Test-Path -LiteralPath $file) -and (Get-Item -LiteralPath $file).Length -gt 512KB) {
            Move-Item -LiteralPath $file -Destination "$file.1" -Force
        }
        $line = '{0:yyyy-MM-dd HH:mm:ss} [{1,-5}] {2}' -f (Get-Date), $Level, $Message
        Add-Content -LiteralPath $file -Value $line -Encoding utf8
    }
    catch {
        # Nowhere left to report a logging failure, and the caller must carry on.
    }
}

#endregion

#region Native interop

function Import-BladeNative {
    <#
    .SYNOPSIS
        Loads Blade.Native.cs. The first run compiles it to a DLL in the data folder
        (keyed by source hash) so later launches skip the compiler and start fast.
    #>
    if ('Blade.Native.Power' -as [type]) { return }
    $source = Join-Path $PSScriptRoot 'Blade.Native.cs'
    $code = Get-Content -LiteralPath $source -Raw
    try {
        $seed = '{0}|{1}' -f $PSVersionTable.PSVersion, $code
        $seedBytes = [Text.Encoding]::UTF8.GetBytes($seed)
        $hash = [Convert]::ToHexString([Security.Cryptography.SHA256]::HashData($seedBytes)).Substring(0, 16)
        $cacheDir = Join-Path (Get-BladeDataDir) 'cache'
        $dll = Join-Path $cacheDir "Blade.Native.$hash.dll"
        if (-not (Test-Path -LiteralPath $dll)) {
            New-Item -ItemType Directory -Path $cacheDir -Force | Out-Null
            Get-ChildItem -LiteralPath $cacheDir -Filter 'Blade.Native.*.dll' -ErrorAction SilentlyContinue |
                Remove-Item -Force -ErrorAction SilentlyContinue
            Add-Type -TypeDefinition $code -OutputAssembly $dll -OutputType Library
        }
        Add-Type -LiteralPath $dll
        return
    }
    catch {
        Write-BladeLog WARN "Interop cache unusable ($($_.Exception.Message)); compiling in memory."
    }
    if (-not ('Blade.Native.Power' -as [type])) { Add-Type -TypeDefinition $code }
}

#endregion

#region Results

function Test-BladeSimulation {
    <#
    .SYNOPSIS
        $true while the whole process runs in simulation mode (environment variable
        BLADE_SIMULATE, set by "blade ... -simular"). Every write path checks this, so the
        full menu can be explored, demonstrated or tested without touching the machine.
    #>
    [bool]$env:BLADE_SIMULATE
}

function New-BladeResult {
    <#
    .SYNOPSIS
        One reported step. Status: ok | warn | fail | skip | sim | info.
    #>
    param(
        [Parameter(Mandatory)][string]$Id,
        [Parameter(Mandatory)][string]$Label,
        [Parameter(Mandatory)][ValidateSet('ok', 'warn', 'fail', 'skip', 'sim', 'info')][string]$Status,
        [string]$Detail = '',
        $Before = $null,
        $After = $null
    )
    [pscustomobject]@{
        Id     = $Id
        Label  = $Label
        Status = $Status
        Detail = $Detail
        Before = $Before
        After  = $After
    }
}

function Get-BladeErrorText {
    <# .SYNOPSIS The innermost, human-readable message of an error record (native calls arrive wrapped). #>
    param([Parameter(Mandatory)]$ErrorRecord)
    $ex = $ErrorRecord.Exception
    while ($ex.InnerException) { $ex = $ex.InnerException }
    $ex.Message
}

function Get-BladeNameOfValue {
    <#
    .SYNOPSIS
        Reverse lookup in a name -> raw value table. Returns the name, or 'unknown:<value>'
        when the raw value has no name (the engine does not capture such values: they cannot
        be written back).
    #>
    param(
        [Parameter(Mandatory)][System.Collections.IDictionary]$Table,
        [Parameter(Mandatory)]$Value
    )
    foreach ($name in $Table.Keys) {
        if ($Table[$name] -eq $Value) { return $name }
    }
    "unknown:$Value"
}

#endregion

#region Control registry

function Register-BladeControl {
    <#
    .SYNOPSIS
        Registers a control. Definition keys:
          Id, Label, Group ('windows'|'display'|'nvidia'|'razer'|'battery')
          Kind         'choice' | 'range' | 'mixed' (choices plus a numeric range)
          Choices      array of @{ Value; Label; Hint } or a scriptblock returning that array
          Min/Max/Step/Unit  for 'range' and 'mixed'
          Note         one-line explanation shown in the editor
          Experimental $true when the write path could not be confirmed on this model
          Test         scriptblock -> $null when usable, or the reason it is not
          Get          scriptblock -> canonical current value ('unknown:<n>' for an unnamed raw value)
          Set          scriptblock(param $Value) -> optional note string or dictionary (see Set-BladeControlValue)
          Resolve      scriptblock(param $Value) -> canonical target (throws on invalid input)
          Format       scriptblock(param $Value) -> display text
          UnknownLabel display text for an 'unknown:<n>' value when there is no Format block
          Equals       scriptblock(param $Current, $Target) -> bool (optional)
          Backup/Restore  optional raw save/restore pair used by "restore original"; Backup must return
                          a dictionary with 'ac' and 'dc', and Restore is verified by calling Backup again
          SettleMs     optional wait before the verifying read
          AlwaysWrite  $true to write even when the current value already equals the target
          OnlyWhen     optional @{ Control = '<id>'; Value = '<value>' }: the control only means something
                       while the named control holds that value, so a capture skips it otherwise
          Guard        $false when the guardian must not re-apply it because people legitimately change
                       it by hand (default $true; see Test-BladeControlGuarded)
    #>
    param([Parameter(Mandatory)][System.Collections.IDictionary]$Definition)
    foreach ($required in 'Id', 'Label', 'Group', 'Kind', 'Get', 'Set') {
        if (-not $Definition.Contains($required)) {
            throw "El control '$($Definition['Id'])' no define '$required'."
        }
    }
    if ($Definition.Contains('OnlyWhen')) {
        $condition = $Definition['OnlyWhen']
        $isValid = $condition -is [System.Collections.IDictionary] -and
            $condition.Contains('Control') -and
            $condition.Contains('Value')
        if (-not $isValid) {
            throw "El control '$($Definition['Id'])' define un OnlyWhen sin 'Control' y 'Value'."
        }
    }
    $script:BladeControls[$Definition['Id']] = $Definition
}

function Get-BladeControl {
    <# .SYNOPSIS Control definitions in registration (= application) order. Unknown ids throw. #>
    param([string]$Id)
    if ($Id) {
        if (-not $script:BladeControls.Contains($Id)) { throw "Control desconocido: '$Id'." }
        return $script:BladeControls[$Id]
    }
    @($script:BladeControls.Values)
}

function Test-BladeControl {
    <# .SYNOPSIS $null when the control can be used right now, otherwise the reason. #>
    param([Parameter(Mandatory)][string]$Id)
    $control = Get-BladeControl -Id $Id
    if (-not $control.Contains('Test')) { return $null }
    try { & $control['Test'] }
    catch { Get-BladeErrorText $_ }
}

function Get-BladeControlChoice {
    <# .SYNOPSIS The control's choices as an array of @{ Value; Label; Hint } (empty for pure ranges). #>
    param([Parameter(Mandatory)][string]$Id)
    $control = Get-BladeControl -Id $Id
    if (-not $control.Contains('Choices')) { return @() }
    $choices = $control['Choices']
    if ($choices -is [scriptblock]) { $choices = & $choices }
    @($choices)
}

function Get-BladeControlValue {
    <# .SYNOPSIS Current canonical value, or $null when unavailable or unreadable. #>
    param([Parameter(Mandatory)][string]$Id)
    $control = Get-BladeControl -Id $Id
    if (Test-BladeControl -Id $Id) { return $null }
    try { & $control['Get'] }
    catch {
        Write-BladeLog WARN "Reading '$Id' failed: $(Get-BladeErrorText $_)"
        $null
    }
}

function Test-BladeControlApplies {
    <#
    .SYNOPSIS
        $true unless the control declares OnlyWhen and the control it names does not currently
        hold that value (or cannot be read). An undeclared OnlyWhen always applies.
    #>
    param([Parameter(Mandatory)][string]$Id)
    $control = Get-BladeControl -Id $Id
    if (-not $control.Contains('OnlyWhen')) { return $true }
    $condition = $control['OnlyWhen']
    $current = Get-BladeControlValue -Id $condition['Control']
    Test-BladeControlEqual -Id $condition['Control'] -Current $current -Target $condition['Value']
}

function Test-BladeControlGuarded {
    <# .SYNOPSIS $true unless the control declares Guard = $false (brightness and the charge limit). #>
    param([Parameter(Mandatory)][string]$Id)
    $control = Get-BladeControl -Id $Id
    -not ($control.Contains('Guard') -and -not $control['Guard'])
}

function Get-BladeOnlyWhenText {
    <# .SYNOPSIS Spanish phrase for a control's OnlyWhen condition ("solo actúa con «X» en «Y»"), or $null. #>
    param([Parameter(Mandatory)][string]$Id)
    $control = Get-BladeControl -Id $Id
    if (-not $control.Contains('OnlyWhen')) { return $null }
    $condition = $control['OnlyWhen']
    $parent = Get-BladeControl -Id $condition['Control']
    $valueText = Format-BladeControlValue -Id $condition['Control'] -Value $condition['Value']
    "solo actúa con «$($parent['Label'])» en «$valueText»"
}

function Format-BladeControlValue {
    <# .SYNOPSIS Display text for a canonical value ('—' for $null). #>
    param(
        [Parameter(Mandatory)][string]$Id,
        $Value
    )
    if ($null -eq $Value) { return '—' }
    $control = Get-BladeControl -Id $Id
    if ($control.Contains('Format')) { return [string](& $control['Format'] $Value) }
    foreach ($choice in (Get-BladeControlChoice -Id $Id)) {
        if ("$($choice['Value'])" -eq "$Value") { return [string]$choice['Label'] }
    }
    $isUnknown = "$Value" -match '^unknown:'
    if ($isUnknown -and $control.Contains('UnknownLabel')) { return [string]$control['UnknownLabel'] }
    $unit = if ($control.Contains('Unit')) { " $($control['Unit'])" } else { '' }
    "$Value$unit"
}

function Resolve-BladeControlValue {
    <# .SYNOPSIS Validates user/profile input and returns the canonical target value. Throws on invalid input. #>
    param(
        [Parameter(Mandatory)][string]$Id,
        [Parameter(Mandatory)]$Value
    )
    $control = Get-BladeControl -Id $Id
    if ($control.Contains('Resolve')) { return & $control['Resolve'] $Value }
    foreach ($choice in (Get-BladeControlChoice -Id $Id)) {
        if ("$($choice['Value'])" -eq "$Value") { return $choice['Value'] }
    }
    if ($control['Kind'] -in 'range', 'mixed') {
        $number = 0
        $isNumber = [int]::TryParse("$Value", [ref]$number)
        $isInRange = $isNumber -and $number -ge $control['Min'] -and $number -le $control['Max']
        if ($isInRange) { return $number }
        throw "Valor no válido '$Value' (rango $($control['Min'])–$($control['Max']))."
    }
    $allowed = (Get-BladeControlChoice -Id $Id | ForEach-Object { $_['Value'] }) -join ', '
    throw "Valor no válido '$Value' (admitidos: $allowed)."
}

function Test-BladeControlEqual {
    param(
        [Parameter(Mandatory)][string]$Id,
        $Current,
        $Target
    )
    if ($null -eq $Current) { return $false }
    $control = Get-BladeControl -Id $Id
    if ($control.Contains('Equals')) { return [bool](& $control['Equals'] $Current $Target) }
    "$Current" -eq "$Target"
}

function Set-BladeControlValue {
    <#
    .SYNOPSIS
        Changes one control and reports what happened as a result object.
        Flow: availability -> validate -> read -> (skip if already there) -> write -> read back -> verify.
        With -Simulate nothing is written; the result says what would change.
    #>
    param(
        [Parameter(Mandatory)][string]$Id,
        [Parameter(Mandatory)]$Value,
        [switch]$Simulate
    )
    $control = Get-BladeControl -Id $Id
    $label = [string]$control['Label']
    if (Test-BladeSimulation) { $Simulate = $true }

    $reason = Test-BladeControl -Id $Id
    if ($reason) {
        return New-BladeResult -Id $Id -Label $label -Status skip -Detail "No disponible: $reason"
    }

    try { $target = Resolve-BladeControlValue -Id $Id -Value $Value }
    catch { return New-BladeResult -Id $Id -Label $label -Status fail -Detail (Get-BladeErrorText $_) }

    $before = Get-BladeControlValue -Id $Id
    $beforeText = Format-BladeControlValue -Id $Id -Value $before
    $targetText = Format-BladeControlValue -Id $Id -Value $target
    # Controls flagged AlwaysWrite cannot trust their own read-back enough to skip a write.
    $same = Test-BladeControlEqual -Id $Id -Current $before -Target $target
    $alwaysWrite = $control.Contains('AlwaysWrite') -and $control['AlwaysWrite']
    if ($same -and -not $alwaysWrite) {
        return New-BladeResult -Id $Id -Label $label -Status skip -Detail "Ya estaba en $targetText" `
            -Before $before -After $before
    }
    if ($Simulate) {
        $plan = if ($same) { "Se reenviaría $targetText" } else { "$beforeText → $targetText" }
        return New-BladeResult -Id $Id -Label $label -Status sim -Detail $plan -Before $before -After $target
    }

    # A Set block may return nothing, a note string, or a dictionary with:
    #   Note     text to show next to the result
    #   Accept   the value it had to settle for instead of the requested one (reported as a warning)
    #   Verified $true when it confirmed the change itself (e.g. with the fan tachometer),
    #            for hardware whose read-back register is not reliable
    $note = $null
    $okStatus = 'ok'
    $verified = $false
    try {
        $output = @(& $control['Set'] $target)
        if ($output.Count -gt 0) { $note = $output[-1] }
    }
    catch {
        $message = Get-BladeErrorText $_
        Write-BladeLog ERROR "Writing '$Id' = '$target' failed: $message"
        return New-BladeResult -Id $Id -Label $label -Status fail -Detail $message -Before $before
    }
    if ($note -is [System.Collections.IDictionary]) {
        if ($note.Contains('Accept')) {
            $target = $note['Accept']
            $targetText = Format-BladeControlValue -Id $Id -Value $target
            $okStatus = 'warn'
        }
        if ($note.Contains('Verified') -and $note['Verified']) { $verified = $true }
        $note = $note['Note']
    }
    $suffix = if ($note) { " · $note" } else { '' }
    if ($verified) {
        Write-BladeLog INFO "'$Id': $beforeText -> $targetText$suffix"
        return New-BladeResult -Id $Id -Label $label -Status $okStatus `
            -Detail "$beforeText → $targetText$suffix" -Before $before -After $target
    }
    if ($control.Contains('SettleMs')) { Start-Sleep -Milliseconds $control['SettleMs'] }

    $after = Get-BladeControlValue -Id $Id
    $afterText = Format-BladeControlValue -Id $Id -Value $after
    if ($null -eq $after) {
        Write-BladeLog WARN "'$Id' = '$target' applied but could not be read back."
        $unverified = "Aplicado $targetText, pero no se pudo leer para verificar$suffix"
        return New-BladeResult -Id $Id -Label $label -Status warn -Detail $unverified -Before $before
    }
    if (Test-BladeControlEqual -Id $Id -Current $after -Target $target) {
        $change = if ($same) { "$afterText (reenviado)" } else { "$beforeText → $afterText" }
        Write-BladeLog INFO "'$Id': $change$suffix"
        return New-BladeResult -Id $Id -Label $label -Status $okStatus -Detail "$change$suffix" `
            -Before $before -After $after
    }
    Write-BladeLog ERROR "'$Id': asked for '$target' but the machine reports '$after'."
    $mismatch = "Se pidió $targetText pero el equipo informa $afterText$suffix"
    New-BladeResult -Id $Id -Label $label -Status fail -Detail $mismatch -Before $before -After $after
}

#endregion
