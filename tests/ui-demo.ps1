#Requires -Version 7.0
<#
 ui-demo.ps1 - gallery + self-test of lib\Blade.UI.ps1 (fake data, no hardware).

   pwsh -NoProfile -File tests\ui-demo.ps1                 gallery, scripted walkthrough, self-test
   pwsh -NoProfile -File tests\ui-demo.ps1 -Interactive    same gallery, but YOU drive the readers
   Env: BLADE_UI_KEYS, BLADE_UI_WIDTH, BLADE_UI_ASCII, NO_COLOR are honoured by the gallery part.
 Exit code 0 = every check passed, 1 = at least one failed.
#>
[CmdletBinding()]
param([switch]$Interactive)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
$script:UiLibrary = Join-Path $PSScriptRoot '..\lib\Blade.UI.ps1'
. $script:UiLibrary
# The menu file only defines functions: its pure builders (hotkeys, verification rows) are tested here.
. (Join-Path $PSScriptRoot '..\lib\Blade.Menu.ps1')
. (Join-Path $PSScriptRoot '..\lib\Blade.Guardian.ps1')
# ------------------------------------------------------------- fake data ----
$script:Subtitle = 'Razer Blade 14 (2021) · Ryzen 9 5900HX · RTX 3070'
$script:StatusItems = @(
    @{ Label = 'Perfil'; Value = 'Equilibrado'; Tone = 'accent' }
    @{ Label = 'Energía'; Value = 'Corriente 98 %'; Tone = 'ok'; Bar = 98 }
    @{ Label = 'Windows'; Value = 'Mejor eficiencia'; Tone = 'info' }
    @{ Label = 'CPU boost'; Value = 'Eficiente' }
    @{ Label = 'Pantalla'; Value = '165 Hz' }
    @{ Label = 'Ventiladores'; Value = 'Auto 2 300 rpm' }
    @{ Label = 'GPU'; Value = '64 °C 29 W'; Tone = 'warn' }
    @{ Label = 'Carga máx.'; Value = '80 %' }
)
$script:MenuItems = @(
    @{ Section = 'PERFILES' }
    @{
        Key = '1'; Id = 'ultra'; Label = 'Ultra rendimiento'
        Description = 'Ventiladores al máximo, turbo agresivo, GPU a máximo rendimiento, 165 Hz'
    }
    @{
        Key = '2'; Id = 'equilibrado'; Label = 'Equilibrado'; Badge = 'ACTIVO'
        Description = 'Uso diario: silencioso y fresco, turbo eficiente, 165 Hz'
    }
    @{
        Key = '3'; Id = 'ahorro'; Label = 'Ultra ahorro'
        Description = 'Mínima temperatura y máxima batería: sin turbo, 60 Hz, brillo reducido'
    }
    @{ Section = 'AJUSTES FINOS' }
    @{ Key = 'V'; Id = 'ventiladores'; Label = 'Ventiladores'; Description = 'Automático, manual o al máximo' }
    @{ Key = 'L'; Id = 'pantalla'; Label = 'Pantalla'; Description = 'Frecuencia de refresco y brillo' }
    @{ Key = 'W'; Id = 'energia'; Label = 'Energía de Windows'; Description = 'Modo de energía y turbo del procesador' }
    @{ Key = 'N'; Id = 'gpu'; Label = 'GPU NVIDIA'; Description = 'Modo de energía de la gráfica dedicada' }
    @{ Key = 'B'; Id = 'bateria'; Label = 'Batería'; Description = 'Límite de carga y salud' }
    @{ Key = 'K'; Id = 'teclado'; Label = 'Teclado y luces'; Disabled = $true; Reason = 'Controlador Razer no disponible' }
    @{ Section = 'HERRAMIENTAS' }
    @{
        Key = 'M'; Id = 'monitor'; Label = 'Monitor en vivo'
        Description = 'Temperaturas, ventiladores y consumo en tiempo real'
    }
    @{
        Key = 'E'; Id = 'verificar'; Label = 'Verificar perfil'
        Description = 'Comprueba que el último perfil aplicado sigue en vigor'
    }
    @{
        Key = 'A'; Id = 'auto'; Label = 'Cambio automático corriente / batería'
        Description = 'Cambia de perfil al enchufar o desenchufar'
    }
    @{ Key = 'D'; Id = 'diagnostico'; Label = 'Diagnóstico'; Description = 'Comprueba controladores, permisos y sensores' }
    @{
        Key = 'R'; Id = 'restaurar'; Label = 'Restaurar estado original'; Tone = 'warn'
        Description = 'Vuelve a la configuración guardada al instalar'
    }
    @{ Key = 'Q'; Id = 'salir'; Label = 'Salir'; Tone = 'muted' }
)
# Labels with no description at all: a cut label would hide the only information of the row.
$script:LabelOnlyItems = @(
    @{ Section = 'SOLO ETIQUETAS' }
    @{ Key = '1'; Id = 'auto'; Label = 'Cambio automático corriente / batería' }
    @{ Key = '2'; Id = 'restaurar'; Label = 'Restaurar el estado original del equipo' }
    @{ Key = 'Q'; Id = 'salir'; Label = 'Salir' }
)
$script:Steps = @(
    @{ Label = 'Modo de energía de Windows → Máximo rendimiento'; Status = 'ok' }
    @{ Label = 'Turbo del procesador → Agresivo'; Status = 'ok' }
    @{ Label = 'Ventiladores → Manual 5 000 rpm'; Status = 'ok' }
    @{ Label = 'NVIDIA → Máximo rendimiento'; Status = 'ok' }
    @{ Label = 'Pantalla → 165 Hz'; Status = 'skip'; Detail = 'ya estaba' }
    @{ Label = 'Optimizador de batería'; Status = 'warn'; Detail = 'Synapse puede sobrescribirlo' }
    @{
        Label = 'Iluminación del teclado → Apagada'; Status = 'fail'
        Detail = 'Acceso denegado al controlador Razer (código 5)'
    }
    @{ Label = 'Brillo → 40 %'; Status = 'sim'; Detail = 'no se ha cambiado nada' }
    @{
        Label = 'Frecuencia de pantalla'; Status = 'warn'; Word = 'DISTINTO'
        Detail = 'Esperado 60 Hz · el equipo tiene 165 Hz'
    })
# Rows whose label and detail cannot share one row at any tested width.
$script:LongSteps = @(
    @{
        Label = 'Synapse en ejecución'; Status = 'warn'
        Detail = 'Synapse puede volver a imponer su propio modo de energía y su curva de ventiladores'
    }
    @{
        Label = 'Comprobación de los controladores del fabricante instalados en este equipo portátil'
        Status = 'fail'; Detail = 'Acceso denegado al controlador Razer (código 5) al leer el modo de rendimiento'
    }
)
$script:Procs = @(
    [pscustomobject]@{ ProcessId = 4312; Process = 'dwm.exe'; Memory = '312 MB' }
    [pscustomobject]@{ ProcessId = 10984; Process = 'chrome.exe'; Memory = '1 204 MB' }
    [pscustomobject]@{
        ProcessId = 2260; Process = 'RazerAppEngine.exe (Synapse 4, servicio de iluminación y macros)'
        Memory = '96 MB'
    }
)
$script:FrameCount = 0

