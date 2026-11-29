#Requires -Version 7.0
<#
 menu-smoke.ps1 - walks every screen of "blade -config" end to end in simulation mode.

   pwsh -NoProfile -File tests\menu-smoke.ps1

 Runs blade.ps1 (next to this test folder) in a child pwsh with scripted keys at three widths.
 It never changes the machine: the child gets BLADE_SIMULATE=1 and a fresh temporary
 BLADE_HOME (both set here, and checked again right before every launch), and the test refuses
 to start a child that does not have them. What it reads (sensors, power status) is read-only.

 Per width it asserts: exit code 0, no line wider than the UI width, the output shows simulated
 results, no exception or error marker in the output or in the log, and that every screen of the
 walk was really reached (a key script that drifts would otherwise pass without testing anything).
 Exit code 0 = every check passed, 1 = at least one failed.
#>
[CmdletBinding()]
param()

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$script:BladeScript = (Resolve-Path (Join-Path $PSScriptRoot '..\blade.ps1')).Path
$script:ChildTimeoutMs = 300000
$script:Widths = 72, 80, 110

# One entry per screen: the keys it consumes, and a marker that proves the screen was drawn.
# Main-menu keys: digits 1-7 for the seven built-in profiles, a letter per fine-tuning group
# (V fans, L display, W windows, N NVIDIA, A AMD, B battery) and per tool.
$script:Walk = @(
    @{ Name = 'first profile'; Keys = '1,Enter'; Marker = 'Aplicando el perfil' }
    @{ Name = 'seventh profile'; Keys = '7,Enter'; Marker = 'Aplicando el perfil «Ultra ahorro»' }
    @{ Name = 'fan group'; Keys = 'V,Escape'; Marker = 'VENTILADORES Y MODO RAZER' }
    @{ Name = 'display group'; Keys = 'L,Escape'; Marker = 'PANTALLA' }
    @{ Name = 'windows group'; Keys = 'W,Escape'; Marker = 'ENERGÍA DE WINDOWS' }
    @{ Name = 'nvidia group'; Keys = 'N,Escape'; Marker = 'PROGRAMAS QUE MANTIENEN DESPIERTA' }
    @{ Name = 'AMD group'; Keys = 'A,Escape'; Marker = 'AMD RADEON' }
    @{ Name = 'battery group'; Keys = 'B,Escape'; Marker = 'ESTADO DE LA BATERÍA' }
    # With a profile applied the check either finds everything in place (one key to leave, then Enter
    # re-opens the tool from the menu and N leaves it) or finds differences (S re-applies, Enter leaves
    # the result, N declines the second offer). Both paths consume the same four keys.
    @{ Name = 'verify profile'; Keys = 'E,S,Enter,N'; Marker = 'Verificación del perfil «Equilibrado»' }
    @{ Name = 'enable guardian'; Keys = 'G,1,Enter'; Marker = 'Se activaría. Activado' }
    @{ Name = 'guardian detail'; Keys = '4,Enter'; Marker = 'ÚLTIMAS CORRECCIONES' }
    @{ Name = 'enable auto'; Keys = '5,Enter'; Marker = 'Se activaría: Con corriente' }
    @{ Name = 'choose AC profile'; Keys = '6,7,Enter,Escape'; Marker = 'Se guardaría: Con corriente' }
    @{ Name = 'cancel Synapse shutdown'; Keys = 'S,Enter'; Marker = '¿Cerrar Synapse?' }
    @{ Name = 'confirm Synapse shutdown'; Keys = 'S,S,Enter'; Marker = 'RazerAppEngine hasta' }
    @{ Name = 'diagnostics'; Keys = 'D,Enter'; Marker = '› Diagnóstico' }
    @{ Name = 'help'; Keys = 'H,Enter'; Marker = 'blade -guardian on|off|reanudar' }
    @{ Name = 'self-test'; Keys = 'P,S,Enter'; Marker = 'RESULTADO DE LA AUTOPRUEBA' }
    @{ Name = 'monitor'; Keys = 'M,1,Q'; Marker = 'aplicado:' }
    @{ Name = 'save as original'; Keys = 'O,S,Enter'; Marker = 'Se guardaría el estado actual' }
    @{ Name = 'vendor apps'; Keys = 'F,Escape'; Marker = 'APLICACIONES DEL FABRICANTE' }
    @{ Name = 'quit'; Keys = 'Q'; Marker = '' }
)
# The verification tool before any profile was applied: it says so and points to the profiles.
$script:NoProfileWalk = @(
    @{ Name = 'verify without a profile'; Keys = 'E,Enter'; Marker = 'Aún no has aplicado ningún perfil' }
    @{ Name = 'quit'; Keys = 'Q'; Marker = '' }
)
# The profile that state.json names as the last applied one in the main walk (a simulated run never
# records one by itself).
$script:ProfileSeed = @{ State = @{ lastProfile = 'medio' } }
$script:GuardianWalk = @(
    @{ Name = 'paused guardian'; Keys = 'G'; Marker = 'Última revisión' }
    @{ Name = 'pause guardian'; Keys = '2,Enter,Enter'; Marker = 'Se pondría en pausa 60 min' }
    @{ Name = 'resume guardian'; Keys = '3,Enter'; Marker = 'Se reanudaría' }
    @{ Name = 'guardian history'; Keys = '4,Enter,Escape'; Marker = 'ÚLTIMAS CORRECCIONES' }
    @{ Name = 'quit'; Keys = 'Q'; Marker = '' }
)
# Every selectable row of the main menu shows its hotkey.
$script:HotkeyMarkers = '1', '2', '3', '4', '5', '6', '7', 'V', 'L', 'W', 'N', 'A', 'B',
'M', 'E', 'G', 'S', 'D', 'P', 'R', 'O', 'F', 'H', 'Q'
# The profile picked on the automatic-switch screen must come back on the next redraw of that screen.
$script:AutoPickPattern = 'Perfil con corriente.*Ultra ahorro'
# Things that must never appear: the menu's own error note, and PowerShell error text.
$script:ErrorPatterns = @(
    '(?m)^\s*[▌|]\s+ERROR\s{2}'
    'Exception'
    'at <ScriptBlock>'
    'ParserError'
    'is not recognized'
    'Cannot bind'
    'Cannot index'
    'You cannot call'
    'null-valued expression'
    'The term '
    'Windows avisa a blade'
    'El perfil gráfico de AMD no se puede cambiar'
)
# Log lines written by the menu's own error paths (English by design).
$script:MenuLogPatterns = @(
    'Menu choice', 'Action failed', 'Self-test interrupted', 'Could not read the machine state'
)

