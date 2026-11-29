#Requires -Version 7.0
<#
================================================================================
 Blade.UI.ps1 - console UI toolkit for "blade" (presentation layer only)
================================================================================
 Dot-source it; it auto-initialises from the environment. It only draws and reads
 keys: no hardware, no files, no network. Everything is written with
 [Console]::Out, so functions that return a value return ONLY that value.

 ENVIRONMENT
   NO_COLOR=1          no colour (bold/dim/inverse only on a real console)
   BLADE_UI_COLOR=1|0  force colour on/off      BLADE_UI_ASCII=1  ASCII glyphs
   BLADE_UI_WIDTH=n    force UI width           BLADE_UI_HEIGHT=n force height
   BLADE_UI_KEYS=Down,Down,Enter,Escape,Q,1     scripted keys for every reader.
       Names: Up Down Left Right Home End PageUp PageDown Enter Escape(Esc)
       Backspace Tab Space Delete F1..F12, or any single character. When the
       queue is empty every reader receives Escape, so nothing can hang.

 MODES
   Console (TTY)  menus/live views use the alternate screen, hidden cursor and
                  full-frame overwrite (cursor home + clear-to-EOL, no flicker).
   Redirected     plain lines, width 80, no cursor/alt-screen sequences; readers
                  render ONE frame and return their default / "back" value at
                  once (or consume BLADE_UI_KEYS if set).

 TONES            accent ok warn bad info muted faint strong ('' = default text)

 SETUP
   Initialize-BladeUI [-Width n] [-Height n] [-Color Auto|Always|Never] [-Ascii]
                      [-Keys 'Down,Enter' | $null]     ($null = ignore the env)
   Reset-BladeUI                   restore cursor/screen/colours/encoding (call
                                   it in the main script's finally block)
   Get-BladeUI                     -> { Interactive Scripted Vt ColorMode Unicode
                                        Width Height }
   Set-BladeTheme [-Palette @{Accent='#44D62C'..}] [-Glyphs @{..}] [-AsciiGlyphs]

 TEXT HELPERS (pure, return strings)
   Format-BladeText   -Text s [-Tone t] [-Bold] [-Dim] [-Inverse]
   Format-BladeNumber -Value n [-Decimals 0]          4300 -> "4 300"
   Get-BladeTextWidth -Text s                         visible columns (no ANSI)
   Limit-BladeText    -Text s -Width n [-Align Left|Right|Center] [-Pad]
   Split-BladeText    -Text s -Width n                word-wrap (words longer than
                                                      the width are split) -> string[]
                                                      (assign it: $x = Split-BladeText ..)
   Get-BladeField     -Object o -Name n [-Default d]  key of a hashtable or property
                                                      of an object; $Default when
                                                      missing or $null
   Get-BladeLines     { ...Write-Blade* calls... }    -> string[] (not printed)

 OUTPUT (return nothing)
   Write-BladeLine   [-Text] s[] [-Tone t] [-Bold] [-Indent 1]
   Write-BladeSpace  [-Count 1]
   Write-BladeHeader [-Title BLADE] [-Subtitle s] [-Breadcrumb s[]] [-Tag s]
                     [-ShortTag s] [-TagTone warn]                 (2 lines)
                     -ShortTag replaces -Tag when the long one does not fit.
   Write-BladeSection -Title s [-Tone strong]
   Write-BladeStatusPanel -Items @(@{Label;Value;Tone;Bar(0-100)}..)
                     [-Title s] [-Columns 0=auto]
                     Auto picks the widest layout in which every value fits, down to one
                     column; the mini bar is dropped before a value would be cut.
   Write-BladeKeyValue -Label s -Value s [-Tone t] [-LabelWidth 22]
   Write-BladeKeyValue -Items @(@{Label;Value;Tone}..)       (auto label width)
   Write-BladeNote   [-Text] s[] [-Kind info|ok|warn|error] [-Title s]
   Write-BladeStep   [-Label] s [-Status ok|warn|fail|skip|sim|info] [-Detail s] [-Word s]
                     -Word replaces the status word (8 characters at most).
                     The detail follows the label when both fit on the row;
                     otherwise it is word-wrapped (muted) on the lines below.
   Write-BladeStepSummary -Steps (objects/hashtables with .Status, or strings) [-Style @{..}]
                     "7 correctos · 1 aviso · 0 errores"; -Style renames or recolours a status
                     (@{ warn = @{ One; Many; Tone; HideZero } }).
   Write-BladeTable  -Rows objs|hashtables [-Columns @(@{Name;Header;Align;
                     Width;MinWidth;MaxWidth;Tone}|'Name'..)] [-EmptyText s]
                     [-MaxRows n]
   Write-BladeGauge  [-Label] s [-Value] n|$null [-Max 100] [-Min 0] [-Unit s]
                     [-Warn n] [-Bad n] [-LowIsBad] [-Tone t] [-Text s]
                     [-ShowMax] [-Decimals 0] [-LabelWidth 14] [-ValueWidth 18]
   Write-BladeHints  -Hints ([ordered]@{ '1-3'='perfil'; 'Q'='salir' })
   Show-BladeMenu    -Items .. [-Selected id]          static menu rendering

 SCREEN
   Enter-BladeScreen / Exit-BladeScreen   alternate screen + hidden cursor,
                     nestable (readers call them; wrap a whole session in one
                     pair to avoid flashes between screens)
   Clear-BladeScreen                      clear + home (console only)

 READERS
   On a real keyboard every reader first discards the keys typed while blade was
   busy (so a key pressed during a slow action cannot answer the next prompt);
   a buffered Ctrl+C is not discarded. Scripted or redirected input is untouched.
   Watch-BladeLive does it once when it starts, never inside its loop.
   Read-BladeMenu -Items .. [-Header {..}] [-Selected id] [-RefreshMs 0]
                  [-BackLabel volver] [-NoSoftBack] [-PassThru]
       Items: 'TITLE' or @{Section='TITLE'} (heading), or an item hashtable
       @{ Key='1'; Label='..'; Description='..'; Id='..'; Badge='ACTIVO';
          BadgeTone='accent'; Tone=''; Disabled=$false; Reason='..' }
       Returns the item's Id (its Key when it has no Id), or the item itself
       with -PassThru; $null on Esc/Backspace/Left (only Esc with -NoSoftBack,
       for menus where leaving ends the program). Up/Down wrap, Home/End,
       Enter, hotkey = immediate. -Header draws the area above the menu on
       every redraw (and every -RefreshMs when idle).
   Read-BladeConfirm [-Message] s [-Default $false] [-Detail s]    -> [bool]
       S/Y = yes, N/Esc = no, Enter = default. Redirected = default.
   Read-BladeNumber [-Label] s [-Min 0] [-Max 100] [-Default n] [-Step 1]
                    [-Unit s] [-Decimals auto]       -> number, $null on Esc
       Left/Right (or -/+) step, PageUp/PageDown x10, Home/End, digits type.
   Wait-BladeKey [-Message s] [-TimeoutMs -1]        -> key name or $null
   Watch-BladeLive [-Frame] {..} [-IntervalMs 1000] [-Keys '1','2'] [-Hints ..]
       Redraws the frame until a key: Q/Esc -> $null, otherwise the key name
       (restricted to -Keys when given). Redirected: exactly one frame.

 NOTES
   * Scriptblocks (-Header, -Frame, Get-BladeLines) run in a child scope of the
     toolkit; draw with Write-Blade* only (strings they emit become lines).
   * Lines are never wider than the UI width: text is truncated with an
     ellipsis after measuring it without ANSI sequences.
   * Internal helpers use the noun prefix "BladeX" and are not part of the API.
================================================================================
#>

# ------------------------------------------------------------------ theme ----
# Palette and glyph sets live here (and only here); see Set-BladeTheme.
$script:BladeTheme = @{
    Palette = @{
        Accent = '#44D62C'; Ok = '#6FD35B'; Warn = '#FFB02E'; Bad = '#FF5A4F'; Info = '#8DB9DA'
        Muted  = '#8A949C'; Faint = '#4E575E'; Strong = '#F3F6F4'; SelFg = '#051005'; SelBg = '#44D62C'
    }
    Unicode = @{
        H = '─'; HH = '═'; V = '│'; TL = '┌'; TR = '┐'; BL = '└'; BR = '┘'
        Mark = '►'; Bar = '■'; Track = '·'; Edge = '▌'; Sep = '·'; Crumb = '›'; Ellipsis = '…'
        Up = '▲'; Down = '▼'; Left = '◄'; Right = '►'; Arrows = '↑↓'; ArrowsLR = '←→'; Dash = '–'
        Ok = '●'; Warn = '▲'; Fail = '×'; Skip = '○'; Sim = '◊'; Info = '•'; Ask = '?'; Num = '#'
        ChipL = '[ '; ChipR = ' ]'
    }
    Ascii = @{
        H = '-'; HH = '='; V = '|'; TL = '+'; TR = '+'; BL = '+'; BR = '+'
        Mark = '>'; Bar = '#'; Track = '.'; Edge = '|'; Sep = '-'; Crumb = '>'; Ellipsis = '..'
        Up = '^'; Down = 'v'; Left = '<'; Right = '>'; Arrows = 'Flechas'; ArrowsLR = '</>'; Dash = '-'
        Ok = '+'; Warn = '!'; Fail = 'x'; Skip = '-'; Sim = '~'; Info = 'i'; Ask = '?'; Num = '#'
        ChipL = '[ '; ChipR = ' ]'
    }
}
$script:BladeStatus = @{
    ok   = @{ Tone = 'ok'; Word = 'OK'; Glyph = 'Ok'; One = 'correcto'; Many = 'correctos' }
    warn = @{ Tone = 'warn'; Word = 'AVISO'; Glyph = 'Warn'; One = 'aviso'; Many = 'avisos' }
    fail = @{ Tone = 'bad'; Word = 'ERROR'; Glyph = 'Fail'; One = 'error'; Many = 'errores' }
    skip = @{ Tone = 'muted'; Word = 'OMITIDO'; Glyph = 'Skip'; One = 'omitido'; Many = 'omitidos' }
    sim  = @{ Tone = 'info'; Word = 'SIMULADO'; Glyph = 'Sim'; One = 'simulado'; Many = 'simulados' }
    info = @{ Tone = 'info'; Word = 'INFO'; Glyph = 'Info'; One = 'informativo'; Many = 'informativos' }
}
$script:BladeUI = $null
$script:BladeAnsiRx = [regex]::new('\x1b\[[0-9;?]*[ -/]*[@-~]')
$script:BladeCtl = [char[]]@("`r", "`n", "`t")
$script:BladeNumFmt = [System.Globalization.CultureInfo]::InvariantCulture.NumberFormat.Clone()
$script:BladeNumFmt.NumberGroupSeparator = ' '
$script:BladeAsciiMap = @{
    '→' = '>'; '←' = '<'; '↑' = '^'; '↓' = 'v'; '…' = '.'; '•' = '*'
    '–' = '-'; '—' = '-'; '›' = '>'; '‹' = '<'
}
$script:BladeKeyAlias = @{
    esc = 'Escape'; escape = 'Escape'; enter = 'Enter'; return = 'Enter'; up = 'Up'; down = 'Down'
    left = 'Left'; right = 'Right'; home = 'Home'; end = 'End'; pgup = 'PageUp'; pageup = 'PageUp'
    pgdn = 'PageDown'; pagedown = 'PageDown'; backspace = 'Backspace'; bs = 'Backspace'; tab = 'Tab'
    del = 'Delete'; delete = 'Delete'; space = 'Space'; comma = ','; plus = '+'; minus = '-'; dot = '.'
}
# Console keys that are reported by their own name instead of by the character they type.
$script:BladeNamedKeys = @(
    'Enter', 'Escape', 'Backspace', 'Tab', 'Home', 'End', 'PageUp', 'PageDown', 'Delete', 'Insert'
)

# Widest UI drawn on a large window, and the layout constants shared by several components.
$script:BladeMaxWidth = 110
$script:BladeStepWordWidth = 8
$script:BladeMiniBarCells = 6
$script:BladeNumberMaxDigits = 12

# ------------------------------------------------------- setup / detection ----
function Initialize-BladeUI {
    <#
    .SYNOPSIS
    Detects console capabilities and (re)initialises the toolkit state.
    .PARAMETER Width
    Force the UI width (also env BLADE_UI_WIDTH). Default: window width - 1, at most 110; 80 when redirected.
    .PARAMETER Height
    Force the frame height (also env BLADE_UI_HEIGHT).
    .PARAMETER Color
    Auto (default: console only, honours NO_COLOR / BLADE_UI_COLOR), Always or Never.
    .PARAMETER Ascii
    Use the ASCII glyph set (also env BLADE_UI_ASCII=1).
    .PARAMETER Keys
    Scripted key list ("Down,Enter"); $null disables scripting even if BLADE_UI_KEYS is set.
    #>
    [CmdletBinding()]
    param(
        [int]$Width = 0,
        [int]$Height = 0,
        [ValidateSet('Auto', 'Always', 'Never')][string]$Color = 'Auto',
        [switch]$Ascii,
        $Keys
    )
    $prev = $script:BladeUI
    $outRedir = $true
    $inRedir = $true
    $winW = 0
    try {
        $outRedir = [Console]::IsOutputRedirected
        $inRedir = [Console]::IsInputRedirected
    } catch { $outRedir = $true }
    try { $winW = [Console]::WindowWidth } catch { $winW = 0 }
    $interactive = (-not $outRedir) -and (-not $inRedir) -and ($winW -gt 0)

    $origEnc = $null
    if ($null -ne $prev) { $origEnc = $prev.OrigEncoding }
    $unicodeOk = $true
    try {
        $enc = [Console]::OutputEncoding
        if ($null -eq $prev) { $origEnc = $enc }
        if ($enc.CodePage -ne 65001) { [Console]::OutputEncoding = [System.Text.UTF8Encoding]::new($false) }
        $unicodeOk = ([Console]::OutputEncoding.CodePage -eq 65001)
    } catch { $unicodeOk = $true }

    $vt = $false
    if ($interactive) {
        try { $vt = [bool]$Host.UI.SupportsVirtualTerminal } catch { $vt = $false }
    }

    $want = $Color
    if ($want -eq 'Auto') {
        if (-not [string]::IsNullOrEmpty($env:NO_COLOR)) { $want = 'Never' }
        elseif ($env:BLADE_UI_COLOR -in '1', 'true', 'always') { $want = 'Always' }
        elseif ($env:BLADE_UI_COLOR -in '0', 'false', 'never') { $want = 'Never' }
    }
    $mode = 'None'
    if ($want -eq 'Always') { $mode = 'True' }
    elseif ($want -eq 'Never') { if ($interactive -and $vt) { $mode = 'Mono' } }
    elseif ($interactive -and $vt) { $mode = 'True' }

    $forcedW = 0
    $forcedH = 0
    $n = 0
    if ($Width -gt 0) { $forcedW = $Width }
    elseif ([int]::TryParse([string]$env:BLADE_UI_WIDTH, [ref]$n) -and $n -gt 0) { $forcedW = $n }
    if ($Height -gt 0) { $forcedH = $Height }
    elseif ([int]::TryParse([string]$env:BLADE_UI_HEIGHT, [ref]$n) -and $n -gt 0) { $forcedH = $n }
    if ($forcedW -gt 0) { $forcedW = [Math]::Min(200, [Math]::Max(40, $forcedW)) }

    $scripted = $false
    $list = ''
    if ($PSBoundParameters.ContainsKey('Keys')) {
        if ($null -ne $Keys) {
            $scripted = $true
            $list = [string]$Keys
        }
    } elseif ($null -ne $env:BLADE_UI_KEYS) {
        $scripted = $true
        $list = [string]$env:BLADE_UI_KEYS
    }
    $queue = [System.Collections.Generic.Queue[string]]::new()
    foreach ($token in ($list -split ',')) {
        if ($token.Trim().Length -gt 0) { $queue.Enqueue($token.Trim()) }
    }

    $isAscii = $Ascii -or ($env:BLADE_UI_ASCII -in '1', 'true')
    $script:BladeUI = @{
        Interactive = $interactive; Vt = $vt; ColorMode = $mode
        Unicode     = ($unicodeOk -and -not $isAscii)
        ForcedWidth = $forcedW; ForcedHeight = $forcedH; Width = 80; Height = 30
        Scripted    = $scripted; Keys = $queue
        Frames      = [System.Collections.Generic.Stack[System.Collections.Generic.List[string]]]::new()
        ScreenDepth = 0; ScreenOn = $false; OrigEncoding = $origEnc; G = $null; Sgr = @{}
    }
    $null = Update-BladeXSize
    Update-BladeXTheme
}

function Reset-BladeUI {
    <#
    .SYNOPSIS
    Restores the console (alternate screen, cursor, colours, output encoding). Safe to call at any time.
    #>
    [CmdletBinding()]
    param()
    $ui = $script:BladeUI
    if ($null -eq $ui) { return }
    if ($ui.ScreenOn) {
        $ui.ScreenDepth = 1
        Exit-BladeScreen
    }
    $ui.ScreenDepth = 0
    if ($ui.Interactive) {
        try { [Console]::TreatControlCAsInput = $false } catch { }
    }
    if ($ui.Interactive -and $ui.Vt) {
        try { [Console]::Out.Write("`e[0m`e[?25h") } catch { }
    }
    if ($null -ne $ui.OrigEncoding) {
        try {
            if ([Console]::OutputEncoding.CodePage -ne $ui.OrigEncoding.CodePage) {
                [Console]::OutputEncoding = $ui.OrigEncoding
            }
        } catch { }
    }
}

function Get-BladeUI {
    <#
    .SYNOPSIS
    Returns the detected capabilities: Interactive, Scripted, Vt, ColorMode (None|Mono|True),
    Unicode, Width, Height.
    #>
    [CmdletBinding()]
    param()
    $ui = $script:BladeUI
    [pscustomobject]@{
        Interactive = $ui.Interactive; Scripted = $ui.Scripted; Vt = $ui.Vt; ColorMode = $ui.ColorMode
        Unicode = $ui.Unicode; Width = $ui.Width; Height = $ui.Height
    }
}

function Set-BladeTheme {
    <#
    .SYNOPSIS
    Overrides palette colours ('#RRGGBB') and/or glyphs, then rebuilds the styles.
    .PARAMETER Palette
    Keys: Accent Ok Warn Bad Info Muted Faint Strong SelFg SelBg.
    .PARAMETER Glyphs
    Overrides for the Unicode glyph set (see $script:BladeTheme.Unicode for the keys).
    .PARAMETER AsciiGlyphs
    Overrides for the ASCII glyph set.
    #>
    [CmdletBinding()]
    param([hashtable]$Palette, [hashtable]$Glyphs, [hashtable]$AsciiGlyphs)
    if ($Palette) {
        foreach ($name in @($Palette.Keys)) {
            if ([string]$Palette[$name] -match '^#[0-9A-Fa-f]{6}$') {
                $script:BladeTheme.Palette[$name] = [string]$Palette[$name]
            }
        }
    }
    if ($Glyphs) {
        foreach ($name in @($Glyphs.Keys)) { $script:BladeTheme.Unicode[$name] = [string]$Glyphs[$name] }
    }
    if ($AsciiGlyphs) {
        foreach ($name in @($AsciiGlyphs.Keys)) {
            $script:BladeTheme.Ascii[$name] = [string]$AsciiGlyphs[$name]
        }
    }
    Update-BladeXTheme
}

function Update-BladeXSize {
    # Recomputes Width/Height; returns $true when they changed.
    $ui = $script:BladeUI
    $w = 80
    $h = 30
    $windowW = 0
    if ($ui.Interactive) {
        try {
            $windowW = [Console]::WindowWidth
            $h = [Console]::WindowHeight
        } catch {
            $windowW = 0
            $h = 30
        }
    }
    if ($ui.ForcedWidth -gt 0) { $w = $ui.ForcedWidth }
    elseif ($windowW -gt 0) { $w = [Math]::Min($script:BladeMaxWidth, $windowW - 1) }
    if ($windowW -gt 0 -and $w -gt $windowW - 1) { $w = $windowW - 1 }
    if ($ui.ForcedHeight -gt 0) { $h = $ui.ForcedHeight }
    $w = [Math]::Max(20, $w)
    $h = [Math]::Max(5, $h)
    $changed = ($w -ne $ui.Width) -or ($h -ne $ui.Height)
    $ui.Width = $w
    $ui.Height = $h
    return $changed
}

function Update-BladeXTheme {
    $ui = $script:BladeUI
    $theme = $script:BladeTheme
    $ui.G = if ($ui.Unicode) { $theme.Unicode } else { $theme.Ascii }
    $sgr = @{
        accent = ''; ok = ''; warn = ''; bad = ''; info = ''; muted = ''; faint = ''; strong = ''
        sel = ''; chip = ''
    }
    if ($ui.ColorMode -eq 'True') {
        foreach ($name in 'Accent', 'Ok', 'Warn', 'Bad', 'Info', 'Muted', 'Faint', 'Strong') {
            $sgr[$name] = '38;2;' + (ConvertTo-BladeXRgb $theme.Palette[$name])
        }
        $selBg = ConvertTo-BladeXRgb $theme.Palette.SelBg
        $selFg = ConvertTo-BladeXRgb $theme.Palette.SelFg
        $sgr.sel = "48;2;$selBg;38;2;$selFg"
        $sgr.chip = $sgr.sel
    } elseif ($ui.ColorMode -eq 'Mono') {
        $sgr.accent = '1'
        $sgr.strong = '1'
        $sgr.muted = '2'
        $sgr.faint = '2'
        $sgr.sel = '7'
        $sgr.chip = '7'
    }
    $ui.Sgr = $sgr
}

function ConvertTo-BladeXRgb {
    param([string]$Hex)
    if ($Hex -notmatch '^#[0-9A-Fa-f]{6}$') { return '255;255;255' }
    $red = [Convert]::ToInt32($Hex.Substring(1, 2), 16)
    $green = [Convert]::ToInt32($Hex.Substring(3, 2), 16)
    $blue = [Convert]::ToInt32($Hex.Substring(5, 2), 16)
    return "$red;$green;$blue"
}

function Test-BladeXTty {
    # True when frames go straight to a real console (not redirected, not being captured).
    return ($script:BladeUI.Interactive -and $script:BladeUI.Frames.Count -eq 0)
}

# ----------------------------------------------------------- text helpers ----
function Measure-BladeXText {
    param([string]$Text)
    if ($Text.IndexOf([char]27) -lt 0) { return $Text.Length }
    return $script:BladeAnsiRx.Replace($Text, '').Length
}

function Limit-BladeXText {
    # Truncates to $Width visible columns (ANSI-aware), adding an ellipsis.
    param([string]$Text, [int]$Width)
    if ($Width -lt 1) { return '' }
    if ($Text.Length -le $Width) { return $Text }
    $ellipsis = [string]$script:BladeUI.G.Ellipsis
    if ($ellipsis.Length -ge $Width) { $ellipsis = '' }
    $keep = $Width - $ellipsis.Length
    if ($Text.IndexOf([char]27) -lt 0) { return $Text.Substring(0, $keep) + $ellipsis }
    if ($script:BladeAnsiRx.Replace($Text, '').Length -le $Width) { return $Text }
    $sb = [System.Text.StringBuilder]::new()
    $count = 0
    $pos = 0
    $cut = $false
    foreach ($match in $script:BladeAnsiRx.Matches($Text)) {
        if ($match.Index -gt $pos) {
            $segment = $Text.Substring($pos, $match.Index - $pos)
            $room = $keep - $count
            if ($segment.Length -gt $room) {
                [void]$sb.Append($segment.Substring(0, $room))
                $cut = $true
                break
            }
            [void]$sb.Append($segment)
            $count += $segment.Length
        }
        [void]$sb.Append($match.Value)
        $pos = $match.Index + $match.Length
    }
    if (-not $cut -and $pos -lt $Text.Length) {
        $segment = $Text.Substring($pos)
        $room = $keep - $count
        if ($segment.Length -gt $room) { $segment = $segment.Substring(0, $room) }
        [void]$sb.Append($segment)
    }
    return $sb.ToString() + $ellipsis + "`e[0m"
}

function Format-BladeXPad {
    # Truncates and pads to exactly $Width visible columns. Align: L, R or C.
    param([string]$Text, [int]$Width, [string]$Align = 'L')
    if ($Width -le 0) { return '' }
    $limited = Limit-BladeXText $Text $Width
    $gap = $Width - (Measure-BladeXText $limited)
    if ($gap -le 0) { return $limited }
    if ($Align -eq 'R') { return (' ' * $gap) + $limited }
    if ($Align -eq 'C') {
        $leftGap = [int][Math]::Floor($gap / 2)
        return (' ' * $leftGap) + $limited + (' ' * ($gap - $leftGap))
    }
    return $limited + (' ' * $gap)
}

function Format-BladeXStyle {
    # Attr: b = bold, d = dim, i = inverse. Returns the text untouched when styling is off.
    param([string]$Text, [string]$Tone = '', [string]$Attr = '')
    $ui = $script:BladeUI
    if ($ui.ColorMode -eq 'None' -or $Text.Length -eq 0) { return $Text }
    $codes = ''
    if ($Attr.Length -gt 0) {
        if ($Attr.Contains('b')) { $codes = '1' }
        if ($Attr.Contains('d')) { $codes += ';2' }
        if ($Attr.Contains('i')) { $codes += ';7' }
    }
    if ($Tone.Length -gt 0 -and $ui.Sgr.ContainsKey($Tone)) {
        $toneCode = [string]$ui.Sgr[$Tone]
        if ($toneCode.Length -gt 0) { $codes += ';' + $toneCode }
    }
    $codes = $codes.Trim(';')
    if ($codes.Length -eq 0) { return $Text }
    return "`e[${codes}m$Text`e[0m"
}

function Get-BladeXClamp {
    param([double]$Value, [double]$Min, [double]$Max)
    return [Math]::Max($Min, [Math]::Min($Max, $Value))
}

function Format-BladeXBar {
    # $Zones: optional per-cell tone of the empty track (length = $Width).
    param([double]$Fraction, [int]$Width, [string]$Tone = 'accent', [string[]]$Zones = $null)
    if ($Width -lt 1) { return '' }
    $g = $script:BladeUI.G
    if ([double]::IsNaN($Fraction)) { $Fraction = 0 }
    $f = Get-BladeXClamp $Fraction 0.0 1.0
    $filled = [int][Math]::Round($f * $Width)
    if ($f -gt 0 -and $filled -lt 1) { $filled = 1 }
    if ($f -lt 1 -and $filled -ge $Width) { $filled = $Width - 1 }
    $out = ''
    if ($filled -gt 0) { $out = Format-BladeXStyle ($g.Bar * $filled) $Tone }
    if ($null -eq $Zones -or $Zones.Count -lt $Width) {
        if ($filled -lt $Width) { $out += Format-BladeXStyle ($g.Track * ($Width - $filled)) 'faint' }
        return $out
    }
    $i = $filled
    while ($i -lt $Width) {
        $zone = $Zones[$i]
        $j = $i
        while ($j -lt $Width -and $Zones[$j] -eq $zone) { $j++ }
        $out += Format-BladeXStyle ($g.Track * ($j - $i)) $zone
        $i = $j
    }
    return $out
}

function Split-BladeText {
    <#
    .SYNOPSIS
    Word-wraps plain text to a width (at least 8); words longer than the width are split.
    .DESCRIPTION
    Always returns a string[]: assign the result ($lines = Split-BladeText ...) instead of wrapping
    the call in @().
    #>
    [CmdletBinding()]
    [OutputType([string[]])]
    param(
        [Parameter(Mandatory, Position = 0)][AllowEmptyString()][string]$Text,
        [Parameter(Position = 1)][int]$Width
    )
    $Width = [Math]::Max(8, $Width)
    $lines = [System.Collections.Generic.List[string]]::new()
    $current = ''
    foreach ($word in ($Text -split '\s+')) {
        if ($word.Length -eq 0) { continue }
        while ($word.Length -gt $Width) {
            if ($current.Length -gt 0) {
                $lines.Add($current)
                $current = ''
            }
            $lines.Add($word.Substring(0, $Width))
            $word = $word.Substring($Width)
        }
        if ($current.Length -eq 0) { $current = $word }
        elseif ($current.Length + 1 + $word.Length -le $Width) { $current = "$current $word" }
        else {
            $lines.Add($current)
            $current = $word
        }
    }
    if ($current.Length -gt 0 -or $lines.Count -eq 0) { $lines.Add($current) }
    return , $lines.ToArray()
}

function Get-BladeField {
    <#
    .SYNOPSIS
    Reads a key from a hashtable or a property from an object; the default when it is missing or $null.
    #>
    [CmdletBinding()]
    param(
        [Parameter(Position = 0)]$Object,
        [Parameter(Mandatory, Position = 1)][AllowEmptyString()][string]$Name,
        [Parameter(Position = 2)]$Default = $null
    )
    if ($null -eq $Object) { return $Default }
    if ($Object -is [System.Collections.IDictionary]) {
        if ($Object.Contains($Name) -and $null -ne $Object[$Name]) { return $Object[$Name] }
        return $Default
    }
    $property = $Object.PSObject.Properties[$Name]
    if ($null -ne $property -and $null -ne $property.Value) { return $property.Value }
    return $Default
}

function ConvertTo-BladeXAscii {
    param([string]$Text)
    if ($Text -notmatch '[^\u0000-ÿ]') { return $Text }
    $sb = [System.Text.StringBuilder]::new($Text.Length)
    foreach ($char in $Text.ToCharArray()) {
        $asText = [string]$char
        if ([int]$char -le 255) { [void]$sb.Append($char) }
        elseif ($script:BladeAsciiMap.ContainsKey($asText)) {
            [void]$sb.Append($script:BladeAsciiMap[$asText])
        } else { [void]$sb.Append('?') }
    }
    return $sb.ToString()
}

function ConvertTo-BladeXOut {
    # Final form of a line: no control chars, never wider than the UI, ASCII-mapped if needed.
    param([string]$Text)
    $ui = $script:BladeUI
    $out = $Text
    if ($out.IndexOfAny($script:BladeCtl) -ge 0) {
        $out = $out.Replace("`r", ' ').Replace("`n", ' ').Replace("`t", ' ')
    }
    $out = Limit-BladeXText $out $ui.Width
    if (-not $ui.Unicode) { $out = ConvertTo-BladeXAscii $out }
    return $out
}

function Write-BladeXLine {
    # The single sink for linear output: into the frame being captured, else to the console.
    param([string[]]$Line)
    $ui = $script:BladeUI
    foreach ($text in $Line) {
        $out = ConvertTo-BladeXOut $text
        if ($ui.Frames.Count -gt 0) { $ui.Frames.Peek().Add($out) }
        else { [Console]::Out.WriteLine($out) }
    }
}

function Format-BladeText {
    <#
    .SYNOPSIS
    Returns the text wrapped in the style of a tone (plain when colour is off).
    .PARAMETER Tone
    accent ok warn bad info muted faint strong.
    #>
    [CmdletBinding()]
    [OutputType([string])]
    param(
        [Parameter(Mandatory, Position = 0)][AllowEmptyString()][string]$Text,
        [Parameter(Position = 1)][string]$Tone = '',
        [switch]$Bold,
        [switch]$Dim,
        [switch]$Inverse
    )
    $attr = ''
    if ($Bold) { $attr += 'b' }
    if ($Dim) { $attr += 'd' }
    if ($Inverse) { $attr += 'i' }
    return (Format-BladeXStyle $Text $Tone $attr)
}

function Format-BladeNumber {
    <#
    .SYNOPSIS
    Formats a number with a space as thousands separator and a dot for decimals (4300 -> "4 300").
    #>
    [CmdletBinding()]
    [OutputType([string])]
    param([Parameter(Mandatory, Position = 0)][double]$Value, [int]$Decimals = 0)
    return $Value.ToString('N' + [Math]::Max(0, $Decimals), $script:BladeNumFmt)
}

function Get-BladeTextWidth {
    <#
    .SYNOPSIS
    Visible width of a string in columns, ignoring ANSI sequences.
    #>
    [CmdletBinding()]
    [OutputType([int])]
    param([Parameter(Mandatory, Position = 0)][AllowEmptyString()][string]$Text)
    return (Measure-BladeXText $Text)
}

function Limit-BladeText {
    <#
    .SYNOPSIS
    Truncates a (possibly styled) string to a visible width with an ellipsis; -Pad also pads it.
    #>
    [CmdletBinding()]
    [OutputType([string])]
    param(
        [Parameter(Mandatory, Position = 0)][AllowEmptyString()][string]$Text,
        [Parameter(Mandatory, Position = 1)][int]$Width,
        [ValidateSet('Left', 'Right', 'Center')][string]$Align = 'Left',
        [switch]$Pad
    )
    if ($Pad) { return (Format-BladeXPad $Text $Width $Align.Substring(0, 1)) }
    return (Limit-BladeXText $Text $Width)
}

function Get-BladeLines {
    <#
    .SYNOPSIS
    Runs a scriptblock and returns the lines its Write-Blade* calls would draw, without printing them.
    #>
    [CmdletBinding()]
    [OutputType([string[]])]
    param([Parameter(Mandatory, Position = 0)][scriptblock]$Content)
    $bxBlock = $Content
    Remove-Variable -Name Content -Scope 0 -ErrorAction Ignore
    $bxBuf = [System.Collections.Generic.List[string]]::new()
    $script:BladeUI.Frames.Push($bxBuf)
    try {
        & $bxBlock | ForEach-Object { if ($_ -is [string]) { Write-BladeXLine $_ } }
    } finally { $null = $script:BladeUI.Frames.Pop() }
    return , $bxBuf.ToArray()
}

# ------------------------------------------------------ screen and frames ----
function Enter-BladeScreen {
    <#
    .SYNOPSIS
    Enters the alternate screen with a hidden cursor (console only). Nestable; pair it with
    Exit-BladeScreen in a finally block.
    #>
    [CmdletBinding()]
    param()
    $ui = $script:BladeUI
    $ui.ScreenDepth++
    if ($ui.ScreenDepth -eq 1 -and (Test-BladeXTty)) {
        $ui.ScreenOn = $true
        if ($ui.Vt) { [Console]::Out.Write("`e[?1049h`e[?25l`e[2J`e[H") }
        else {
            try {
                [Console]::CursorVisible = $false
                [Console]::Clear()
            } catch { }
        }
    }
}

function Exit-BladeScreen {
    <#
    .SYNOPSIS
    Leaves the alternate screen entered by Enter-BladeScreen and restores the cursor.
    #>
    [CmdletBinding()]
    param()
    $ui = $script:BladeUI
    if ($ui.ScreenDepth -gt 0) { $ui.ScreenDepth-- }
    if ($ui.ScreenDepth -eq 0 -and $ui.ScreenOn) {
        $ui.ScreenOn = $false
        if ($ui.Vt) { [Console]::Out.Write("`e[0m`e[?25h`e[?1049l") }
        else {
            try {
                [Console]::CursorVisible = $true
                [Console]::Clear()
            } catch { }
        }
    }
}

function Clear-BladeScreen {
    <#
    .SYNOPSIS
    Clears the screen and homes the cursor. Does nothing when output is redirected.
    #>
    [CmdletBinding()]
    param()
    if (-not (Test-BladeXTty)) { return }
    if ($script:BladeUI.Vt) { [Console]::Out.Write("`e[0m`e[2J`e[H") }
    else {
        try { [Console]::Clear() } catch { }
    }
}

function Write-BladeXFrame {
    # Console: one write that overwrites the previous frame in place. Otherwise: plain lines.
    param([string[]]$Lines, [bool]$Full = $false)
    $ui = $script:BladeUI
    $src = @($Lines | Where-Object { $null -ne $_ })
    if (-not (Test-BladeXTty)) {
        if ($src.Count -gt 0) { Write-BladeXLine $src }
        return
    }
    $sb = [System.Text.StringBuilder]::new(4096)
    if ($ui.Vt) {
        if ($Full) { [void]$sb.Append("`e[2J") }
        [void]$sb.Append("`e[H")
    } else {
        try { [Console]::Clear() } catch { }
    }
    $count = [Math]::Min($src.Count, $ui.Height)
    for ($i = 0; $i -lt $count; $i++) {
        [void]$sb.Append((ConvertTo-BladeXOut $src[$i]))
        if ($ui.Vt) { [void]$sb.Append("`e[0m`e[K") }
        if ($i -lt $count - 1) { [void]$sb.Append("`r`n") }
    }
    if ($ui.Vt) { [void]$sb.Append("`e[J") }
    [Console]::Out.Write($sb.ToString())
    [Console]::Out.Flush()
}

# ------------------------------------------------------------------- keys ----
function New-BladeXKey {
    param([string]$Name, [string]$Char = '')
    return [pscustomobject]@{ Name = $Name; Char = $Char }
}

function ConvertTo-BladeXKey {
    param([string]$Token)
    $text = $Token.Trim()
    if ($script:BladeKeyAlias.ContainsKey($text)) { $text = $script:BladeKeyAlias[$text] }
    if ($text.Length -eq 1) { return (New-BladeXKey $text.ToUpperInvariant() $text) }
    if ($text -eq 'Space') { return (New-BladeXKey 'Space' ' ') }
    if ($text.Length -eq 0) { return (New-BladeXKey 'Escape') }
    return (New-BladeXKey ($text.Substring(0, 1).ToUpperInvariant() + $text.Substring(1)))
}

function ConvertFrom-BladeXConsoleKey {
    # Named keys by name, printable keys by their upper-cased character.
    param([System.ConsoleKeyInfo]$KeyInfo)
    $keyName = $KeyInfo.Key.ToString()
    $named = switch ($keyName) {
        'UpArrow' { 'Up' }
        'DownArrow' { 'Down' }
        'LeftArrow' { 'Left' }
        'RightArrow' { 'Right' }
        'Spacebar' { 'Space' }
        { $_ -in $script:BladeNamedKeys } { $_ }
        { $_ -match '^F\d+$' } { $_ }
        default { '' }
    }
    if ($named -eq 'Space') { return (New-BladeXKey 'Space' ' ') }
    if ($named) { return (New-BladeXKey ([string]$named)) }
    $typed = [string]$KeyInfo.KeyChar
    if (-not [char]::IsControl($KeyInfo.KeyChar)) { return (New-BladeXKey $typed.ToUpperInvariant() $typed) }
    return (New-BladeXKey $keyName)
}

function Set-BladeXCtrlCAsKey {
    # Decision: from the first key read until Reset-BladeUI, Ctrl+C arrives as a key instead of a
    # signal. That lets blade restore the console and leave cleanly, and cmd.exe (blade is launched
    # through blade.cmd) never asks "terminate batch job?". Exit-BladeScreen does NOT switch it back,
    # so a Ctrl+C typed during a long action is handled at the next key read, after the action and
    # its own restore have finished.
    try { [Console]::TreatControlCAsInput = $true } catch { }
}

function Stop-BladeXOnCtrlC {
    # Ctrl+C read as a key: restore the console and exit 130, as the signal would have.
    param([System.ConsoleKeyInfo]$KeyInfo)
    $isC = $KeyInfo.Key -eq [ConsoleKey]::C
    $hasControl = [bool]($KeyInfo.Modifiers -band [ConsoleModifiers]::Control)
    if ($isC -and $hasControl) {
        Reset-BladeUI
        exit 130
    }
}

function Clear-BladeXKeyBuffer {
    # Discards the keys typed while blade was busy, so they cannot answer a prompt nobody saw. A
    # buffered Ctrl+C is not discarded: it ends the program like a live one. No-op without a real
    # keyboard (scripted keys and redirected input are never touched).
    $ui = $script:BladeUI
    if ($ui.Scripted -or -not $ui.Interactive) { return }
    Set-BladeXCtrlCAsKey
    while ([Console]::KeyAvailable) {
        Stop-BladeXOnCtrlC ([Console]::ReadKey($true))
    }
}

function Read-BladeXKey {
    # Returns { Name; Char }, $null on timeout, or Name='Resize'. Never blocks without a keyboard.
    param([int]$TimeoutMs = -1)
    $ui = $script:BladeUI
    if ($ui.Scripted) {
        if ($ui.Keys.Count -gt 0) { return (ConvertTo-BladeXKey $ui.Keys.Dequeue()) }
        return (New-BladeXKey 'Escape')
    }
    if (-not $ui.Interactive) { return (New-BladeXKey 'Escape') }
    $clock = [System.Diagnostics.Stopwatch]::StartNew()
    $startW = 0
    $startH = 0
    try {
        $startW = [Console]::WindowWidth
        $startH = [Console]::WindowHeight
    } catch { }
    Set-BladeXCtrlCAsKey
    while ($true) {
        if ([Console]::KeyAvailable) {
            $keyInfo = [Console]::ReadKey($true)
            Stop-BladeXOnCtrlC $keyInfo
            return (ConvertFrom-BladeXConsoleKey $keyInfo)
        }
        if ($TimeoutMs -ge 0 -and $clock.ElapsedMilliseconds -ge $TimeoutMs) { return $null }
        try {
            $resized = [Console]::WindowWidth -ne $startW -or [Console]::WindowHeight -ne $startH
            if ($resized) { return (New-BladeXKey 'Resize') }
        } catch { }
        Start-Sleep -Milliseconds 20
    }
}

function Clear-BladeXPromptLine {
    # Erases the inline prompt a reader drew (one line, or the two lines of the number prompt).
    param([switch]$TwoLines)
    $ui = $script:BladeUI
    if ($ui.Vt) {
        $erase = "`r`e[0m`e[2K"
        if ($TwoLines) { $erase += "`e[1A`e[2K" }
        [Console]::Out.Write($erase)
    } else {
        [Console]::Out.Write("`r" + (' ' * [Math]::Max(0, $ui.Width - 1)) + "`r")
    }
}

# ------------------------------------------------------ output components ----
function Write-BladeLine {
    <#
    .SYNOPSIS
    Writes one or more raw lines (truncated to the UI width), optionally in a tone.
    #>
    [CmdletBinding()]
    param(
        [Parameter(Position = 0)][AllowEmptyString()][AllowNull()][string[]]$Text = @(''),
        [string]$Tone = '',
        [switch]$Bold,
        [int]$Indent = 1
    )
    $pad = ' ' * [Math]::Max(0, $Indent)
    $attr = if ($Bold) { 'b' } else { '' }
    foreach ($line in @($Text)) { Write-BladeXLine ($pad + (Format-BladeXStyle ([string]$line) $Tone $attr)) }
}

function Write-BladeSpace {
    <#
    .SYNOPSIS
    Writes blank lines.
    #>
    [CmdletBinding()]
    param([Parameter(Position = 0)][int]$Count = 1)
    for ($i = 0; $i -lt $Count; $i++) { Write-BladeXLine '' }
}

function Format-BladeXHeaderLeft {
    # Title plate, breadcrumb and tag of the header, before truncation.
    param([string]$Chip, [string[]]$Crumbs, [string]$Tag, [string]$TagTone)
    $g = $script:BladeUI.G
    $left = $Chip
    for ($i = 0; $i -lt $Crumbs.Count; $i++) {
        $isLast = $i -eq $Crumbs.Count - 1
        $crumb = if ($isLast) {
            Format-BladeXStyle $Crumbs[$i] 'strong' 'b'
        } else { Format-BladeXStyle $Crumbs[$i] 'muted' }
        $left += ' ' + (Format-BladeXStyle $g.Crumb 'faint') + ' ' + $crumb
    }
    if ($Tag) { $left += '  ' + (Format-BladeXStyle "[$Tag]" $TagTone 'b') }
    return $left
}

function Write-BladeHeader {
    <#
    .SYNOPSIS
    Brand header (2 lines): title plate, breadcrumb, optional tag, right-aligned subtitle, rule.
    .PARAMETER Breadcrumb
    Path of the current sub-screen, e.g. 'Ajustes finos','Ventiladores'.
    .PARAMETER Tag
    Short marker shown after the breadcrumb, e.g. 'MODO SIMULACIÓN'.
    .PARAMETER ShortTag
    Shown instead of -Tag when the long tag would not fit next to the breadcrumb.
    #>
    [CmdletBinding()]
    param(
        [string]$Title = 'BLADE',
        [string]$Subtitle = '',
        [string[]]$Breadcrumb = @(),
        [string]$Tag = '',
        [string]$ShortTag = '',
        [string]$TagTone = 'warn'
    )
    $ui = $script:BladeUI
    $g = $ui.G
    $cw = [Math]::Max(10, $ui.Width - 2)
    $chip = if ($ui.ColorMode -eq 'None') {
        $g.ChipL + $Title + $g.ChipR
    } else { Format-BladeXStyle " $Title " 'chip' 'b' }
    $chipW = Measure-BladeXText $chip
    $crumbs = @($Breadcrumb | Where-Object { $_ })
    $left = Format-BladeXHeaderLeft $chip $crumbs $Tag $TagTone
    if ($ShortTag -and (Measure-BladeXText $left) -gt $cw) {
        $left = Format-BladeXHeaderLeft $chip $crumbs $ShortTag $TagTone
    }
    $left = Limit-BladeXText $left $cw
    $leftW = Measure-BladeXText $left
    $line = $left
    if ($Subtitle -and ($cw - $leftW - 3) -ge 12) {
        $sub = Limit-BladeXText $Subtitle ($cw - $leftW - 3)
        $line = $left + (' ' * ($cw - $leftW - $sub.Length)) + (Format-BladeXStyle $sub 'muted')
    }
    $accentW = [Math]::Min($chipW, $cw)
    $rule = (Format-BladeXStyle ($g.HH * $accentW) 'accent') +
    (Format-BladeXStyle ($g.H * ($cw - $accentW)) 'faint')
    Write-BladeXLine (' ' + $line), (' ' + $rule)
}

function Format-BladeXTitleRule {
    param([string]$Title, [string]$Tone = 'strong')
    $ui = $script:BladeUI
    $cw = [Math]::Max(10, $ui.Width - 2)
    $title = Limit-BladeXText $Title ([Math]::Max(4, $cw - 4))
    $fill = [Math]::Max(0, $cw - (Measure-BladeXText $title) - 1)
    return ' ' + (Format-BladeXStyle $title $Tone 'b') + ' ' + (Format-BladeXStyle ($ui.G.H * $fill) 'faint')
}

function Write-BladeSection {
    <#
    .SYNOPSIS
    Section title inside a screen: bold caption followed by a thin rule.
    #>
    [CmdletBinding()]
    param([Parameter(Mandatory, Position = 0)][string]$Title, [string]$Tone = 'strong')
    Write-BladeXLine (Format-BladeXTitleRule $Title $Tone)
}

function Format-BladeXStatusCell {
    param($Item, [int]$Width, [int]$LabelWidth)
    $label = [string](Get-BladeField $Item 'Label' '')
    $value = [string](Get-BladeField $Item 'Value' '')
    $tone = [string](Get-BladeField $Item 'Tone' '')
    $bar = Get-BladeField $Item 'Bar' $null
    $labelW = [Math]::Min($LabelWidth, [Math]::Max(0, $Width - 4))
    $valueW = $Width - $labelW - 1
    $barText = ''
    $barCost = $script:BladeMiniBarCells + 1
    # The bar goes first: it is dropped unless the whole value still fits next to it.
    $fitsWithBar = (Measure-BladeXText $value) + $barCost -le $valueW
    if ($null -ne $bar -and $fitsWithBar) {
        $barTone = if ($tone) { $tone } else { 'accent' }
        $barText = ' ' + (Format-BladeXBar ([double]$bar / 100) $script:BladeMiniBarCells $barTone)
        $valueW -= $barCost
    }
    $attr = if ($tone -eq 'accent') { 'b' } else { '' }
    $labelCell = Format-BladeXStyle (Format-BladeXPad $label $labelW) 'muted'
    $valueCell = Format-BladeXStyle (Format-BladeXPad $value $valueW) $tone $attr
    return $labelCell + ' ' + $valueCell + $barText
}

function Measure-BladeXPanel {
    # Pure: widths of a panel with $Columns columns and whether every value fits in its cell.
    # With one column the labels may give up room (down to 6 columns) so a long value still fits.
    param([object[]]$Items, [int]$Inner, [int]$Columns)
    $cellW = [int][Math]::Floor(($Inner - 3 * ($Columns - 1)) / $Columns)
    $lastW = $Inner - (3 + $cellW) * ($Columns - 1)
    $labelWidths = [int[]]::new($Columns)
    for ($i = 0; $i -lt $Items.Count; $i++) {
        $len = ([string](Get-BladeField $Items[$i] 'Label' '')).Length
        if ($len -gt $labelWidths[$i % $Columns]) { $labelWidths[$i % $Columns] = $len }
    }
    for ($c = 0; $c -lt $Columns; $c++) {
        $labelWidths[$c] = [Math]::Min($labelWidths[$c], [int][Math]::Floor($cellW * 0.5))
    }
    $valueLengths = @(for ($i = 0; $i -lt $Items.Count; $i++) {
            Measure-BladeXText ([string](Get-BladeField $Items[$i] 'Value' ''))
        })
    if ($Columns -eq 1 -and $valueLengths.Count -gt 0) {
        $room = $Inner - ($valueLengths | Measure-Object -Maximum).Maximum - 1
        $labelWidths[0] = [Math]::Max([Math]::Min($labelWidths[0], 6), [Math]::Min($labelWidths[0], $room))
    }
    $fits = $true
    for ($i = 0; $i -lt $Items.Count; $i++) {
        $column = $i % $Columns
        $width = if ($column -eq $Columns - 1) { $lastW } else { $cellW }
        $valueLen = $valueLengths[$i]
        if ($valueLen -gt $width - $labelWidths[$column] - 1) { $fits = $false }
    }
    return @{
        Columns = $Columns; CellWidth = $cellW; LastWidth = $lastW; LabelWidths = $labelWidths; Fits = $fits
    }
}

function Get-BladeXPanelLayout {
    # Pure: the layout of a status panel. $Requested > 0 is the caller's choice; 0 picks the widest
    # layout (3 columns on wide windows, 2 otherwise, 1 on narrow ones) in which no value gets cut,
    # falling back to fewer columns, down to one, before a value is shortened to keep a column.
    param([object[]]$Items, [int]$Inner, [int]$Requested, [int]$WindowWidth)
    $n = $Requested
    if ($n -le 0) {
        $wide = $WindowWidth -ge 100 -and $Items.Count -ge 5
        $n = if ($WindowWidth -lt 56) { 1 } elseif ($wide) { 3 } else { 2 }
    }
    $n = [Math]::Max(1, [Math]::Min($n, [Math]::Max(1, $Items.Count)))
    while ($true) {
        $layout = Measure-BladeXPanel $Items $Inner $n
        if ($n -eq 1) { return $layout }
        $tooNarrow = $layout.CellWidth -lt 18
        $cutsValue = $Requested -le 0 -and -not $layout.Fits
        if (-not ($tooNarrow -or $cutsValue)) { return $layout }
        $n--
    }
}

function Write-BladeStatusPanel {
    <#
    .SYNOPSIS
    Boxed grid of label/value pairs with a tone per value and an optional mini bar.
    .PARAMETER Items
    Hashtables/objects: Label, Value, Tone (ok warn bad info muted accent), Bar (0-100, optional).
    .PARAMETER Columns
    Number of columns; 0 = automatic (1-3 depending on the width).
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][AllowEmptyCollection()][AllowNull()][object[]]$Items,
        [string]$Title = '',
        [int]$Columns = 0
    )
    $ui = $script:BladeUI
    $g = $ui.G
    $cw = [Math]::Max(20, $ui.Width - 2)
    $list = @($Items | Where-Object { $null -ne $_ })
    $innerW = $cw - 4
    $layout = Get-BladeXPanelLayout $list $innerW $Columns $cw
    $n = $layout.Columns
    $cellW = $layout.CellWidth
    $lastW = $layout.LastWidth
    $labelWidths = $layout.LabelWidths
    $vbar = Format-BladeXStyle $g.V 'faint'
    if ($Title) {
        $shown = Limit-BladeXText $Title ([Math]::Max(1, $cw - 8))
        $fill = ($g.H * [Math]::Max(0, $cw - 5 - $shown.Length)) + $g.TR
        $top = (Format-BladeXStyle ($g.TL + $g.H) 'faint') + ' ' + (Format-BladeXStyle $shown 'muted' 'b') +
        ' ' + (Format-BladeXStyle $fill 'faint')
    } else {
        $top = Format-BladeXStyle ($g.TL + ($g.H * ($cw - 2)) + $g.TR) 'faint'
    }
    Write-BladeXLine (' ' + $top)
    $rows = [int][Math]::Ceiling($list.Count / $n)
    if ($rows -eq 0) {
        $empty = Format-BladeXStyle (Format-BladeXPad 'Sin datos' $innerW) 'muted'
        Write-BladeXLine (' ' + $vbar + ' ' + $empty + ' ' + $vbar)
    }
    for ($r = 0; $r -lt $rows; $r++) {
        $cells = [System.Collections.Generic.List[string]]::new()
        for ($c = 0; $c -lt $n; $c++) {
            $w = if ($c -eq $n - 1) { $lastW } else { $cellW }
            $index = $r * $n + $c
            if ($index -ge $list.Count) { $cells.Add(' ' * $w) }
            else { $cells.Add((Format-BladeXStatusCell $list[$index] $w $labelWidths[$c])) }
        }
        Write-BladeXLine (' ' + $vbar + ' ' + ($cells -join (' ' + $vbar + ' ')) + ' ' + $vbar)
    }
    Write-BladeXLine (' ' + (Format-BladeXStyle ($g.BL + ($g.H * ($cw - 2)) + $g.BR) 'faint'))
}