function Write-DemoStep {
    # One demo step; a step may carry its own status word.
    param($Step)
    $detail = if ($Step.ContainsKey('Detail')) { $Step.Detail } else { '' }
    $word = if ($Step.ContainsKey('Word')) { $Step.Word } else { '' }
    Write-BladeStep $Step.Label $Step.Status $detail -Word $word
}
function Show-DemoTop {
    Write-BladeHeader -Subtitle $script:Subtitle
    Write-BladeStatusPanel -Items $script:StatusItems -Title 'ESTADO'
}
function Show-DemoGauges {
    Write-BladeGauge 'GPU' 64 -Max 95 -Unit '°C' -Warn 80 -Bad 88
    Write-BladeGauge 'Ventilador' 4300 -Max 5300 -Unit 'rpm' -ShowMax
    Write-BladeGauge 'Batería' 98 -Unit '%' -Warn 25 -Bad 10 -LowIsBad
    Write-BladeGauge 'GPU carga' 7 -Unit '%' -Warn 85
    Write-BladeGauge 'Descarga' 18.4 -Max 100 -Unit 'W' -Decimals 1 -Warn 60 -Bad 85
    Write-BladeGauge 'CPU' 91 -Max 100 -Unit '°C' -Warn 85 -Bad 90
    Write-BladeGauge 'Sensor EC' $null -Unit 'rpm'
}
function Show-DemoGallery {
    Show-DemoTop
    Write-BladeSpace
    Show-BladeMenu -Items $script:MenuItems -Selected 'equilibrado'
    Write-BladeSpace
    Write-BladeHeader -Subtitle $script:Subtitle -Breadcrumb 'Perfiles', 'Ultra rendimiento' -Tag 'SIMULACIÓN'
    foreach ($step in @($script:Steps) + @($script:LongSteps)) { Write-DemoStep $step }
    Write-BladeStepSummary -Steps $script:Steps
    Write-BladeSpace
    Write-BladeNote 'El perfil se aplica al instante; no hace falta reiniciar.' -Kind info
    Write-BladeNote 'Ventiladores restaurados a modo automático.' -Kind ok
    $synapse = 'Synapse está en ejecución y puede volver a imponer su propio modo de energía y su curva de ' +
    'ventiladores en cuanto cambie de perfil.'
    Write-BladeNote $synapse -Kind warn
    Write-BladeNote 'No se pudo abrir el controlador Razer.', 'Ejecuta blade como administrador.' -Kind error
    Write-BladeSpace
    Write-BladeSection 'DETALLES'
    Write-BladeKeyValue -Items @(
        @{ Label = 'Modelo'; Value = 'Razer Blade 14 (2021) RZ09-0370' }
        @{ Label = 'BIOS'; Value = '2.03' }
        @{ Label = 'Salud de la batería'; Value = '91 % (56.2 de 61.6 Wh)'; Tone = 'ok' }
        @{ Label = 'Controlador'; Value = 'No disponible'; Tone = 'bad' }
    )
    Write-BladeKeyValue 'Archivo de registro' 'C:\Users\demo\AppData\Local\blade\blade.log'
    Write-BladeSpace
    Write-BladeSection 'PROGRAMAS QUE MANTIENEN DESPIERTA LA GPU DEDICADA'
    Write-BladeTable -Rows $script:Procs -Columns @(
        @{ Name = 'ProcessId'; Header = 'PID'; Align = 'Right' }
        @{ Name = 'Process'; Header = 'Proceso' }
        @{ Name = 'Memory'; Header = 'Memoria'; Align = 'Right'; Tone = 'muted' }
    )
    Write-BladeTable -Rows @() -Columns 'ProcessId', 'Process' -EmptyText 'Ningún proceso usa la GPU dedicada'
    Write-BladeTable -Rows $script:Procs -MaxRows 2
    Write-BladeSpace
    Write-BladeSection 'MONITOR'
    Show-DemoGauges
    Write-BladeHints ([ordered]@{ '1-3' = 'cambiar perfil'; 'Q/Esc' = 'salir' })
    $longLine = 'Línea libre con un texto deliberadamente largo para comprobar que el truncado con puntos ' +
    'suspensivos funciona también en las líneas sin formato del kit.'
    Write-BladeLine $longLine -Tone muted
}
function Invoke-DemoWalk {
    # Runs every reader once and returns their values (keys: scripted, or the keyboard with -Interactive).
    $walk = [ordered]@{}
    $walk.Menu = Read-BladeMenu -Items $script:MenuItems -Header { Show-DemoTop } -BackLabel 'salir'
    $walk.Confirm = Read-BladeConfirm '¿Restaurar el estado original?' -Default $false `
        -Detail 'Se volverá a la configuración guardada al instalar.'
    $rpm = @{ Min = 2200; Max = 5300; Default = 4300; Step = 100; Unit = 'rpm' }
    $walk.Number = Read-BladeNumber 'RPM de los ventiladores' @rpm
    $walk.Key = Wait-BladeKey
    $liveHints = [ordered]@{ '1-3' = 'perfil' }
    $walk.Live = Watch-BladeLive -IntervalMs 500 -Keys '1', '2', '3' -Hints $liveHints -Frame {
        $script:FrameCount++
        Write-BladeHeader -Subtitle $script:Subtitle -Breadcrumb 'Monitor en vivo'
        Show-DemoGauges
    }
    return $walk
}

# --------------------------------------------------------------- harness ----
$script:Checks = [System.Collections.Generic.List[object]]::new()
$script:Ansi = [regex]::new('\x1b\[[0-9;?]*[ -/]*[@-~]')
function Add-Check {
    param([string]$Name, [bool]$Ok, [string]$Info = '')
    $script:Checks.Add([pscustomobject]@{ Name = $Name; Ok = $Ok; Info = $Info })
}
function Test-Equal {
    param([string]$Name, $Actual, $Expected)
    $sameText = "$Actual" -ceq "$Expected"
    $sameNullness = ($null -eq $Actual) -eq ($null -eq $Expected)
    Add-Check $Name ($sameText -and $sameNullness) "expected [$Expected], got [$Actual]"
}
function Show-State {
    # "status/[buffer]/value" of a reducer state, for one-line comparisons.
    param([hashtable]$State)
    return "$($State.Status)/[$($State.Buffer)]/$($State.Value)"
}
function Get-PlainLine {
    param([string]$Line)
    return $script:Ansi.Replace($Line, '')
}
function Test-Lines {
    param([string]$Name, [string[]]$Lines, [int]$Width, [bool]$Plain, [bool]$AsciiOnly)
    $wide = 0
    $cursorSequences = 0
    $escapes = 0
    $nonLatin = 0
    foreach ($line in $Lines) {
        if ((Get-PlainLine $line).Length -gt $Width) { $wide++ }
        if ($line -match '\x1b\[(\?|[0-9]*[HJKA])') { $cursorSequences++ }
        if ($line.IndexOf([char]27) -ge 0) { $escapes++ }
        if ($line -match '[^\u0000-\u00FF]') { $nonLatin++ }
    }
    $fits = $wide -eq 0 -and $Lines.Count -gt 0
    Add-Check "$Name · width <= $Width ($($Lines.Count) lines)" $fits "$wide lines too wide"
    Add-Check "$Name · no cursor/screen sequences" ($cursorSequences -eq 0) "$cursorSequences lines"
    if ($Plain) { Add-Check "$Name · no ANSI" ($escapes -eq 0) "$escapes lines" }
    if ($AsciiOnly) { Add-Check "$Name · no glyphs outside Latin-1" ($nonLatin -eq 0) "$nonLatin lines" }
}

# The sink truncates every line to the UI width, so measuring the captured lines can never fail.
# These checks look at what truncation would hide: the status word, the box edge, a cut label.
function Test-Layout {
    param([string]$Name)
    $glyphs = $script:BladeUI.G

    $stepProblems = 0
    foreach ($step in @($script:Steps) + @($script:LongSteps)) {
        $lines = Get-BladeLines { Write-DemoStep $step }
        $word = $script:BladeStatus[(Resolve-BladeXStatus $step.Status)].Word
        if ($step.ContainsKey('Word')) { $word = $step.Word }
        if (-not (Get-PlainLine $lines[0]).EndsWith($word, [StringComparison]::Ordinal)) { $stepProblems++ }
    }
    Add-Check "$Name · every step row ends with its status word" ($stepProblems -eq 0) "$stepProblems rows"

    $panelLines = Get-BladeLines { Write-BladeStatusPanel -Items $script:StatusItems -Title 'ESTADO' }
    $edges = $glyphs.V, $glyphs.TR, $glyphs.BR
    $panelProblems = @($panelLines | Where-Object {
            $plain = Get-PlainLine $_
            -not ($edges | Where-Object { $plain.EndsWith($_, [StringComparison]::Ordinal) })
        }).Count
    $panelName = "$Name · every status-panel row ends with the box edge"
    Add-Check $panelName ($panelProblems -eq 0) "$panelProblems rows"

    $menuLines = Get-BladeLines { Show-BladeMenu -Items $script:LabelOnlyItems }
    $cutLabels = @($menuLines | Where-Object {
            (Get-PlainLine $_).TrimEnd().EndsWith($glyphs.Ellipsis, [StringComparison]::Ordinal)
        }).Count
    Add-Check "$Name · menu rows without a description are never cut" ($cutLabels -eq 0) "$cutLabels rows"
}

function Invoke-Reader {
    param([string]$Keys, [scriptblock]$Body)
    Initialize-BladeUI -Width 80 -Color Never -Keys $Keys
    $script:ReaderValue = $null
    $null = Get-BladeLines { $script:ReaderValue = & $Body }
    return $script:ReaderValue
}

function Test-Reader {
    # Feeds scripted keys to a reader and compares what it returns.
    param([string]$Name, [string]$Keys, [scriptblock]$Body, $Expected)
    Test-Equal $Name (Invoke-Reader $Keys $Body) $Expected
}

function Invoke-VtReplay {
    # Minimal VT screen model: returns @{ Rows; Overflow; Scrolled; Alt; Hidden } after replaying $Stream.
    param([string]$Stream, [int]$W, [int]$H, [string[]]$Start = @())
    $rows = [System.Collections.Generic.List[char[]]]::new()
    for ($i = 0; $i -lt $H; $i++) { $rows.Add((' ' * $W).ToCharArray()) }
    $r = 0
    $c = 0
    $overflow = $false
    $scrolled = 0
    $alt = $false
    $hidden = $false
    for ($i = 0; $i -lt $Start.Count; $i++) {
        $Start[$i].ToCharArray().CopyTo($rows[$i], 0)
        $r = $i + 1
    }
    $pos = 0
    while ($pos -lt $Stream.Length) {
        $ch = $Stream[$pos]
        if ($ch -eq [char]27) {
            $m = $script:Ansi.Match($Stream, $pos)
            $seq = $m.Value.Substring(2)
            $pos += $m.Length
            switch -CaseSensitive -Regex ($seq) {
                '^H$' {
                    $r = 0
                    $c = 0
                }
                '^2J$' { for ($k = 0; $k -lt $H; $k++) { $rows[$k] = (' ' * $W).ToCharArray() } }
                '^J$' {
                    for ($k = $c; $k -lt $W; $k++) { $rows[$r][$k] = ' ' }
                    for ($k = $r + 1; $k -lt $H; $k++) { $rows[$k] = (' ' * $W).ToCharArray() }
                }
                '^K$' { for ($k = $c; $k -lt $W; $k++) { $rows[$r][$k] = ' ' } }
                '^2K$' { $rows[$r] = (' ' * $W).ToCharArray() }
                '^(\d+)A$' { $r = [Math]::Max(0, $r - [int]$Matches[1]) }
                '^\?1049h$' { $alt = $true }
                '^\?1049l$' { $alt = $false }
                '^\?25l$' { $hidden = $true }
                '^\?25h$' { $hidden = $false }
            }
            continue
        }
        $pos++
        if ($ch -eq "`r") {
            $c = 0
            continue
        }
        if ($ch -eq "`n") {
            $r++
            if ($r -ge $H) {
                $rows.RemoveAt(0)
                $rows.Add((' ' * $W).ToCharArray())
                $r = $H - 1
                $scrolled++
            }
            continue
        }
        if ($c -ge $W) {
            $overflow = $true
            continue
        }
        $rows[$r][$c] = $ch
        $c++
    }
    return @{
        Rows = @($rows | ForEach-Object { ([string]::new($_)).TrimEnd() })
        Overflow = $overflow; Scrolled = $scrolled; Alt = $alt; Hidden = $hidden
    }
}
function Invoke-FakeTty {
    # Runs $Body as if on a real VT console (scripted keys) and returns @{ Result; Stream }.
    param([string]$Keys, [int]$W, [int]$H, [scriptblock]$Body)
    Initialize-BladeUI -Width $W -Height $H -Color Always -Keys $Keys
    $script:BladeUI.Interactive = $true
    $script:BladeUI.Vt = $true
    $original = [Console]::Out
    $writer = [System.IO.StringWriter]::new()
    $result = $null
    [Console]::SetOut($writer)
    try { $result = & $Body } finally { [Console]::SetOut($original) }
    return @{ Result = $result; Stream = $writer.ToString() }
}