$script:Checks = [System.Collections.Generic.List[object]]::new()
function Add-Check {
    param([string]$Name, [bool]$Ok, [string]$Info = '')
    $script:Checks.Add([pscustomobject]@{ Name = $Name; Ok = $Ok; Info = $Info })
}

function New-ChildEnvironment {
    # The environment of one child: simulation on, a fresh BLADE_HOME, plain scripted UI.
    param([int]$Width, [object[]]$Walk)
    $dataDir = Join-Path ([System.IO.Path]::GetTempPath()) ("blade-smoke-" + [guid]::NewGuid().ToString('N'))
    $null = New-Item -ItemType Directory -Path $dataDir
    return @{
        BLADE_SIMULATE = '1'
        BLADE_HOME = $dataDir
        BLADE_UI_KEYS = (($Walk | ForEach-Object { $_.Keys }) -join ',')
        BLADE_UI_WIDTH = [string]$Width
        NO_COLOR = '1'
    }
}

function Assert-SafeEnvironment {
    # Fails fast unless this test itself asked for simulation and a throwaway data folder.
    param([hashtable]$Environment)
    if ($Environment['BLADE_SIMULATE'] -ne '1') {
        throw 'menu-smoke refuses to run: BLADE_SIMULATE=1 is not set for the child process.'
    }
    $dataDir = [string]$Environment['BLADE_HOME']
    $temp = [System.IO.Path]::GetFullPath([System.IO.Path]::GetTempPath())
    $isTemp = $false
    if ($dataDir) {
        $full = [System.IO.Path]::GetFullPath($dataDir)
        $isTemp = $full.StartsWith($temp, [StringComparison]::OrdinalIgnoreCase)
    }
    if (-not $isTemp -or -not (Test-Path -LiteralPath $dataDir -PathType Container)) {
        throw 'menu-smoke refuses to run: BLADE_HOME is not a temporary folder created for this run.'
    }
    if (@(Get-ChildItem -LiteralPath $dataDir -Force).Count -gt 0) {
        throw 'menu-smoke refuses to run: BLADE_HOME is not empty, so it is not a fresh folder.'
    }
}

