#requires -Version 7.0
# Blade.Menu.ps1 — every screen of blade, built on Blade.UI.ps1 (drawing) and Blade.Engine.ps1
# (behaviour). Nothing here talks to hardware directly.
#
# PUBLIC VIEWS (called by blade.ps1; they return nothing unless stated)
#   Show-BladeMainMenu                      interactive loop; returns when the user quits
#   Show-BladeResultView -Title -Results    step rows + summary (no pause)
#   Show-BladeStatusView -Snapshot          header + status panel, one shot
#   Show-BladeControlListView               every control: id, name, current and accepted values
#   Show-BladeMonitorView                   live monitor (keys 1..n apply a profile, Q/Esc leaves)
#   Show-BladeDoctorView -Results           diagnostics
#   Show-BladeVerifyView -ProfileName -Results   profile check (Get-BladeProfileCheck), no pause
#   Show-BladeSelfTestView [-AssumeYes]     guided self-test; RETURNS the exit code (int) only
#   Show-BladeHelpView                      command reference
#   Show-BladeErrorView -Message            error line; works even when the toolkit is broken
# Helpers use the noun prefix "BladeMenu" and are private to this file.

Set-StrictMode -Version Latest

$script:BladeMenu = @{
    Snapshot = $null; Auto = $null; Guardian = $null; Crumbs = @(); Extra = @(); Monitor = $null
}
# Hotkey scheme of the main menu: digits for the profiles (the variable part), a fixed letter for each
# fine-tuning group (Key in BladeMenuGroups) and for each tool, so adding profiles never moves a letter.
# Sub-menus (editor choices, pickers, vendor apps) number their rows with the same digits.
# shortcut: only ten rows get a digit; a profile past the tenth has no hotkey (arrows and Enter still work).
$script:BladeMenuKeys = '1', '2', '3', '4', '5', '6', '7', '8', '9', '0'
$script:BladeMenuGroups = [ordered]@{
    razer   = @{
        Key = 'V'; Title = 'Ventiladores y modo Razer'
        Description = 'Modo de rendimiento, niveles de CPU y GPU y velocidad de los ventiladores'
    }
    display = @{ Key = 'L'; Title = 'Pantalla'; Description = 'Frecuencia de refresco y brillo' }
    windows = @{
        Key = 'W'; Title = 'Energía de Windows'
        Description = 'Modo de energía, turbo del procesador, refrigeración y ahorro en batería'
    }
    nvidia  = @{
        Key = 'N'; Title = 'GPU NVIDIA'; Loading = 'Leyendo los programas que usan la GPU…'
        Description = 'Modo de energía de la RTX y programas que la mantienen despierta'
    }
    amd     = @{
        Key = 'A'; Title = 'AMD Radeon'
        Description = 'Vari-Bright (retroiluminación adaptativa del panel)'
    }
    battery = @{
        Key = 'B'; Title = 'Batería'; Loading = 'Leyendo el estado de la batería…'
        Description = 'Límite de carga, estado y salud de la batería'
    }
}

$script:BladeMenuExperimentalNote = 'Ajuste experimental: no se ha podido confirmar en este modelo. ' +
'blade comprueba el valor después de escribirlo.'

# Simulation marker of the header: the short form replaces the long one when it does not fit.
$script:BladeMenuSimulationTag = 'MODO SIMULACIÓN — no se cambia nada'
$script:BladeMenuSimulationShortTag = 'SIMULACIÓN'

# GPU temperature (°C) where the status turns amber / red, and the top of its gauge.
$script:BladeMenuGpuWarnC = 80
$script:BladeMenuGpuBadC = 87
$script:BladeMenuGpuMaxC = 95
$script:BladeMenuGpuMaxWatts = 125
# Battery charge (%) where the status turns amber / red, in the status panel and in the monitor.
$script:BladeMenuBatteryWarnPercent = 25
$script:BladeMenuBatteryBadPercent = 10
$script:BladeMenuBatteryRateMaxWatts = 100
# Battery health (%) below which the value turns amber / red.
$script:BladeMenuHealthWarnPercent = 80
$script:BladeMenuHealthBadPercent = 60
# Top of the fan gauge when the control does not say; mirrors razer.fanMaxRpm in Blade.Core.ps1.
$script:BladeMenuFanMaxRpm = 5400
$script:BladeMenuCpuMaxMhz = 5000
# Live monitor: refresh period. The profiles get the same digits as in the main menu.
$script:BladeMenuMonitorMs = 2000
$script:BladeMenuPausePrompt = @{ Min = 1; Max = 1440; Default = 60; Step = 15; Unit = 'min' }
$script:BladeMenuCorrectionPreview = 3

# ---------------------------------------------------------------- helpers ----
function Initialize-BladeMenu {
    # Makes sure the UI toolkit is initialised (it normally is: Blade.UI.ps1 does it when dot-sourced).
    $ui = Get-Variable -Name BladeUI -Scope Script -ValueOnly -ErrorAction Ignore
    if ($null -eq $ui) { Initialize-BladeUI }
}

function Get-BladeMenuText {
    # Display text of a control taken from a snapshot ('—' when unknown).
    param($Snapshot, [string]$Id)
    return [string](Get-BladeField (Get-BladeField $Snapshot 'Text') $Id '—')
}

function Get-BladeMenuKey {
    param([int]$Index)
    if ($Index -lt $script:BladeMenuKeys.Count) { return $script:BladeMenuKeys[$Index] }
    return ''
}

function Test-BladeMenuExperimental {
    param($Control)
    return ($Control.Contains('Experimental') -and [bool]$Control['Experimental'])
}

function Get-BladeMenuProfileKey {
    # The hotkeys of the first $Count profiles: the digits of the main menu, in profile order.
    param([int]$Count)
    return @(for ($i = 0; $i -lt $Count -and (Get-BladeMenuKey $i); $i++) { Get-BladeMenuKey $i })
}

function Format-BladeMenuMinutes {
    param([int]$Minutes)
    if ($Minutes -ge 60) { return ('{0} h {1:00} min' -f [Math]::Floor($Minutes / 60), ($Minutes % 60)) }
    return "$Minutes min"
}

function Format-BladeMenuSeconds {
    # "2" for 2000 ms, "0.5" for 500 ms.
    param([int]$Milliseconds)
    return ($Milliseconds / 1000).ToString('0.##', [System.Globalization.CultureInfo]::InvariantCulture)
}

function Format-BladeMenuPower {
    # "Corriente 100 %" / "Batería 76 % · 18 W · 2 h 10 min"
    param($Power)
    if ($null -eq $Power) { return '—' }
    $onBattery = [bool](Get-BladeField $Power 'OnBattery' $false)
    $percent = Get-BladeField $Power 'Percent'
    $rate = Get-BladeField $Power 'RateWatts'
    $left = Get-BladeField $Power 'MinutesLeft'
    $parts = [System.Collections.Generic.List[string]]::new()
    $source = if ($onBattery) { 'Batería' } else { 'Corriente' }
    $parts.Add($source + $(if ($null -ne $percent) { " $percent %" } else { '' }))
    if ($null -ne $rate -and [Math]::Abs([double]$rate) -ge 0.5) {
        $watts = Format-BladeNumber ([Math]::Abs([double]$rate)) -Decimals 0
        $parts.Add($watts + ' W' + $(if ([double]$rate -gt 0) { ' cargando' } else { '' }))
    }
    if ($onBattery -and $null -ne $left) { $parts.Add((Format-BladeMenuMinutes ([int]$left))) }
    return ($parts -join ' · ')
}

function Limit-BladeMenuPath {
    # Shortens a long path from the left so the file name stays visible.
    param([string]$Path, [int]$Width)
    $Width = [Math]::Max(8, $Width)
    if ($Path.Length -le $Width) { return $Path }
    return '…' + $Path.Substring($Path.Length - $Width + 1)
}

function Write-BladeMenuHeader {
    # Brand header with the machine summary; carries the simulation marker on every screen.
    param([string[]]$Breadcrumb = @())
    $subtitle = ''
    try { $subtitle = [string](Get-BladeMachine).Summary }
    # The subtitle is decoration: a failed machine lookup must not break a screen.
    catch { $subtitle = '' }
    $crumbs = @($Breadcrumb | Where-Object { $_ })
    $tag = @{}
    if (Test-BladeSimulation) {
        $tag = @{ Tag = $script:BladeMenuSimulationTag; ShortTag = $script:BladeMenuSimulationShortTag }
    }
    Write-BladeHeader -Subtitle $subtitle -Breadcrumb $crumbs @tag
}

function Open-BladeMenuScreen {
    # A fresh screen with the header drawn: every action, prompt and error starts from here.
    param([string[]]$Breadcrumb = @())
    Clear-BladeScreen
    Write-BladeMenuHeader -Breadcrumb $Breadcrumb
}

function Write-BladeMenuLoading {
    # Header + a muted "reading…" line, drawn before a slow query so the user never stares at the
    # previous screen. Console only: redirected output has no previous screen to replace.
    param([string[]]$Breadcrumb = @(), [string]$Text)
    if (-not (Get-BladeUI).Interactive) { return }
    Open-BladeMenuScreen -Breadcrumb $Breadcrumb
    Write-BladeLine $Text -Tone muted
}

function Get-BladeMenuSnapshot {
    # Full snapshot (about a second or two); $null when the engine cannot produce one.
    param([switch]$Quiet)
    if (-not $Quiet) { Write-BladeMenuLoading -Text 'Leyendo el estado del equipo…' }
    try { return (Get-BladeSnapshot) }
    catch {
        Write-BladeLog WARN "Could not read the machine state: $(Get-BladeErrorText $_)"
        return $null
    }
}