function Get-FakeMainItems {
    # The real main-menu builder fed with N fake profiles and every fine-tuning group.
    param([int]$ProfileCount)
    $profiles = @(for ($i = 1; $i -le $ProfileCount; $i++) {
            [pscustomobject]@{
                Id = "p$i"; Name = "Perfil $i"
                Description = 'Descripción larga de un perfil: ventiladores, turbo, GPU y pantalla.'
            }
        })
    $groups = 'razer', 'display', 'windows', 'nvidia', 'amd', 'battery'
    return (Get-BladeMenuMainItems $null $null $null $profiles $groups $true)
}
function New-FakeResult {
    param([string]$Label, [string]$Status, [string]$Detail = '')
    return [pscustomobject]@{ Label = $Label; Status = $Status; Detail = $Detail }
}

# ------------------------------------------------- 1. gallery + walkthrough ----
$canon = 'Down,Down,Enter,S,Right,Right,Enter,X,1'
$envKeys = $env:BLADE_UI_KEYS
if (-not $Interactive -and $null -eq $envKeys) { Initialize-BladeUI -Keys $canon }
Show-DemoGallery
Write-BladeSpace
Write-BladeSection 'READER WALKTHROUGH'
$walk = Invoke-DemoWalk
Write-BladeKeyValue -Items @(
    @{ Label = 'Read-BladeMenu'; Value = "[$($walk.Menu)]" }
    @{ Label = 'Read-BladeConfirm'; Value = "[$($walk.Confirm)]" }
    @{ Label = 'Read-BladeNumber'; Value = "[$($walk.Number)]" }
    @{ Label = 'Wait-BladeKey'; Value = "[$($walk.Key)]" }
    @{ Label = 'Watch-BladeLive'; Value = "[$($walk.Live)] · frames: $script:FrameCount" }
)
if (-not $Interactive -and ($null -eq $envKeys -or $envKeys -eq $canon)) {
    Test-Equal 'walkthrough · menu' $walk.Menu 'ahorro'
    Test-Equal 'walkthrough · confirm' $walk.Confirm $true
    Test-Equal 'walkthrough · number' $walk.Number 4500
    Test-Equal 'walkthrough · key' $walk.Key 'X'
    Test-Equal 'walkthrough · live view' $walk.Live '1'
    if (-not (Get-BladeUI).Interactive) {
        Test-Equal 'walkthrough · live view draws 1 frame' $script:FrameCount 1
    }
}

