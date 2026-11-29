#requires -Version 7.0
<#
.SYNOPSIS
    blade — centro de control para el Razer Blade: perfiles de rendimiento, ventiladores,
    pantalla, energía de Windows, GPU NVIDIA y batería desde la consola.
.DESCRIPTION
    blade -config            menú interactivo completo
    blade -<perfil>          aplica un perfil (-ultra -gaming -developer -medio -daily -meeting -eco)
    blade -verificar [perfil] comprueba que el perfil está realmente en vigor
    blade -guardian [on|off|pausa|reanudar]  vigila que el perfil siga en vigor
    blade -ayuda             todos los comandos
    Los argumentos se analizan a mano para aceptar -config, --config, /config o config.
#>

$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest

# The scheduled guardian run draws nothing, so it skips the interface files and starts faster.
$isHeadless = $args.Count -gt 0 -and "$($args[0])" -match '^(--?|/)?guardian-?run$'
$parts = 'Core', 'Config', 'Windows', 'Nvidia', 'Razer', 'Amd', 'Engine', 'Guardian', 'Cli'
if (-not $isHeadless) { $parts += 'UI', 'Menu' }
foreach ($part in $parts) {
    . (Join-Path $PSScriptRoot "lib\Blade.$part.ps1")
}

# Shortcut commands that set a single control: command -> control id.
$script:BladeShortcutControls = @{
    fan = 'fan'; hz = 'refreshRate'; brightness = 'brightness'; charge = 'chargeLimit'
}

function Get-BladeExitCode {
    <# .SYNOPSIS 1 when any result failed, otherwise 0. #>
    param([object[]]$Results)
    if ((Get-BladeResultSummary -Results $Results).HasFailure) { 1 } else { 0 }
}

function Format-BladeTitle {
    <# .SYNOPSIS A result-view title, marked as a simulation when it is one. #>
    param([Parameter(Mandatory)][string]$Text, [switch]$Simulate)
    if ($Simulate) { "$Text (simulación)" } else { $Text }
}

function Invoke-BladeProfileCommand {
    <# .SYNOPSIS blade -<profile id> or -perfil <id>: applies a profile. Returns the exit code. #>
    param([Parameter(Mandatory)]$Request)
    $profiles = @(Get-BladeProfile)
    $id = $Request.Command
    if ($Request.Command -eq 'profile') { $id = $Request.Operands | Select-Object -First 1 }
    if (-not $id) {
        Show-BladeErrorView -Message "Indica el perfil: blade -perfil <$($profiles.Id -join '|')>"
        return 2
    }
    $preset = $profiles | Where-Object Id -eq $id | Select-Object -First 1
    if (-not $preset) {
        Show-BladeErrorView -Message "Perfil desconocido «$id». Disponibles: $($profiles.Id -join ', ')"
        return 2
    }
    $simulate = [bool]$Request.Simulate
    $results = @(Invoke-BladeProfile -Id $preset.Id -Simulate:$simulate)
    $title = Format-BladeTitle -Text "Perfil «$($preset.Name)»" -Simulate:$simulate
    Show-BladeResultView -Title $title -Results $results
    Get-BladeExitCode $results
}

function Invoke-BladeVerifyCommand {
    <# .SYNOPSIS blade -verificar [id]: checks that a profile is in force. Returns 1 when anything failed. #>
    param([Parameter(Mandatory)]$Request)
    $id = $Request.Operands | Select-Object -First 1
    $preset = if ($id) { @(Get-BladeProfile) | Where-Object Id -eq $id | Select-Object -First 1 }
    else { Get-BladeLastProfile }
    if ($id -and -not $preset) {
        $known = (Get-BladeProfileId) -join ', '
        Show-BladeErrorView -Message "Perfil desconocido «$id». Disponibles: $known"
        return 2
    }
    $results = if ($preset) { @(Get-BladeProfileCheck -Id $preset.Id) } else { @(Get-BladeProfileCheck) }
    $profileName = if ($preset) { [string]$preset.Name } else { '' }
    Show-BladeVerifyView -ProfileName $profileName -Results $results
    Get-BladeExitCode $results
}