function Get-BladeMenuEnergyItem {
    param($Snapshot)
    $power = Get-BladeField $Snapshot 'Power'
    $percent = Get-BladeField $power 'Percent'
    $item = @{ Label = 'Energía'; Value = (Format-BladeMenuPower $power); Tone = 'ok' }
    if ([bool](Get-BladeField $power 'OnBattery' $false)) {
        $item.Tone = 'info'
        if ($null -ne $percent -and $percent -le $script:BladeMenuBatteryWarnPercent) { $item.Tone = 'warn' }
        if ($null -ne $percent -and $percent -le $script:BladeMenuBatteryBadPercent) { $item.Tone = 'bad' }
    }
    if ($null -ne $percent) { $item.Bar = [int]$percent }
    return $item
}

function Get-BladeMenuGpuItem {
    param($Snapshot)
    $gpu = Get-BladeField $Snapshot 'Gpu'
    if ($null -eq $gpu) { return @{ Label = 'GPU'; Value = 'sin datos'; Tone = 'muted' } }
    $temp = Get-BladeField $gpu 'TemperatureC'
    $watts = Get-BladeField $gpu 'PowerWatts'
    $parts = @(
        $(if ($null -ne $temp) { (Format-BladeNumber ([double]$temp)) + ' °C' })
        $(if ($null -ne $watts) { (Format-BladeNumber ([double]$watts)) + ' W' })
    ) | Where-Object { $_ }
    $tone = ''
    if ($null -ne $temp -and $temp -ge $script:BladeMenuGpuWarnC) { $tone = 'warn' }
    if ($null -ne $temp -and $temp -ge $script:BladeMenuGpuBadC) { $tone = 'bad' }
    return @{ Label = 'GPU'; Value = ($parts -join ' · '); Tone = $tone }
}

function Get-BladeMenuAmdItem {
    param($Amd)
    $item = @{ Label = 'AMD'; Value = 'No disponible'; Tone = 'muted' }
    if (-not (Get-BladeField $Amd 'Available')) { return $item }
    if (-not (Get-BladeField $Amd 'VariBrightSupported')) {
        $item.Value = 'Vari-Bright no compatible'
        return $item
    }
    switch (Get-BladeField $Amd 'VariBright') {
        'on' { $item.Value = 'Vari-Bright activado'; $item.Tone = 'info' }
        'off' { $item.Value = 'Vari-Bright desactivado'; $item.Tone = 'ok' }
        default { $item.Value = 'Vari-Bright sin datos' }
    }
    return $item
}

function Test-BladeMenuSynapseRunning {
    param($Snapshot)
    $synapse = Get-BladeField $Snapshot 'Synapse'
    return [bool](Get-BladeField $synapse 'Running' (Get-BladeField $Snapshot 'SynapseRunning' $false))
}

function Get-BladeMenuSynapseTone {
    param($Guardian)
    if (Get-BladeField $Guardian 'Enabled') { return 'info' }
    return 'warn'
}

function Get-BladeMenuSynapseItem {
    param($Snapshot, $Guardian)
    if (-not (Test-BladeMenuSynapseRunning $Snapshot)) {
        return @{ Label = 'Synapse'; Value = 'Detenido'; Tone = 'ok' }
    }
    $synapse = Get-BladeField $Snapshot 'Synapse'
    $value = if (Get-BladeField $synapse 'WindowOpen') { 'Ventana abierta' } else { 'En segundo plano' }
    return @{ Label = 'Synapse'; Value = $value; Tone = (Get-BladeMenuSynapseTone $Guardian) }
}

function Get-BladeMenuStatus {
    # Status-panel items for a full snapshot.
    param($Snapshot, $Guardian = $null)
    $items = [System.Collections.Generic.List[object]]::new()
    $active = Get-BladeField $Snapshot 'Profile'
    if ($null -eq $active -or $null -eq (Get-BladeField $active 'Id')) {
        $items.Add(@{ Label = 'Perfil'; Value = 'Personalizado'; Tone = 'muted' })
    } elseif ([bool](Get-BladeField $active 'Exact' $false)) {
        $items.Add(@{ Label = 'Perfil'; Value = [string]$active.Name; Tone = 'accent' })
    } else {
        $items.Add(@{ Label = 'Perfil'; Value = "$($active.Name) (modificado)"; Tone = 'warn' })
    }
    $items.Add((Get-BladeMenuEnergyItem $Snapshot))
    $windowsMode = Get-BladeMenuText $Snapshot 'windowsPowerMode'
    $items.Add(@{ Label = 'Windows'; Value = $windowsMode; Tone = 'info' })
    $items.Add(@{ Label = 'Turbo'; Value = (Get-BladeMenuText $Snapshot 'cpuBoost') })
    $refresh = Get-BladeMenuText $Snapshot 'refreshRate'
    $brightness = Get-BladeMenuText $Snapshot 'brightness'
    $items.Add(@{ Label = 'Pantalla'; Value = "$refresh · brillo $brightness" })

    $fan = Get-BladeMenuText $Snapshot 'fan'
    $rpm = @(Get-BladeField $Snapshot 'FanRpm' @())
    if ($rpm.Count -gt 0) {
        $top = Format-BladeNumber ([double]($rpm | Measure-Object -Maximum).Maximum)
        $fan = if ($fan -match 'rpm') { "$fan (ahora $top)" } else { "$fan $top rpm" }
    }
    $items.Add(@{ Label = 'Ventiladores'; Value = $fan })
    $items.Add((Get-BladeMenuGpuItem $Snapshot))
    $items.Add(@{ Label = 'Razer'; Value = (Get-BladeMenuText $Snapshot 'razerMode') })
    $items.Add((Get-BladeMenuAmdItem (Get-BladeField $Snapshot 'Amd')))
    $items.Add((Get-BladeMenuSynapseItem $Snapshot $Guardian))
    return , $items.ToArray()
}

function Write-BladeMenuTop {
    # Header + status panel (the area above the main menu).
    param($Snapshot, [string[]]$Breadcrumb = @(), $Guardian = $null)
    Write-BladeMenuHeader -Breadcrumb $Breadcrumb
    if ($null -eq $Snapshot) {
        Write-BladeNote 'No se pudo leer el estado del equipo. Prueba «blade -doctor».' -Kind warn
        return
    }
    if (-not $PSBoundParameters.ContainsKey('Guardian')) {
        try { $Guardian = @{ Enabled = (Test-BladeGuardianEnabled) } }
        catch {
            # Keep the status panel readable if the guardian configuration cannot be read.
            Write-BladeLog WARN "Could not read guardian settings: $(Get-BladeErrorText $_)"
        }
    }
    Write-BladeStatusPanel -Items (Get-BladeMenuStatus $Snapshot $Guardian) -Title 'ESTADO'
}

function Write-BladeMenuResults {
    # One step row per result, plus the summary line when there is more than one.
    param([object[]]$Results)
    $list = @($Results | Where-Object { $null -ne $_ })
    foreach ($result in $list) {
        $label = [string](Get-BladeField $result 'Label' '')
        $status = [string](Get-BladeField $result 'Status' 'info')
        $detail = [string](Get-BladeField $result 'Detail' '')
        Write-BladeStep $label $status $detail
    }
    if ($list.Count -gt 1) { Write-BladeStepSummary -Steps $list }
    elseif ($list.Count -eq 0) { Write-BladeLine 'Sin resultados.' -Tone muted }
}

function Invoke-BladeMenuAction {
    # Runs an engine action on a fresh screen, shows its result rows and waits for a key.
    param([string[]]$Breadcrumb, [string]$Title, [scriptblock]$Action)
    Open-BladeMenuScreen -Breadcrumb $Breadcrumb
    Write-BladeSection $Title
    $actionResults = @()
    try { $actionResults = @(& $Action) }
    catch {
        Write-BladeLog ERROR "Action failed ($Title): $(Get-BladeErrorText $_)"
        Show-BladeErrorView -Message (Get-BladeErrorText $_)
    }
    Write-BladeMenuResults $actionResults
    Write-BladeSpace
    $null = Wait-BladeKey
}

function Invoke-BladeMenuLongView {
    # Shows a view that can be taller than the window (diagnostics, self-test, help) in the
    # normal screen buffer, where it can be scrolled and stays visible after leaving the menu,
    # then returns to the menu's alternate screen.
    # -Load runs first, behind a loading screen inside the alternate screen, and its output is
    # handed to -View as one argument, so a slow query never leaves the old prompt on display.
    param(
        [Parameter(Mandatory)][scriptblock]$View,
        [scriptblock]$Load,
        [string[]]$Breadcrumb = @(),
        [string]$LoadingText = ''
    )
    $loaded = $null
    if ($null -ne $Load) {
        Write-BladeMenuLoading -Breadcrumb $Breadcrumb -Text $LoadingText
        $loaded = @(& $Load)
    }
    Exit-BladeScreen
    try {
        & $View $loaded
        Write-BladeSpace
        $null = Wait-BladeKey
    } finally { Enter-BladeScreen }
}

function Get-BladeMenuProfileItems {
    param($Snapshot, [object[]]$Profiles)
    $active = Get-BladeField $Snapshot 'Profile'
    $activeId = Get-BladeField $active 'Id'
    for ($i = 0; $i -lt $Profiles.Count; $i++) {
        $preset = $Profiles[$i]
        $item = @{
            Key = (Get-BladeMenuKey $i); Id = "profile:$($preset.Id)"
            Label = [string]$preset.Name; Description = [string]$preset.Description
        }
        if ($null -ne $activeId -and "$activeId" -eq "$($preset.Id)") {
            if ([bool](Get-BladeField $active 'Exact' $false)) { $item.Badge = 'ACTIVO' }
            else {
                $item.Badge = 'MODIFICADO'
                $item.BadgeTone = 'warn'
            }
        }
        $item
    }
}