# --------------------------------------------------------- 2. width matrix ----
foreach ($w in 48, 72, 80, 110) {
    foreach ($color in 'Always', 'Never') {
        foreach ($ascii in $false, $true) {
            $keys = 'Down,K,Down,Enter,N,5,0,0,0,Enter,Space,2'
            Initialize-BladeUI -Width $w -Color $color -Ascii:$ascii -Keys $keys
            $lines = Get-BladeLines {
                Show-DemoGallery
                $null = Invoke-DemoWalk
            }
            $label = "w=$w color=$color ascii=$ascii"
            Test-Lines $label $lines $w ($color -eq 'Never') (-not (Get-BladeUI).Unicode)
            Test-Layout $label
        }
    }
}

# ------------------------------------------------------ 3. reader semantics ----
$menu = { Read-BladeMenu -Items $script:MenuItems -Header { Show-DemoTop } }
Test-Reader 'menu · Down,Down,Enter' 'Down,Down,Enter' $menu 'ahorro'
Test-Reader 'menu · Up wraps to the last' 'Up,Enter' $menu 'salir'
Test-Reader 'menu · End/Home' 'End,Home,Enter' $menu 'ultra'
Test-Reader 'menu · hotkey M' 'm' $menu 'monitor'
Test-Reader 'menu · hotkey of a disabled item' 'K,Enter' $menu 'ultra'
Test-Reader 'menu · Esc' 'Down,Escape' $menu $null
Test-Reader 'menu · Backspace' 'Backspace' $menu $null
Test-Reader 'menu · Left' 'Left' $menu $null
Test-Reader 'menu · exhausted queue = back' 'Down,Down' $menu $null
$strictMenu = { Read-BladeMenu -Items $script:MenuItems -NoSoftBack }
Test-Reader 'menu · -NoSoftBack ignores Left/Backspace' 'Left,Backspace,Down,Enter' $strictMenu 'equilibrado'
Test-Reader 'menu · -NoSoftBack still leaves with Esc' 'Left,Escape' $strictMenu $null
$selectedMenu = { Read-BladeMenu -Items $script:MenuItems -Selected 'bateria' }
Test-Reader 'menu · -Selected skips the disabled item' 'Down,Enter' $selectedMenu 'monitor'
$passThru = { (Read-BladeMenu -Items $script:MenuItems -PassThru).Label }
Test-Reader 'menu · -PassThru' '3' $passThru 'Ultra ahorro'
Test-Reader 'confirm · S' 'S' { Read-BladeConfirm '¿Aplicar?' } $true
Test-Reader 'confirm · N' 'N' { Read-BladeConfirm '¿Aplicar?' -Default $true } $false
Test-Reader 'confirm · Enter = default' 'Enter' { Read-BladeConfirm '¿Aplicar?' -Default $true } $true
Test-Reader 'confirm · exhausted queue = no' '' { Read-BladeConfirm '¿Aplicar?' -Default $true } $false
$num = { Read-BladeNumber 'RPM' -Min 2200 -Max 5300 -Default 4300 -Step 100 -Unit 'rpm' }
Test-Reader 'number · Right,Right,Enter' 'Right,Right,Enter' $num 4500
Test-Reader 'number · Left,Enter' 'Left,Enter' $num 4200
Test-Reader 'number · typed' '5,0,0,0,Enter' $num 5000
Test-Reader 'number · typed and clamped' '9,9,9,9,9,Enter' $num 5300
Test-Reader 'number · Backspace' '3,1,9,Backspace,0,0,Enter' $num 3100
$homeValue = Invoke-Reader 'Home,Enter' $num
$endValue = Invoke-Reader 'End,Enter' $num
Test-Equal 'number · Home / End' "$homeValue/$endValue" '2200/5300'
Test-Reader 'number · Esc cancels' '4,Escape,Escape' $num $null
Test-Reader 'number · exhausted queue = cancel' 'Right' $num $null
$factor = { Read-BladeNumber 'Factor' -Min 0 -Max 2 -Default 1 -Step 0.05 }
Test-Reader 'number · decimals' '1,.,2,5,Enter' $factor 1.25
Test-Reader 'key · X' 'x' { Wait-BladeKey } 'X'
$live = {
    $script:FrameCount = 0
    $key = Watch-BladeLive -Keys '1', '2', '3' -Frame {
        $script:FrameCount++
        Show-DemoGauges
    }
    "$key/$script:FrameCount"
}
Test-Reader 'live · allowed key' '1' $live '1/1'
Test-Reader 'live · ignores other keys' 'Z,Up,2' $live '2/1'
Test-Reader 'live · Q' 'Q' $live '/1'
Test-Reader 'live · exhausted queue' '' $live '/1'
Initialize-BladeUI -Width 80 -Color Never -Keys $null
if (-not (Get-BladeUI).Interactive) {
    $script:ReaderValue = $null
    $null = Get-BladeLines {
        $script:FrameCount = 0
        $script:ReaderValue = @(
            (Read-BladeMenu -Items $script:MenuItems)
            (Read-BladeConfirm '¿Seguro?' -Default $true)
            (Read-BladeNumber 'RPM' -Min 0 -Max 9 -Default 7)
            (Wait-BladeKey)
            (Watch-BladeLive { $script:FrameCount++ })
            $script:FrameCount
        ) -join '|'
    }
    Test-Equal 'no console and no keys · default values' $script:ReaderValue '|True|7|||1'
}
Initialize-BladeUI -Width 80 -Color Always -Keys ''
$styled = (Format-BladeText 'Ventiladores' accent -Bold) + ' ' + (Format-BladeText 'al máximo' muted)
Test-Equal 'text · width without ANSI' (Get-BladeTextWidth $styled) 22
Test-Equal 'text · truncated with ANSI' (Get-BladeTextWidth (Limit-BladeText $styled 10)) 10
Test-Equal 'text · padded' (Get-BladeTextWidth (Limit-BladeText $styled 30 -Pad -Align Right)) 30
Test-Equal 'number · format' "$(Format-BladeNumber 4300)|$(Format-BladeNumber 18.44 -Decimals 1)" '4 300|18.4'
$wrapped = Split-BladeText 'aaaaaaaaaaaa bb' 8
Test-Equal 'text · wrap splits long words' ($wrapped -join '|') 'aaaaaaaa|aaaa bb'
$fromTable = Get-BladeField @{ A = 1 } 'A'
$fromObject = Get-BladeField ([pscustomobject]@{ B = 2 }) 'B'
$fromNothing = Get-BladeField $null 'C' 'x'
Test-Equal 'field · hashtable, object and default' "$fromTable|$fromObject|$fromNothing" '1|2|x'