function Write-BladeKeyValue {
    <#
    .SYNOPSIS
    Detail lines "label  value". Use -Items for an aligned list of @{Label;Value;Tone}.
    #>
    [CmdletBinding(DefaultParameterSetName = 'One')]
    param(
        [Parameter(ParameterSetName = 'One', Mandatory, Position = 0)][string]$Label,
        [Parameter(ParameterSetName = 'One', Position = 1)]
        [AllowEmptyString()][AllowNull()][string]$Value = '',
        [Parameter(ParameterSetName = 'One')][string]$Tone = '',
        [Parameter(ParameterSetName = 'Many', Mandatory)][AllowEmptyCollection()][object[]]$Items,
        [int]$LabelWidth = 0
    )
    $cw = [Math]::Max(20, $script:BladeUI.Width - 2)
    $isMany = $PSCmdlet.ParameterSetName -eq 'Many'
    $list = @(if ($isMany) {
            $Items | Where-Object { $null -ne $_ }
        } else { @{ Label = $Label; Value = $Value; Tone = $Tone } })
    $labelW = $LabelWidth
    if ($labelW -le 0) {
        if ($isMany) {
            foreach ($item in $list) {
                $labelW = [Math]::Max($labelW, ([string](Get-BladeField $item 'Label' '')).Length + 2)
            }
        } else { $labelW = 22 }
    }
    $labelW = [Math]::Max(4, [Math]::Min($labelW, [int][Math]::Floor($cw * 0.45)))
    foreach ($item in $list) {
        $value = Limit-BladeXText ([string](Get-BladeField $item 'Value' '')) ($cw - $labelW - 1)
        $label = Format-BladeXPad ([string](Get-BladeField $item 'Label' '')) $labelW
        $tone = [string](Get-BladeField $item 'Tone' '')
        Write-BladeXLine (' ' + (Format-BladeXStyle $label 'muted') + ' ' + (Format-BladeXStyle $value $tone))
    }
}

