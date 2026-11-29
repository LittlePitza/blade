#requires -Version 7.0
# Blade.Cli.ps1 — command-line grammar: which words are commands, which are modifiers and how
# many operands each command takes. Pure parsing with no I/O, so the test suite can load it
# without running blade; blade.ps1 does the dispatching.

Set-StrictMode -Version Latest

# Command words (normalised: lower case, no leading dashes/slash, no accents) -> canonical command.
$script:BladeCommandAliases = @{
    menu = 'config', 'menu', 'configurar', 'configuracion'
    ultra = 'ultra', 'rendimiento', 'max', 'maximo'
    gaming = 'gaming', 'juego', 'jugar'
    developer = 'developer', 'dev', 'desarrollo', 'programar'
    medio = 'medio', 'equilibrado', 'normal', 'balanceado'
    daily = 'daily', 'diario'
    meeting = 'meeting', 'reunion', 'llamada'
    eco = 'eco', 'ahorro', 'bajo', 'ultraahorro'
    profile = 'perfil', 'profile'
    status = 'estado', 'status', 'info'
    monitor = 'monitor', 'vivo', 'temperaturas'
    doctor = 'doctor', 'diagnostico', 'diag'
    restore = 'restaurar', 'restore', 'original'
    auto = 'auto', 'automatico'
    guardian = 'guardian', 'guardia', 'vigilante'
    guardianrun = 'guardian-run', 'guardianrun'
    set = 'set', 'ajustar', 'ajuste'
    controls = 'controles', 'ajustes', 'controls'
    selftest = 'probar', 'autoprueba', 'selftest', 'test'
    help = 'ayuda', 'help', 'h', '?'
    version = 'version', 'v'
    fan = 'ventilador', 'ventiladores', 'fan'
    hz = 'hz', 'pantalla', 'frecuencia'
    brightness = 'brillo'
    charge = 'carga', 'bateria'
    verify = 'verificar', 'verify', 'check', 'comprobar'
}

# Commands that apply the built-in profile of the same name (command = profile id). Any other profile
# id is recognised by Read-BladeArguments through its -ProfileId parameter.
$script:BladeProfileCommands = 'ultra', 'gaming', 'developer', 'medio', 'daily', 'meeting', 'eco'

# Modifiers. Word forms are accepted with or without a dash ("blade ultra simular" must never
# apply for real); the short forms only count when written as flags (-n, -s).
$script:BladeModifierAliases = @{
    Simulate = 'simular', 'simulacion', 'simula', 'dry-run', 'dryrun', 'whatif'
    Json     = 'json'
    Yes      = 'confirmar', 'yes'
}
$script:BladeShortModifiers = @{ n = 'Simulate'; s = 'Yes'; y = 'Yes' }

# How many operands each command accepts (min, max). Anything else is a usage error, so a
# mistyped modifier can never turn a simulation into a real change.
$script:BladeOperandCount = @{
    menu = 0, 0; ultra = 0, 0; gaming = 0, 0; developer = 0, 0; medio = 0, 0; daily = 0, 0; meeting = 0, 0
    eco = 0, 0; profile = 1, 1; verify = 0, 1; status = 0, 0; monitor = 0, 0
    doctor = 0, 0; restore = 0, 0; auto = 0, 1; guardian = 0, 2; guardianrun = 0, 0; set = 2, 2
    controls = 0, 0
    selftest = 0, 0; help = 0, 0; version = 0, 0; fan = 1, 1; hz = 1, 1; brightness = 1, 1; charge = 1, 1
}

function ConvertTo-BladeWord {
    <# .SYNOPSIS Normalises a command-line word: strips -, --, /, lower-cases and removes accents. #>
    param([string]$Text)
    $word = ($Text -replace '^(--?|/)', '').ToLowerInvariant().Normalize([Text.NormalizationForm]::FormD)
    $plain = $word.ToCharArray() | Where-Object {
        [Globalization.CharUnicodeInfo]::GetUnicodeCategory($_) -ne 'NonSpacingMark'
    }
    -join $plain
}

function Find-BladeAlias {
    <# .SYNOPSIS The key of the alias table that lists the normalised word, or $null. #>
    param(
        [Parameter(Mandatory)][System.Collections.IDictionary]$Table,
        [Parameter(Mandatory)][AllowEmptyString()][string]$Word
    )
    $Table.Keys | Where-Object { $Table[$_] -contains $Word } | Select-Object -First 1
}

function Find-BladeProfileId {
    <# .SYNOPSIS The profile id whose normalised form equals the normalised word, or $null. #>
    param(
        [string[]]$ProfileId,
        [Parameter(Mandatory)][AllowEmptyString()][string]$Word
    )
    @($ProfileId) | Where-Object { (ConvertTo-BladeWord $_) -eq $Word } | Select-Object -First 1
}

function Read-BladeArguments {
    <#
    .SYNOPSIS
        Splits the command line into Command, Operands and the modifier switches Simulate,
        Json and Yes. The first word that is not a modifier is the command; unknown first
        words become Command = 'unknown' with the word kept in Operands. Anything else that
        is not a modifier stays an operand, so a mistyped modifier is never silently dropped.
    .PARAMETER ProfileId
        The configured profile ids. A first word that is no command but names one of them becomes
        Command = 'profile' with the id as its only operand; a command word always wins over an id.
    #>
    param([string[]]$Arguments, [string[]]$ProfileId = @())
    $request = [ordered]@{ Command = 'menu'; Operands = @(); Simulate = $false; Json = $false; Yes = $false }
    $operands = [System.Collections.Generic.List[string]]::new()
    $commandSeen = $false
    foreach ($argument in @($Arguments)) {
        if ([string]::IsNullOrWhiteSpace($argument)) { continue }
        $word = ConvertTo-BladeWord $argument
        $isFlag = $argument -match '^(--?|/)\S'
        $modifier = Find-BladeAlias -Table $script:BladeModifierAliases -Word $word
        if (-not $modifier -and $isFlag -and $script:BladeShortModifiers.ContainsKey($word)) {
            $modifier = $script:BladeShortModifiers[$word]
        }
        if ($modifier) {
            $request[$modifier] = $true
            continue
        }
        if (-not $commandSeen) {
            $commandSeen = $true
            $command = Find-BladeAlias -Table $script:BladeCommandAliases -Word $word
            if ($command) {
                $request.Command = $command
                continue
            }
            $matchedId = Find-BladeProfileId -ProfileId $ProfileId -Word $word
            if ($matchedId) {
                $request.Command = 'profile'
                $operands.Add([string]$matchedId)
                continue
            }
            $request.Command = 'unknown'
        }
        $operands.Add($argument)
    }
    $request.Operands = $operands.ToArray()
    [pscustomobject]$request
}

function Get-BladeUnexpectedOperand {
    <# .SYNOPSIS The first operand the request's command does not accept, or $null when all are accepted. #>
    param([Parameter(Mandatory)]$Request)
    if (-not $script:BladeOperandCount.ContainsKey($Request.Command)) { return $null }
    $maximum = $script:BladeOperandCount[$Request.Command][1]
    $operands = @($Request.Operands)
    if ($operands.Count -gt $maximum) { $operands[$maximum] } else { $null }
}