function Get-BladeMenuGuardianTool {
    param($Guardian, $Auto)
    $item = @{
        Key = 'G'; Id = 'guardian'; Label = 'Guardián de perfil'
        Description = 'Vigila el perfil aplicado y el cambio automático corriente / batería'
    }
    if (Get-BladeField $Guardian 'Enabled') {
        if (Get-BladeField $Guardian 'PausedUntil') {
            $item.Badge = 'EN PAUSA'; $item.BadgeTone = 'warn'
        } elseif (@(Get-BladeField $Guardian 'Conflicts' @()).Count -gt 0) {
            $item.Badge = 'CONFLICTO'; $item.BadgeTone = 'warn'
        } else {
            $item.Badge = 'ACTIVADO'; $item.BadgeTone = 'accent'
        }
    } elseif (Get-BladeField $Auto 'Enabled') {
        $item.Badge = 'AUTO'; $item.BadgeTone = 'info'
    }
    return $item
}

function Get-BladeMenuToolItems {
    param($Snapshot, $Auto, $Guardian, [bool]$HasOriginal)
    $stop = @{
        Key = 'S'; Id = 'stopsynapse'; Label = 'Cerrar Synapse'
        Description = 'Cierra Synapse hasta el próximo inicio de sesión (detiene efectos de iluminación)'
    }
    if (Test-BladeMenuSynapseRunning $Snapshot) {
        $stop.Badge = 'EN MARCHA'; $stop.BadgeTone = Get-BladeMenuSynapseTone $Guardian
    }
    $restore = @{
        Key = 'R'; Id = 'restore'; Label = 'Restaurar estado original'
        Description = 'Devuelve el equipo a como estaba antes de que blade cambiara nada'
    }
    if (-not $HasOriginal) {
        $restore.Disabled = $true
        $restore.Reason = 'Aún no hay un estado original guardado'
    }
    return @(
        @{
            Key = 'M'; Id = 'monitor'; Label = 'Monitor en vivo'
            Description = 'Temperaturas, ventiladores, carga y consumo en tiempo real'
        }
        @{
            Key = 'E'; Id = 'verify'; Label = 'Verificar perfil'
            Description = 'Comprueba que el último perfil aplicado sigue en vigor en el equipo'
        }
        Get-BladeMenuGuardianTool $Guardian $Auto
        $stop
        @{
            Key = 'D'; Id = 'doctor'; Label = 'Diagnóstico'
            Description = 'Comprueba controladores, permisos y sensores'
        }
        @{
            Key = 'P'; Id = 'selftest'; Label = 'Autoprueba guiada'
            Description = 'Aplica cada perfil, mide el resultado y lo deja todo como estaba'
        }
        $restore
        @{
            Key = 'O'; Id = 'saveoriginal'; Label = 'Guardar el estado actual como original'
            Description = 'Sustituye el estado original por la configuración que tiene ahora el equipo'
        }
        @{
            Key = 'F'; Id = 'vendor'; Label = 'Aplicaciones del fabricante'
            Description = 'Abre AMD Software, NVIDIA App, Razer Synapse o HWiNFO'
        }
        @{
            Key = 'H'; Id = 'help'; Label = 'Ayuda'
            Description = 'Todos los comandos de blade para usarlo sin menú'
        }
        @{ Key = 'Q'; Id = 'quit'; Label = 'Salir'; Tone = 'muted' }
    )
}

function Get-BladeMenuMainItems {
    # Builds main-menu rows from data already read by the caller.
    param($Snapshot, $Auto, $Guardian, [object[]]$Profiles, [string[]]$Groups, [bool]$HasOriginal)
    $items = @(
        @{ Section = 'PERFILES' }
        Get-BladeMenuProfileItems $Snapshot $Profiles
        @{ Section = 'AJUSTES FINOS' }
        foreach ($group in $Groups) {
            $definition = $script:BladeMenuGroups[$group]
            @{
                Key = $definition.Key; Id = "group:$group"
                Label = $definition.Title; Description = $definition.Description
            }
        }
        @{ Section = 'HERRAMIENTAS' }
        Get-BladeMenuToolItems $Snapshot $Auto $Guardian $HasOriginal
    )
    return , $items
}

function Get-BladeMenuMainItemsLive {
    # The main menu for this machine: reads the profiles, the groups with controls and the saved state.
    param($Snapshot, $Auto, $Guardian)
    $controls = @(Get-BladeControl)
    $groups = @($script:BladeMenuGroups.Keys | Where-Object {
            $group = $_
            @($controls | Where-Object { $_['Group'] -eq $group }).Count -gt 0
        })
    $hasOriginal = $false
    try { $hasOriginal = [bool](Test-BladeOriginal) }
    # No readable saved state means there is nothing to restore.
    catch { $hasOriginal = $false }
    return (Get-BladeMenuMainItems $Snapshot $Auto $Guardian @(Get-BladeProfile) $groups $hasOriginal)
}
# ------------------------------------------------------- fine-tuning screens ----
function Get-BladeMenuGpuProcessLines {
    # The programs that keep the dedicated GPU awake, as a pre-rendered table.
    $rows = @(Get-BladeGpuProcess | ForEach-Object {
            $ram = if ($null -ne $_.RamMb) { Format-BladeNumber ([double]$_.RamMb) } else { '—' }
            [pscustomobject]@{ ProcessId = $_.Id; Process = [string]$_.Name; RamMb = $ram }
        })
    $columns = @(
        @{ Name = 'ProcessId'; Header = 'PID'; Align = 'Right' }
        @{ Name = 'Process'; Header = 'Proceso' }
        @{ Name = 'RamMb'; Header = 'RAM MB'; Align = 'Right'; Tone = 'muted' }
    )
    $empty = 'Ningún programa usa la GPU dedicada ahora mismo.'
    return (Get-BladeLines {
            Write-BladeSection 'PROGRAMAS QUE MANTIENEN DESPIERTA LA GPU DEDICADA'
            Write-BladeTable -Rows $rows -Columns $columns -EmptyText $empty -MaxRows 6
            Write-BladeSpace
        })
}

function Get-BladeMenuBatteryPairs {
    # Label/value pairs of the battery summary.
    $power = Get-BladePowerStatus
    $report = Get-BladeBatteryReport
    $pairs = [System.Collections.Generic.List[object]]::new()
    $pairs.Add(@{ Label = 'Estado'; Value = (Format-BladeMenuPower $power) })
    $remaining = Get-BladeField $power 'RemainingWh'
    $full = Get-BladeField $power 'FullWh'
    if ($null -ne $remaining -and $null -ne $full) {
        $storedWh = Format-BladeNumber ([double]$remaining) -Decimals 1
        $fullWh = Format-BladeNumber ([double]$full) -Decimals 1
        $pairs.Add(@{ Label = 'Energía almacenada'; Value = "$storedWh de $fullWh Wh" })
    }
    if ($null -eq $report) {
        $pairs.Add(@{ Label = 'Salud'; Value = 'Windows no ha dado datos de la batería'; Tone = 'muted' })
        return , $pairs.ToArray()
    }
    $health = Get-BladeField $report 'HealthPercent'
    if ($null -ne $health) {
        $healthTone = 'ok'
        if ($health -lt $script:BladeMenuHealthWarnPercent) { $healthTone = 'warn' }
        if ($health -lt $script:BladeMenuHealthBadPercent) { $healthTone = 'bad' }
        $pairs.Add(@{
                Label = 'Salud'; Tone = $healthTone
                Value = "$(Format-BladeNumber ([double]$health) -Decimals 1) %"
            })
    }
    $current = Format-BladeNumber ([double]$report.FullWh) -Decimals 1
    $design = Format-BladeNumber ([double]$report.DesignWh) -Decimals 1
    $pairs.Add(@{ Label = 'Capacidad'; Value = "$current Wh actuales de $design Wh de diseño" })
    $cycles = Get-BladeField $report 'CycleCount'
    if ($null -ne $cycles) { $pairs.Add(@{ Label = 'Ciclos de carga'; Value = "$cycles" }) }
    return , $pairs.ToArray()
}

function Get-BladeMenuGroupExtra {
    # Extra information shown above a group's control list, pre-rendered as lines.
    param([string]$Group)
    switch ($Group) {
        'nvidia' { return (Get-BladeMenuGpuProcessLines) }
        'battery' {
            $pairs = Get-BladeMenuBatteryPairs
            return (Get-BladeLines {
                    Write-BladeSection 'ESTADO DE LA BATERÍA'
                    Write-BladeKeyValue -Items $pairs
                    Write-BladeSpace
                })
        }
    }
    return , ([string[]]@())
}

function Format-BladeMenuRangeText {
    # "entre 3500 y 5400 rpm" for a range or mixed control.
    param($Control)
    $unit = [string](Get-BladeField $Control 'Unit' '')
    return "entre $($Control['Min']) y $($Control['Max'])" + $(if ($unit) { " $unit" } else { '' })
}

function Get-BladeMenuEditorItems {
    # Menu items of one control's editor: its choices, plus "Valor manual…" for ranges.
    # Returns @{ Items; Selected } where Selected is the id of the row that holds the current value.
    param($Control, [object[]]$Choices, $Current)
    $items = [System.Collections.Generic.List[object]]::new()
    $items.Add(@{ Section = 'VALORES' })
    $selected = ''
    $isKnown = $false
    for ($i = 0; $i -lt $Choices.Count; $i++) {
        $item = @{
            Key = (Get-BladeMenuKey $i); Id = "choice:$i"; Label = [string]$Choices[$i]['Label']
            Description = [string](Get-BladeField $Choices[$i] 'Hint' '')
        }
        if ($null -ne $Current -and "$($Choices[$i]['Value'])" -eq "$Current") {
            $item.Badge = 'ACTUAL'
            $selected = $item.Id
            $isKnown = $true
        }
        $items.Add($item)
    }
    if ($Control['Kind'] -in 'range', 'mixed') {
        $step = $Control['Step']
        $manual = @{
            Key = 'V'; Id = 'manual'; Label = 'Valor manual…'
            Description = "Escribe un valor $(Format-BladeMenuRangeText $Control) (de $step en $step)"
        }
        if ($null -ne $Current -and -not $isKnown) {
            $manual.Badge = 'ACTUAL'
            $selected = 'manual'
        }
        $items.Add($manual)
    }
    return @{ Items = $items.ToArray(); Selected = $selected }
}