# ----------------------------------------- 3b. pure helpers and rendering rules ----
Initialize-BladeUI -Width 72 -Color Never -Keys ''
function Step-Number {
    # Folds a list of key names into the reducer, starting from a state.
    param([double]$Value, [string[]]$Keys, [hashtable]$Spec)
    $state = @{ Value = $Value; Buffer = ''; Status = 'edit' }
    foreach ($token in $Keys) { $state = Step-BladeXNumber $state (ConvertTo-BladeXKey $token) $Spec }
    return $state
}
$rpmSpec = @{ Min = 2200; Max = 5300; Step = 100; Decimals = 0 }
$factorSpec = @{ Min = -2; Max = 2; Step = 0.5; Decimals = 1 }
$state = Step-Number 4300 '4', '7', 'Escape' $rpmSpec
Test-Equal 'reducer · Esc clears the typed digits first' (Show-State $state) 'edit/[]/4300'
$state = Step-Number 4300 'Escape' $rpmSpec
Test-Equal 'reducer · Esc with an empty buffer cancels' $state.Status 'cancel'
$state = Step-Number 4300 '9', '9', '9', '9', 'Enter' $rpmSpec
Test-Equal 'reducer · Enter commits the typed value clamped' "$($state.Status)/$($state.Value)" 'accept/5300'
$state = Step-Number 4300 'Right', 'PageUp', 'Enter' $rpmSpec
Test-Equal 'reducer · steps and PageUp are clamped to Max' "$($state.Status)/$($state.Value)" 'accept/5300'
$state = Step-Number 4300 '5', 'Right' $rpmSpec
Test-Equal 'reducer · a step key commits the digits first' (Show-State $state) 'edit/[]/2300'
$state = Step-Number 0 '-', '1', '.', '2', '6', 'Enter' $factorSpec
Test-Equal 'reducer · negative decimal value is rounded' $state.Value '-1.3'
$state = Step-Number 0 '.', 'Enter' $rpmSpec
Test-Equal 'reducer · decimal point is ignored without decimals' "$($state.Status)/$($state.Value)" 'accept/0'
$before = @{ Value = 1; Buffer = '12'; Status = 'edit' }
$null = Step-BladeXNumber $before (ConvertTo-BladeXKey 'Enter') $rpmSpec
Test-Equal 'reducer · does not change its input' "$($before.Buffer)/$($before.Status)" '12/edit'

$tableColumns = @(
    [pscustomobject]@{ Header = 'PID'; Fixed = 0; Min = 0; Max = 0 }
    [pscustomobject]@{ Header = 'Name'; Fixed = 0; Min = 10; Max = 0 }
    [pscustomobject]@{ Header = 'Size'; Fixed = 6; Min = 0; Max = 0 }
)
$tableCells = @(
    , [string[]]@('4312', 'a-very-long-process-name.exe', '312 MB')
    , [string[]]@('10', 'x', '1')
)
$widths = Resolve-BladeXColumnWidth $tableColumns $tableCells 40
Test-Equal 'columns · the widest shrinkable column gives way first' ($widths -join ',') '4,26,6'
$widths = Resolve-BladeXColumnWidth $tableColumns $tableCells 20
Test-Equal 'columns · never below the minimum or the fixed width' ($widths -join ',') '4,10,6'
$widths = Resolve-BladeXColumnWidth $tableColumns $tableCells 100
Test-Equal 'columns · natural widths when there is room' ($widths -join ',') '4,28,6'

Initialize-BladeUI -Width 48 -Color Never -Keys ''
$detail = 'Acceso denegado al controlador Razer (código 5) al leer el modo de rendimiento'
$rows = Get-BladeLines { Write-BladeStep 'Controlador Razer' 'fail' $detail }
$below = @($rows | Select-Object -Skip 1)
Test-Equal 'step · a detail that does not fit is wrapped in full below the row' (
    ($below | ForEach-Object { $_.Trim() }) -join ' '
) $detail
$unindented = @($below | Where-Object { -not $_.StartsWith('   ') })
Add-Check 'step · the wrapped detail is indented' ($unindented.Count -eq 0)
$rows = Get-BladeLines { Write-BladeStep 'Pantalla' 'skip' 'ya estaba' }
Test-Equal 'step · a detail that fits stays on the row' $rows.Count 1

Initialize-BladeUI -Width 72 -Color Never -Keys ''
$barGlyph = $script:BladeUI.G.Bar
$profileItem = @{ Label = 'Perfil'; Value = 'Equilibrado' }
$energy = @{ Label = 'Energía'; Value = 'Corriente 100 % · 18 W'; Tone = 'ok'; Bar = 100 }
$rows = Get-BladeLines { Write-BladeStatusPanel -Items $energy, $profileItem -Columns 2 }
Add-Check 'status panel · the bar is dropped before the value is cut' (
    $rows[1].Contains('Corriente 100 % · 18 W') -and -not $rows[1].Contains($barGlyph)
) $rows[1]
$energy.Value = 'Corriente 98 %'
$rows = Get-BladeLines { Write-BladeStatusPanel -Items $energy, $profileItem -Columns 2 }
Add-Check 'status panel · the bar stays when the value fits next to it' $rows[1].Contains($barGlyph) $rows[1]

function New-ConsoleKey {
    param([char]$Char, [ConsoleKey]$Key)
    return [ConsoleKeyInfo]::new($Char, $Key, $false, $false, $false)
}
$key = ConvertFrom-BladeXConsoleKey (New-ConsoleKey 'a' ([ConsoleKey]::A))
Test-Equal 'console key · letter' "$($key.Name)/$($key.Char)" 'A/a'
$key = ConvertFrom-BladeXConsoleKey (New-ConsoleKey ([char]0) ([ConsoleKey]::UpArrow))
Test-Equal 'console key · arrow' "$($key.Name)/[$($key.Char)]" 'Up/[]'
$key = ConvertFrom-BladeXConsoleKey (New-ConsoleKey ' ' ([ConsoleKey]::Spacebar))
Test-Equal 'console key · space' "$($key.Name)/[$($key.Char)]" 'Space/[ ]'
$key = ConvertFrom-BladeXConsoleKey (New-ConsoleKey ([char]0) ([ConsoleKey]::F5))
Test-Equal 'console key · function key' $key.Name 'F5'
Stop-BladeXOnCtrlC (New-ConsoleKey 'c' ([ConsoleKey]::C))
Add-Check 'ctrl+c helper · a plain C key does not exit' $true
$childScript = @'
. "{0}"
Stop-BladeXOnCtrlC ([ConsoleKeyInfo]::new([char]3, [ConsoleKey]::C, $false, $false, $true))
'reached'
'@ -f $script:UiLibrary
$childOutput = & pwsh -NoProfile -Command $childScript
Test-Equal 'ctrl+c helper · Ctrl+C exits with 130 and never returns' "$LASTEXITCODE/$childOutput" '130/'
Initialize-BladeUI -Width 80 -Color Never -Keys 'A,B'
Clear-BladeXKeyBuffer
Test-Equal 'key buffer · scripted keys are never discarded' $script:BladeUI.Keys.Count 2