function Write-BladeNote {
    <#
    .SYNOPSIS
    A message with a coloured edge and a tag (INFO / OK / AVISO / ERROR); long text is word-wrapped.
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory, Position = 0)][AllowEmptyString()][string[]]$Text,
        [ValidateSet('info', 'ok', 'warn', 'error')][string]$Kind = 'info',
        [string]$Title = ''
    )
    $ui = $script:BladeUI
    $g = $ui.G
    $cw = [Math]::Max(20, $ui.Width - 2)
    $map = @{
        info = @('info', 'INFO'); ok = @('ok', 'OK'); warn = @('warn', 'AVISO'); error = @('bad', 'ERROR')
    }
    $tone = $map[$Kind][0]
    $tag = if ($Title) { Limit-BladeXText $Title 20 } else { $map[$Kind][1] }
    $edge = Format-BladeXStyle $g.Edge $tone
    $textW = [Math]::Max(10, $cw - 4 - $tag.Length)
    $first = $true
    foreach ($paragraph in $Text) {
        $wrapped = Split-BladeText $paragraph $textW
        foreach ($line in $wrapped) {
            $head = if ($first) { Format-BladeXStyle $tag $tone 'b' } else { ' ' * $tag.Length }
            Write-BladeXLine (' ' + $edge + ' ' + $head + '  ' + $line)
            $first = $false
        }
    }
}