function Read-BladeMenuManualValue {
    # Asks for a number inside the control's range. $null when the user cancels.
    param($Control, $Current, [string[]]$Crumbs)
    Open-BladeMenuScreen -Breadcrumb $Crumbs
    $default = [double]$Control['Min']
    $parsed = 0.0
    $styles = [System.Globalization.NumberStyles]::Float
    $culture = [cultureinfo]::InvariantCulture
    if ($null -ne $Current -and [double]::TryParse("$Current", $styles, $culture, [ref]$parsed)) {
        $default = $parsed
    }
    $number = @{
        Min = [double]$Control['Min']; Max = [double]$Control['Max']; Step = [double]$Control['Step']
        Default = $default; Unit = [string](Get-BladeField $Control 'Unit' '')
    }
    return (Read-BladeNumber ([string]$Control['Label']) @number)
}

function Show-BladeMenuEditor {
    # Generic editor for one control. Returns $true when a value was applied.
    param([string]$Id, [string[]]$Crumbs)
    $control = Get-BladeControl -Id $Id
    $label = [string]$control['Label']
    $experimental = Test-BladeMenuExperimental $control
    while ($true) {
        $current = Get-BladeControlValue -Id $Id
        $choices = @(Get-BladeControlChoice -Id $Id)
        $built = Get-BladeMenuEditorItems $control $choices $current
        $script:BladeMenu.Crumbs = @($Crumbs) + $label
        $script:BladeMenu.Extra = Get-BladeLines {
            $note = Get-BladeField $control 'Note' ''
            if ($note) { Write-BladeNote ([string]$note) -Kind info }
            if ($experimental) { Write-BladeNote $script:BladeMenuExperimentalNote -Kind warn }
            Write-BladeKeyValue 'Valor actual' (Format-BladeControlValue -Id $Id -Value $current) -Tone accent
            Write-BladeSpace
        }
        $pick = Read-BladeMenu -Items $built.Items -Selected $built.Selected -Header {
            Write-BladeMenuHeader -Breadcrumb $script:BladeMenu.Crumbs
            $script:BladeMenu.Extra
        }
        if ($null -eq $pick) { return $false }
        if ($pick -eq 'manual') {
            $target = Read-BladeMenuManualValue $control $current $script:BladeMenu.Crumbs
            if ($null -eq $target) { continue }
        } else {
            $target = $choices[[int]($pick -replace '^choice:', '')]['Value']
        }
        if ($experimental) {
            Open-BladeMenuScreen -Breadcrumb $script:BladeMenu.Crumbs
            $question = "¿Aplicar «$label»? Es un ajuste experimental"
            $detail = 'Si el equipo no lo admite, blade lo dirá en el resultado y no pasará nada más.'
            if (-not (Read-BladeConfirm $question -Default $false -Detail $detail)) { continue }
        }
        $editorId = $Id
        $editorValue = $target
        Invoke-BladeMenuAction -Breadcrumb $script:BladeMenu.Crumbs -Title 'Aplicando el cambio' -Action {
            Invoke-BladeControlChange -Id $editorId -Value $editorValue
        }
        return $true
    }
}

function Get-BladeMenuGroupItems {
    # One row per control of a group: its current value as the badge, or why it is not available.
    param([string]$Group, [string]$Title)
    $items = [System.Collections.Generic.List[object]]::new()
    $items.Add(@{ Section = $Title.ToUpperInvariant() })
    $n = 0
    foreach ($control in @(Get-BladeControl | Where-Object { $_['Group'] -eq $Group })) {
        $id = [string]$control['Id']
        $name = [string]$control['Label']
        if (Test-BladeMenuExperimental $control) { $name += ' (experimental)' }
        $item = @{
            Key = (Get-BladeMenuKey $n); Id = $id; Label = $name
            Description = [string](Get-BladeField $control 'Note' '')
        }
        $reason = Test-BladeControl -Id $id
        if ($reason) {
            $item.Disabled = $true
            $item.Reason = [string]$reason
        } else { $item.Badge = Format-BladeControlValue -Id $id -Value (Get-BladeControlValue -Id $id) }
        $items.Add($item)
        $n++
    }
    return $items.ToArray()
}

function Show-BladeMenuGroup {
    # Lists the controls of one group; selecting one opens the editor. Returns $true when something changed.
    param([string]$Group)
    $definition = $script:BladeMenuGroups[$Group]
    $title = $definition.Title
    $crumbs = @('Ajustes finos', $title)
    $changed = $false
    $selected = ''
    if ($definition.Contains('Loading')) {
        Write-BladeMenuLoading -Breadcrumb $crumbs -Text $definition.Loading
    }
    $extra = Get-BladeMenuGroupExtra $Group
    while ($true) {
        $script:BladeMenu.Crumbs = $crumbs
        $script:BladeMenu.Extra = $extra
        $pick = Read-BladeMenu -Items (Get-BladeMenuGroupItems $Group $title) -Selected $selected -Header {
            Write-BladeMenuHeader -Breadcrumb $script:BladeMenu.Crumbs
            $script:BladeMenu.Extra
        }
        if ($null -eq $pick) { return $changed }
        $selected = $pick
        if (Show-BladeMenuEditor -Id $pick -Crumbs $crumbs) { $changed = $true }
    }
}

function New-BladeMenuToggleItem {
    param([string]$Key, [string]$Id, [string]$Feature, [bool]$Enabled)
    if ($Enabled) {
        return @{
            Key = $Key; Id = $Id; Label = "Desactivar $Feature"
            Badge = 'ACTIVADO'; BadgeTone = 'accent'
        }
    }
    return @{ Key = $Key; Id = $Id; Label = "Activar $Feature"; Badge = 'DESACTIVADO'; BadgeTone = 'muted' }
}

function Get-BladeMenuGuardianItems {
    param($Guardian, $Auto, [hashtable]$NameOf, [string]$OnAC, [string]$OnBattery)
    $pause = @{ Key = '2'; Id = 'guardian:pause'; Label = 'Pausar guardián…' }
    if (-not $Guardian.Enabled) {
        $pause.Disabled = $true
        $pause.Reason = 'Activa el guardián primero'
    }
    if ($Guardian.PausedUntil) {
        $pause.Badge = 'EN PAUSA'
        $pause.BadgeTone = 'warn'
    }
    $resume = @{ Key = '3'; Id = 'guardian:resume'; Label = 'Reanudar guardián' }
    $conflicts = @(Get-BladeField $Guardian 'Conflicts' @())
    if (-not $Guardian.PausedUntil -and $conflicts.Count -eq 0) {
        $resume.Disabled = $true
        $resume.Reason = 'No está en pausa ni tiene conflictos'
    }
    return @(
        @{ Section = 'GUARDIÁN DE PERFIL' }
        New-BladeMenuToggleItem '1' 'guardian:toggle' 'guardián' $Guardian.Enabled
        $pause
        $resume
        @{ Key = '4'; Id = 'guardian:detail'; Label = 'Ver desviaciones y correcciones' }
        @{ Section = 'CAMBIO AUTOMÁTICO CORRIENTE / BATERÍA' }
        New-BladeMenuToggleItem '5' 'auto:toggle' 'cambio automático' $Auto.Enabled
        @{
            Key = '6'; Id = 'auto:ac'; Label = 'Perfil con corriente'
            Badge = [string](Get-BladeField $NameOf $OnAC $OnAC)
        }
        @{
            Key = '7'; Id = 'auto:battery'; Label = 'Perfil con batería'
            Badge = [string](Get-BladeField $NameOf $OnBattery $OnBattery)
        }
    )
}

function Get-BladeMenuAutoProfileItems {
    # The profiles to choose from for one power source ('ac' or 'battery').
    param([object[]]$Profiles, [string]$Source)
    $items = [System.Collections.Generic.List[object]]::new()
    $heading = if ($Source -eq 'ac') { 'PERFIL CON CORRIENTE' } else { 'PERFIL CON BATERÍA' }
    $items.Add(@{ Section = $heading })
    for ($i = 0; $i -lt $Profiles.Count; $i++) {
        $items.Add(@{
                Key = (Get-BladeMenuKey $i); Id = [string]$Profiles[$i].Id
                Label = [string]$Profiles[$i].Name; Description = [string]$Profiles[$i].Description
            })
    }
    return $items.ToArray()
}

function Invoke-BladeMenuAutoChange {
    # What one action of the automatic-switch screen does. Mode: disable | enable | save.
    # 'save' only stores the chosen profiles (the switch is off); 'enable' also registers the task,
    # which is also how a profile change is applied while the switch is already on.
    param([string]$Mode, [string]$OnAC, [string]$OnBattery)
    switch ($Mode) {
        'disable' { Disable-BladeAuto }
        'enable' { Enable-BladeAuto -OnAC $OnAC -OnBattery $OnBattery }
        'save' { Set-BladeAutoProfile -OnAC $OnAC -OnBattery $OnBattery }
    }
}

function Format-BladeMenuGuardianConflict {
    param($Conflict)
    $until = $Conflict.PausedUntil.ToString('HH:mm')
    return "$($Conflict.Label) · $($Conflict.Count) correcciones · en pausa hasta las $until"
}