function Invoke-BladeControlCommand {
    <# .SYNOPSIS blade -set <control> <valor> and the single-control shortcuts. Returns the exit code. #>
    param([Parameter(Mandatory)]$Request)
    $operands = @($Request.Operands)
    if ($Request.Command -eq 'set') {
        if ($operands.Count -lt 2) {
            Show-BladeErrorView -Message 'Uso: blade -set <control> <valor>   (lista de controles: blade -controles)'
            return 2
        }
        $controlId, $value = $operands[0], $operands[1]
    }
    else {
        if ($operands.Count -lt 1) {
            Show-BladeErrorView -Message 'Falta el valor. Ejemplo: blade -ventilador max · blade -hz 60 · blade -brillo 40 · blade -carga 80'
            return 2
        }
        $controlId, $value = $script:BladeShortcutControls[$Request.Command], $operands[0]
    }
    $control = Get-BladeControl | Where-Object { $_['Id'] -eq $controlId } | Select-Object -First 1
    if (-not $control) {
        Show-BladeErrorView -Message "Control desconocido «$controlId». Lista: blade -controles"
        return 2
    }
    $simulate = [bool]$Request.Simulate
    $results = @(Invoke-BladeControlChange -Id $control['Id'] -Value $value -Simulate:$simulate)
    $title = Format-BladeTitle -Text $control['Label'] -Simulate:$simulate
    Show-BladeResultView -Title $title -Results $results
    Get-BladeExitCode $results
}

function Get-BladeAutoStatusResult {
    <# .SYNOPSIS One info result describing the automatic switch. #>
    $auto = Get-BladeAuto
    $state = if ($auto.Enabled) { 'Activado' } else { 'Desactivado (actívalo con: blade -auto on)' }
    $detail = "$state · con corriente → $($auto.OnAC) · con batería → $($auto.OnBattery)"
    New-BladeResult -Id auto -Label 'Cambio automático' -Status info -Detail $detail
}

function Invoke-BladeAutoCommand {
    <# .SYNOPSIS blade -auto [on|off]: no operand shows the state. Returns the exit code. #>
    param([Parameter(Mandatory)]$Request)
    $operand = "$($Request.Operands | Select-Object -First 1)"
    $action = ConvertTo-BladeWord $operand
    $isOn = $action -in 'on', 'activar', 'si'
    $isOff = $action -in 'off', 'desactivar', 'no'
    if ($action -and -not $isOn -and -not $isOff) {
        Show-BladeErrorView -Message "No entiendo «$operand». Uso: blade -auto on|off (sin argumento muestra el estado)."
        return 2
    }
    $results = if ($isOn) { @(Enable-BladeAuto) }
    elseif ($isOff) { @(Disable-BladeAuto) }
    else { @(Get-BladeAutoStatusResult) }
    Show-BladeResultView -Title 'Cambio automático corriente / batería' -Results $results
    Get-BladeExitCode $results
}

function Get-BladeGuardianStatusResult {
    <# .SYNOPSIS The guardian's state, what has drifted right now and its latest corrections, as results. #>
    $guardian = Get-BladeGuardian
    $text = Format-BladeGuardianText -Guardian $guardian
    $results = [System.Collections.Generic.List[object]]::new()
    $results.Add((New-BladeResult -Id guardian -Label 'Guardián de perfil' -Status info -Detail $text))
    if ($guardian.Enabled) {
        foreach ($drift in @(Get-BladeGuardDrift)) { $results.Add($drift) }
    }
    foreach ($entry in @($guardian.Corrections | Select-Object -Last 5)) {
        $when = if ($entry.At) { $entry.At.ToString('dd/MM HH:mm') } else { '?' }
        $detail = "$($entry.From) → $($entry.To) ($($entry.Reason))"
        $label = "Corrección $when · $($entry.Label)"
        $results.Add((New-BladeResult -Id $entry.Id -Label $label -Status info -Detail $detail))
    }
    $results.ToArray()
}

function Invoke-BladeGuardianCommand {
    <# .SYNOPSIS blade -guardian [on|off|pausa [minutos]|reanudar]: no operand shows the state. #>
    param([Parameter(Mandatory)]$Request)
    $operands = @($Request.Operands)
    $action = ConvertTo-BladeWord "$($operands | Select-Object -First 1)"
    $isOn = $action -in 'on', 'activar', 'si'
    $isOff = $action -in 'off', 'desactivar', 'no'
    $isPause = $action -in 'pausa', 'pausar', 'pause'
    $isResume = $action -in 'reanudar', 'reanuda', 'resume', 'continuar'
    $minutes = 60
    $hasMinutes = $operands.Count -eq 2 -and [int]::TryParse($operands[1], [ref]$minutes)
    $isMinutesOk = $hasMinutes -and $minutes -ge 1 -and $minutes -le 1440
    $isShape = $operands.Count -le 1 -or ($isPause -and $isMinutesOk)
    if (($action -and -not ($isOn -or $isOff -or $isPause -or $isResume)) -or -not $isShape) {
        $usage = 'Uso: blade -guardian [on|off|pausa [minutos 1-1440]|reanudar] (sin argumento, el estado).'
        Show-BladeErrorView -Message "No entiendo «$($operands -join ' ')». $usage"
        return 2
    }
    $results = if ($isOn) { @(Enable-BladeGuardian) }
    elseif ($isOff) { @(Disable-BladeGuardian) }
    elseif ($isPause) { @(Suspend-BladeGuardian -Minutes $minutes) }
    elseif ($isResume) { @(Resume-BladeGuardian) }
    else { @(Get-BladeGuardianStatusResult) }
    Show-BladeResultView -Title 'Guardián de perfil' -Results $results
    Get-BladeExitCode $results
}