# ---------------------------------------------- 3c. status panel columns ----
# At 110 columns on battery the energy value is the longest one: no value may be cut to keep a column count.
$batteryItems = @(
    @{ Label = 'Perfil'; Value = 'Equilibrado'; Tone = 'accent' }
    @{ Label = 'Energía'; Value = 'Batería 89 % · 33 W · 2 h 10 min'; Tone = 'info'; Bar = 89 }
    @{ Label = 'Windows'; Value = 'Mejor eficiencia'; Tone = 'info' }
    @{ Label = 'Turbo'; Value = 'Eficiente' }
    @{ Label = 'Pantalla'; Value = '165 Hz · brillo 50 %' }
    @{ Label = 'Ventiladores'; Value = 'Automático (ahora 2 300 rpm)' }
    @{ Label = 'GPU'; Value = '64 °C · 29 W' }
    @{ Label = 'Razer'; Value = 'Equilibrado' }
    @{ Label = 'AMD'; Value = 'Vari-Bright desactivado' }
    @{ Label = 'Synapse'; Value = 'En segundo plano'; Tone = 'warn' }
)
foreach ($width in 48, 72, 80, 110) {
    Initialize-BladeUI -Width $width -Color Never -Keys ''
    $rows = Get-BladeLines { Write-BladeStatusPanel -Items $batteryItems -Title 'ESTADO' }
    $panelText = $rows -join "`n"
    $cut = @($batteryItems | Where-Object { -not $panelText.Contains($_.Value) })
    $intact = $cut.Count -eq 0
    Add-Check "status panel · $width columns: no value is cut" $intact ($rows -join ' / ')
}
Initialize-BladeUI -Width 110 -Color Never -Keys ''
$layout = Get-BladeXPanelLayout $batteryItems 104 0 108
Test-Equal 'status panel · at 110 the battery value leaves 3 columns for 2' $layout.Columns 2
$layout = Get-BladeXPanelLayout $script:StatusItems 104 0 108
Test-Equal 'status panel · short values keep 3 columns at 110' $layout.Columns 3
$layout = Get-BladeXPanelLayout $batteryItems 104 3 108
Test-Equal 'status panel · an explicit column count is honoured' $layout.Columns 3

# ---------------------------------------------- 3d. hotkeys of the main menu ----
Initialize-BladeUI -Width 80 -Color Never -Keys ''
$fixedKeys = [ordered]@{
    'group:razer' = 'V'; 'group:display' = 'L'; 'group:windows' = 'W'; 'group:nvidia' = 'N'
    'group:amd' = 'A'; 'group:battery' = 'B'; monitor = 'M'; verify = 'E'; guardian = 'G'
    stopsynapse = 'S'; doctor = 'D'; selftest = 'P'; restore = 'R'; saveoriginal = 'O'
    vendor = 'F'; help = 'H'; quit = 'Q'
}
foreach ($count in (3..9) + 12) {
    $items = Get-FakeMainItems $count
    $rows = @($items | Where-Object { $_.ContainsKey('Key') })
    $keyed = @($rows | Where-Object { $_.Key })
    $shared = @($keyed | Group-Object { $_.Key } | Where-Object Count -gt 1)
    Add-Check "hotkeys · $count profiles: no key is shared" ($shared.Count -eq 0)
    Test-Equal "hotkeys · $count profiles: complete row count" $rows.Count ($count + $fixedKeys.Count)
    $profileRows = @($rows | Where-Object { $_.Id -like 'profile:*' })
    for ($index = 0; $index -lt $count; $index++) {
        $expected = if ($index -lt 10) { [string]('1234567890'[$index]) } else { '' }
        Test-Equal "hotkeys · $count profiles: profile $($index + 1)" $profileRows[$index].Key $expected
    }
    foreach ($id in $fixedKeys.Keys) {
        $row = $rows | Where-Object { $_.Id -eq $id }
        Test-Equal "hotkeys · $count profiles: $id" (Get-BladeField $row 'Key') $fixedKeys[$id]
    }
    if ($count -notin 3, 7, 9, 12) { continue }
    $unreachable = @($keyed | Where-Object {
            (Invoke-Reader $_.Key { Read-BladeMenu -Items $items }) -cne $_.Id
        })
    Add-Check "hotkeys · $count profiles: each key selects its own row" ($unreachable.Count -eq 0)
}
$items = Get-FakeMainItems 12
Test-Reader 'hotkeys · the twelfth profile is reachable by arrows' 'Down,Down,Enter' {
    Read-BladeMenu -Items $items -Selected 'profile:p10'
} 'profile:p12'
Test-Equal 'hotkeys · monitor keys follow the main menu' ((Get-BladeMenuProfileKey 7) -join '') '1234567'
Test-Equal 'hotkeys · monitor keys run out after ten' ((Get-BladeMenuProfileKey 12) -join '') '1234567890'

# --------------------------------------------- 3e. guardian and status rows ----
$lastRun = [datetime]'2026-11-29T10:00:00'
$conflict = @{ Label = 'Turbo del procesador'; Count = 3; PausedUntil = $lastRun.AddHours(2) }
$corrections = @(
    @{ At = $lastRun; Label = 'Turbo'; From = 'Agresivo'; To = 'Eficiente'; Reason = 'timer' }
    @{ At = $lastRun; Label = 'Pantalla'; From = '60 Hz'; To = '165 Hz'; Reason = 'power' }
)
$guardianOff = @{ Enabled = $false; PausedUntil = $null; Conflicts = @() }
$guardianPaused = @{
    Enabled = $true; IntervalMinutes = 5; PausedUntil = $lastRun.AddHours(1)
    LastRun = $lastRun; Conflicts = @($conflict); Corrections = $corrections
}
$profileNames = @{ daily = 'Para diario'; eco = 'Ultra ahorro' }
$guardianCases = @(
    @{ Guardian = $guardianOff; Badge = 'DESACTIVADO'; Tone = 'muted' }
    @{ Guardian = $guardianPaused; Badge = 'ACTIVADO'; Tone = 'accent' }
)
foreach ($case in $guardianCases) {
    $enabled = $case.Guardian.Enabled
    $rows = Get-BladeMenuGuardianItems $case.Guardian @{ Enabled = $enabled } $profileNames daily eco
    $byId = @{}
    foreach ($row in $rows | Where-Object { $_.ContainsKey('Id') }) { $byId[$row.Id] = $row }
    $keys = ($byId.Values | ForEach-Object { $_.Key } | Sort-Object) -join ''
    Test-Equal "guardian enabled=$enabled · keys" $keys '1234567'
    Test-Equal "guardian enabled=$enabled · toggle badge" $byId['guardian:toggle'].Badge $case.Badge
    Test-Equal "guardian enabled=$enabled · toggle tone" $byId['guardian:toggle'].BadgeTone $case.Tone
    Test-Equal "guardian enabled=$enabled · auto badge" $byId['auto:toggle'].Badge $case.Badge
    foreach ($id in 'guardian:pause', 'guardian:resume') {
        $disabled = Get-BladeField $byId[$id] 'Disabled' $false
        Test-Equal "guardian enabled=$enabled · $id disabled" $disabled (-not $enabled)
    }
    Test-Equal "guardian enabled=$enabled · AC profile name" $byId['auto:ac'].Badge 'Para diario'
    Test-Equal "guardian enabled=$enabled · battery profile name" $byId['auto:battery'].Badge 'Ultra ahorro'
    if ($enabled) {
        Test-Equal 'guardian · pause badge' $byId['guardian:pause'].Badge 'EN PAUSA'
    } else {
        Test-Equal 'guardian · pause reason' $byId['guardian:pause'].Reason 'Activa el guardián primero'
        $reason = 'No está en pausa ni tiene conflictos'
        Test-Equal 'guardian · resume reason' $byId['guardian:resume'].Reason $reason
    }
}