function Format-BladeMenuGuardianCorrection {
    param($Correction)
    $at = if ($Correction.At) { $Correction.At.ToString('dd/MM HH:mm') } else { '—' }
    $reason = switch ($Correction.Reason) {
        'power' { 'corriente' }
        'timer' { 'revisión' }
        default { 'motivo sin datos' }
    }
    return "$at · $($Correction.Label) · $($Correction.From) → $($Correction.To) · $reason"
}

function Get-BladeMenuGuardianSummaryLines {
    param($Guardian, [object[]]$Drift)
    @{ Text = (Format-BladeGuardianText -Guardian $Guardian); Tone = 'info' }
    if ($Guardian.LastRun) {
        @{ Text = "Última revisión $($Guardian.LastRun.ToString('dd/MM HH:mm'))"; Tone = 'muted' }
    }

    $ok = @($Drift | Where-Object Status -eq 'ok').Count
    $warn = @($Drift | Where-Object Status -eq 'warn').Count
    if ($ok + $warn -gt 0) {
        $tone = if ($warn -gt 0) { 'warn' } else { 'ok' }
        @{ Text = "$ok en su sitio · $warn con desviación"; Tone = $tone }
    } else {
        foreach ($result in $Drift) { @{ Text = $result.Detail; Tone = 'info' } }
    }
    $conflicts = @(Get-BladeField $Guardian 'Conflicts' @())
    if ($conflicts.Count -gt 0) {
        $conflict = Format-BladeMenuGuardianConflict $conflicts[0]
        $more = if ($conflicts.Count -gt 1) { " (+$($conflicts.Count - 1) más)" }
        @{ Text = "Conflictos activos · $conflict$more"; Tone = 'warn' }
    }
    $corrections = @(Get-BladeField $Guardian 'Corrections' @())
    foreach ($entry in $corrections | Select-Object -Last $script:BladeMenuCorrectionPreview) {
        @{ Text = (Format-BladeMenuGuardianCorrection $entry); Tone = 'muted' }
    }
}

function Show-BladeMenuGuardianDetail {
    param($Guardian, [object[]]$Drift, [string[]]$Breadcrumb)
    $detailCrumbs = @($Breadcrumb) + 'Desviaciones y correcciones'
    Invoke-BladeMenuLongView -View {
        Write-BladeMenuHeader -Breadcrumb $detailCrumbs
        Write-BladeSection 'DESVIACIONES'
        foreach ($row in $Drift) { Write-BladeStep $row.Label $row.Status $row.Detail }
        Write-BladeSpace
        Write-BladeSection 'CONFLICTOS ACTIVOS'
        $conflicts = @(Get-BladeField $Guardian 'Conflicts' @())
        if ($conflicts.Count -eq 0) { Write-BladeLine 'Sin conflictos activos.' -Tone muted }
        foreach ($conflict in $conflicts) {
            Write-BladeNote (Format-BladeMenuGuardianConflict $conflict) -Kind warn
        }
        Write-BladeSpace
        Write-BladeSection 'ÚLTIMAS CORRECCIONES'
        $corrections = @(Get-BladeField $Guardian 'Corrections' @())
        if ($corrections.Count -eq 0) { Write-BladeLine 'Sin correcciones registradas.' -Tone muted }
        $width = (Get-BladeUI).Width - 2
        foreach ($entry in $corrections) {
            Write-BladeLine (Split-BladeText (Format-BladeMenuGuardianCorrection $entry) $width)
        }
    }
}

function Invoke-BladeMenuGuardianChange {
    param([string]$Choice, $Guardian, [string[]]$Breadcrumb)
    $minutes = $null
    if ($Choice -eq 'guardian:pause') {
        Open-BladeMenuScreen -Breadcrumb ($Breadcrumb + 'Pausar guardián')
        $prompt = $script:BladeMenuPausePrompt
        $minutes = Read-BladeNumber '¿Cuánto tiempo quieres pausar el guardián?' @prompt
        if ($null -eq $minutes) { return }
    }
    Invoke-BladeMenuAction -Breadcrumb $Breadcrumb -Title 'Guardián de perfil' -Action {
        switch ($Choice) {
            'guardian:toggle' {
                if ($Guardian.Enabled) { Disable-BladeGuardian } else { Enable-BladeGuardian }
            }
            'guardian:pause' { Suspend-BladeGuardian -Minutes ([int]$minutes) }
            'guardian:resume' { Resume-BladeGuardian }
        }
    }
}

function Invoke-BladeMenuGuardianAuto {
    param([string]$Choice, $Auto, [hashtable]$Selection, [object[]]$Profiles, [string[]]$Breadcrumb)
    $mode = if ($Auto.Enabled) { 'disable' } else { 'enable' }
    $title = 'Cambio automático'
    if ($Choice -ne 'auto:toggle') {
        $source = $Choice.Split(':')[1]
        $items = Get-BladeMenuAutoProfileItems $Profiles $source
        $chosen = Read-BladeMenu -Items $items -Selected $Selection[$source] -Header {
            Write-BladeMenuHeader -Breadcrumb $Breadcrumb
        }
        if ($null -eq $chosen) { return }
        $Selection[$source] = $chosen
        $mode = if ($Auto.Enabled) { 'enable' } else { 'save' }
        $title = 'Perfil del cambio automático'
    }
    Invoke-BladeMenuAction -Breadcrumb $Breadcrumb -Title $title -Action {
        Invoke-BladeMenuAutoChange $mode $Selection.ac $Selection.battery
    }
}

function Write-BladeMenuGuardianSummary {
    param([object[]]$Summary)
    $width = (Get-BladeUI).Width - 2
    foreach ($line in $Summary) {
        Write-BladeLine (Split-BladeText $line.Text $width) -Tone $line.Tone
    }
}

function Show-BladeMenuGuardian {
    $profiles = @(Get-BladeProfile)
    $nameOf = @{}
    foreach ($preset in $profiles) { $nameOf[[string]$preset.Id] = [string]$preset.Name }
    $auto = Get-BladeAuto
    $selection = @{ ac = [string]$auto.OnAC; battery = [string]$auto.OnBattery }
    $crumbs = @('Guardián de perfil')
    $selected = ''
    while ($true) {
        $guardian = Get-BladeGuardian
        $drift = @(Get-BladeGuardDrift)
        $summary = Get-BladeMenuGuardianSummaryLines $guardian $drift
        $items = Get-BladeMenuGuardianItems $guardian $auto $nameOf $selection.ac $selection.battery
        $pick = Read-BladeMenu -Items $items -Selected $selected -Header {
            Write-BladeMenuHeader -Breadcrumb $crumbs
            Write-BladeMenuGuardianSummary $summary
        }
        if ($null -eq $pick) { return }
        $selected = $pick
        switch -Wildcard ($pick) {
            'guardian:detail' { Show-BladeMenuGuardianDetail $guardian $drift $crumbs; break }
            'guardian:*' { Invoke-BladeMenuGuardianChange $pick $guardian $crumbs; break }
            'auto:*' {
                Invoke-BladeMenuGuardianAuto $pick $auto $selection $profiles $crumbs
                $auto = Get-BladeAuto
                if (-not (Test-BladeSimulation)) {
                    $selection = @{ ac = [string]$auto.OnAC; battery = [string]$auto.OnBattery }
                }
            }
        }
    }
}

function Show-BladeMenuVendor {
    # Manufacturers' applications: list and launch.
    $crumbs = @('Aplicaciones del fabricante')
    $selected = ''
    while ($true) {
        $items = [System.Collections.Generic.List[object]]::new()
        $items.Add(@{ Section = 'APLICACIONES DEL FABRICANTE' })
        $n = 0
        foreach ($app in @(Get-BladeVendorApp)) {
            $item = @{
                Key = (Get-BladeMenuKey $n); Id = [string]$app.Id
                Label = [string]$app.Name; Description = [string]$app.Hint
            }
            if (-not $app.Available) {
                $item.Disabled = $true
                $item.Reason = 'No está instalada'
            }
            $items.Add($item)
            $n++
        }
        $script:BladeMenu.Crumbs = $crumbs
        $pick = Read-BladeMenu -Items $items.ToArray() -Selected $selected -Header {
            Write-BladeMenuHeader -Breadcrumb $script:BladeMenu.Crumbs
        }
        if ($null -eq $pick) { return }
        $selected = $pick
        $vendorId = $pick
        Invoke-BladeMenuAction -Breadcrumb $crumbs -Title 'Abrir aplicación' -Action {
            Start-BladeVendorApp -Id $vendorId
        }
    }
}

# ------------------------------------------------------------ public views ----
function Show-BladeErrorView {
    <# .SYNOPSIS Shows an error message. Falls back to plain stderr if the toolkit cannot draw. #>
    param([Parameter(Mandatory)][AllowEmptyString()][string]$Message)
    try {
        Initialize-BladeMenu
        Write-BladeNote $Message -Kind error
    } catch {
        try { [Console]::Error.WriteLine("blade: $Message") }
        # No console at all: the message has nowhere left to go.
        catch { $null = $_ }
    }
}

function Show-BladeResultView {
    <# .SYNOPSIS Header, a titled list of result rows and the summary line. No pause. #>
    param([Parameter(Mandatory)][string]$Title, [AllowNull()][object[]]$Results)
    Initialize-BladeMenu
    Write-BladeMenuHeader
    Write-BladeSection $Title
    Write-BladeMenuResults $Results
}

function Show-BladeStatusView {
    <# .SYNOPSIS Header and status panel for a full snapshot, drawn once. #>
    param([Parameter(Mandatory)][AllowNull()]$Snapshot)
    Initialize-BladeMenu
    Write-BladeMenuTop $Snapshot
}

function Show-BladeDoctorView {
    <# .SYNOPSIS Diagnostic results with their summary. #>
    param([AllowNull()][object[]]$Results)
    Initialize-BladeMenu
    Write-BladeMenuHeader -Breadcrumb 'Diagnóstico'
    $list = @($Results | Where-Object { $null -ne $_ })
    Write-BladeMenuResults $list
    if ($list.Count -eq 1) { Write-BladeStepSummary -Steps $list }
}