function Resolve-BladeXStatus {
    param([string]$Status)
    switch -Regex ($Status.Trim().ToLowerInvariant()) {
        '^(ok|success|done|correcto|true)$' { return 'ok' }
        '^(warn|warning|aviso)$' { return 'warn' }
        '^(fail|failed|error|bad|false)$' { return 'fail' }
        '^(skip|skipped|omitido|noop)$' { return 'skip' }
        '^(sim|simulated|simulado|dryrun|whatif)$' { return 'sim' }
        default { return 'info' }
    }
}

function Write-BladeStep {
    <#
    .SYNOPSIS
    One result row: glyph, label, muted detail, and the status word right-aligned.
    .DESCRIPTION
    The detail goes on the row only when label and detail both fit; otherwise the row keeps the
    label and the whole detail is word-wrapped, muted and indented, on the lines below it.
    .PARAMETER Status
    ok | warn | fail | skip | sim | info.
    .PARAMETER Word
    Replaces the status word (at most 8 characters, e.g. DISTINTO); the tone still follows -Status.
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory, Position = 0)][AllowEmptyString()][string]$Label,
        [Parameter(Position = 1)][string]$Status = 'ok',
        [Parameter(Position = 2)][AllowEmptyString()][AllowNull()][string]$Detail = '',
        [string]$Word = ''
    )
    $ui = $script:BladeUI
    $g = $ui.G
    $cw = [Math]::Max(24, $ui.Width - 2)
    $key = Resolve-BladeXStatus $Status
    $st = $script:BladeStatus[$key]
    $wordW = $script:BladeStepWordWidth
    $textW = [Math]::Max(8, $cw - $wordW - 3)
    $hasDetail = $Detail.Length -gt 0
    $isInline = $hasDetail -and ($Label.Length + 3 + $Detail.Length) -le $textW
    $labelTone = if ($key -eq 'skip') { 'muted' } else { '' }
    $text = Format-BladeXStyle (Limit-BladeXText $Label $textW) $labelTone
    if ($isInline) { $text += ' ' + (Format-BladeXStyle ($g.Sep + ' ' + $Detail) 'muted') }
    $glyph = Format-BladeXStyle $g[$st.Glyph] $st.Tone
    $wordText = if ($Word) { $Word } else { $st.Word }
    $word = Format-BladeXStyle (Format-BladeXPad $wordText $wordW 'R') $st.Tone 'b'
    Write-BladeXLine (' ' + $glyph + ' ' + (Format-BladeXPad $text $textW) + ' ' + $word)
    if ($hasDetail -and -not $isInline) {
        $wrapped = Split-BladeText $Detail ($ui.Width - 4)
        foreach ($line in $wrapped) { Write-BladeXLine ('   ' + (Format-BladeXStyle $line 'muted')) }
    }
}