function New-GuardianSeed {
    $now = Get-Date
    return @{
        Config = @{ guardian = @{ enabled = $true } }
        State = @{
            intent = @{ cpuBoost = 'efficient' }
            guard = @{
                pausedUntil = $now.AddHours(1).ToString('s')
                lastRun = $now.ToString('s')
                conflicts = @{
                    cpuBoost = @{
                        count = 3; firstAt = $now.AddMinutes(-10).ToString('s')
                        pausedUntil = $now.AddHours(2).ToString('s')
                    }
                }
                corrections = @(
                    @{
                        at = $now.ToString('s'); id = 'cpuBoost'
                        from = 'aggressive'; to = 'efficient'; reason = 'timer'
                    }
                )
            }
        }
    }
}

function Write-ChildSeed {
    param([string]$Directory, [hashtable]$Seed)
    foreach ($name in $Seed.Keys) {
        $path = Join-Path $Directory "$($name.ToLowerInvariant()).json"
        $Seed[$name] | ConvertTo-Json -Depth 8 | Set-Content -LiteralPath $path -Encoding utf8
    }
}

function Invoke-BladeChild {
    # Check the fresh fixture directory before adding any seed files or launching blade.
    param([hashtable]$Environment, [hashtable]$Seed)
    Assert-SafeEnvironment $Environment
    Write-ChildSeed $Environment['BLADE_HOME'] $Seed
    $info = [System.Diagnostics.ProcessStartInfo]::new((Get-Process -Id $PID).Path)
    foreach ($argument in '-NoProfile', '-File', $script:BladeScript, '-config', '-simular') {
        $info.ArgumentList.Add($argument)
    }
    $info.RedirectStandardInput = $true
    $info.RedirectStandardOutput = $true
    $info.RedirectStandardError = $true
    $info.StandardOutputEncoding = [System.Text.Encoding]::UTF8
    $info.StandardErrorEncoding = [System.Text.Encoding]::UTF8
    $info.UseShellExecute = $false
    # Whatever the caller exported for the interface must not change what this test sees.
    foreach ($name in 'BLADE_UI_COLOR', 'BLADE_UI_ASCII', 'BLADE_UI_HEIGHT') {
        $null = $info.Environment.Remove($name)
    }
    foreach ($name in $Environment.Keys) { $info.Environment[$name] = $Environment[$name] }
    $process = [System.Diagnostics.Process]::Start($info)
    $process.StandardInput.Close()
    $output = $process.StandardOutput.ReadToEndAsync()
    $errors = $process.StandardError.ReadToEndAsync()
    $finished = $process.WaitForExit($script:ChildTimeoutMs)
    if (-not $finished) { $process.Kill($true) }
    $process.WaitForExit()
    return @{
        ExitCode = $process.ExitCode; Output = $output.Result; Error = $errors.Result
        TimedOut = (-not $finished)
    }
}

function Test-ChildRun {
    param(
        [int]$Width, [object[]]$Walk, [string]$Label, [hashtable]$Seed = @{},
        [scriptblock]$Verify
    )
    $environment = New-ChildEnvironment $Width $Walk
    try {
        $run = Invoke-BladeChild $environment $Seed
        $text = $run.Output
        $lines = $text -split "`r?`n"
        Add-Check "${Label}: finished within the time limit" (-not $run.TimedOut)
        Add-Check "${Label}: exit code 0" ($run.ExitCode -eq 0) "exit code $($run.ExitCode)"
        $wide = @($lines | Where-Object { $_.Length -gt $Width })
        $example = $wide | Select-Object -First 1
        $wideInfo = "$($wide.Count) lines, e.g. [$example]"
        Add-Check "${Label}: no line wider than $Width" ($wide.Count -eq 0) $wideInfo
        Add-Check "${Label}: nothing on stderr" ([string]::IsNullOrWhiteSpace($run.Error)) $run.Error
        $found = @($script:ErrorPatterns | Where-Object { $text -cmatch $_ })
        $foundInfo = $found -join ' | '
        Add-Check "${Label}: no exception or error marker in the output" ($found.Count -eq 0) $foundInfo
        $logPath = Join-Path $environment['BLADE_HOME'] 'blade.log'
        $log = if (Test-Path -LiteralPath $logPath) { Get-Content -LiteralPath $logPath -Raw } else { '' }
        $logged = @($script:MenuLogPatterns | Where-Object { $log.Contains($_) })
        Add-Check "${Label}: no menu error in the log" ($logged.Count -eq 0) ($logged -join ' | ')
        $unreached = $Walk | Where-Object { $_.Marker -and -not $text.Contains($_.Marker) }
        $missing = @($unreached | ForEach-Object { $_.Name })
        $missingText = 'missing: ' + ($missing -join ', ')
        Add-Check "${Label}: every screen of the walk was reached" ($missing.Count -eq 0) $missingText
        if ($Verify) { & $Verify $Label $text }
    } finally {
        Remove-Item -LiteralPath $environment['BLADE_HOME'] -Recurse -Force -ErrorAction SilentlyContinue
    }
}