$conflictsOnly = $guardianPaused.Clone()
$conflictsOnly.PausedUntil = $null
$activeGuardian = $conflictsOnly.Clone()
$activeGuardian.Conflicts = @()
$running = @{ SynapseRunning = $true }
$toolCases = @(
    @{ Guardian = $guardianOff; Badge = 'AUTO'; Tone = 'info'; SynapseTone = 'warn' }
    @{ Guardian = $activeGuardian; Badge = 'ACTIVADO'; Tone = 'accent'; SynapseTone = 'info' }
    @{ Guardian = $conflictsOnly; Badge = 'CONFLICTO'; Tone = 'warn'; SynapseTone = 'info' }
    @{ Guardian = $guardianPaused; Badge = 'EN PAUSA'; Tone = 'warn'; SynapseTone = 'info' }
)
foreach ($case in $toolCases) {
    $tools = Get-BladeMenuToolItems $running @{ Enabled = $true } $case.Guardian $false
    $guardTool = $tools | Where-Object { $_.Id -eq 'guardian' }
    $stopTool = $tools | Where-Object { $_.Id -eq 'stopsynapse' }
    Test-Equal "guardian tool · $($case.Badge) badge" $guardTool.Badge $case.Badge
    Test-Equal "guardian tool · $($case.Badge) tone" $guardTool.BadgeTone $case.Tone
    Test-Equal "Synapse tool · $($case.Badge) badge" $stopTool.Badge 'EN MARCHA'
    Test-Equal "Synapse tool · $($case.Badge) tone" $stopTool.BadgeTone $case.SynapseTone
}
$stoppedTool = Get-BladeMenuToolItems $null $null $null $false | Where-Object { $_.Id -eq 'stopsynapse' }
Test-Equal 'Synapse tool · selectable when stopped' (Get-BladeField $stoppedTool 'Disabled' $false) $false

$amdCases = @(
    @{ Amd = $null; Value = 'No disponible'; Tone = 'muted' }
    @{ Amd = @{ Available = $false }; Value = 'No disponible'; Tone = 'muted' }
    @{ Amd = @{ Available = $true }; Value = 'Vari-Bright no compatible'; Tone = 'muted' }
    @{
        Amd = @{ Available = $true; VariBrightSupported = $true }
        Value = 'Vari-Bright sin datos'; Tone = 'muted'
    }
)
foreach ($case in $amdCases) {
    $row = (Get-BladeMenuStatus @{ Amd = $case.Amd }) | Where-Object { $_.Label -eq 'AMD' }
    Test-Equal "AMD status · $($case.Value)" $row.Value $case.Value
    Test-Equal "AMD status · $($case.Value) tone" $row.Tone $case.Tone
}
foreach ($state in 'on', 'off') {
    $amd = @{ Available = $true; VariBrightSupported = $true; VariBright = $state }
    $expected = if ($state -eq 'on') { 'Vari-Bright activado' } else { 'Vari-Bright desactivado' }
    $row = (Get-BladeMenuStatus @{ Amd = $amd }) | Where-Object { $_.Label -eq 'AMD' }
    Test-Equal "AMD status · $state" $row.Value $expected
}
$synapseCases = @(
    @{ Snapshot = @{}; Guardian = $null; Value = 'Detenido'; Tone = 'ok' }
    @{ Snapshot = $running; Guardian = $null; Value = 'En segundo plano'; Tone = 'warn' }
    @{
        Snapshot = @{ Synapse = @{ Running = $true; WindowOpen = $false } }
        Guardian = $guardianPaused; Value = 'En segundo plano'; Tone = 'info'
    }
    @{
        Snapshot = @{ Synapse = @{ Running = $true; WindowOpen = $true } }
        Guardian = $guardianOff; Value = 'Ventana abierta'; Tone = 'warn'
    }
)
foreach ($case in $synapseCases) {
    $row = (Get-BladeMenuStatus $case.Snapshot $case.Guardian) | Where-Object { $_.Label -eq 'Synapse' }
    Test-Equal "Synapse status · $($case.Value)" $row.Value $case.Value
    Test-Equal "Synapse status · $($case.Value) $($case.Tone) tone" $row.Tone $case.Tone
}

$guardDrift = @(
    (New-FakeResult 'Ventiladores' 'ok' 'Automático')
    (New-FakeResult 'Turbo' 'warn' 'Pediste Eficiente · el equipo tiene Agresivo')
)
$guardSummary = Get-BladeMenuGuardianSummaryLines $guardianPaused $guardDrift
$guardText = $guardSummary.Text -join ' / '
foreach ($marker in 'Última revisión 29/11 10:00', '1 en su sitio · 1 con desviación',
    '3 correcciones · en pausa hasta las 12:00', 'Agresivo → Eficiente · revisión',
    '60 Hz → 165 Hz · corriente') {
    Add-Check "guardian summary · $marker" ($guardText.Contains($marker))
}
$warnLines = @($guardSummary | Where-Object { $_.Tone -eq 'warn' })
Test-Equal 'guardian summary · drift and conflicts use warning tone' $warnLines.Count 2

# ---------------------------------------------- 3f. profile verification ----
Initialize-BladeUI -Width 80 -Color Never -Keys ''
$checkResults = @(
    (1..7 | ForEach-Object { New-FakeResult "Control $_" 'ok' "valor $_" })
    New-FakeResult 'Frecuencia de pantalla' 'fail' 'Esperado 60 Hz · el equipo tiene 165 Hz'
    New-FakeResult 'Brillo' 'fail' 'Esperado 50 % · el equipo tiene 80 %'
    New-FakeResult 'Razer' 'skip' 'No disponible: sin controlador'
)
$verifyRows = Get-BladeMenuVerifyRows $checkResults
$verifyLines = Get-BladeLines { Write-BladeMenuVerifyBody 'Equilibrado' $verifyRows }
$verifyPlain = @($verifyLines | ForEach-Object { Get-PlainLine $_ })
$sep = $script:BladeUI.G.Sep
$distinctCount = @($verifyPlain | Where-Object { $_.EndsWith('DISTINTO') }).Count
Test-Equal 'verify · a setting that differs reads DISTINTO' $distinctCount 2
Add-Check 'verify · a difference is never shown as an error' (
    -not ($verifyPlain -join "`n").Contains('ERROR')
)
$verifySummary = "7 en su sitio $sep 2 distintos $sep 1 omitido"
Test-Equal 'verify · summary' $verifyPlain[-1].Trim().Substring(2) $verifySummary
Add-Check 'verify · title names the profile' $verifyPlain[0].Contains('Verificación del perfil «Equilibrado»')
$withError = @($checkResults) + (New-FakeResult 'Control roto' 'fail' 'No se pudo leer el valor actual')
$errorLines = Get-BladeLines { Write-BladeMenuVerifyBody 'Equilibrado' (Get-BladeMenuVerifyRows $withError) }
$errorPlain = @($errorLines | ForEach-Object { Get-PlainLine $_ })
Add-Check 'verify · a value that cannot be read is still an ERROR' (
    @($errorPlain | Where-Object { $_.EndsWith('ERROR') }).Count -eq 1
)
Add-Check 'verify · the summary counts that error apart' (
    $errorPlain[-1].Contains("2 distintos $sep 1 error $sep 1 omitido")
)
$noProfile = New-FakeResult 'Verificación' 'info' 'Aún no has aplicado ningún perfil.'
$noProfileLines = Get-BladeLines { Write-BladeMenuVerifyBody '' (Get-BladeMenuVerifyRows $noProfile) }
Add-Check 'verify · with no profile there is one INFO row and no summary' (
    @($noProfileLines | Where-Object { (Get-PlainLine $_).EndsWith('INFO') }).Count -eq 1 -and
    -not ($noProfileLines -join "`n").Contains('en su sitio')
)