function Get-BladeXStatusStyle {
    # The built-in look of a status, with the caller's overrides (One, Many, Tone, HideZero) on top.
    param([string]$Key, [hashtable]$Style)
    $merged = @{} + $script:BladeStatus[$Key]
    $merged.HideZero = $false
    if ($Style.ContainsKey($Key)) {
        foreach ($name in @($Style[$Key].Keys)) { $merged[$name] = $Style[$Key][$name] }
    }
    return $merged
}

function Write-BladeStepSummary {
    <#
    .SYNOPSIS
    Summary line for a list of results: "7 correctos · 1 aviso · 0 errores" (+ omitidos / simulados
    when present).
    .PARAMETER Steps
    Objects or hashtables with a Status field, or plain status strings.
    .PARAMETER Style
    Per-status overrides keyed by status, e.g. @{ warn = @{ One = 'distinto'; Many = 'distintos';
    HideZero = $true } }. Keys of each: One, Many, Tone, HideZero.
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][AllowEmptyCollection()][AllowNull()][object[]]$Steps,
        [hashtable]$Style = @{}
    )
    $g = $script:BladeUI.G
    $count = @{ ok = 0; warn = 0; fail = 0; skip = 0; sim = 0; info = 0 }
    foreach ($step in @($Steps)) {
        if ($null -eq $step) { continue }
        $status = if ($step -is [string]) { $step } else { [string](Get-BladeField $step 'Status' 'info') }
        $count[(Resolve-BladeXStatus $status)]++
    }
    $parts = [System.Collections.Generic.List[string]]::new()
    foreach ($key in 'ok', 'warn', 'fail', 'skip', 'sim') {
        $n = $count[$key]
        $st = Get-BladeXStatusStyle $key $Style
        $hideZero = $key -in 'skip', 'sim' -or $st.HideZero
        if ($n -eq 0 -and $hideZero) { continue }
        $noun = if ($n -eq 1) { $st.One } else { $st.Many }
        $tone = if ($n -gt 0) { $st.Tone } else { 'muted' }
        $attr = if ($n -gt 0) { 'b' } else { '' }
        $parts.Add((Format-BladeXStyle "$n $noun" $tone $attr))
    }
    $overall = if ($count.fail -gt 0) { 'fail' } elseif ($count.warn -gt 0) { 'warn' } else { 'ok' }
    $st = Get-BladeXStatusStyle $overall $Style
    $separator = ' ' + (Format-BladeXStyle $g.Sep 'faint') + ' '
    Write-BladeXLine (' ' + (Format-BladeXStyle $g[$st.Glyph] $st.Tone) + ' ' + ($parts -join $separator))
}

function Resolve-BladeXColumnWidth {
    # Pure: width of every table column. Columns: objects with Header, Fixed, Min, Max (0 = unset).
    # Cells: one string[] per row. Natural width = widest of header and cells (capped by Max, or
    # forced by Fixed); while the table is wider than $Available the widest shrinkable column
    # loses one column at a time, never below max(4, Min).
    param([object[]]$Columns, [object[]]$Cells, [int]$Available)
    $count = $Columns.Count
    $widths = [int[]]::new($count)
    $total = 2 * ($count - 1)
    for ($i = 0; $i -lt $count; $i++) {
        $column = $Columns[$i]
        $width = $column.Header.Length
        foreach ($row in $Cells) { $width = [Math]::Max($width, (Measure-BladeXText $row[$i])) }
        if ($column.Max -gt 0) { $width = [Math]::Min($width, $column.Max) }
        if ($column.Fixed -gt 0) { $width = $column.Fixed }
        $widths[$i] = [Math]::Max(1, $width)
        $total += $widths[$i]
    }
    while ($total -gt $Available) {
        $victim = -1
        for ($i = 0; $i -lt $count; $i++) {
            $column = $Columns[$i]
            $cannotShrink = $column.Fixed -gt 0 -or $widths[$i] -le [Math]::Max(4, $column.Min)
            if ($cannotShrink) { continue }
            if ($victim -lt 0 -or $widths[$i] -gt $widths[$victim]) { $victim = $i }
        }
        if ($victim -lt 0) { break }
        $widths[$victim]--
        $total--
    }
    return , $widths
}

function ConvertTo-BladeXColumn {
    # Normalises a -Columns entry ('Name' or @{ Name; Header; ... }) into a column object.
    param($Column)
    if ($Column -is [string]) { $Column = @{ Name = $Column } }
    $name = [string](Get-BladeField $Column 'Name' '')
    return [pscustomobject]@{
        Name   = $name
        Header = [string](Get-BladeField $Column 'Header' $name)
        Align  = ([string](Get-BladeField $Column 'Align' 'Left')).Substring(0, 1).ToUpperInvariant()
        Fixed  = [int](Get-BladeField $Column 'Width' 0)
        Min    = [int](Get-BladeField $Column 'MinWidth' 0)
        Max    = [int](Get-BladeField $Column 'MaxWidth' 0)
        Tone   = [string](Get-BladeField $Column 'Tone' '')
    }
}