function Test-FullWalk {
    # Checks that only make sense when the whole walk ran.
    param([string]$Label, [string]$Text)
    Add-Check "${Label}: results are marked as simulated" $Text.Contains('SIMULADO')
    Add-Check "${Label}: the automatic-switch pick is shown again" ($Text -match $script:AutoPickPattern)
    $main = $Text -split 'Aplicando el perfil', 2 | Select-Object -First 1
    $absent = @($script:HotkeyMarkers | Where-Object { -not $main.Contains("[$_]") })
    $absentInfo = 'missing: ' + ($absent -join ' ')
    Add-Check "${Label}: every main-menu row shows its hotkey" ($absent.Count -eq 0) $absentInfo
    $warning = 'Se cerrará RazerAppEngine hasta el siguiente inicio de sesión.'
    $lighting = 'Se pierden los efectos de iluminación del teclado hasta el siguiente inicio de sesión.'
    $flattened = $Text -replace '\s+', ' '
    $result = 'Se cerraría hasta el próximo inicio de sesión|No estaba abierto'
    Add-Check "${Label}: Synapse warning covers process and keyboard lighting" (
        $flattened.Contains($warning) -and $flattened.Contains($lighting)
    )
    Add-Check "${Label}: default declines Synapse shutdown" ($Text -match '¿Cerrar Synapse\?\s+No')
    $confirmed = $flattened -match "¿Cerrar Synapse\? Sí.*($result)"
    Add-Check "${Label}: Synapse result follows confirmation" $confirmed
    Add-Check "${Label}: help includes guardian pause syntax" ($Text.Contains('blade -guardian pausa [min]'))
    Add-Check "${Label}: help retains dynamic profile commands" ($Text.Contains('blade -gaming'))
    $differs = $Text.Contains('DISTINTO')
    $offered = $Text.Contains('¿Volver a aplicar')
    $reads = if ($differs) { $offered } else { $Text.Contains('en su sitio') }
    $offerName = "${Label}: the verification offers a re-apply exactly when something differs"
    Add-Check $offerName $reads "differs=$differs"
}

function Test-GuardianWalk {
    param([string]$Label, [string]$Text)
    $parts = $Text -csplit 'DESVIACIONES', 2
    $header = $parts[0] -replace '\s+', ' '
    $detail = if ($parts.Count -gt 1) { $parts[1] -replace '\s+', ' ' } else { '' }
    $conflict = 'Turbo del procesador · 3 correcciones · en pausa hasta las \d{2}:\d{2}'
    $correction = '\d{2}/\d{2} \d{2}:\d{2} · Turbo del procesador · Agresivo → Eficiente · revisión'
    $paused = $parts[0] -cmatch '(?m)\[G\] Guardián de perfil[^\r\n]*EN PAUSA'
    Add-Check "${Label}: main menu shows guardian paused" $paused
    Add-Check "${Label}: guardian detail shows the full breadcrumb" (
        $parts[0].Contains('Guardián de perfil › Desviaciones y correcciones')
    )
    Add-Check "${Label}: guardian header shows conflict and correction" (
        $header -match $conflict -and $header -match $correction
    )
    Add-Check "${Label}: guardian detail shows conflict and correction" (
        $detail -match $conflict -and $detail -match $correction
    )
}

foreach ($width in $script:Widths) {
    Test-ChildRun $width $script:Walk "width $width" $script:ProfileSeed ${function:Test-FullWalk}
}
Test-ChildRun 72 $script:NoProfileWalk 'no profile applied'
Test-ChildRun 80 $script:GuardianWalk 'paused guardian' (New-GuardianSeed) ${function:Test-GuardianWalk}
$failed = @($script:Checks | Where-Object { -not $_.Ok })
foreach ($check in $script:Checks) {
    $mark = if ($check.Ok) { 'ok  ' } else { 'FAIL' }
    $extra = if ($check.Ok -or -not $check.Info) { '' } else { "  -> $($check.Info)" }
    [Console]::Out.WriteLine("$mark $($check.Name)$extra")
}
if ($failed.Count -gt 0) {
    [Console]::Out.WriteLine("FAIL: $($failed.Count) of $($script:Checks.Count) checks failed")
    exit 1
}
[Console]::Out.WriteLine("PASS: $($script:Checks.Count) checks passed")
exit 0