# ------------------------------------------- 4. redraw on an emulated console ----
function Test-TtyMenu {
    # Drives a menu on an emulated console and checks every redraw of it.
    param(
        [string]$Name, [object[]]$Items, [int]$Moves, [string]$ExpectedId, [string]$LastLabel,
        [int]$W, [int]$H, [scriptblock]$Top = { Show-DemoTop }, [switch]$AllVisible
    )
    $keys = ('Down,' * $Moves) + 'Enter'
    $tty = Invoke-FakeTty $keys $W $H { Read-BladeMenu -Items $Items -Header $Top }
    Test-Equal "$Name · result" $tty.Result $ExpectedId
    $enterAlt = "`e[?1049h`e[?25l"
    $leaveAlt = "`e[0m`e[?25h`e[?1049l"
    Add-Check "$Name · enters and leaves the alternate screen" (
        $tty.Stream.StartsWith($enterAlt, [StringComparison]::Ordinal) -and
        $tty.Stream.EndsWith($leaveAlt, [StringComparison]::Ordinal)
    )
    $frames = @($tty.Stream -split [regex]::Escape("`e[H") | Where-Object { $_.Contains("`r`n") })
    Test-Equal "$Name · one frame per moving key" $frames.Count ($Moves + 1)
    if ($AllVisible) {
        $hidden = @($Items | Where-Object {
                $_.ContainsKey('Key') -and
                $frames[0] -notmatch [regex]::Escape((ConvertTo-BladeXOut $_.Label))
            })
        Add-Check "$Name · all menu rows are visible without scrolling" ($hidden.Count -eq 0)
    }
    $previous = ''
    $stale = 0
    $markerProblems = 0
    $tall = 0
    $markRx = '^ ' + [regex]::Escape([string]$script:BladeUI.G.Mark) + ' '
    foreach ($frame in $frames) {
        $cumulative = Invoke-VtReplay ("`e[H" + $previous + "`e[H" + $frame) $W $H
        $previous = $frame
        $alone = Invoke-VtReplay ("`e[H" + $frame) $W $H
        $differs = ($cumulative.Rows -join "`n") -cne ($alone.Rows -join "`n")
        if ($differs -or $cumulative.Overflow -or $cumulative.Scrolled -gt 0) { $stale++ }
        if (@($alone.Rows | Where-Object { $_ -match $markRx }).Count -ne 1) { $markerProblems++ }
        if (@($frame -split "`r`n").Count -gt $H) { $tall++ }
    }
    Add-Check "$Name · every redraw overwrites the previous one cleanly" ($stale -eq 0) "$stale frames"
    Add-Check "$Name · one selected row is always visible" ($markerProblems -eq 0) "$markerProblems frames"
    Add-Check "$Name · no frame is taller than $H rows" ($tall -eq 0) "$tall frames"
    $last = Invoke-VtReplay ("`e[H" + $frames[-1]) $W $H
    $selected = @($last.Rows | Where-Object { $_ -match ($markRx + '.*' + [regex]::Escape($LastLabel)) })
    Add-Check "$Name · the view scrolls to the selection" ($selected.Count -eq 1)
    $end = Invoke-VtReplay $tty.Stream $W $H
    Add-Check "$Name · cursor visible on exit" (-not $end.Hidden -and -not $end.Alt)
}

$W = 80
$H = 20
Test-TtyMenu 'tty menu' $script:MenuItems 12 'restaurar' 'Restaurar estado original' $W $H
$sevenItems = Get-FakeMainItems 7
$enabledRows = @($sevenItems | Where-Object { $_.ContainsKey('Key') -and -not $_.ContainsKey('Disabled') })
$guardianItems = Get-BladeMenuGuardianItems $guardianPaused @{ Enabled = $true } $profileNames daily eco
foreach ($width in 80, 110) {
    $mainTop = {
        Write-BladeHeader -Subtitle $script:Subtitle
        Write-BladeStatusPanel -Items $batteryItems -Title 'ESTADO'
    }
    $moves = $enabledRows.Count - 1
    Test-TtyMenu "tty main menu, 7 profiles, ${width}x30" $sevenItems $moves 'quit' 'Salir' $width 30 $mainTop

    $guardianTop = {
        Write-BladeHeader -Subtitle $script:Subtitle -Breadcrumb 'Guardián de perfil'
        Write-BladeMenuGuardianSummary $guardSummary
    }
    Test-TtyMenu "tty guardian, ${width}x30" $guardianItems 6 'auto:battery' 'Perfil con batería' `
        $width 30 $guardianTop -AllVisible
}

$rpmPrompt = {
    Read-BladeNumber 'RPM de los ventiladores' -Min 2200 -Max 5300 -Default 4300 -Step 100 -Unit 'rpm'
}
$tty = Invoke-FakeTty 'Right,4,7,Backspace,Escape,Left,Left,Enter' $W $H $rpmPrompt
$screen = Invoke-VtReplay $tty.Stream $W $H -Start 'C:\> blade', 'previous line'
Test-Equal 'tty number · result' $tty.Result 4200
$numberOk = $screen.Rows[2] -match '4 200 rpm' -and $screen.Rows[3] -eq ''
$numberOk = $numberOk -and $screen.Rows[1] -eq 'previous line'
Add-Check 'tty number · leaves one final line and nothing below' (
    $numberOk -and -not $screen.Overflow -and -not $screen.Hidden
) ($screen.Rows[0..4] -join ' / ')
$tty = Invoke-FakeTty 'X,S' $W $H { Read-BladeConfirm '¿Restaurar el estado original?' }
$screen = Invoke-VtReplay $tty.Stream $W $H -Start 'previous line'
$confirmOk = $tty.Result -eq $true -and $screen.Rows[1] -match 'Sí$' -and $screen.Rows[1] -notmatch 's/N'
Add-Check 'tty confirm · the question is replaced by the answer' (
    $confirmOk -and $screen.Rows[2] -eq ''
) ($screen.Rows[0..2] -join ' / ')
$tty = Invoke-FakeTty 'K' $W $H { Wait-BladeKey }
$screen = Invoke-VtReplay $tty.Stream $W $H -Start 'previous line'
Add-Check 'tty key · the prompt is erased' ($tty.Result -eq 'K' -and $screen.Rows[1] -eq '') $screen.Rows[1]
$tty = Invoke-FakeTty '7,2' $W 8 {
    Watch-BladeLive -Keys '1', '2' -Frame {
        Write-BladeHeader -Breadcrumb 'Monitor'
        Show-DemoGauges
    }
}
$beforeExit = $tty.Stream.Substring(0, $tty.Stream.LastIndexOf("`e[0m`e[?25h", [StringComparison]::Ordinal))
$screen = Invoke-VtReplay $beforeExit $W 8
$hintsVisible = $tty.Result -eq '2' -and $screen.Rows[7] -match 'Q/Esc salir'
$hintsVisible = $hintsVisible -and -not $screen.Overflow -and $screen.Scrolled -eq 0
Add-Check 'tty live · the key hints stay visible in a short window' $hintsVisible $screen.Rows[7]

# --------------------------------------------------------------- summary ----
Initialize-BladeUI
$failed = @($script:Checks | Where-Object { -not $_.Ok })
Write-BladeSpace
Write-BladeSection 'UI TOOLKIT SELF-TEST'
foreach ($check in $failed) { Write-BladeStep $check.Name 'fail' $check.Info }
Write-BladeStepSummary -Steps @($script:Checks | ForEach-Object { if ($_.Ok) { 'ok' } else { 'fail' } })
if ($failed.Count -gt 0) {
    [Console]::Out.WriteLine("FAIL: $($failed.Count) of $($script:Checks.Count) checks failed")
    Reset-BladeUI
    exit 1
}
[Console]::Out.WriteLine("PASS: $($script:Checks.Count) checks passed")
Reset-BladeUI
exit 0