function Write-BladeTable {
    <#
    .SYNOPSIS
    Table with header, per-column alignment, automatic widths and truncation.
    .PARAMETER Columns
    Property names, or hashtables
    @{ Name; Header; Align (Left|Right|Center); Width; MinWidth; MaxWidth; Tone }.
    .PARAMETER MaxRows
    Show at most this many rows, then a "... y N más" line.
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][AllowEmptyCollection()][AllowNull()][object[]]$Rows,
        [object[]]$Columns = @(),
        [string]$EmptyText = 'Sin datos',
        [int]$MaxRows = 0
    )
    $ui = $script:BladeUI
    $g = $ui.G
    $cw = [Math]::Max(20, $ui.Width - 2)
    $data = @($Rows | Where-Object { $null -ne $_ })
    $source = @($Columns | Where-Object { $null -ne $_ })
    if ($source.Count -eq 0 -and $data.Count -gt 0) {
        $source = if ($data[0] -is [System.Collections.IDictionary]) {
            @($data[0].Keys)
        } else { @($data[0].PSObject.Properties.Name) }
    }
    $cols = @($source | ForEach-Object { ConvertTo-BladeXColumn $_ })
    if ($cols.Count -eq 0) {
        Write-BladeXLine (' ' + (Format-BladeXStyle $EmptyText 'muted'))
        return
    }
    $shown = $data
    $more = 0
    if ($MaxRows -gt 0 -and $data.Count -gt $MaxRows) {
        $shown = @($data[0..($MaxRows - 1)])
        $more = $data.Count - $MaxRows
    }
    $matrix = [System.Collections.Generic.List[string[]]]::new()
    foreach ($row in $shown) {
        $matrix.Add([string[]]@(foreach ($col in $cols) { [string](Get-BladeField $row $col.Name '') }))
    }
    $widths = Resolve-BladeXColumnWidth $cols $matrix.ToArray() $cw
    $headCells = for ($i = 0; $i -lt $cols.Count; $i++) {
        Format-BladeXStyle (Format-BladeXPad $cols[$i].Header $widths[$i] $cols[$i].Align) 'muted' 'b'
    }
    $ruleCells = for ($i = 0; $i -lt $cols.Count; $i++) { Format-BladeXStyle ($g.H * $widths[$i]) 'faint' }
    Write-BladeXLine (' ' + ($headCells -join '  ')), (' ' + ($ruleCells -join '  '))
    foreach ($row in $matrix) {
        $cells = for ($i = 0; $i -lt $cols.Count; $i++) {
            Format-BladeXStyle (Format-BladeXPad $row[$i] $widths[$i] $cols[$i].Align) $cols[$i].Tone
        }
        Write-BladeXLine (' ' + ($cells -join '  '))
    }
    if ($matrix.Count -eq 0) { Write-BladeXLine (' ' + (Format-BladeXStyle $EmptyText 'muted')) }
    if ($more -gt 0) { Write-BladeXLine (' ' + (Format-BladeXStyle ($g.Ellipsis + " y $more más") 'muted')) }
}

function Get-BladeXZone {
    # 'bad', 'warn' or '' for a value against optional thresholds (inclusive on both sides).
    param([double]$Value, $Warn, $Bad, [bool]$LowIsBad)
    if ($LowIsBad) {
        if ($null -ne $Bad -and $Value -le $Bad) { return 'bad' }
        if ($null -ne $Warn -and $Value -le $Warn) { return 'warn' }
    } else {
        if ($null -ne $Bad -and $Value -ge $Bad) { return 'bad' }
        if ($null -ne $Warn -and $Value -ge $Warn) { return 'warn' }
    }
    return ''
}

function Write-BladeGauge {
    <#
    .SYNOPSIS
    Horizontal gauge: label, bar, value. The bar turns amber/red past the thresholds and the track
    shows the warn/bad zones.
    .PARAMETER Value
    Current value; $null draws an empty gauge with "n/d".
    .PARAMETER LowIsBad
    Thresholds apply downwards (battery): value <= Warn / <= Bad.
    .PARAMETER Text
    Replaces the automatic value text ("64 °C", or "4 300 / 5 300 rpm" with -ShowMax).
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory, Position = 0)][string]$Label,
        [Parameter(Position = 1)][AllowNull()][Nullable[double]]$Value,
        [double]$Max = 100, [double]$Min = 0, [string]$Unit = '',
        [Nullable[double]]$Warn, [Nullable[double]]$Bad, [switch]$LowIsBad,
        [string]$Tone = '', [string]$Text = '', [switch]$ShowMax, [int]$Decimals = 0,
        [int]$LabelWidth = 14, [int]$ValueWidth = 18
    )
    $ui = $script:BladeUI
    $cw = [Math]::Max(24, $ui.Width - 2)
    $has = $null -ne $Value
    $v = if ($has) { [double]$Value } else { 0.0 }
    $span = $Max - $Min
    if ($span -le 0) { $span = 1 }
    $tone = $Tone
    if (-not $tone) {
        $zone = if ($has) { Get-BladeXZone $v $Warn $Bad ([bool]$LowIsBad) } else { '' }
        $tone = if ($zone) { $zone } elseif ($has) { 'accent' } else { 'muted' }
    }
    $text = $Text
    if (-not $text) {
        if (-not $has) { $text = 'n/d' }
        else {
            $text = Format-BladeNumber $v -Decimals $Decimals
            if ($ShowMax) { $text += ' / ' + (Format-BladeNumber $Max -Decimals $Decimals) }
            if ($Unit) { $text += ' ' + $Unit }
        }
    }
    $labelW = [Math]::Max(4, [Math]::Min($LabelWidth, [int][Math]::Floor($cw * 0.35)))
    $valueW = [Math]::Max(6, $ValueWidth)
    $barW = $cw - $labelW - $valueW - 2
    if ($barW -lt 10) {
        $valueW = [Math]::Max(6, $valueW - (10 - $barW))
        $barW = [Math]::Max(1, $cw - $labelW - $valueW - 2)
    }
    $zones = $null
    if (($null -ne $Warn -or $null -ne $Bad) -and $ui.ColorMode -eq 'True') {
        $zones = [string[]]::new($barW)
        for ($i = 0; $i -lt $barW; $i++) {
            $cellValue = $Min + (($i + 0.5) / $barW) * $span
            $zone = Get-BladeXZone $cellValue $Warn $Bad ([bool]$LowIsBad)
            $zones[$i] = if ($zone) { $zone } else { 'faint' }
        }
    }
    $fraction = if ($has) { ($v - $Min) / $span } else { 0 }
    $bar = Format-BladeXBar $fraction $barW $tone $zones
    $valueCell = Format-BladeXStyle (Format-BladeXPad $text $valueW 'R') $tone 'b'
    Write-BladeXLine (' ' + (Format-BladeXPad $Label $labelW) + ' ' + $bar + ' ' + $valueCell)
}

function Format-BladeXHints {
    param($Hints)
    $g = $script:BladeUI.G
    $parts = [System.Collections.Generic.List[string]]::new()
    if ($Hints -is [System.Collections.IDictionary]) {
        foreach ($key in @($Hints.Keys)) {
            $keyText = Format-BladeXStyle ([string]$key) 'strong' 'b'
            $parts.Add($keyText + ' ' + (Format-BladeXStyle ([string]$Hints[$key]) 'muted'))
        }
    } else {
        foreach ($part in @($Hints)) {
            if ($null -ne $part) { $parts.Add((Format-BladeXStyle ([string]$part) 'muted')) }
        }
    }
    return ' ' + ($parts -join (' ' + (Format-BladeXStyle $g.Sep 'faint') + ' '))
}

function Write-BladeHints {
    <#
    .SYNOPSIS
    Key-hint line: "↑↓ mover · Enter seleccionar · Esc volver". Pass an [ordered] dictionary key -> action.
    #>
    [CmdletBinding()]
    param([Parameter(Mandatory, Position = 0)]$Hints)
    Write-BladeXLine (Format-BladeXHints $Hints)
}

# ------------------------------------------------------------------- menu ----
function ConvertTo-BladeXMenuModel {
    param([object[]]$Items)
    $out = [System.Collections.Generic.List[object]]::new()
    foreach ($item in @($Items)) {
        if ($null -eq $item) { continue }
        $section = if ($item -is [string]) { $item } else { Get-BladeField $item 'Section' $null }
        if ($null -ne $section) {
            $out.Add([pscustomobject]@{
                    Kind = 'section'; Label = [string]$section; Key = ''; Id = ''; Description = ''
                    Badge = ''; BadgeTone = ''; Tone = ''; Disabled = $true; Reason = ''; Source = $item
                })
            continue
        }
        $key = [string](Get-BladeField $item 'Key' '')
        $label = [string](Get-BladeField $item 'Label' $key)
        $id = [string](Get-BladeField $item 'Id' $key)
        if (-not $id) { $id = $label }
        $out.Add([pscustomobject]@{
                Kind = 'item'; Label = $label; Key = $key; Id = $id
                Description = [string](Get-BladeField $item 'Description' '')
                Badge = [string](Get-BladeField $item 'Badge' '')
                BadgeTone = [string](Get-BladeField $item 'BadgeTone' 'accent')
                Tone = [string](Get-BladeField $item 'Tone' '')
                Disabled = [bool](Get-BladeField $item 'Disabled' $false)
                Reason = [string](Get-BladeField $item 'Reason' '')
                Source = $item
            })
    }
    return , $out.ToArray()
}

function Format-BladeXMenuRow {
    # One item row: marker, hotkey, label, description and badge, styled for its state.
    param($Item, [bool]$IsSelected, [hashtable]$Layout)
    $ui = $script:BladeUI
    $g = $ui.G
    $labelW = $Layout.LabelWidth
    $descW = $Layout.DescWidth
    if ($descW -gt 0 -and $Item.Label.Length -gt $labelW) {
        $extra = [Math]::Min($Item.Label.Length - $labelW, $descW)
        $labelW += $extra
        $descW -= $extra
        if ($descW -lt 8) {
            $labelW += $descW
            $descW = 0
        }
    }
    $desc = $Item.Description
    if ($Item.Disabled) {
        $reason = if ($Item.Reason) { $Item.Reason } else { 'No disponible' }
        $desc = $g.Fail + ' ' + $reason
    }
    $keyCell = if ($Item.Key.Length -eq 1) {
        if ($ui.ColorMode -eq 'None') { '[' + $Item.Key + ']' } else { ' ' + $Item.Key + ' ' }
    } else { Format-BladeXPad $Item.Key 3 }
    $labelCell = Format-BladeXPad $Item.Label $labelW
    $middle = if ($Layout.DescWidth -gt 0) { '  ' + (Format-BladeXPad $desc $descW) } else { '' }
    $badge = ''
    if ($Layout.BadgeColumn -gt 0) { $badge = ' ' + (Format-BladeXPad $Item.Badge $Layout.BadgeWidth 'R') }
    $plainRow = $keyCell + ' ' + $labelCell + $middle + $badge
    if ($IsSelected) { return ' ' + (Format-BladeXStyle ($g.Mark + ' ' + $plainRow) 'sel' 'b') }
    if ($Item.Disabled) { return ' ' + (Format-BladeXStyle ('  ' + $plainRow) 'faint') }
    if ($Item.Badge) {
        $badgeText = Format-BladeXPad $Item.Badge $Layout.BadgeWidth 'R'
        $badge = ' ' + (Format-BladeXStyle $badgeText $Item.BadgeTone 'b')
    }
    $labelTone = if ($Item.Tone) { $Item.Tone } else { 'strong' }
    $keyStyled = Format-BladeXStyle $keyCell 'accent' 'b'
    $labelStyled = Format-BladeXStyle $labelCell $labelTone
    return '   ' + $keyStyled + ' ' + $labelStyled + (Format-BladeXStyle $middle 'muted') + $badge
}

function Get-BladeXMenuBody {
    # Returns @{ Lines = string[]; SelLine = index of the selected row or -1 }.
    param([object[]]$Model, [int]$Sel, [bool]$Spacious)
    $ui = $script:BladeUI
    $cw = [Math]::Max(24, $ui.Width - 2)
    $maxLabel = 0
    $badgeW = 0
    $anyDescription = $false
    foreach ($entry in $Model) {
        if ($entry.Kind -ne 'item') { continue }
        $maxLabel = [Math]::Max($maxLabel, $entry.Label.Length)
        $badgeW = [Math]::Max($badgeW, $entry.Badge.Length)
        if ($entry.Description -or $entry.Disabled) { $anyDescription = $true }
    }
    $badgeW = [Math]::Min($badgeW, 18)
    $badgeColumn = if ($badgeW -gt 0) { $badgeW + 1 } else { 0 }
    # Room for label + gap + description, once the marker, hotkey and badge columns are taken out.
    $region = $cw - 6 - $badgeColumn
    $labelW = [Math]::Min($maxLabel, [Math]::Max(14, [int][Math]::Floor($cw * 0.36)))
    $descW = $region - $labelW - 2
    if (-not $anyDescription -or $descW -lt 10) {
        $labelW = $region
        $descW = 0
    }
    $layout = @{ LabelWidth = $labelW; DescWidth = $descW; BadgeWidth = $badgeW; BadgeColumn = $badgeColumn }
    $lines = [System.Collections.Generic.List[string]]::new()
    $selLine = -1
    for ($i = 0; $i -lt $Model.Count; $i++) {
        $entry = $Model[$i]
        if ($entry.Kind -eq 'section') {
            if ($Spacious -and $lines.Count -gt 0) { $lines.Add('') }
            $lines.Add((Format-BladeXTitleRule $entry.Label))
            continue
        }
        if ($i -eq $Sel) { $selLine = $lines.Count }
        $lines.Add((Format-BladeXMenuRow $entry ($i -eq $Sel) $layout))
    }
    return @{ Lines = $lines.ToArray(); SelLine = $selLine }
}