function Get-BladeMenuAcceptedValues {
    # "auto | max | 3500..5400 rpm (de 100 en 100)": what "blade -set" accepts for one control.
    param($Control)
    $choices = @(Get-BladeControlChoice -Id $Control['Id'] | ForEach-Object { "$($_['Value'])" })
    $accepted = $choices -join ' | '
    if ([string]$Control['Kind'] -in 'range', 'mixed') {
        $unit = [string](Get-BladeField $Control 'Unit' '')
        $step = $Control['Step']
        $unitText = if ($unit) { " $unit" } else { '' }
        $range = "$($Control['Min'])..$($Control['Max'])$unitText (de $step en $step)"
        $accepted = if ($accepted) { "$accepted | $range" } else { $range }
    }
    return $accepted
}

function Show-BladeControlListView {
    <# .SYNOPSIS Every control with its id, name, current value and the values "blade -set" accepts. #>
    Initialize-BladeMenu
    Write-BladeMenuHeader -Breadcrumb 'Controles'
    $width = (Get-BladeUI).Width
    $idW = 18
    $valueW = 20
    $nameW = [Math]::Max(10, $width - 2 - $idW - $valueW - 1)
    $all = @(Get-BladeControl)
    foreach ($group in $script:BladeMenuGroups.Keys) {
        $controls = @($all | Where-Object { $_['Group'] -eq $group })
        if ($controls.Count -eq 0) { continue }
        Write-BladeSection $script:BladeMenuGroups[$group].Title.ToUpperInvariant()
        foreach ($control in $controls) {
            $id = [string]$control['Id']
            $reason = Test-BladeControl -Id $id
            $current = if ($reason) { 'no disponible' } else {
                Format-BladeControlValue -Id $id -Value (Get-BladeControlValue -Id $id)
            }
            $idCell = Format-BladeText (Limit-BladeText $id $idW -Pad) accent -Bold
            $nameCell = Limit-BladeText ([string]$control['Label']) $nameW -Pad
            $currentTone = if ($reason) { 'muted' } else { 'strong' }
            $currentCell = Format-BladeText (Limit-BladeText $current $valueW -Pad -Align Right) $currentTone
            Write-BladeLine ($idCell + $nameCell + ' ' + $currentCell)
            $wrapped = Split-BladeText (Get-BladeMenuAcceptedValues $control) ($width - 3 - $idW)
            foreach ($line in $wrapped) { Write-BladeLine ((' ' * $idW) + $line) -Tone muted }
            if ($reason) { Write-BladeLine ((' ' * $idW) + "No disponible: $reason") -Tone warn }
        }
    }
    Write-BladeSpace
    Write-BladeLine 'Uso: blade -set <control> <valor>' -Tone muted
    Write-BladeLine 'Ejemplo: blade -set cpuBoost disabled' -Tone muted
}

function Get-BladeMenuHelpRows {
    # The command table: the fixed commands with one row per configured profile (id and name).
    # Descriptions stay within 36 columns so the table fits a 72-column window.
    $rows = [System.Collections.Generic.List[object]]::new()
    $rows.Add(@{ Command = 'blade -config'; Description = 'Menú interactivo completo' })
    try {
        foreach ($preset in @(Get-BladeProfile)) {
            $rows.Add(@{ Command = "blade -$($preset.Id)"; Description = "Perfil $($preset.Name)" })
        }
    } catch {
        # A broken config.json must not hide the rest of the help.
        $null = $_
    }
    $rows.Add(@{ Command = 'blade -perfil <id>'; Description = 'Aplica un perfil por su id' })
    $rows.Add(@{
            Command = 'blade -verificar [perfil]'; Description = 'Verifica que el perfil está en vigor'
        })
    $rows.Add(@{ Command = 'blade -estado [-json]'; Description = 'Estado actual del equipo' })
    $rows.Add(@{ Command = 'blade -monitor'; Description = 'Temperaturas y consumo en vivo' })
    $rows.Add(@{
            Command = 'blade -ventilador auto|max|<rpm>'; Description = 'Automático, máximo o rpm fijas'
        })
    $rows.Add(@{ Command = 'blade -hz <n|max|min>'; Description = 'Frecuencia de refresco' })
    $rows.Add(@{ Command = 'blade -brillo <0-100>'; Description = 'Brillo de la pantalla' })
    $rows.Add(@{ Command = 'blade -carga <off|50..80>'; Description = 'Límite de carga de la batería' })
    $rows.Add(@{ Command = 'blade -set <control> <valor>'; Description = 'Cambia un control concreto' })
    $rows.Add(@{ Command = 'blade -controles'; Description = 'Controles y valores que acepta -set' })
    $rows.Add(@{ Command = 'blade -auto on|off'; Description = 'Perfil al enchufar o desenchufar' })
    $rows.Add(@{
            Command = 'blade -guardian on|off|reanudar'; Description = 'Activa, desactiva o reanuda'
        })
    $rows.Add(@{ Command = 'blade -guardian pausa [min]'; Description = 'Pausa el guardián de perfil' })
    $rows.Add(@{ Command = 'blade -doctor [-json]'; Description = 'Revisa controladores y sensores' })
    $rows.Add(@{ Command = 'blade -probar'; Description = 'Autoprueba; lo deja como estaba' })
    $rows.Add(@{ Command = 'blade -restaurar'; Description = 'Vuelve al estado original guardado' })
    $rows.Add(@{ Command = 'blade -version'; Description = 'Versión instalada' })
    $rows.Add(@{ Command = 'blade -ayuda'; Description = 'Esta ayuda' })
    return , $rows.ToArray()
}

function Show-BladeHelpView {
    <# .SYNOPSIS Command reference. #>
    Initialize-BladeMenu
    Write-BladeMenuHeader -Breadcrumb 'Ayuda'
    Write-BladeSection 'COMANDOS'
    Write-BladeTable -Rows (Get-BladeMenuHelpRows) -Columns @(
        @{ Name = 'Command'; Header = 'Comando'; Tone = 'accent' }
        @{ Name = 'Description'; Header = 'Qué hace' }
    )
    Write-BladeSpace
    $simulate = 'Añade -simular a CUALQUIER comando (también a -config) para ver qué cambiaría ' +
    'sin cambiar nada.'
    $confirm = 'Añade -confirmar a -probar para lanzar la autoprueba sin preguntar.'
    Write-BladeNote $simulate -Kind info -Title 'SIMULAR'
    Write-BladeNote $confirm -Kind info -Title 'CONFIRMAR'
    Write-BladeSpace
    Write-BladeSection 'ARCHIVOS'
    try {
        $info = Get-BladeInfo
        $room = (Get-BladeUI).Width - 21
        $defaults = Get-BladeDefaultsPath
        Write-BladeKeyValue -LabelWidth 18 -Items @(
            @{ Label = 'Tus cambios'; Value = (Limit-BladeMenuPath ([string]$info.ConfigPath) $room) }
            @{ Label = 'Perfiles base'; Value = (Limit-BladeMenuPath ([string]$defaults) $room) }
            @{ Label = 'Registro'; Value = (Limit-BladeMenuPath ([string]$info.LogPath) $room) }
            @{ Label = 'Carpeta de datos'; Value = (Limit-BladeMenuPath ([string]$info.DataDir) $room) }
        )
    } catch {
        # The file locations are a courtesy: skip them when the engine cannot say.
        $null = $_
    }
    $profiles = 'Para cambiar un perfil, copia uno de config.defaults.json a config.json (que guarda solo ' +
    'tus cambios) y edítalo allí. Un perfil puesto a null en config.json se oculta.'
    foreach ($line in (Split-BladeText $profiles ((Get-BladeUI).Width - 3))) {
        Write-BladeLine $line -Tone muted
    }
}
function Write-BladeMenuMonitorGauges {
    # The telemetry rows of one monitor frame.
    param($Telemetry, [double]$FanMax)
    $gpu = Get-BladeField $Telemetry 'Gpu'
    $cpu = Get-BladeField $Telemetry 'Cpu'
    $power = Get-BladeField $Telemetry 'Power'
    $rpm = @(Get-BladeField $Telemetry 'FanRpm' @())
    $label = @{ LabelWidth = 16 }
    $gpuTemperature = @{
        Max = $script:BladeMenuGpuMaxC; Unit = '°C'
        Warn = $script:BladeMenuGpuWarnC; Bad = $script:BladeMenuGpuBadC
    }
    $gpuPower = @{ Max = $script:BladeMenuGpuMaxWatts; Unit = 'W' }
    Write-BladeGauge 'GPU temperatura' (Get-BladeField $gpu 'TemperatureC') @gpuTemperature @label
    Write-BladeGauge 'GPU consumo' (Get-BladeField $gpu 'PowerWatts') @gpuPower @label
    Write-BladeGauge 'GPU carga' (Get-BladeField $gpu 'LoadPercent') -Unit '%' @label
    for ($i = 0; $i -lt 2; $i++) {
        $value = if ($i -lt $rpm.Count) { $rpm[$i] } else { $null }
        Write-BladeGauge "Ventilador $($i + 1)" $value -Max $FanMax -Unit 'rpm' @label
    }
    Write-BladeGauge 'CPU carga' (Get-BladeField $cpu 'LoadPercent') -Unit '%' @label
    $mhz = Get-BladeField $cpu 'CurrentMhz'
    $maxMhz = Get-BladeField $cpu 'MaxMhz'
    if ($null -ne $mhz -and $null -ne $maxMhz -and $maxMhz -gt 0) {
        $text = "$(Format-BladeNumber ([double]$mhz)) de $(Format-BladeNumber ([double]$maxMhz)) MHz"
        Write-BladeGauge 'CPU frecuencia' $mhz -Max $maxMhz -Text $text @label
    } else {
        Write-BladeGauge 'CPU frecuencia' $mhz -Max $script:BladeMenuCpuMaxMhz -Unit 'MHz' @label
    }
    $battery = @{
        Unit = '%'; LowIsBad = $true
        Warn = $script:BladeMenuBatteryWarnPercent; Bad = $script:BladeMenuBatteryBadPercent
    }
    Write-BladeGauge 'Batería' (Get-BladeField $power 'Percent') @battery @label
    $rate = Get-BladeField $power 'RateWatts'
    if ($null -eq $rate) {
        Write-BladeGauge 'Batería potencia' $null -Unit 'W' @label
        return
    }
    $direction = if ($rate -gt 0.05) { ' carga' } elseif ($rate -lt -0.05) { ' descarga' } else { '' }
    $magnitude = [Math]::Abs([double]$rate)
    $batteryPower = @{
        Max = $script:BladeMenuBatteryRateMaxWatts
        Text = (Format-BladeNumber $magnitude -Decimals 1) + ' W' + $direction
        Tone = $(if ($rate -gt 0.05) { 'info' } else { 'accent' })
    }
    Write-BladeGauge 'Batería potencia' $magnitude @batteryPower @label
}