function Invoke-BladeCommand {
    <# .SYNOPSIS Runs one parsed request and returns the process exit code (0 ok, 1 failure, 2 usage error). #>
    param([Parameter(Mandatory)]$Request)
    $simulate = [bool]$Request.Simulate
    $unexpected = Get-BladeUnexpectedOperand -Request $Request
    if ($unexpected) {
        if ($isHeadless) {
            # The scheduled run has no console and no interface functions: log and stop.
            Write-BladeLog WARN "Headless run refused: unexpected argument '$unexpected'."
            return 2
        }
        Show-BladeErrorView -Message "Argumento inesperado «$unexpected». No se ha cambiado nada. Ayuda: blade -ayuda"
        return 2
    }
    switch ($Request.Command) {
        'menu' {
            Show-BladeMainMenu
            return 0
        }
        { $_ -eq 'profile' -or $_ -in $script:BladeProfileCommands } {
            return Invoke-BladeProfileCommand -Request $Request
        }
        'verify' { return Invoke-BladeVerifyCommand -Request $Request }
        { $_ -in 'set', 'fan', 'hz', 'brightness', 'charge' } {
            return Invoke-BladeControlCommand -Request $Request
        }
        'status' {
            $snapshot = Get-BladeSnapshot
            if ($Request.Json) { [Console]::Out.WriteLine(($snapshot | ConvertTo-Json -Depth 6)) }
            else { Show-BladeStatusView -Snapshot $snapshot }
            return 0
        }
        'controls' {
            Show-BladeControlListView
            return 0
        }
        'monitor' {
            Show-BladeMonitorView
            return 0
        }
        'doctor' {
            $results = @(Get-BladeDiagnostic)
            if ($Request.Json) { [Console]::Out.WriteLine((ConvertTo-Json -InputObject $results -Depth 4)) }
            else { Show-BladeDoctorView -Results $results }
            return Get-BladeExitCode $results
        }
        'restore' {
            $results = @(Restore-BladeOriginal -Simulate:$simulate)
            $title = Format-BladeTitle -Text 'Restaurar estado original' -Simulate:$simulate
            Show-BladeResultView -Title $title -Results $results
            return Get-BladeExitCode $results
        }
        'auto' { return Invoke-BladeAutoCommand -Request $Request }
        'guardian' { return Invoke-BladeGuardianCommand -Request $Request }
        'guardianrun' {
            # Run by the scheduled task with no console: act and log, draw nothing.
            $results = @(Invoke-BladeGuardian -Simulate:$simulate)
            return Get-BladeExitCode $results
        }
        'selftest' { return Show-BladeSelfTestView -AssumeYes:([bool]$Request.Yes) }
        'version' {
            [Console]::Out.WriteLine("blade $((Get-BladeInfo).Version)")
            return 0
        }
        'help' {
            Show-BladeHelpView
            return 0
        }
        default {
            $word = $Request.Operands | Select-Object -First 1
            Show-BladeErrorView -Message "No reconozco «$word». Escribe blade -ayuda para ver los comandos."
            return 2
        }
    }
}

$exitCode = 1
try {
    $request = Read-BladeArguments -Arguments $args -ProfileId (Get-BladeProfileId)
    # -simular puts the whole process in simulation mode, menus included: nothing is written.
    if ($request.Simulate) { $env:BLADE_SIMULATE = '1' }
    Initialize-Blade
    # Only the trailing integer is the exit code; anything a view leaked to the pipeline is dropped.
    $output = @(Invoke-BladeCommand -Request $request)
    $exitCode = [int]($output | Where-Object { $_ -is [int] } | Select-Object -Last 1)
}
catch {
    $message = Get-BladeErrorText $_
    Write-BladeLog ERROR "Unhandled error: $message | $($_.ScriptStackTrace -replace '\s+', ' ')"
    # Without the interface files (headless run) the error goes straight to stderr.
    if (Get-Command Show-BladeErrorView -ErrorAction SilentlyContinue) {
        try { Show-BladeErrorView -Message $message }
        catch { [Console]::Error.WriteLine("blade: $message") }
    }
    else { [Console]::Error.WriteLine("blade: $message") }
    $exitCode = 1
}
finally {
    # Whatever happened (including Ctrl+C), give the console back as we found it.
    try { Reset-BladeUI }
    catch {
        # Restoring the console must never replace the real exit code.
    }
}
exit $exitCode