function Get-BladeXMenuFooter {
    # Blank line, description of the selected item (stable height), key hints.
    # $Tight (small windows): no blank line and a single description line.
    param([object[]]$Model, [int]$Sel, [string]$Message, $Hints, [bool]$Tight = $false)
    $cw = [Math]::Max(24, $script:BladeUI.Width - 2)
    $descW = [Math]::Max(10, $cw - 1)
    $height = 0
    foreach ($entry in $Model) {
        if ($entry.Kind -ne 'item' -or $entry.Disabled -or -not $entry.Description) { continue }
        $wrapped = Split-BladeText $entry.Description $descW
        if ($wrapped.Count -gt $height) { $height = $wrapped.Count }
    }
    $height = [Math]::Min($(if ($Tight) { 1 } else { 2 }), $height)
    if ($Message -and $height -eq 0) { $height = 1 }
    $lines = [System.Collections.Generic.List[string]]::new()
    if (-not $Tight) { $lines.Add('') }
    $text = ''
    $tone = ''
    if ($Message) {
        $text = $Message
        $tone = 'warn'
    } elseif ($Sel -ge 0 -and $Sel -lt $Model.Count) { $text = $Model[$Sel].Description }
    $wrapped = [string[]]@()
    if ($text) { $wrapped = Split-BladeText $text $descW }
    for ($i = 0; $i -lt $height; $i++) {
        $line = if ($i -lt $wrapped.Count) { $wrapped[$i] } else { '' }
        if ($i -eq $height - 1 -and $wrapped.Count -gt $height) {
            $line = Limit-BladeXText ($line + ' ' + $wrapped[$i + 1]) $descW
        }
        $lines.Add($(if ($line) { ' ' + (Format-BladeXStyle $line $tone) } else { '' }))
    }
    $lines.Add((Format-BladeXHints $Hints))
    return , $lines.ToArray()
}

function Join-BladeXMenuFrame {
    # Top area + menu body + footer. On a console the body scrolls inside the window height.
    param([object[]]$Model, [int]$Sel, [string[]]$Top, [hashtable]$State, $Hints)
    $ui = $script:BladeUI
    $g = $ui.G
    $message = [string]$State.Msg
    $foot = Get-BladeXMenuFooter $Model $Sel $message $Hints
    $body = Get-BladeXMenuBody $Model $Sel $true
    $topLines = @($Top | Where-Object { $null -ne $_ })
    $lines = $body.Lines
    if (Test-BladeXTty) {
        $height = $ui.Height
        if ($topLines.Count + $lines.Count + $foot.Count -gt $height) {
            $body = Get-BladeXMenuBody $Model $Sel $false
            $lines = $body.Lines
        }
        if ($topLines.Count + $lines.Count + $foot.Count -gt $height) {
            $foot = Get-BladeXMenuFooter $Model $Sel $message $Hints $true
        }
        $avail = $height - $topLines.Count - $foot.Count
        if ($avail -lt 4) {
            $topLines = @($topLines | Select-Object -First ([Math]::Max(0, $height - $foot.Count - 4)))
            $avail = [Math]::Max(1, $height - $topLines.Count - $foot.Count)
        }
        if ($lines.Count -gt $avail) {
            $offset = [int]$State.Off
            $selLine = [Math]::Max(0, $body.SelLine)
            if ($selLine -lt $offset + 1) { $offset = $selLine - 1 }
            if ($selLine -gt $offset + $avail - 2) { $offset = $selLine - $avail + 2 }
            $offset = [Math]::Max(0, [Math]::Min($offset, $lines.Count - $avail))
            $State.Off = $offset
            $view = [string[]]@($lines[$offset..($offset + $avail - 1)])
            $moreAbove = $offset -gt 0 -and $body.SelLine -ne $offset
            $moreBelow = $offset + $avail -lt $lines.Count -and $body.SelLine -ne $offset + $avail - 1
            if ($moreAbove) { $view[0] = ' ' + (Format-BladeXStyle ($g.Up + ' más') 'muted') }
            if ($moreBelow) { $view[$avail - 1] = ' ' + (Format-BladeXStyle ($g.Down + ' más') 'muted') }
            $lines = $view
        }
    }
    return , ([string[]]@($topLines + $lines + $foot))
}

function Find-BladeXMenuIndex {
    # Index of the enabled item whose Id or Key is $Selected, or -1.
    param([object[]]$Model, [string]$Selected, [bool]$IncludeDisabled = $false)
    for ($i = 0; $i -lt $Model.Count; $i++) {
        $entry = $Model[$i]
        if ($entry.Kind -ne 'item') { continue }
        if ($entry.Disabled -and -not $IncludeDisabled) { continue }
        if ($entry.Id -eq $Selected -or $entry.Key -eq $Selected) { return $i }
    }
    return -1
}

function Show-BladeMenu {
    <#
    .SYNOPSIS
    Draws a menu once, without reading keys (same item shapes as Read-BladeMenu).
    .PARAMETER Selected
    Id or Key of the row to highlight.
    #>
    [CmdletBinding()]
    param([Parameter(Mandatory)][AllowEmptyCollection()][object[]]$Items, [string]$Selected = '')
    $model = ConvertTo-BladeXMenuModel $Items
    $sel = -1
    if ($Selected) { $sel = Find-BladeXMenuIndex $model $Selected $true }
    $body = Get-BladeXMenuBody $model $sel $true
    if ($body.Lines.Count -gt 0) { Write-BladeXLine $body.Lines }
}

function Read-BladeMenu {
    <#
    .SYNOPSIS
    Interactive menu. Returns the chosen item's Id (or Key), or $null when the user goes back.
    .DESCRIPTION
    Up/Down move (wrapping, skipping disabled rows), Home/End jump, Enter selects, a hotkey selects
    immediately, Esc/Backspace/Left go back (only Esc with -NoSoftBack). Redirected without scripted
    keys: draws once, returns $null.
    .PARAMETER Items
    Headings ('TITLE' or @{Section='TITLE'}) and items
    @{ Key; Label; Description; Id; Badge; BadgeTone; Tone; Disabled; Reason }.
    .PARAMETER Header
    Scriptblock that draws the area above the menu (header, status) on every redraw.
    .PARAMETER Selected
    Id or Key of the initially highlighted item.
    .PARAMETER RefreshMs
    Redraw (re-running -Header) every N ms while idle; 0 = only on keys.
    .PARAMETER BackLabel
    Text of the Esc hint ("volver", "salir").
    .PARAMETER NoSoftBack
    Only Esc goes back: Backspace and Left are ignored (for menus where going back ends the program).
    .PARAMETER PassThru
    Return the original item object instead of its Id.
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][AllowEmptyCollection()][object[]]$Items,
        [scriptblock]$Header,
        [string]$Selected = '',
        [int]$RefreshMs = 0,
        [string]$BackLabel = 'volver',
        [switch]$NoSoftBack,
        [switch]$PassThru
    )
    $bxUi = $script:BladeUI
    $bxModel = ConvertTo-BladeXMenuModel $Items
    $bxHead = $Header
    $bxWait = if ($RefreshMs -gt 0) { [Math]::Max(100, $RefreshMs) } else { -1 }
    $bxPass = [bool]$PassThru
    $bxBackKeys = if ($NoSoftBack) { @('Escape') } else { @('Escape', 'Backspace', 'Left') }
    $bxPick = [System.Collections.Generic.List[int]]::new()
    for ($bxI = 0; $bxI -lt $bxModel.Count; $bxI++) {
        if ($bxModel[$bxI].Kind -eq 'item' -and -not $bxModel[$bxI].Disabled) { $bxPick.Add($bxI) }
    }
    $bxSel = -1
    if ($bxPick.Count -gt 0) { $bxSel = $bxPick[0] }
    if ($Selected) {
        $bxFound = Find-BladeXMenuIndex $bxModel $Selected
        if ($bxFound -ge 0) { $bxSel = $bxFound }
    }
    $bxHints = [ordered]@{}
    $bxHints[[string]$bxUi.G.Arrows] = 'mover'
    $bxHints['Enter'] = 'seleccionar'
    $bxHints['Tecla'] = 'acceso directo'
    $bxHints['Esc'] = $BackLabel
    # Keep the caller's variables visible to -Header (dynamic scoping would shadow them with our parameters).
    $bxParams = 'Items', 'Header', 'Selected', 'RefreshMs', 'BackLabel', 'NoSoftBack', 'PassThru'
    Remove-Variable -Name $bxParams -Scope 0 -ErrorAction Ignore
    $bxState = @{ Off = 0; Msg = ''; Full = $true }
    $bxResult = $null
    Clear-BladeXKeyBuffer
    Enter-BladeScreen
    try {
        $bxFirst = $true
        $bxDirty = $true
        while ($true) {
            if ($bxDirty -and ($bxFirst -or (Test-BladeXTty))) {
                $null = Update-BladeXSize
                $bxTop = [string[]]@()
                if ($null -ne $bxHead) { $bxTop = Get-BladeLines $bxHead }
                $bxFrame = Join-BladeXMenuFrame $bxModel $bxSel $bxTop $bxState $bxHints
                Write-BladeXFrame $bxFrame ([bool]$bxState.Full)
                $bxState.Full = $false
            }
            $bxFirst = $false
            $bxDirty = $false
            $bxKey = Read-BladeXKey $bxWait
            if ($null -eq $bxKey) {
                $bxDirty = $true
                continue
            }
            $bxName = [string]$bxKey.Name
            if ($bxState.Msg) {
                $bxState.Msg = ''
                $bxDirty = $true
            }
            if ($bxName -eq 'Resize') {
                $bxState.Full = $true
                $bxDirty = $true
                continue
            }
            if ($bxName -in $bxBackKeys) { break }
            $bxPos = $bxPick.IndexOf($bxSel)
            $bxN = $bxPick.Count
            if ($bxN -gt 0 -and $bxName -in 'Up', 'Down', 'Home', 'End', 'PageUp', 'PageDown') {
                switch ($bxName) {
                    'Up' { $bxSel = $bxPick[($bxPos - 1 + $bxN) % $bxN] }
                    'Down' { $bxSel = $bxPick[($bxPos + 1) % $bxN] }
                    { $_ -in 'Home', 'PageUp' } { $bxSel = $bxPick[0] }
                    { $_ -in 'End', 'PageDown' } { $bxSel = $bxPick[$bxN - 1] }
                }
                $bxDirty = $true
                continue
            }
            if ($bxName -eq 'Enter') {
                if ($bxSel -ge 0) {
                    $bxResult = $bxModel[$bxSel]
                    break
                }
                continue
            }
            $bxHit = $null
            foreach ($bxM in $bxModel) {
                $bxByChar = $bxKey.Char -and $bxM.Key -eq $bxKey.Char
                $isHotkey = $bxM.Key -and ($bxM.Key -eq $bxName -or $bxByChar)
                if ($bxM.Kind -eq 'item' -and $isHotkey) {
                    $bxHit = $bxM
                    break
                }
            }
            if ($null -eq $bxHit) { continue }
            if ($bxHit.Disabled) {
                $bxWhy = if ($bxHit.Reason) { ' (' + $bxHit.Reason + ')' } else { '' }
                $bxState.Msg = $bxHit.Label + ': no disponible' + $bxWhy
                $bxDirty = $true
                continue
            }
            $bxResult = $bxHit
            break
        }
    } finally { Exit-BladeScreen }
    if ($null -eq $bxResult) { return $null }
    if ($bxPass) { return $bxResult.Source }
    return $bxResult.Id
}

# ---------------------------------------------------------- inline readers ----
function Read-BladeConfirm {
    <#
    .SYNOPSIS
    Yes/no question ("[S/n]"). S or Y = $true, N or Esc = $false, Enter = default.
    .DESCRIPTION
    Returns the default at once when there is no keyboard and no scripted keys.
    #>
    [CmdletBinding()]
    [OutputType([bool])]
    param([Parameter(Mandatory, Position = 0)][string]$Message, [bool]$Default = $false, [string]$Detail = '')
    $ui = $script:BladeUI
    $g = $ui.G
    $tty = Test-BladeXTty
    $question = Format-BladeXStyle (Limit-BladeXText $Message ([Math]::Max(8, $ui.Width - 14))) 'strong' 'b'
    $head = ' ' + (Format-BladeXStyle $g.Ask 'accent' 'b') + ' ' + $question
    if ($Detail) {
        $wrapped = Split-BladeText $Detail ([Math]::Max(10, $ui.Width - 5))
        foreach ($line in $wrapped) { Write-BladeXLine ('   ' + (Format-BladeXStyle $line 'muted')) }
    }
    $answer = $Default
    if ($ui.Scripted -or $ui.Interactive) {
        Clear-BladeXKeyBuffer
        if ($tty) {
            $choices = Format-BladeXStyle $(if ($Default) { '[S/n]' } else { '[s/N]' }) 'muted'
            [Console]::Out.Write((ConvertTo-BladeXOut ($head + '  ' + $choices + ' ')))
        }
        try {
            while ($true) {
                $key = Read-BladeXKey
                if ($null -eq $key) { continue }
                if ($key.Name -in 'S', 'Y') {
                    $answer = $true
                    break
                }
                if ($key.Name -in 'N', 'Escape') {
                    $answer = $false
                    break
                }
                if ($key.Name -eq 'Enter') {
                    $answer = $Default
                    break
                }
            }
        } finally {
            if ($tty) { Clear-BladeXPromptLine }
        }
    }
    $shown = if ($answer) {
        Format-BladeXStyle 'Sí' 'accent' 'b'
    } else { Format-BladeXStyle 'No' 'muted' 'b' }
    Write-BladeXLine ($head + '  ' + $shown)
    return $answer
}