function Write-BladeMenuMonitor {
    # One frame of the live monitor.
    $monitor = $script:BladeMenu.Monitor
    Write-BladeMenuHeader -Breadcrumb 'Monitor en vivo'
    $telemetry = $null
    try { $telemetry = Get-BladeSnapshot -Light }
    # The note below tells the user; the next frame tries again.
    catch { $telemetry = $null }
    if ($null -eq $telemetry) {
        Write-BladeNote 'No se pudo leer la telemetría del equipo.' -Kind warn
        return
    }
    Write-BladeMenuMonitorGauges $telemetry $monitor.FanMax
    Write-BladeSpace
    $source = Format-BladeMenuPower (Get-BladeField $telemetry 'Power')
    Write-BladeKeyValue 'Fuente de energía' $source -LabelWidth 18
    if ($monitor.Mapping) {
        $wrapped = Split-BladeText $monitor.Mapping ((Get-BladeUI).Width - 3)
        foreach ($line in $wrapped) { Write-BladeLine $line -Tone muted }
    }
    if ($monitor.Error) { Write-BladeLine $monitor.Error -Tone bad }
    if (@($monitor.Results).Count -gt 0) {
        Write-BladeLine "Perfil «$($monitor.Applied)» aplicado:" -Tone muted
        Write-BladeStepSummary -Steps $monitor.Results
    }
    $seconds = Format-BladeMenuSeconds $script:BladeMenuMonitorMs
    Write-BladeLine "Actualizado $((Get-Date).ToString('HH:mm:ss')) · se refresca cada $seconds s" -Tone muted
    Write-BladeLine 'El monitor mantiene despierta la GPU dedicada mientras está abierto.' -Tone muted
}

function Show-BladeMonitorView {
    <# .SYNOPSIS Live monitor: gauges refreshed every few seconds; keys 1..n apply a profile, Q/Esc leaves. #>
    Initialize-BladeMenu
    $profiles = @()
    try { $profiles = @(Get-BladeProfile) }
    catch {
        Write-BladeLog WARN "Monitor without profile keys: $(Get-BladeErrorText $_)"
        $profiles = @()
    }
    $fanMax = [double]$script:BladeMenuFanMaxRpm
    try { $fanMax = [double](Get-BladeControl -Id fan)['Max'] }
    # No fan control registered: keep the default scale.
    catch { $fanMax = [double]$script:BladeMenuFanMaxRpm }
    if ($fanMax -le 0) { $fanMax = [double]$script:BladeMenuFanMaxRpm }
    # The profiles keep the digits they have in the main menu.
    $keys = @(Get-BladeMenuProfileKey $profiles.Count)
    $hints = [ordered]@{}
    if ($keys.Count -gt 0) {
        $range = if ($keys.Count -eq 1) { $keys[0] } else { "$($keys[0])-$($keys[-1])" }
        $hints[$range] = 'aplicar perfil'
    }
    $mapping = ''
    if ($keys.Count -gt 0) {
        $pairs = @(for ($i = 0; $i -lt $keys.Count; $i++) { "$($keys[$i]) $($profiles[$i].Name)" })
        $mapping = 'Teclas: ' + ($pairs -join ' · ')
    }
    $monitor = @{ FanMax = $fanMax; Mapping = $mapping; Applied = ''; Results = @(); Error = '' }
    $script:BladeMenu.Monitor = $monitor
    Enter-BladeScreen
    try {
        while ($true) {
            $key = Watch-BladeLive -IntervalMs $script:BladeMenuMonitorMs -Keys $keys -Hints $hints -Frame {
                Write-BladeMenuMonitor
            }
            if ($null -eq $key) { break }
            if ($key -notin $keys) { continue }
            $preset = $profiles[$keys.IndexOf($key)]
            try {
                $monitor.Results = @(Invoke-BladeProfile -Id $preset.Id)
                $monitor.Applied = [string]$preset.Name
                $monitor.Error = ''
            } catch {
                $why = Get-BladeErrorText $_
                Write-BladeLog ERROR "Monitor could not apply profile '$($preset.Id)': $why"
                $monitor.Results = @()
                $monitor.Error = "No se pudo aplicar «$($preset.Name)»: $why"
            }
        }
    } finally { Exit-BladeScreen }
}

function Write-BladeMenuSelfTestStage {
    # Draws one finished stage of the self-test.
    param($Stage)
    Write-BladeSection ([string]$Stage.Title)
    Write-BladeMenuResults @($Stage.Results)
    if ($Stage.Telemetry) {
        $measured = Split-BladeText ('Medido: ' + [string]$Stage.Telemetry) ((Get-BladeUI).Width - 6)
        foreach ($line in $measured) { Write-BladeLine $line -Tone muted -Indent 3 }
    }
}

function Show-BladeSelfTestView {
    <#
    .SYNOPSIS
        Explains the self-test, asks for confirmation (unless -AssumeYes), runs it drawing each
        stage as it finishes and prints where the report was saved.
    .OUTPUTS
        [int] exit code only: 1 when any result failed, otherwise 0 (also 0 when cancelled).
    #>
    param([switch]$AssumeYes)
    Initialize-BladeMenu
    Write-BladeMenuHeader -Breadcrumb 'Autoprueba guiada'
    $names = ''
    try { $names = @(Get-BladeProfile | ForEach-Object { $_.Name }) -join ', ' }
    # Without profile names the explanation is still correct, only less specific.
    catch { $names = '' }
    $explanation = "blade aplicará cada perfil por turno ($names), esperará unos segundos, anotará lo que " +
    'mide el equipo y al terminar lo dejará todo exactamente como estaba.'
    $warning = 'Los ventiladores pueden acelerar y la pantalla parpadear al cambiar de frecuencia. ' +
    'Dura alrededor de medio minuto.'
    Write-BladeNote $explanation, $warning -Kind info
    if (Test-BladeSimulation) {
        Write-BladeNote 'En modo simulación no se cambia nada: solo verás lo que se haría.' -Kind warn
    }
    Write-BladeSpace
    if (-not $AssumeYes) {
        if (-not (Read-BladeConfirm '¿Empezar la autoprueba?' -Default $false)) {
            $cancelled = 'Autoprueba cancelada. (Para lanzarla sin preguntar: blade -probar -confirmar)'
            Write-BladeLine $cancelled -Tone muted
            return 0
        }
    }
    $code = 0
    try {
        $report = Invoke-BladeSelfTest -OnStage {
            param($stage)
            Write-BladeMenuSelfTestStage $stage
        }
        $all = @($report.Stages | ForEach-Object { $_.Results })
        Write-BladeSpace
        Write-BladeSection 'RESULTADO DE LA AUTOPRUEBA'
        Write-BladeStepSummary -Steps $all
        if ($report.ReportPath) {
            $path = Limit-BladeMenuPath ([string]$report.ReportPath) ((Get-BladeUI).Width - 26)
            Write-BladeKeyValue 'Informe guardado en' $path
        }
        if ((Get-BladeResultSummary -Results $all).HasFailure) { $code = 1 }
    } catch {
        Write-BladeLog ERROR "Self-test interrupted: $(Get-BladeErrorText $_)"
        Show-BladeErrorView -Message "La autoprueba se interrumpió: $(Get-BladeErrorText $_)"
        $code = 1
    }
    return [int]$code
}

# How the verification reads: a setting that differs is not a failure of blade, so it is DISTINTO (amber).
$script:BladeMenuVerifyStyle = @{
    ok   = @{ One = 'en su sitio'; Many = 'en su sitio' }
    warn = @{ One = 'distinto'; Many = 'distintos'; HideZero = $true }
    fail = @{ HideZero = $true }
}

function Get-BladeMenuVerifyRows {
    # Pure: the check results as step rows. A result that says "Esperado …" (the machine has another
    # value) becomes a warn row with the word DISTINTO; anything else keeps its own status.
    param([object[]]$Results)
    $rows = [System.Collections.Generic.List[object]]::new()
    foreach ($result in @($Results | Where-Object { $null -ne $_ })) {
        $status = [string](Get-BladeField $result 'Status' 'info')
        $detail = [string](Get-BladeField $result 'Detail' '')
        $word = ''
        if ($status -eq 'fail' -and $detail -match '^Esperado') {
            $status = 'warn'
            $word = 'DISTINTO'
        }
        $rows.Add(@{
                Label = [string](Get-BladeField $result 'Label' ''); Status = $status
                Detail = $detail; Word = $word
            })
    }
    return , $rows.ToArray()
}

function Write-BladeMenuVerifyBody {
    # Section title, one row per setting and the summary; shared by the menu tool and the command line.
    param([string]$ProfileName, [object[]]$Rows)
    $title = if ($ProfileName) { "Verificación del perfil «$ProfileName»" } else { 'Verificación del perfil' }
    Write-BladeSection $title
    foreach ($row in $Rows) { Write-BladeStep $row.Label $row.Status $row.Detail -Word $row.Word }
    if ($Rows.Count -gt 1) { Write-BladeStepSummary -Steps $Rows -Style $script:BladeMenuVerifyStyle }
}

function Show-BladeVerifyView {
    <#
    .SYNOPSIS
    Header, the settings of a profile with their verification and the summary. No pause.
    .PARAMETER Results
    What Get-BladeProfileCheck returned.
    #>
    param([AllowEmptyString()][string]$ProfileName = '', [AllowNull()][object[]]$Results)
    Initialize-BladeMenu
    Write-BladeMenuHeader
    Write-BladeMenuVerifyBody $ProfileName (Get-BladeMenuVerifyRows $Results)
}

function Invoke-BladeMenuVerify {
    # "Verificar perfil": checks the last applied profile against the machine. When something differs,
    # one key re-applies the profile, shows its results and then the fresh check.
    # Returns $true when a profile was re-applied (the status panel must be re-read).
    $crumbs = 'Verificar perfil'
    Write-BladeMenuLoading -Breadcrumb $crumbs -Text 'Comprobando el perfil aplicado…'
    $last = Get-BladeLastProfile
    if (-not $last) {
        Open-BladeMenuScreen -Breadcrumb $crumbs
        $hint = 'Aún no has aplicado ningún perfil con blade. Elige uno en PERFILES (teclas 1, 2, 3…) ' +
        'y vuelve aquí.'
        Write-BladeNote $hint -Kind info
        Write-BladeSpace
        $null = Wait-BladeKey
        return $false
    }
    $lastId = [string]$last.Id
    $reapplied = $false
    while ($true) {
        $rows = Get-BladeMenuVerifyRows @(Get-BladeProfileCheck -Id $lastId)
        Open-BladeMenuScreen -Breadcrumb $crumbs
        Write-BladeMenuVerifyBody ([string]$last.Name) $rows
        Write-BladeSpace
        $differing = @($rows | Where-Object { $_.Word -eq 'DISTINTO' }).Count
        if ($differing -eq 0) {
            $null = Wait-BladeKey
            return $reapplied
        }
        $question = "¿Volver a aplicar «$($last.Name)»?"
        $detail = "El equipo tiene $differing ajuste(s) distintos a los del perfil."
        if (-not (Read-BladeConfirm $question -Default $false -Detail $detail)) { return $reapplied }
        Invoke-BladeMenuAction -Breadcrumb $crumbs -Title "Aplicando el perfil «$($last.Name)»" -Action {
            Invoke-BladeProfile -Id $lastId
        }
        $reapplied = $true
    }
}

function Invoke-BladeMenuDoctor {
    # Diagnostics take a second or two: they run behind a loading screen, then the results are
    # shown in the normal screen buffer.
    $loading = @{
        Breadcrumb = 'Diagnóstico'
        LoadingText = 'Comprobando controladores, permisos y sensores…'
    }
    Invoke-BladeMenuLongView @loading -Load { Get-BladeDiagnostic } -View {
        param($results)
        Show-BladeDoctorView -Results $results
    }
}

function Invoke-BladeMenuSaveOriginal {
    # "Save the current state as the original": asks first, then stores it (or only says so in simulation).
    Open-BladeMenuScreen -Breadcrumb 'Guardar estado original'
    $question = '¿Guardar el estado actual como original?'
    $detail = 'Sustituye al estado original anterior: «Restaurar» volverá a lo que hay ahora.'
    if (-not (Read-BladeConfirm $question -Default $false -Detail $detail)) { return $false }
    Invoke-BladeMenuAction -Breadcrumb 'Guardar estado original' -Title 'Guardando' -Action {
        $result = @{ Id = 'original'; Label = 'Estado original' }
        if (Test-BladeSimulation) {
            New-BladeResult @result -Status sim -Detail 'Se guardaría el estado actual'
        } else {
            Save-BladeOriginal -Force
            New-BladeResult @result -Status ok -Detail 'Guardado el estado actual'
        }
    }
    return $true
}

function Invoke-BladeMenuRestore {
    # "Restore the original state": asks first, then restores it.
    Open-BladeMenuScreen -Breadcrumb 'Restaurar estado original'
    $question = '¿Restaurar el estado original del equipo?'
    $detail = 'Se volverá a los valores que tenía antes de que blade cambiara nada.'
    if (-not (Read-BladeConfirm $question -Default $false -Detail $detail)) { return $false }
    Invoke-BladeMenuAction -Breadcrumb 'Restaurar estado original' -Title 'Restaurando' -Action {
        Restore-BladeOriginal
    }
    return $true
}

function Invoke-BladeMenuStopSynapse {
    $title = 'Cerrar Synapse'
    Open-BladeMenuScreen -Breadcrumb $title
    $warning = 'Se cerrará RazerAppEngine hasta el siguiente inicio de sesión. ' +
        'Se pierden los efectos de iluminación del teclado hasta el siguiente inicio de sesión.'
    if (-not (Read-BladeConfirm '¿Cerrar Synapse?' -Default $false -Detail $warning)) { return $false }
    Invoke-BladeMenuAction -Breadcrumb $title -Title $title -Action { Stop-BladeSynapse }
    return $true
}

function Invoke-BladeMenuChoice {
    # Runs one main-menu entry. Returns $true when the status shown in the menu must be re-read.
    param([string]$Choice)
    try {
        switch -Regex ($Choice) {
            '^profile:(.+)$' {
                $profileId = $Matches[1]
                $preset = Get-BladeProfile -Id $profileId
                $title = "Aplicando el perfil «$($preset.Name)»"
                Invoke-BladeMenuAction -Breadcrumb 'Perfiles', ([string]$preset.Name) -Title $title -Action {
                    Invoke-BladeProfile -Id $profileId
                }
                return $true
            }
            '^group:(.+)$' { return [bool](Show-BladeMenuGroup -Group $Matches[1]) }
            '^monitor$' {
                Show-BladeMonitorView
                return $true
            }
            '^guardian$' {
                Show-BladeMenuGuardian
                return $true
            }
            '^stopsynapse$' { return (Invoke-BladeMenuStopSynapse) }
            '^doctor$' {
                Invoke-BladeMenuDoctor
                return $false
            }
            '^selftest$' {
                Invoke-BladeMenuLongView -View { $null = Show-BladeSelfTestView }
                return $true
            }
            '^verify$' { return (Invoke-BladeMenuVerify) }
            '^restore$' { return (Invoke-BladeMenuRestore) }
            '^saveoriginal$' { return (Invoke-BladeMenuSaveOriginal) }
            '^vendor$' {
                Show-BladeMenuVendor
                return $false
            }
            '^help$' {
                Invoke-BladeMenuLongView -View { Show-BladeHelpView }
                return $false
            }
        }
    } catch {
        Write-BladeLog ERROR "Menu choice '$Choice' failed: $(Get-BladeErrorText $_)"
        # The frame that was on screen ends mid-line: start from a clean screen before the error.
        Open-BladeMenuScreen
        Show-BladeErrorView -Message (Get-BladeErrorText $_)
        $null = Wait-BladeKey
        return $true
    }
    return $false
}

function Update-BladeMenuMainState {
    param([switch]$Quiet)
    $script:BladeMenu.Snapshot = Get-BladeMenuSnapshot -Quiet:$Quiet
    $script:BladeMenu.Auto = $null
    $script:BladeMenu.Guardian = $null
    try {
        $script:BladeMenu.Auto = Get-BladeAuto
        $script:BladeMenu.Guardian = Get-BladeGuardian
    } catch {
        # Keep the menu available when the guardian or automatic-switch state cannot be read.
        Write-BladeLog WARN "Could not read guardian or automatic-switch state: $(Get-BladeErrorText $_)"
    }
}

function Get-BladeMenuCurrentMainItems {
    $state = $script:BladeMenu
    return (Get-BladeMenuMainItemsLive $state.Snapshot $state.Auto $state.Guardian)
}

function Write-BladeMenuMainTop {
    $state = $script:BladeMenu
    Write-BladeMenuTop $state.Snapshot -Guardian $state.Guardian
}

function Show-BladeMainMenu {
    <# .SYNOPSIS The interactive control centre. Returns when the user quits (Q or Esc). #>
    Initialize-BladeMenu
    $ui = Get-BladeUI
    if (-not ($ui.Interactive -or $ui.Scripted)) {
        Update-BladeMenuMainState -Quiet
        Write-BladeMenuMainTop
        Write-BladeSpace
        Show-BladeMenu -Items (Get-BladeMenuCurrentMainItems)
        Write-BladeSpace
        $hint = 'El menú es interactivo: ejecuta «blade -config» en una consola real (cmd o Windows ' +
        'Terminal). Para usar blade sin menú: blade -ayuda.'
        Write-BladeNote $hint -Kind info
        return
    }
    Enter-BladeScreen
    try {
        $refresh = $true
        $selected = ''
        while ($true) {
            if ($refresh) {
                Update-BladeMenuMainState
                $refresh = $false
            }
            # Only Esc and Q leave: Left and Backspace must not end the whole program by accident.
            $menu = @{
                Items = Get-BladeMenuCurrentMainItems
                Selected = $selected; BackLabel = 'salir'; NoSoftBack = $true
            }
            $choice = Read-BladeMenu @menu -Header { Write-BladeMenuMainTop }
            if ($null -eq $choice -or $choice -eq 'quit') { break }
            $selected = $choice
            if (Invoke-BladeMenuChoice $choice) { $refresh = $true }
        }
    } finally { Exit-BladeScreen }
}