function Format-BladeXNumberLine {
    param([string]$Label, [string]$ValueText, [int]$ValW, [double]$Fraction, [string]$Range)
    $ui = $script:BladeUI
    $g = $ui.G
    $cw = [Math]::Max(24, $ui.Width - 2)
    $label = Limit-BladeXText $Label ([Math]::Max(6, $cw - $ValW - 10))
    $value = Format-BladeXStyle (Format-BladeXPad $ValueText $ValW 'R') 'accent' 'b'
    $line = (Format-BladeXStyle $g.Num 'accent' 'b') + ' ' + (Format-BladeXStyle $label 'strong' 'b') + '  ' +
    (Format-BladeXStyle $g.Left 'muted') + ' ' + $value + ' ' + (Format-BladeXStyle $g.Right 'muted')
    $rest = $cw - (Measure-BladeXText $line) - 4 - $Range.Length
    if ($rest -ge 6) { $line += '  ' + (Format-BladeXBar $Fraction ([Math]::Min(24, $rest))) }
    $roomForRange = $cw - (Measure-BladeXText $line) - 2 -ge $Range.Length
    if ($roomForRange) { $line += '  ' + (Format-BladeXStyle $Range 'muted') }
    return ' ' + $line
}

function Step-BladeXNumber {
    # Pure reducer behind Read-BladeNumber: (state, key, spec) -> new state; the inputs are not changed.
    #   State  @{ Value; Buffer; Status = 'edit' }      Buffer = digits typed and not yet committed
    #   Key    { Name; Char }                           as returned by Read-BladeXKey
    #   Spec   @{ Min; Max; Step; Decimals }
    # Returns Status 'accept' on Enter and 'cancel' on Esc with an empty buffer (Esc first clears the
    # buffer). Any other key commits the typed digits (rounded and clamped) before acting.
    param([hashtable]$State, $Key, [hashtable]$Spec)
    $next = @{ Value = $State.Value; Buffer = [string]$State.Buffer; Status = 'edit' }
    $name = [string]$Key.Name
    $char = [string]$Key.Char
    $buffer = $next.Buffer
    if ($name -eq 'Resize') { return $next }
    if ($name -eq 'Escape') {
        if ($buffer) { $next.Buffer = '' } else { $next.Status = 'cancel' }
        return $next
    }
    if ($name -eq 'Backspace') {
        if ($buffer) { $next.Buffer = $buffer.Substring(0, $buffer.Length - 1) }
        return $next
    }
    if ($char -match '^[0-9]$') {
        if ($buffer.Length -lt $script:BladeNumberMaxDigits) { $next.Buffer = $buffer + $char }
        return $next
    }
    if ($char -in '.', ',' -and $Spec.Decimals -gt 0) {
        if (-not $buffer.Contains('.')) { $next.Buffer = $buffer + '.' }
        return $next
    }
    if ($char -eq '-' -and $Spec.Min -lt 0 -and -not $buffer) {
        $next.Buffer = '-'
        return $next
    }
    if ($buffer) {
        $parsed = 0.0
        $styles = [System.Globalization.NumberStyles]::Float
        $culture = [System.Globalization.CultureInfo]::InvariantCulture
        if ([double]::TryParse($buffer, $styles, $culture, [ref]$parsed)) {
            $next.Value = Get-BladeXClamp ([Math]::Round($parsed, $Spec.Decimals)) $Spec.Min $Spec.Max
        }
        $next.Buffer = ''
    }
    if ($name -eq 'Enter') {
        $next.Status = 'accept'
        return $next
    }
    $delta = 0
    switch ($name) {
        { $_ -in 'Left', 'Down', '-' } { $delta = -1 }
        { $_ -in 'Right', 'Up', '+' } { $delta = 1 }
        'PageDown' { $delta = -10 }
        'PageUp' { $delta = 10 }
        'Home' { $next.Value = $Spec.Min }
        'End' { $next.Value = $Spec.Max }
    }
    if ($delta -ne 0) {
        $moved = [Math]::Round($next.Value + $delta * $Spec.Step, $Spec.Decimals)
        $next.Value = Get-BladeXClamp $moved $Spec.Min $Spec.Max
    }
    return $next
}

function Write-BladeXNumberPrompt {
    # Draws the number prompt (value line + hints line) in place; $Redraw moves up over the previous one.
    param([string]$ValueLine, [string]$HintLine, [bool]$Redraw)
    $ui = $script:BladeUI
    $valueOut = ConvertTo-BladeXOut $ValueLine
    if ($ui.Vt) {
        $start = if ($Redraw) { "`r`e[1A" } else { "`e[?25l" }
        $hintOut = ConvertTo-BladeXOut $HintLine
        [Console]::Out.Write($start + $valueOut + "`e[0m`e[K`r`n" + $hintOut + "`e[0m`e[K")
    } else {
        [Console]::Out.Write("`r" + (Format-BladeXPad $valueOut ([Math]::Max(1, $ui.Width - 1))))
    }
}

function Read-BladeNumber {
    <#
    .SYNOPSIS
    Bounded number input. Returns the number on Enter ([int] when it has no decimals), $null on Esc.
    .DESCRIPTION
    Left/Right (Down/Up, -/+) change by -Step, PageDown/PageUp by 10 steps, Home/End jump to Min/Max,
    digits type a value (clamped on Enter), Backspace edits. Without a keyboard it returns -Default.
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory, Position = 0)][string]$Label,
        [double]$Min = 0, [double]$Max = 100, [double]$Default = [double]::NaN, [double]$Step = 1,
        [string]$Unit = '', [int]$Decimals = -1
    )
    $ui = $script:BladeUI
    $g = $ui.G
    $tty = Test-BladeXTty
    if ($Max -lt $Min) {
        $swap = $Min
        $Min = $Max
        $Max = $swap
    }
    if ($Step -le 0) { $Step = 1 }
    if ($Decimals -lt 0) {
        $stepText = $Step.ToString('0.###', [System.Globalization.CultureInfo]::InvariantCulture)
        $dot = $stepText.IndexOf('.')
        $Decimals = if ($dot -ge 0) { $stepText.Length - $dot - 1 } else { 0 }
    }
    $start = if ([double]::IsNaN($Default)) { $Min } else { $Default }
    $suffix = if ($Unit) { ' ' + $Unit } else { '' }
    $minText = Format-BladeNumber $Min -Decimals $Decimals
    $maxText = Format-BladeNumber $Max -Decimals $Decimals
    $range = $minText + ' ' + $g.Dash + ' ' + $maxText + $suffix
    $valueW = [Math]::Max(4, [Math]::Max($minText.Length, $maxText.Length) + $suffix.Length)
    $hints = [ordered]@{}
    $hints[[string]$g.ArrowsLR] = 'ajustar'
    $hints['0-9'] = 'escribir'
    $hints['Enter'] = 'aceptar'
    $hints['Esc'] = 'cancelar'
    $span = if ($Max -gt $Min) { $Max - $Min } else { 1 }
    $spec = @{ Min = $Min; Max = $Max; Step = $Step; Decimals = $Decimals }
    $state = @{ Value = (Get-BladeXClamp $start $Min $Max); Buffer = ''; Status = 'edit' }
    $drawn = $false
    if ($ui.Scripted -or $ui.Interactive) {
        Clear-BladeXKeyBuffer
        try {
            while ($state.Status -eq 'edit') {
                if ($tty) {
                    $valueText = (Format-BladeNumber $state.Value -Decimals $Decimals) + $suffix
                    $shown = if ($state.Buffer) { $state.Buffer + '_' } else { $valueText }
                    $fraction = ($state.Value - $Min) / $span
                    $valueLine = Format-BladeXNumberLine $Label $shown $valueW $fraction $range
                    Write-BladeXNumberPrompt $valueLine (Format-BladeXHints $hints) $drawn
                    $drawn = $true
                }
                $key = Read-BladeXKey
                if ($null -eq $key) { continue }
                $state = Step-BladeXNumber $state $key $spec
            }
        } finally {
            if ($tty -and $drawn) {
                Clear-BladeXPromptLine -TwoLines:$ui.Vt
                if ($ui.Vt -and $ui.ScreenDepth -eq 0) { [Console]::Out.Write("`e[?25h") }
            }
        }
    }
    $cancelled = $state.Status -eq 'cancel'
    $final = if ($cancelled) { Format-BladeXStyle 'cancelado' 'muted' } else {
        Format-BladeXStyle ((Format-BladeNumber $state.Value -Decimals $Decimals) + $suffix) 'accent' 'b'
    }
    $label = Format-BladeXStyle (Limit-BladeXText $Label ([Math]::Max(6, $ui.Width - 24))) 'strong' 'b'
    Write-BladeXLine (' ' + (Format-BladeXStyle $g.Num 'accent' 'b') + ' ' + $label + '  ' + $final)
    if ($cancelled) { return $null }
    if ($Decimals -eq 0) { return [int]$state.Value }
    return [double]$state.Value
}

function Wait-BladeKey {
    <#
    .SYNOPSIS
    "Press any key". Returns the key name, or $null on timeout / when there is no keyboard and no
    scripted keys.
    #>
    [CmdletBinding()]
    [OutputType([string])]
    param([string]$Message = 'Pulsa una tecla para continuar', [int]$TimeoutMs = -1)
    $ui = $script:BladeUI
    if (-not ($ui.Scripted -or $ui.Interactive)) { return $null }
    $tty = Test-BladeXTty
    $line = ' ' + (Format-BladeXStyle ($Message + $ui.G.Ellipsis) 'muted')
    Clear-BladeXKeyBuffer
    if ($tty) { [Console]::Out.Write((ConvertTo-BladeXOut $line)) }
    else { Write-BladeXLine $line }
    $name = $null
    try {
        while ($true) {
            $key = Read-BladeXKey $TimeoutMs
            if ($null -eq $key) { break }
            if ($key.Name -eq 'Resize') { continue }
            $name = [string]$key.Name
            break
        }
    } finally {
        if ($tty) { Clear-BladeXPromptLine }
    }
    return $name
}

function Watch-BladeLive {
    <#
    .SYNOPSIS
    Live view: redraws -Frame every -IntervalMs in the alternate screen until a key is pressed.
    .DESCRIPTION
    Q or Esc returns $null. Any other key returns its name ('1', 'M', 'Up'...) so the caller can bind hotkeys;
    with -Keys only those keys return. Call it in a loop (inside Enter-/Exit-BladeScreen to avoid a flash).
    Keys typed before the call (while the caller was busy) are discarded once, when it starts.
    Redirected: draws exactly one frame.
    .PARAMETER Hints
    [ordered] dictionary key -> action shown in the footer; "Q/Esc salir" is always appended.
    #>
    [CmdletBinding()]
    [OutputType([string])]
    param(
        [Parameter(Mandatory, Position = 0)][scriptblock]$Frame,
        [int]$IntervalMs = 1000,
        [string[]]$Keys = @(),
        $Hints = $null
    )
    $bxUi = $script:BladeUI
    $bxBlock = $Frame
    $bxEvery = [Math]::Max(100, $IntervalMs)
    $bxAllowed = @($Keys | Where-Object { $_ })
    $bxHints = [ordered]@{}
    if ($Hints -is [System.Collections.IDictionary]) {
        foreach ($bxK in @($Hints.Keys)) { $bxHints[[string]$bxK] = [string]$Hints[$bxK] }
    }
    $bxHints['Q/Esc'] = 'salir'
    Remove-Variable -Name Frame, IntervalMs, Keys, Hints -Scope 0 -ErrorAction Ignore
    $bxInput = $bxUi.Scripted -or $bxUi.Interactive
    $bxResult = $null
    Clear-BladeXKeyBuffer
    Enter-BladeScreen
    try {
        $bxFirst = $true
        $bxFull = $true
        $bxDone = $false
        while (-not $bxDone) {
            if ($bxFirst -or (Test-BladeXTty)) {
                $null = Update-BladeXSize
                $bxLines = Get-BladeLines $bxBlock
                $bxFoot = [string[]]@('', (Format-BladeXHints $bxHints))
                if (Test-BladeXTty) {
                    $bxRoom = [Math]::Max(1, $bxUi.Height - $bxFoot.Count)
                    if ($bxLines.Count -gt $bxRoom) { $bxLines = [string[]]@($bxLines[0..($bxRoom - 1)]) }
                }
                Write-BladeXFrame ([string[]]@($bxLines + $bxFoot)) $bxFull
                $bxFull = $false
            }
            $bxFirst = $false
            if (-not $bxInput) { break }
            $bxClock = [System.Diagnostics.Stopwatch]::StartNew()
            while ($true) {
                $bxLeft = [Math]::Max(0, $bxEvery - [int]$bxClock.ElapsedMilliseconds)
                $bxKey = Read-BladeXKey $bxLeft
                if ($null -eq $bxKey) { break }
                $bxName = [string]$bxKey.Name
                if ($bxName -eq 'Resize') {
                    $bxFull = $true
                    break
                }
                if ($bxName -in 'Q', 'Escape') {
                    $bxDone = $true
                    break
                }
                if ($bxAllowed.Count -eq 0 -or $bxAllowed -contains $bxName) {
                    $bxResult = $bxName
                    $bxDone = $true
                    break
                }
            }
        }
    } finally { Exit-BladeScreen }
    return $bxResult
}

# Auto-initialise from the environment when dot-sourced.
Initialize-BladeUI
