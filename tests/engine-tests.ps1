#requires -Version 7.0
# engine-tests.ps1 — checks the engine against the real machine WITHOUT changing it: every
# hardware call here is a read or a simulation, and the write/verify machinery is exercised on
# in-memory dummy controls. The fan routes run against a fake embedded controller.
#
# Data goes to a throwaway folder blade-tests-* under %TEMP%. The loaded interop DLL locks its
# own folder, so a run cannot remove it: the next run removes the folders earlier runs left.
#
#   pwsh -NoProfile -File tests\engine-tests.ps1
# Use -NoHardware to allow missing hardware or controls on generic Windows VMs and CI.

param([switch]$NoHardware)

$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest

$tempRoot = [IO.Path]::GetTempPath()
# A folder still locked by a running suite cannot be removed: it is simply left alone.
Get-ChildItem -LiteralPath $tempRoot -Directory -Filter 'blade-tests-*' -ErrorAction SilentlyContinue |
    Remove-Item -Recurse -Force -ErrorAction SilentlyContinue

$testHome = Join-Path $tempRoot ("blade-tests-{0}" -f [guid]::NewGuid().ToString('N'))
$env:BLADE_HOME = $testHome
$lib = Join-Path (Split-Path -Parent $PSScriptRoot) 'lib'
foreach ($name in 'Core', 'Config', 'Windows', 'Nvidia', 'Razer', 'Amd', 'Engine', 'Guardian', 'Cli') { . (Join-Path $lib "Blade.$name.ps1") }

$script:Passed = 0
$script:Failed = [System.Collections.Generic.List[string]]::new()

function Assert-That {
    param([bool]$Condition, [string]$Message)
    if ($Condition) { $script:Passed++ }
    else {
        $script:Failed.Add($Message)
        Write-Host "  FAIL: $Message" -ForegroundColor Red
    }
}

function Assert-Throws {
    param([scriptblock]$Action, [string]$Message)
    $threw = $false
    try { & $Action | Out-Null } catch { $threw = $true }
    Assert-That $threw $Message
}

function Write-Section { param([string]$Title) Write-Host "`n== $Title" -ForegroundColor Cyan }

function Use-TestData {
    <# Points blade at a fresh data folder under the test home and forgets everything cached. #>
    param([string]$Name)
    $script:BladeDataDir = $null
    $script:BladeConfig = $null
    $script:BladeConfigOverrides = $null
    $script:BladeConfigError = $null
    $script:BladeState = $null
    $env:BLADE_HOME = if ($Name) { Join-Path $testHome $Name } else { $testHome }
    New-Item -ItemType Directory -Path $env:BLADE_HOME -Force | Out-Null
}

try {
    Write-Section 'Initialization'
    $watch = [Diagnostics.Stopwatch]::StartNew()
    Initialize-Blade
    Write-Host "  first load (compiles): $($watch.ElapsedMilliseconds) ms"
    Assert-That ([bool]('Blade.Native.Power' -as [type])) 'the native layer is loaded'
    $dlls = @(Get-ChildItem (Join-Path $testHome 'cache') -Filter 'Blade.Native.*.dll')
    Assert-That ($dlls.Count -eq 1) 'the interop DLL is cached'
    Assert-That (Test-Path (Get-BladeConfigPath)) 'config.json is created on the first run'

    Write-Section 'Configuration'
    $merged = Merge-BladeTable -Base ([ordered]@{ a = 1; b = [ordered]@{ x = 1; y = 2 } }) -Override @{ b = @{ y = 9 }; c = 3 }
    Assert-That ($merged.a -eq 1 -and $merged.b.x -eq 1 -and $merged.b.y -eq 9 -and $merged.c -eq 3) 'Merge-BladeTable merges deeply'
    $nulled = Merge-BladeTable -Base ([ordered]@{ s = [ordered]@{ x = 1; y = 2 } }) -Override @{ s = @{ y = $null } }
    Assert-That ($null -eq $nulled.s.y -and $nulled.s.x -eq 1) 'a null in the override replaces the default (how a setting is switched off)'
    $ids = @(Get-BladeProfile | ForEach-Object Id)
    $expectedIds = 'ultra,gaming,developer,medio,daily,meeting,eco'
    Assert-That (($ids -join ',') -eq $expectedIds) "default profiles are present and in order ($($ids -join ','))"
    Assert-That ((Get-BladeInfo).Version -eq '1.1.0') 'the program version is 1.1.0'
    Assert-That (($script:BladeProfileCommands -join ',') -eq $expectedIds) 'every built-in profile has a command, in profile order'
    $onDiskFirst = Read-BladeJsonFile -Path (Get-BladeConfigPath)
    Assert-That ($onDiskFirst['version'] -eq 2 -and $onDiskFirst['profiles'].Count -eq 0 -and $onDiskFirst.Count -eq 2) 'the first run writes a minimal config.json (version and no profiles)'
    $reference = Read-BladeJsonFile -Path (Get-BladeDefaultsPath)
    Assert-That ($reference['bladeVersion'] -eq '1.1.0' -and (@($reference['profiles'].Keys | Sort-Object) -join ',') -eq (($ids | Sort-Object) -join ',')) 'config.defaults.json holds every built-in profile'
    Assert-Throws { Get-BladeProfile -Id 'noexiste' } 'an unknown profile throws'
    foreach ($id in $ids) {
        $summary = @(Get-BladeProfileSummary -Id $id)
        Assert-That ($summary.Count -ge 8) "profile '$id' summarises its settings ($($summary.Count))"
        foreach ($key in (Get-BladeProfile -Id $id).Settings.Keys) {
            Assert-That ($script:BladeControls.Contains([string]$key)) "profile '$id': '$key' is a registered control"
        }
    }

    Write-Section 'Name lookup of raw values'
    $table = [ordered]@{ one = 1; two = 2 }
    Assert-That ((Get-BladeNameOfValue -Table $table -Value 2) -eq 'two') 'a named value maps to its name'
    Assert-That ((Get-BladeNameOfValue -Table $table -Value 7) -eq 'unknown:7') 'an unnamed value maps to unknown:<value>'
    $guidTable = [ordered]@{ empty = [guid]::Empty }
    Assert-That ((Get-BladeNameOfValue -Table $guidTable -Value ([guid]::Empty)) -eq 'empty') 'guid values map to their name'
    $overlayId = [guid]'11111111-2222-3333-4444-555555555555'
    Assert-That ((Get-BladeNameOfValue -Table $guidTable -Value $overlayId) -eq "unknown:$overlayId") 'an unnamed guid maps to unknown:<guid>'
    $powerMode = Get-BladeControl -Id windowsPowerMode
    Assert-That (-not $powerMode.Contains('Format')) 'windowsPowerMode relies on the core fallback for its labels'
    Assert-That ((Format-BladeControlValue -Id windowsPowerMode -Value 'performance') -eq 'Máximo rendimiento') 'a known power mode shows its choice label'
    Assert-That ((Format-BladeControlValue -Id windowsPowerMode -Value "unknown:$overlayId") -eq 'Otro modo') 'an unknown power mode shows "Otro modo"'

    Write-Section 'Controls (read-only)'
    $expected = 'windowsPowerMode', 'cpuBoost', 'coolingPolicy', 'energySaver', 'refreshRate', 'brightness', 'nvidiaPowerMode', 'razerMode', 'razerCpuLevel', 'razerGpuLevel', 'fan', 'chargeLimit', 'amdVariBright'
    $registered = @(Get-BladeControl | ForEach-Object { $_['Id'] })
    Assert-That (-not (Compare-Object $expected $registered)) "registered controls: $($registered -join ', ')"
    $modeIndex = $registered.IndexOf('razerMode')
    $cpuIndex = $registered.IndexOf('razerCpuLevel')
    Assert-That ($modeIndex -lt $cpuIndex -and $cpuIndex -lt $registered.IndexOf('fan')) 'application order: Razer mode, levels, fan'
    foreach ($id in $registered) {
        $reason = Test-BladeControl -Id $id
        if ($NoHardware -and $reason) {
            Assert-That (([string]$reason).Length -gt 0) "'$id' reports why it is unavailable"
            Assert-That ($null -eq (Get-BladeControlValue -Id $id)) "'$id' reads as null when unavailable"
            continue
        }
        if (-not $NoHardware) {
            Assert-That (-not $reason) "'$id' is available$(if ($reason) { ": $reason" })"
        }
        $value = Get-BladeControlValue -Id $id
        $text = Format-BladeControlValue -Id $id -Value $value
        Assert-That ($null -ne $value -and $text -and $text -ne '—') "'$id' reads: $value → «$text»"
        Write-Host ("  {0,-18} {1,-22} {2}" -f $id, $value, $text)
        $control = Get-BladeControl -Id $id
        if ($control['Kind'] -in 'choice', 'mixed') {
            $choices = @(Get-BladeControlChoice -Id $id)
            $choiceMessage = "'$id' offers labelled choices ($($choices.Count))"
            if ($NoHardware) {
                Assert-That (
                    $choices.Count -ge $(if ($id -eq 'refreshRate') { 1 } else { 2 }) -and
                    -not ($choices | Where-Object { -not $_['Label'] })
                ) $choiceMessage
            }
            else {
                Assert-That (
                    $choices.Count -ge 2 -and -not ($choices | Where-Object { -not $_['Label'] })
                ) $choiceMessage
            }
        }
    }
    foreach ($id in 'razerCpuLevel', 'razerGpuLevel') {
        $condition = (Get-BladeControl -Id $id)['OnlyWhen']
        Assert-That ($condition['Control'] -eq 'razerMode' -and $condition['Value'] -eq 'custom') "'$id' only applies in Razer custom mode"
    }

    Write-Section 'Value validation'
    $rates = @([Blade.Native.Display]::GetRates())
    Assert-That ((Resolve-BladeControlValue -Id refreshRate -Value 'max') -eq $rates[-1]) "refreshRate 'max' → $($rates[-1])"
    Assert-That ((Resolve-BladeControlValue -Id refreshRate -Value 'min') -eq $rates[0]) "refreshRate 'min' → $($rates[0])"
    Assert-Throws { Resolve-BladeControlValue -Id refreshRate -Value 143 } 'refreshRate rejects a rate the panel does not offer'
    Assert-That ((Resolve-BladeControlValue -Id fan -Value 'auto') -eq 'auto') "fan 'auto'"
    Assert-That ((Resolve-BladeControlValue -Id fan -Value 4040) -eq 4000) 'fan rounds to hundreds'
    Assert-That ((Resolve-BladeControlValue -Id fan -Value (Get-BladeFanLimit).Max) -eq 'max') 'fan at the ceiling is max'
    Assert-Throws { Resolve-BladeControlValue -Id fan -Value 9000 } 'fan rejects rpm out of range'
    Assert-Throws { Resolve-BladeControlValue -Id fan -Value 500 } 'fan rejects rpm that are too low'
    Assert-Throws { Resolve-BladeControlValue -Id cpuBoost -Value 'turbo' } 'cpuBoost rejects unknown values'
    Assert-Throws { Resolve-BladeControlValue -Id energySaver -Value 150 } 'energySaver rejects more than 100'
    Assert-That ((Resolve-BladeControlValue -Id energySaver -Value 45) -eq 45) 'energySaver accepts an intermediate value'
    Assert-That ((Resolve-BladeControlValue -Id chargeLimit -Value 80) -eq 80) 'chargeLimit accepts 80'
    Assert-Throws { Resolve-BladeControlValue -Id chargeLimit -Value 30 } 'chargeLimit rejects 30'
    Assert-That ((Set-BladeControlValue -Id cpuBoost -Value 'turbo' -Simulate).Status -eq 'fail') 'an invalid value is reported as a failure, not an exception'
    Assert-Throws { Get-BladeControl -Id 'inventado' } 'an unknown control throws'
    Assert-Throws {
        Register-BladeControl @{
            Id = 'testBadCondition'; Label = 'x'; Group = 'test'; Kind = 'choice'; Get = { 'a' }; Set = { }
            OnlyWhen = @{ Control = 'razerMode' }
        }
    } 'a control whose OnlyWhen lacks Value is refused at registration'

    Write-Section 'Write and verify machinery (in-memory dummy control)'
    $script:Dummy = 'a'
    $script:DummyMode = 'normal'
    Register-BladeControl @{
        Id = 'testDummy'; Label = 'Dummy'; Group = 'test'; Kind = 'choice'
        Choices = @(@{ Value = 'a'; Label = 'A' }, @{ Value = 'b'; Label = 'B' }, @{ Value = 'c'; Label = 'C' })
        Get = { $script:Dummy }
        Set = {
            param($Value)
            switch ($script:DummyMode) {
                'normal'  { $script:Dummy = $Value }
                'ignore'  { }
                'throw'   { throw 'hardware dice no' }
                'note'    { $script:Dummy = $Value; 'por la ruta alternativa' }
                'accept'  { $script:Dummy = 'b'; @{ Accept = 'b'; Note = 'no admite C; se aplicó B' } }
            }
        }
    }
    $r = Set-BladeControlValue -Id testDummy -Value 'a'
    Assert-That ($r.Status -eq 'skip') "no change → skip ($($r.Detail))"
    $r = Set-BladeControlValue -Id testDummy -Value 'b' -Simulate
    Assert-That ($r.Status -eq 'sim' -and $script:Dummy -eq 'a') "simulation does not write ($($r.Detail))"
    $r = Set-BladeControlValue -Id testDummy -Value 'b'
    Assert-That ($r.Status -eq 'ok' -and $script:Dummy -eq 'b' -and $r.Before -eq 'a' -and $r.After -eq 'b') "verified write → ok ($($r.Detail))"
    $script:DummyMode = 'ignore'
    $r = Set-BladeControlValue -Id testDummy -Value 'c'
    Assert-That ($r.Status -eq 'fail' -and $r.Detail -match 'informa') "order ignored by the hardware → fail ($($r.Detail))"
    $script:DummyMode = 'throw'
    $r = Set-BladeControlValue -Id testDummy -Value 'c'
    Assert-That ($r.Status -eq 'fail' -and $r.Detail -eq 'hardware dice no') "exception while writing → fail with its message ($($r.Detail))"
    $script:DummyMode = 'note'
    $r = Set-BladeControlValue -Id testDummy -Value 'c'
    Assert-That ($r.Status -eq 'ok' -and $r.Detail -match 'ruta alternativa') "backend note is shown ($($r.Detail))"
    $script:DummyMode = 'accept'
    $r = Set-BladeControlValue -Id testDummy -Value 'a'
    Assert-That ($r.Status -eq 'warn' -and $r.After -eq 'b' -and $r.Detail -match 'se aplicó B') "accepted alternative value → warn ($($r.Detail))"

    # Controls whose read-back cannot be trusted always write, and may vouch for the change themselves.
    $script:Writes = 0
    $script:AlwaysReply = $null
    Register-BladeControl @{
        Id = 'testAlways'; Label = 'Always writes'; Group = 'test'; Kind = 'choice'; AlwaysWrite = $true
        Choices = @(@{ Value = 'a'; Label = 'A' }, @{ Value = 'b'; Label = 'B' })
        Get = { 'a' }
        Set = { param($Value) $script:Writes++; $script:AlwaysReply }
    }
    $r = Set-BladeControlValue -Id testAlways -Value 'a'
    Assert-That ($r.Status -eq 'ok' -and $script:Writes -eq 1 -and $r.Detail -match 'reenviado') "AlwaysWrite resends even when the value matches ($($r.Detail))"
    $r = Set-BladeControlValue -Id testAlways -Value 'a' -Simulate
    Assert-That ($r.Status -eq 'sim' -and $script:Writes -eq 1) "AlwaysWrite does not write in simulation ($($r.Detail))"
    $r = Set-BladeControlValue -Id testAlways -Value 'b'
    Assert-That ($r.Status -eq 'fail' -and $script:Writes -eq 2) 'without its own confirmation the read-back decides → fail'
    $script:AlwaysReply = @{ Verified = $true; Note = 'confirmado con el tacómetro' }
    $r = Set-BladeControlValue -Id testAlways -Value 'b'
    Assert-That ($r.Status -eq 'ok' -and $r.After -eq 'b' -and $r.Detail -match 'tacómetro') "the backend's own confirmation → ok ($($r.Detail))"
    $script:BladeControls.Remove('testAlways')

    # Process-wide simulation mode (blade ... -simular): no write path may touch anything.
    $env:BLADE_SIMULATE = '1'
    try {
        $script:DummyMode = 'normal'
        $script:Dummy = 'a'
        $r = Set-BladeControlValue -Id testDummy -Value 'c'
        Assert-That ($r.Status -eq 'sim' -and $script:Dummy -eq 'a') 'BLADE_SIMULATE turns any write into a simulation'
        $r = Invoke-BladeControlChange -Id testDummy -Value 'c'
        Assert-That ($r.Status -eq 'sim' -and $script:Dummy -eq 'a') 'Invoke-BladeControlChange honours simulation'
        Save-BladeOriginal -Force
        Assert-That (-not (Get-BladeState)['original']) 'no original state is saved in simulation'
        Assert-That ((Enable-BladeAuto).Status -eq 'sim' -and (Disable-BladeAuto).Status -eq 'sim') 'the automatic task is neither registered nor removed in simulation'
        # (A distinct name on purpose: the callback runs inside the engine function's scope chain.)
        $seenStages = [System.Collections.Generic.List[object]]::new()
        $selfTest = Invoke-BladeSelfTest -OnStage { param($stage) $seenStages.Add($stage) }
        $all = @($selfTest.Stages | ForEach-Object { $_.Results })
        $written = @($all | Where-Object { $_.Status -notin 'sim', 'skip' })
        Assert-That ($selfTest.Stages.Count -eq ($ids.Count + 1) -and $seenStages.Count -eq ($ids.Count + 1) -and $written.Count -eq 0) "self-test in simulation: $($selfTest.Stages.Count) stages, $($all.Count) steps, nothing written"
        Assert-That ($selfTest.ReportPath -and (Test-Path $selfTest.ReportPath)) 'the self-test saves its report'
    }
    finally { $env:BLADE_SIMULATE = $null }
    $script:BladeControls.Remove('testDummy')
    $summary = Get-BladeResultSummary -Results @(
        (New-BladeResult -Id x -Label x -Status ok), (New-BladeResult -Id x -Label x -Status ok),
        (New-BladeResult -Id x -Label x -Status fail), (New-BladeResult -Id x -Label x -Status skip))
    Assert-That ($summary.ok -eq 2 -and $summary.fail -eq 1 -and $summary.skip -eq 1 -and $summary.HasFailure) 'Get-BladeResultSummary counts per status'

    Write-Section 'Profiles in simulation (must change nothing)'
    $before = Get-BladeControlValues
    foreach ($id in $ids) {
        $results = @(Invoke-BladeProfile -Id $id -Simulate)
        $bad = @($results | Where-Object { $_.Status -notin 'sim', 'skip' })
        Assert-That ($results.Count -ge 8 -and $bad.Count -eq 0) "profile '$id' simulated: $($results.Count) steps, all sim/skip"
        Write-Host "  --- $id"
        foreach ($result in $results) { Write-Host ("  [{0,-4}] {1,-30} {2}" -f $result.Status, $result.Label, $result.Detail) }
    }
    $after = Get-BladeControlValues
    $changed = @($before.Keys | Where-Object { "$($before[$_])" -ne "$($after[$_])" })
    Assert-That ($changed.Count -eq 0) "no real setting changed during the simulations$(if ($changed) { ": $($changed -join ', ')" })"
    $state = Get-BladeState
    Assert-That (-not $state['lastProfile'] -and -not $state['original']) 'simulation records neither a profile nor an original state'

    Write-Section 'Profile recording (dummy control, real apply)'
    $script:Recorded = 'a'
    Register-BladeControl @{
        Id = 'testRecord'; Label = 'Recorded'; Group = 'test'; Kind = 'choice'
        Choices = @(@{ Value = 'a'; Label = 'A' }, @{ Value = 'b'; Label = 'B' })
        Get = { $script:Recorded }
        Set = { param($Value) $script:Recorded = $Value }
    }
    (Get-BladeConfig)['profiles']['testProfile'] = [ordered]@{ name = 'Test'; settings = [ordered]@{ testRecord = 'b' } }
    $results = @(Invoke-BladeProfile -Id testProfile -NoRecord)
    $dummyResults = @($results | Where-Object Id -eq 'testRecord')
    Assert-That ($dummyResults.Count -eq 1 -and $dummyResults[0].Status -eq 'ok' -and $script:Recorded -eq 'b') 'the throwaway profile is applied for real, to the dummy only'
    Assert-That (-not (Get-BladeState)['lastProfile']) 'with -NoRecord the profile is not recorded'
    Assert-That ((Get-BladeIntent).Count -eq 0) 'with -NoRecord no intent is remembered'
    $script:Recorded = 'a'
    $null = Invoke-BladeProfile -Id testProfile -Simulate
    Assert-That ((Get-BladeIntent).Count -eq 0) 'a simulated profile remembers no intent'
    $null = Invoke-BladeProfile -Id testProfile
    Assert-That ((Get-BladeState)['lastProfile'] -eq 'testProfile') 'without -NoRecord the profile is recorded'
    Assert-That ((Get-BladeIntent)['testRecord'] -eq 'b') 'applying a profile remembers the canonical value of its controls'
    $onDiskState = Read-BladeJsonFile -Path (Get-BladeStatePath)
    Assert-That ($onDiskState['intent']['testRecord'] -eq 'b') 'the intent is saved in state.json'

    # A single change remembers its control; a simulation or an invalid value does not.
    $null = Invoke-BladeControlChange -Id testRecord -Value 'a'
    Assert-That ((Get-BladeIntent)['testRecord'] -eq 'a' -and $script:Recorded -eq 'a') 'a single change remembers the value asked'
    $null = Invoke-BladeControlChange -Id testRecord -Value 'b' -Simulate
    $null = Invoke-BladeControlChange -Id testRecord -Value 'zzz'
    Assert-That ((Get-BladeIntent)['testRecord'] -eq 'a') 'a simulated or invalid change leaves the intent as it was'
    $env:BLADE_SIMULATE = '1'
    try { $null = Invoke-BladeControlChange -Id testRecord -Value 'b' }
    finally { $env:BLADE_SIMULATE = $null }
    Assert-That ((Get-BladeIntent)['testRecord'] -eq 'a') 'BLADE_SIMULATE leaves the intent as it was'

    # Restoring the original forgets the intent of the controls that went back to their original value.
    $state = Get-BladeState
    $state['original'] = @{ values = @{ testRecord = 'a' }; raw = @{} }
    $null = Invoke-BladeControlChange -Id testRecord -Value 'b'
    $null = Restore-BladeOriginal -Simulate
    Assert-That ((Get-BladeIntent)['testRecord'] -eq 'b') 'a simulated restore keeps the intent'
    $results = @(Restore-BladeOriginal)
    Assert-That ($results.Count -eq 1 -and $results[0].Status -eq 'ok' -and $script:Recorded -eq 'a') "restore puts the dummy back ($($results[0].Detail))"
    Assert-That (-not (Get-BladeIntent).Contains('testRecord')) 'restoring the original clears the intent of the restored control'
    (Get-BladeConfig)['profiles'].Remove('testProfile')
    $script:BladeControls.Remove('testRecord')
    $state = Get-BladeState
    $state['lastProfile'] = $null
    $state['original'] = $null
    Save-BladeState

    Write-Section 'Active profile, capture and restore (simulated)'
    $active = Get-BladeActiveProfile -Values $after
    Assert-That ($null -ne $active -and $active.PSObject.Properties['Exact']) "active profile detected: $($active.Name) (exact=$($active.Exact))"
    $capture = Get-BladeCapture
    if ($NoHardware) {
        Assert-That (
            $capture.raw.Contains('cpuBoost') -and $capture.raw.Contains('coolingPolicy')
        ) 'the capture holds CPU boost and cooling policy AC/DC pairs'
    }
    else {
        Assert-That (
            $capture.raw.Contains('cpuBoost') -and $capture.raw.Contains('coolingPolicy') -and
            $capture.values.Contains('windowsPowerMode')
        ) 'the capture holds values and AC/DC pairs'
    }
    $unnamed = @($capture.values.Values | Where-Object { "$_" -match '^unknown:' })
    Assert-That ($unnamed.Count -eq 0) 'the capture never holds an unnamed (unknown:) value'
    $roundTrip = ($capture | ConvertTo-Json -Depth 10 | ConvertFrom-Json -AsHashtable)
    $restore = @(Restore-BladeCapture -Capture $roundTrip -Simulate)
    $bad = @($restore | Where-Object { $_.Status -notin 'sim', 'skip' })
    $restoreText = "restoring a capture (after JSON) in simulation: $($restore.Count) steps without failures"
    if ($NoHardware) {
        Assert-That ($restore.Count -ge 1 -and $bad.Count -eq 0) $restoreText
    }
    else {
        Assert-That ($restore.Count -ge 10 -and $bad.Count -eq 0) $restoreText
    }
    $none = @(Restore-BladeOriginal -Simulate)
    Assert-That ($none.Count -eq 1 -and $none[0].Status -eq 'info') 'restoring with no saved original reports, does not fail'

    # A control with OnlyWhen is only captured while the control it names holds the value.
    $script:TestModeValue = 'other'
    Register-BladeControl @{
        Id = 'testMode'; Label = 'Mode'; Group = 'test'; Kind = 'choice'
        Choices = @(@{ Value = 'custom'; Label = 'Custom' }, @{ Value = 'other'; Label = 'Other' })
        Get = { $script:TestModeValue }
        Set = { param($Value) $script:TestModeValue = $Value }
    }
    Register-BladeControl @{
        Id = 'testLevel'; Label = 'Level'; Group = 'test'; Kind = 'choice'
        OnlyWhen = @{ Control = 'testMode'; Value = 'custom' }
        Choices = @(@{ Value = 'low'; Label = 'Low' }, @{ Value = 'high'; Label = 'High' })
        Get = { 'low' }
        Set = { param($Value) }
    }
    $capture = Get-BladeCapture
    Assert-That ($capture.values.Contains('testMode') -and -not $capture.values.Contains('testLevel')) 'OnlyWhen not satisfied: the dependent control is not captured'
    $script:TestModeValue = 'custom'
    $capture = Get-BladeCapture
    Assert-That ($capture.values.Contains('testLevel')) 'OnlyWhen satisfied: the dependent control is captured'

    # An old capture can hold a dependent value whose condition will not hold after the restore.
    $oldCapture = @{ values = [ordered]@{ testMode = 'other'; testLevel = 'high' }; raw = @{} }
    $restored = @(Restore-BladeCapture -Capture $oldCapture)
    $modeResult = $restored | Where-Object Id -eq 'testMode'
    $levelResult = $restored | Where-Object Id -eq 'testLevel'
    Assert-That ($modeResult.Status -eq 'ok' -and $script:TestModeValue -eq 'other') 'restore: the control the condition names is restored'
    Assert-That ($levelResult.Status -eq 'skip' -and $levelResult.Detail -match 'No se restaura' -and $levelResult.Detail -match 'Mode') "restore skips a value whose OnlyWhen no longer holds ($($levelResult.Detail))"
    $currentOther = @(Restore-BladeCapture -Capture @{ values = [ordered]@{ testMode = 'custom'; testLevel = 'high' }; raw = @{} } -Simulate)
    Assert-That (($currentOther | Where-Object Id -eq 'testLevel').Status -eq 'sim') 'simulated restore judges the condition on the captured value'
    $script:BladeControls.Remove('testLevel')
    $script:BladeControls.Remove('testMode')

    Write-Section 'Profile verification (dummy controls, throwaway profile)'
    $script:ChkMode = 'other'
    $script:ChkLevel = 'low'
    $script:ChkValue = 'b'
    $checkChoices = { param($one, $two) @(@{ Value = $one; Label = $one.ToUpper() }, @{ Value = $two; Label = $two.ToUpper() }) }
    Register-BladeControl @{
        Id = 'testChkMode'; Label = 'Chk mode'; Group = 'test'; Kind = 'choice'
        Choices = (& $checkChoices 'custom' 'other'); Get = { $script:ChkMode }; Set = { param($Value) }
    }
    Register-BladeControl @{
        Id = 'testChkLevel'; Label = 'Chk level'; Group = 'test'; Kind = 'choice'
        OnlyWhen = @{ Control = 'testChkMode'; Value = 'custom' }
        Choices = (& $checkChoices 'high' 'low'); Get = { $script:ChkLevel }; Set = { param($Value) }
    }
    Register-BladeControl @{
        Id = 'testChkValue'; Label = 'Chk value'; Group = 'test'; Kind = 'choice'
        Choices = (& $checkChoices 'a' 'b'); Get = { $script:ChkValue }; Set = { param($Value) }
    }
    Register-BladeControl @{
        Id = 'testChkGone'; Label = 'Chk gone'; Group = 'test'; Kind = 'choice'
        Choices = (& $checkChoices 'a' 'b'); Test = { 'sin hardware' }; Get = { 'a' }; Set = { param($Value) }
    }
    Register-BladeControl @{
        Id = 'testChkBlind'; Label = 'Chk blind'; Group = 'test'; Kind = 'choice'
        Choices = (& $checkChoices 'a' 'b'); Get = { $null }; Set = { param($Value) }
    }
    $checkProfile = [ordered]@{
        name = 'Chk'
        settings = [ordered]@{
            testChkMode = 'custom'; testChkLevel = 'high'; testChkValue = 'b'; testChkGone = 'a'
            testChkBlind = 'a'; testChkNoSuch = 'x'; testChkSkipped = $null
        }
    }
    (Get-BladeConfig)['profiles']['testCheck'] = $checkProfile
    $state = Get-BladeState
    $state['lastProfile'] = $null
    $none = @(Get-BladeProfileCheck)
    Assert-That ($none.Count -eq 1 -and $none[0].Status -eq 'info') 'with no profile applied the check says so (info)'
    Assert-Throws { Get-BladeProfileCheck -Id 'noexiste' } 'checking an unknown profile throws'
    $dummyBefore = "$script:ChkMode|$script:ChkLevel|$script:ChkValue"
    $results = @(Get-BladeProfileCheck -Id testCheck)
    $byId = @{}
    foreach ($result in $results) { $byId[$result.Id] = $result }
    $order = ($results | ForEach-Object Id) -join ','
    Assert-That ($order -eq 'testChkMode,testChkLevel,testChkValue,testChkGone,testChkBlind,testChkNoSuch') "one result per setting in application order, nulls left out ($order)"
    Assert-That ($byId['testChkMode'].Status -eq 'fail' -and $byId['testChkMode'].Detail -eq 'Esperado CUSTOM · el equipo tiene OTHER') "a mismatch fails with expected and actual ($($byId['testChkMode'].Detail))"
    Assert-That ($byId['testChkLevel'].Status -eq 'skip' -and $byId['testChkLevel'].Detail -match 'No aplica ahora: solo actúa con «Chk mode»') "a control whose condition does not hold is skipped ($($byId['testChkLevel'].Detail))"
    Assert-That ($byId['testChkValue'].Status -eq 'ok' -and $byId['testChkValue'].Detail -eq 'B') "a match is ok with the current text ($($byId['testChkValue'].Detail))"
    Assert-That ($byId['testChkGone'].Status -eq 'skip' -and $byId['testChkGone'].Detail -match 'sin hardware') 'an unavailable control is skipped with its reason'
    Assert-That ($byId['testChkBlind'].Status -eq 'fail' -and $byId['testChkBlind'].Detail -match 'No se pudo leer') 'a control that cannot be read fails'
    Assert-That ($byId['testChkNoSuch'].Status -eq 'skip') 'an unknown setting is skipped'
    Assert-That ($dummyBefore -eq "$script:ChkMode|$script:ChkLevel|$script:ChkValue" -and -not (Get-BladeState)['lastProfile']) 'the check changes nothing'
    $script:ChkMode = 'custom'
    $results = @(Get-BladeProfileCheck -Id testCheck)
    $level = $results | Where-Object Id -eq 'testChkLevel'
    Assert-That (($results | Where-Object Id -eq 'testChkMode').Status -eq 'ok' -and $level.Status -eq 'fail' -and $level.Detail -eq 'Esperado HIGH · el equipo tiene LOW') 'once the condition holds the dependent control is judged'
    $script:ChkLevel = 'high'
    Assert-That ((@(Get-BladeProfileCheck -Id testCheck) | Where-Object Id -eq 'testChkLevel').Status -eq 'ok') 'the dependent control passes when it matches'
    $state['lastProfile'] = 'testCheck'
    Assert-That (@(Get-BladeProfileCheck).Count -eq $results.Count) 'with no id the last applied profile is checked'
    $state['lastProfile'] = 'ya-no-existe'
    Assert-That (@(Get-BladeProfileCheck)[0].Status -eq 'info') 'a last profile that no longer exists is reported as no profile'
    $state['lastProfile'] = $null
    (Get-BladeConfig)['profiles'].Remove('testCheck')
    foreach ($id in 'testChkMode', 'testChkLevel', 'testChkValue', 'testChkGone', 'testChkBlind') { $script:BladeControls.Remove($id) }

    Write-Section 'EC reply matching (pure)'
    $makeReply = {
        param([int]$Class, [int]$Command, [int]$Zone)
        $reply = [byte[]]::new(91)
        $reply[1] = $script:BladeEcTransaction
        $reply[6] = $Class
        $reply[7] = $Command
        $reply[9] = $Zone
        , $reply
    }
    $zoneOne = & $makeReply 0x0D 0x82 1
    Assert-That (Test-BladeEcReply -Reply $zoneOne -Class 0x0D -Command 0x82 -Data ([byte[]](0, 1, 0, 0))) 'a read reply that echoes the asked zone is accepted'
    Assert-That (-not (Test-BladeEcReply -Reply $zoneOne -Class 0x0D -Command 0x82 -Data ([byte[]](0, 2, 0, 0)))) 'a read reply for the other zone is refused'
    $otherZone = Test-BladeEcReply -Reply $zoneOne -Class 0x0D -Command 0x82 -Data ([byte[]](0, 2, 0, 0)) -AnyCommandId
    Assert-That (-not $otherZone) 'the zone echo is also required when the command id is not matched'
    $writeReply = & $makeReply 0x0D 0x02 1
    Assert-That (Test-BladeEcReply -Reply $writeReply -Class 0x0D -Command 0x02 -Data ([byte[]](1, 2, 0, 0))) 'a write reply is not required to echo the zone'
    $maxFanReply = & $makeReply 0x07 0x8F 0
    Assert-That (Test-BladeEcReply -Reply $maxFanReply -Class 0x07 -Command 0x8F -Data ([byte[]](0))) 'a read with a single argument byte has nothing to echo'
    Assert-That (-not (Test-BladeEcReply -Reply $zoneOne -Class 0x0D -Command 0x81 -Data ([byte[]](0, 1, 0)))) 'a reply to another command id is refused'
    $foreign = & $makeReply 0x0D 0x82 1
    $foreign[1] = 0x20
    Assert-That (-not (Test-BladeEcReply -Reply $foreign -Class 0x0D -Command 0x82 -Data ([byte[]](0, 1, 0, 0)))) 'a reply with another transaction id is refused'

    Write-Section 'Restore verification (dummy control with Backup/Restore)'
    $script:RawPair = @{ ac = 1; dc = 2 }
    $script:RawRestoreWorks = $false
    Register-BladeControl @{
        Id = 'testRaw'; Label = 'Raw pair'; Group = 'test'; Kind = 'choice'
        Choices = @(@{ Value = 'a'; Label = 'A' }, @{ Value = 'b'; Label = 'B' })
        Get = { 'a' }
        Set = { param($Value) }
        Backup = { @{ ac = $script:RawPair.ac; dc = $script:RawPair.dc } }
        Restore = {
            param($Backup)
            if ($script:RawRestoreWorks) { $script:RawPair = @{ ac = $Backup['ac']; dc = $Backup['dc'] } }
        }
    }
    $saved = @{ values = @{}; raw = @{ testRaw = @{ ac = 7; dc = 9 } } }
    $r = @(Restore-BladeCapture -Capture $saved)
    Assert-That ($r.Count -eq 1 -and $r[0].Status -eq 'fail' -and $r[0].Detail -match 'Se pidió' -and $r[0].Detail -match 'informa') "a Restore that changes nothing → fail ($($r[0].Detail))"
    $script:RawRestoreWorks = $true
    $r = @(Restore-BladeCapture -Capture $saved)
    Assert-That ($r.Count -eq 1 -and $r[0].Status -eq 'ok' -and $script:RawPair.ac -eq 7 -and $script:RawPair.dc -eq 9) "a Restore that takes effect → ok ($($r[0].Detail))"
    $script:RawPair = @{ ac = 1; dc = 2 }
    $r = @(Restore-BladeCapture -Capture $saved -Simulate)
    Assert-That ($r[0].Status -eq 'sim' -and $script:RawPair.ac -eq 1) 'simulated restore does not write'
    $script:BladeControls.Remove('testRaw')

    Write-Section 'Snapshot and telemetry'
    $watch.Restart(); $snapshot = Get-BladeSnapshot; $fullMs = $watch.ElapsedMilliseconds
    $watch.Restart(); $light = Get-BladeSnapshot -Light; $lightMs = $watch.ElapsedMilliseconds
    Write-Host "  full snapshot: $fullMs ms · light: $lightMs ms"
    Write-Host "  $($snapshot.Machine.Summary)"
    Write-Host "  $(Format-BladeTelemetry $snapshot)"
    if ($NoHardware) {
        Assert-That (
            -not [string]::IsNullOrWhiteSpace($snapshot.Machine.Summary)
        ) 'the snapshot describes the machine'
    }
    else {
        Assert-That ($snapshot.Machine.Summary -match 'Blade') 'the snapshot describes the machine'
    }
    Assert-That ($snapshot.Values.Count -eq $registered.Count -and $snapshot.Text.Count -eq $registered.Count) 'the snapshot carries every control'
    if ($NoHardware) {
        Assert-That (
            $null -ne $snapshot.Power -and $snapshot.Power.PSObject.Properties['OnBattery']
        ) 'the snapshot reports power status'
    }
    else {
        Assert-That (
            $null -ne $snapshot.Power.Percent -and $null -ne $snapshot.Power.RateWatts
        ) "power: $($snapshot.Power.Percent) %, $($snapshot.Power.RateWatts) W"
        Assert-That (
            $snapshot.Gpu -and $snapshot.Gpu.TemperatureC -gt 0
        ) "GPU: $($snapshot.Gpu.TemperatureC) °C"
    }
    if (-not $NoHardware -or $snapshot.Gpu) {
        $gpu = $snapshot.Gpu
        $isWhole = (
            $gpu.TemperatureC -eq [math]::Round($gpu.TemperatureC) -and
            $gpu.PowerWatts -eq [math]::Round($gpu.PowerWatts)
        )
        $gpuReading = "$($gpu.TemperatureC) °C, $($gpu.PowerWatts) W"
        Assert-That $isWhole "GPU temperature and power are whole numbers ($gpuReading)"
        $gpuText = @((Format-BladeTelemetry $snapshot) -split ' · ' | Where-Object { $_ -like 'GPU*' })
        Assert-That (
            $gpuText.Count -eq 1 -and $gpuText[0] -notmatch '\.'
        ) "the telemetry text shows the GPU without decimals ($($gpuText -join ''))"
    }
    else {
        Assert-That ($null -eq $light.Gpu) 'both snapshots omit unavailable GPU telemetry'
        Assert-That ((Format-BladeTelemetry $snapshot) -is [string]) 'telemetry formats without a GPU'
    }
    if (-not $NoHardware) {
        Assert-That (
            $snapshot.FanRpm -and @($snapshot.FanRpm).Count -eq 2
        ) "fans: $($snapshot.FanRpm -join ' / ') rpm"
    }
    if (-not $NoHardware -or $snapshot.Gpu) {
        Assert-That (
            $null -eq $light.Values -and $null -ne $light.Gpu
        ) 'the light snapshot skips the controls'
    }
    else {
        Assert-That ($null -eq $light.Values) 'the light snapshot skips the controls'
    }
    Assert-That ($fullMs -lt 5000) 'the full snapshot takes under 5 s'
    $report = Get-BladeBatteryReport
    if ($NoHardware) {
        Assert-That (
            $null -eq $report -or $report.DesignWh -gt 0
        ) 'the battery report is absent or has valid capacity'
    }
    else {
        Assert-That (
            $report -and $report.DesignWh -gt 0 -and $report.HealthPercent -gt 0
        ) "battery report: $($report.FullWh) of $($report.DesignWh) Wh ($($report.HealthPercent) %)"
    }
    foreach ($process in @(Get-BladeGpuProcess)) {
        Assert-That ($null -ne $process.PSObject.Properties['RamMb'] -and $process.Id -gt 0) "GPU process '$($process.Name)' reports Id and RamMb"
    }

    Write-Section 'NVAPI error mapping'
    $check = [Blade.Native.Nvidia].GetMethod('Check', [Reflection.BindingFlags]'NonPublic,Static')
    $privilegeMessage = try { $check.Invoke($null, @(-137, 'DRS_SaveSettings')); '' } catch { $_.Exception.InnerException.Message }
    Assert-That ($privilegeMessage -match 'administrador') "NVAPI -137 says administrator rights are needed ($privilegeMessage)"
    $otherMessage = try { $check.Invoke($null, @(-5, 'DRS_SaveSettings')); '' } catch { $_.Exception.InnerException.Message }
    Assert-That ($otherMessage -match '-5') "other NVAPI errors keep their code ($otherMessage)"

    Write-Section 'Diagnostics'
    $diagnostic = @(Get-BladeDiagnostic)
    foreach ($check in $diagnostic) { Write-Host ("  [{0,-4}] {1,-30} {2}" -f $check.Status, $check.Label, $check.Detail) }
    Assert-That (@($diagnostic | Where-Object Status -eq 'fail').Count -eq 0) 'the diagnostics find no failures'
    $gpuCheck = @($diagnostic | Where-Object Label -eq 'Telemetría GPU')
    Assert-That ($gpuCheck.Count -eq 1 -and $gpuCheck[0].Detail -notmatch '\d\.\d') "the GPU diagnostic shows whole numbers ($($gpuCheck.Detail))"

    Write-Section 'Automatic switching (configuration only)'
    $auto = Get-BladeAuto
    Assert-That (-not $auto.Enabled) 'the automatic switch is off until it is enabled'
    Assert-That ($auto.OnAC -eq 'medio' -and $auto.OnBattery -eq 'eco') "default automatic configuration ($($auto.OnAC)/$($auto.OnBattery))"

    $env:BLADE_SIMULATE = '1'
    try {
        $r = Set-BladeAutoProfile -OnAC ultra
        Assert-That ($r.Status -eq 'sim' -and (Get-BladeConfig)['auto']['onAC'] -eq 'medio') "Set-BladeAutoProfile in simulation saves nothing ($($r.Detail))"
    }
    finally { $env:BLADE_SIMULATE = $null }
    $r = Set-BladeAutoProfile -OnAC ultra
    $onDisk = Read-BladeJsonFile -Path (Get-BladeConfigPath)
    Assert-That ($r.Status -eq 'ok' -and $r.Detail -match 'Ultra rendimiento') "Set-BladeAutoProfile saves the AC profile ($($r.Detail))"
    Assert-That ($onDisk['auto']['onAC'] -eq 'ultra' -and $onDisk['auto']['onBattery'] -eq 'eco') 'the config file has the new AC profile and keeps the battery one'
    Assert-That ((Get-BladeAuto).OnAC -eq 'ultra') 'Get-BladeAuto reads the saved profile'
    $r = Set-BladeAutoProfile -OnAC noexiste
    Assert-That ($r.Status -eq 'fail' -and (Get-BladeConfig)['auto']['onAC'] -eq 'ultra') "an unknown profile is a failure and changes nothing ($($r.Detail))"
    $r = Set-BladeAutoProfile -OnAC medio -OnBattery eco
    Assert-That ($r.Status -eq 'ok' -and (Get-BladeAuto).OnAC -eq 'medio') 'the automatic profiles are put back'

    Write-Section 'Damaged data files'
    Use-TestData 'broken'
    Set-Content -LiteralPath (Join-Path $env:BLADE_HOME 'config.json') -Value '{ "profiles": { rota' -Encoding utf8
    $config = Get-BladeConfig
    Assert-That ($config['profiles'].Contains('ultra') -and (Get-BladeConfigError)) 'a broken config.json does not bring blade down: defaults are used and the user is told'
    Assert-That (Test-Path (Join-Path $env:BLADE_HOME 'config.json.invalido')) 'the broken config.json is kept as a copy'
    $brokenState = '{ "original": { rota'
    Set-Content -LiteralPath (Join-Path $env:BLADE_HOME 'state.json') -Value $brokenState -Encoding utf8
    $state = Get-BladeState
    $stateCopy = Join-Path $env:BLADE_HOME 'state.json.invalido'
    Assert-That ($null -eq $state['original'] -and $null -eq $state['lastProfile']) 'an unreadable state.json starts from an empty state'
    Assert-That ((Test-Path $stateCopy) -and (Get-Content -LiteralPath $stateCopy -Raw).Trim() -eq $brokenState) 'the unreadable state.json is kept as a copy'
    Use-TestData 'partial'
    $partialJson = '{ "profiles": { "eco": { "settings": { "brightness": 30 } }, "cine": { "name": "Cine", "settings": { "refreshRate": "min", "fan": "auto" } } } }'
    Set-Content -LiteralPath (Join-Path $env:BLADE_HOME 'config.json') -Value $partialJson -Encoding utf8
    $config = Get-BladeConfig
    Assert-That ($config['profiles']['eco']['settings']['brightness'] -eq 30 -and $config['profiles']['eco']['settings']['cpuBoost'] -eq 'disabled') 'a partial config.json is merged over the defaults'
    Assert-That ((Get-BladeProfile -Id cine).Name -eq 'Cine' -and @(Invoke-BladeProfile -Id cine -Simulate).Count -eq 2) 'custom profiles can be added'

    Write-Section 'Configuration v2 (config.json holds only the overrides)'
    Use-TestData 'v2-overrides'
    $overridesJson = '{ "profiles": { "eco": { "settings": { "brightness": 30, "refreshRate": null } }, "daily": null } }'
    $overridesPath = Join-Path $env:BLADE_HOME 'config.json'
    Set-Content -LiteralPath $overridesPath -Value $overridesJson -Encoding utf8
    $config = Get-BladeConfig
    $effectiveIds = @(Get-BladeProfile | ForEach-Object Id)
    Assert-That ($effectiveIds -notcontains 'daily' -and $effectiveIds.Count -eq 6) 'a profile set to null in config.json is removed from the effective configuration'
    Assert-That ((Get-BladeProfile -Id gaming).Settings['razerCpuLevel'] -eq 'high') 'a profile the file does not mention keeps its built-in settings'
    $ecoSettings = (Get-BladeProfile -Id eco).Settings
    Assert-That ($ecoSettings['brightness'] -eq 30 -and $ecoSettings['cpuBoost'] -eq 'disabled') 'a setting in the file overrides the default and the rest stays'
    Assert-That ($ecoSettings.Contains('refreshRate') -and $null -eq $ecoSettings['refreshRate']) 'a setting set to null stays null in the profile'
    Assert-That (@(Get-BladeProfileSummary -Id eco | Where-Object Id -eq 'refreshRate').Count -eq 0) 'a null setting is not part of what the profile does'
    Assert-That ((Get-Content -LiteralPath $overridesPath -Raw).Trim() -eq $overridesJson) 'reading never rewrites the user file'
    $r = Set-BladeAutoProfile -OnAC gaming
    $saved = Read-BladeJsonFile -Path $overridesPath
    Assert-That ($r.Status -eq 'ok' -and $saved['auto']['onAC'] -eq 'gaming' -and $saved['profiles'].Contains('daily') -and $saved['profiles']['eco']['settings']['brightness'] -eq 30) 'saving the automatic profiles keeps the overrides'
    Assert-That (-not $saved['profiles'].Contains('gaming') -and -not $saved.Contains('razer')) 'saving writes overrides only, never the built-in profiles'

    Use-TestData 'v2-reference'
    $null = Get-BladeConfig
    $referencePath = Get-BladeDefaultsPath
    $stale = Read-BladeJsonFile -Path $referencePath
    $stale['bladeVersion'] = '0.0.1'
    $stale['profiles'].Remove('meeting')
    Write-BladeJsonFile -Path $referencePath -Data $stale
    $script:BladeConfig = $null
    $null = Get-BladeConfig
    $regenerated = Read-BladeJsonFile -Path $referencePath
    Assert-That ($regenerated['bladeVersion'] -eq $script:BladeVersion -and $regenerated['profiles'].Contains('meeting')) 'config.defaults.json is regenerated when the program version changes'
    $regenerated['marker'] = 'kept'
    Write-BladeJsonFile -Path $referencePath -Data $regenerated
    $script:BladeConfig = $null
    $null = Get-BladeConfig
    Assert-That ((Read-BladeJsonFile -Path $referencePath)['marker'] -eq 'kept') 'config.defaults.json is left alone while the version is the same'
    Remove-Item -LiteralPath $referencePath
    $script:BladeConfig = $null
    $null = Get-BladeConfig
    Assert-That (Test-Path -LiteralPath $referencePath) 'config.defaults.json is recreated when it is missing'

    Use-TestData 'v2-migration'
    $v1Json = '{ "version": 1, "profiles": { "eco": { "name": "Eco viejo", "settings": { "brightness": 77 } } } }'
    $v1Path = Join-Path $env:BLADE_HOME 'config.json'
    Set-Content -LiteralPath $v1Path -Value $v1Json -Encoding utf8
    $config = Get-BladeConfig
    $movedPath = Join-Path $env:BLADE_HOME 'config.v1.json'
    Assert-That ((Test-Path -LiteralPath $movedPath) -and (Get-Content -LiteralPath $movedPath -Raw) -match 'Eco viejo') 'a version 1 config.json is moved to config.v1.json'
    $fresh = Read-BladeJsonFile -Path $v1Path
    Assert-That ($fresh['version'] -eq 2 -and $fresh['profiles'].Count -eq 0) 'a fresh minimal config.json replaces the version 1 file'
    Assert-That ((Get-BladeProfile -Id eco).Name -eq 'Ultra ahorro' -and (Get-BladeProfile -Id eco).Settings['brightness'] -eq 50) 'the version 1 values are not carried over'
    Assert-That ((Get-BladeConfigError) -match 'config\.v1\.json') 'the migration is surfaced through the config notice'
    # A later process (for example the scheduled headless run did the migration) still has the notice.
    $script:BladeConfig = $null
    $script:BladeConfigError = $null
    $script:BladeState = $null
    Assert-That ((Get-BladeConfigError) -match 'config\.v1\.json') 'the migration notice survives in state.json until somebody has seen it'
    $shown = @(Get-BladeDiagnostic | Where-Object { $_.Label -eq 'Configuración' -and $_.Detail -match 'config\.v1\.json' })
    Assert-That ($shown.Count -eq 1 -and $shown[0].Status -eq 'warn') 'the diagnostic shows the migration notice'
    $script:BladeState = $null
    Assert-That ($null -eq (Get-BladeConfigError) -and (Test-Path -LiteralPath $movedPath)) 'the diagnostic shows the notice once and keeps config.v1.json'

    Write-Section 'Guardian: scheduled task definition (text only, nothing is registered)'
    $taskBefore = Test-BladeTaskRegistered -Name $script:BladeTaskName
    [xml]$taskXml = New-BladeGuardianTaskXml -PwshPath 'C:\Program Files\PowerShell\7\pwsh.exe' `
        -ScriptPath 'C:\Users\me & you\blade.ps1' -UserId 'PC\me' -IntervalMinutes 7
    $taskNode = $taskXml.Task
    $eventTriggers = @($taskNode.Triggers.EventTrigger)
    Assert-That ($eventTriggers.Count -eq 2 -and @($eventTriggers | Where-Object { $_.Delay -eq 'PT8S' }).Count -eq 2) 'the power-source and resume triggers wait 8 seconds'
    Assert-That ($eventTriggers[0].Subscription -match 'Microsoft-Windows-Kernel-Power' -and $eventTriggers[0].Subscription -match 'EventID=105') 'the first trigger is Kernel-Power 105 (power source)'
    Assert-That ($eventTriggers[1].Subscription -match 'Power-Troubleshooter' -and $eventTriggers[1].Subscription -match 'EventID=1\b') 'the second trigger is Power-Troubleshooter 1 (resume)'
    Assert-That ($taskNode.Triggers.SessionStateChangeTrigger.StateChange -eq 'SessionUnlock') 'the task also runs when the session is unlocked'
    Assert-That ($null -ne $taskNode.Triggers.LogonTrigger) 'the task has a logon trigger by default'
    Assert-That ($taskNode.Triggers.TimeTrigger.Repetition.Interval -eq 'PT7M') 'the repetition interval comes from the argument'
    Assert-That ($taskNode.Settings.DisallowStartIfOnBatteries -eq 'false' -and $taskNode.Settings.StopIfGoingOnBatteries -eq 'false') 'the task runs on battery and is not stopped when unplugged'
    Assert-That ($taskNode.Settings.MultipleInstancesPolicy -eq 'IgnoreNew' -and $taskNode.Settings.ExecutionTimeLimit -eq 'PT2M') 'one instance at a time, 2-minute limit'
    Assert-That ($taskNode.Principals.Principal.LogonType -eq 'InteractiveToken' -and $taskNode.Principals.Principal.RunLevel -eq 'LeastPrivilege') 'the task runs as the user without elevation'
    $exec = $taskNode.Actions.Exec
    Assert-That ($exec.Command -eq 'conhost.exe' -and $exec.Arguments -match '--headless' -and $exec.Arguments -match '-guardian-run$') 'the action is the headless blade -guardian-run'
    Assert-That ($exec.Arguments -match 'me & you\\blade\.ps1') 'special characters in the script path survive the XML escaping'
    [xml]$noLogon = New-BladeGuardianTaskXml -PwshPath 'pwsh.exe' -ScriptPath 'blade.ps1' -UserId 'PC\me' -NoLogonTrigger
    Assert-That (@($noLogon.Task.Triggers.ChildNodes | Where-Object LocalName -eq 'LogonTrigger').Count -eq 0 -and $null -ne $noLogon.Task.Triggers.TimeTrigger) 'the fallback definition has no logon trigger'
    Use-TestData 'guardian-interval'
    Assert-That ((Get-BladeGuardianInterval) -eq 5) 'the guardian interval defaults to 5 minutes'
    Set-BladeConfigOverride -Section 'guardian' -Values ([ordered]@{ intervalMinutes = 9 })
    Assert-That ((Get-BladeGuardianInterval) -eq 9) 'the guardian interval is read from the configuration'
    Set-BladeConfigOverride -Section 'guardian' -Values ([ordered]@{ intervalMinutes = 1 })
    Assert-That ((Get-BladeGuardianInterval) -eq 2) 'the guardian interval has a minimum of 2 minutes'
    Set-BladeConfigOverride -Section 'guardian' -Values ([ordered]@{ intervalMinutes = 'x' })
    Assert-That ((Get-BladeGuardianInterval) -eq 5) 'an invalid guardian interval falls back to 5 minutes'

    # Task Scheduler itself parses and validates the definition when XmlText is assigned; nothing is
    # registered because RegisterTaskDefinition is never called.
    Set-BladeConfigOverride -Section 'guardian' -Values ([ordered]@{ intervalMinutes = 9 })
    $service = New-Object -ComObject Schedule.Service
    $service.Connect()
    $triggerTypes = @{ Event = 0; Time = 1; Logon = 9; SessionState = 11 }
    foreach ($withLogon in $true, $false) {
        $xmlText = New-BladeGuardianTaskXml -PwshPath 'C:\Program Files\PowerShell\7\pwsh.exe' `
            -ScriptPath 'C:\blade\blade.ps1' -UserId ([Security.Principal.WindowsIdentity]::GetCurrent().Name) `
            -IntervalMinutes (Get-BladeGuardianInterval) -NoLogonTrigger:(-not $withLogon)
        $definition = $service.NewTask(0)
        $definition.XmlText = $xmlText
        $count = $definition.Triggers.Count
        $kinds = foreach ($index in 1..$count) { $definition.Triggers.Item($index).Type }
        $events = @($kinds | Where-Object { $_ -eq $triggerTypes.Event })
        $variant = if ($withLogon) { 'with the logon trigger' } else { 'without the logon trigger' }
        $expectedCount = if ($withLogon) { 5 } else { 4 }
        Assert-That ($count -eq $expectedCount -and $events.Count -eq 2) "Task Scheduler accepts the definition $variant ($count triggers)"
        $delays = foreach ($index in 1..$count) {
            $trigger = $definition.Triggers.Item($index)
            if ($trigger.Type -eq $triggerTypes.Event) { $trigger.Delay }
        }
        Assert-That (@($delays | Where-Object { $_ -eq 'PT8S' }).Count -eq 2) "Task Scheduler reads both event delays as PT8S ($variant)"
        $timeTrigger = foreach ($index in 1..$count) {
            if ($definition.Triggers.Item($index).Type -eq $triggerTypes.Time) { $definition.Triggers.Item($index) }
        }
        Assert-That ($timeTrigger.Repetition.Interval -eq 'PT9M') "the repetition interval taken from the configuration survives validation ($variant)"
        $settings = $definition.Settings
        Assert-That (-not $settings.DisallowStartIfOnBatteries -and -not $settings.StopIfGoingOnBatteries -and $settings.MultipleInstances -eq 2 -and $settings.ExecutionTimeLimit -eq 'PT2M') "Task Scheduler reads the battery flags, IgnoreNew and the 2-minute limit ($variant)"
    }
    Assert-That ((Test-BladeTaskRegistered -Name $script:BladeTaskName) -eq $taskBefore) 'validating the XML registered nothing'
    Assert-That (-not (Test-BladeControlGuarded -Id brightness) -and -not (Test-BladeControlGuarded -Id chargeLimit) -and (Test-BladeControlGuarded -Id fan)) 'brightness and the charge limit are not guarded; the rest is'

    Write-Section 'Guardian: runs against dummy controls (the task sync is faked)'
    $realSync = (Get-Command Sync-BladeGuardianTask -CommandType Function).ScriptBlock
    try {
        $script:SyncCalls = [System.Collections.Generic.List[bool]]::new()
        function Sync-BladeGuardianTask {
            param([bool]$Wanted)
            $script:SyncCalls.Add($Wanted)
        }
        Assert-That ((Get-Command Sync-BladeGuardianTask -CommandType Function).ScriptBlock.ToString() -ne $realSync.ToString()) 'the task sync is faked: the suite cannot reach Task Scheduler'

        $script:GuardValues = @{ testGA = 'a'; testGB = 'a'; testGC = 'a'; testGLevel = 'low' }
        $script:GuardMode = 'other'
        $guardChoices = @(@{ Value = 'a'; Label = 'A' }, @{ Value = 'b'; Label = 'B' }, @{ Value = 'c'; Label = 'C' })
        Register-BladeControl @{
            Id = 'testGA'; Label = 'Guard A'; Group = 'test'; Kind = 'choice'; Choices = $guardChoices
            Get = { $script:GuardValues['testGA'] }; Set = { param($Value) $script:GuardValues['testGA'] = $Value }
        }
        Register-BladeControl @{
            Id = 'testGB'; Label = 'Guard B'; Group = 'test'; Kind = 'choice'; Choices = $guardChoices; Guard = $false
            Get = { $script:GuardValues['testGB'] }; Set = { param($Value) $script:GuardValues['testGB'] = $Value }
        }
        Register-BladeControl @{
            Id = 'testGC'; Label = 'Guard C'; Group = 'test'; Kind = 'choice'; Choices = $guardChoices
            Test = { 'sin hardware' }
            Get = { $script:GuardValues['testGC'] }; Set = { param($Value) $script:GuardValues['testGC'] = $Value }
        }
        Register-BladeControl @{
            Id = 'testGMode'; Label = 'Guard mode'; Group = 'test'; Kind = 'choice'
            Choices = @(@{ Value = 'custom'; Label = 'Custom' }, @{ Value = 'other'; Label = 'Other' })
            Get = { $script:GuardMode }; Set = { param($Value) $script:GuardMode = $Value }
        }
        Register-BladeControl @{
            Id = 'testGLevel'; Label = 'Guard level'; Group = 'test'; Kind = 'choice'
            OnlyWhen = @{ Control = 'testGMode'; Value = 'custom' }
            Choices = @(@{ Value = 'low'; Label = 'Low' }, @{ Value = 'high'; Label = 'High' })
            Get = { $script:GuardValues['testGLevel'] }
            Set = { param($Value) $script:GuardValues['testGLevel'] = $Value }
        }
        # The pauses are judged against the real clock when read back, so the test clock starts now.
        $now = Get-Date
        $startTime = $now.AddTicks(-($now.Ticks % [TimeSpan]::TicksPerSecond))
        # Fresh data folder with the guardian switched on and an intent for the dummies.
        function Reset-GuardFixture {
            param([string]$Name, [bool]$Enabled = $true)
            Use-TestData $Name
            $script:GuardValues = @{ testGA = 'a'; testGB = 'a'; testGC = 'a'; testGLevel = 'low' }
            $script:GuardMode = 'other'
            if ($Enabled) { Set-BladeConfigOverride -Section 'guardian' -Values ([ordered]@{ enabled = $true }) }
            Set-BladeIntent -Replace -Values ([ordered]@{ testGA = 'b'; testGB = 'b'; testGC = 'b'; testGLevel = 'high' })
        }

        Reset-GuardFixture 'guard-off' -Enabled $false
        $r = @(Invoke-BladeGuardian -Source ac -Now $startTime)
        Assert-That ($r.Count -eq 1 -and $r[0].Status -eq 'info' -and $r[0].Detail -eq 'Desactivado' -and $script:GuardValues.testGA -eq 'a') 'a disabled guardian does nothing'
        Assert-That (-not (Get-BladeGuardian).Enabled) 'Get-BladeGuardian reports it disabled'

        Reset-GuardFixture 'guard-drift'
        $drift = @(Get-BladeGuardDrift)
        $driftA = $drift | Where-Object Id -eq 'testGA'
        Assert-That ($driftA.Status -eq 'warn' -and $driftA.Before -eq 'a' -and $driftA.After -eq 'b') 'drift: a guarded control that differs is reported (warn, current and wanted)'
        Assert-That (@($drift | Where-Object Id -in 'testGB', 'testGC', 'testGLevel').Count -eq 0) 'drift ignores Guard = false, unavailable controls and controls whose OnlyWhen does not hold'
        Assert-That ($script:GuardValues.testGA -eq 'a') 'reading the drift changes nothing'
        $r = @(Invoke-BladeGuardian -Source ac -Now $startTime)
        $fixed = @($r | Where-Object Id -eq 'testGA')
        Assert-That ($fixed.Count -eq 1 -and $fixed[0].Status -eq 'ok' -and $script:GuardValues.testGA -eq 'b') 'the guardian puts a drifted control back'
        Assert-That ($script:GuardValues.testGB -eq 'a' -and $script:GuardValues.testGC -eq 'a' -and $script:GuardValues.testGLevel -eq 'low') 'a Guard = false control, an unavailable one and a dependent one are left alone'
        $guardian = Get-BladeGuardian
        Assert-That ($guardian.Corrections.Count -eq 1 -and $guardian.Corrections[0].Id -eq 'testGA' -and $guardian.Corrections[0].Reason -eq 'timer' -and $guardian.Corrections[0].To -eq 'B') 'the correction is recorded with its reason and display text'
        Assert-That ($guardian.LastRun -eq $startTime) 'the run time is recorded'
        $script:GuardMode = 'custom'
        $r = @(Invoke-BladeGuardian -Source ac -Now $startTime.AddMinutes(5))
        Assert-That ($script:GuardValues.testGLevel -eq 'high') 'a dependent control is guarded once its condition holds'
        $r = @(Invoke-BladeGuardian -Source ac -Now $startTime.AddMinutes(10))
        Assert-That ($r.Count -eq 1 -and $r[0].Status -eq 'ok' -and $r[0].Detail -match 'en su sitio') 'with nothing drifted the run says everything is in place'

        # Conflict rule: only timer runs count; the third correction inside 30 minutes pauses the control.
        Reset-GuardFixture 'guard-conflict'
        $conflictResults = @()
        foreach ($minute in 0, 5, 10) {
            $script:GuardValues.testGA = 'a'
            $conflictResults = @(Invoke-BladeGuardian -Source ac -Now $startTime.AddMinutes($minute))
        }
        $warning = @($conflictResults | Where-Object { $_.Id -eq 'testGA' -and $_.Status -eq 'warn' })
        Assert-That ($warning.Count -eq 1 -and $warning[0].Detail -match 'una y otra vez') 'three timer corrections in 30 minutes pause the control and say why'
        $script:GuardValues.testGA = 'a'
        $null = Invoke-BladeGuardian -Source ac -Now $startTime.AddMinutes(15)
        Assert-That ($script:GuardValues.testGA -eq 'a' -and (Get-BladeGuardian).Conflicts.Count -eq 1) 'a paused control is not corrected and shows up as a conflict'
        $null = Invoke-BladeGuardian -Source ac -Now $startTime.AddMinutes(10 + 121)
        Assert-That ($script:GuardValues.testGA -eq 'b') 'two hours later the control is guarded again'
        Reset-GuardFixture 'guard-slow'
        foreach ($minute in 0, 20, 40) {
            $script:GuardValues.testGA = 'a'
            $null = Invoke-BladeGuardian -Source ac -Now $startTime.AddMinutes($minute)
        }
        Assert-That ((Get-BladeGuardian).Conflicts.Count -eq 0) 'corrections spread over more than 30 minutes are not a conflict'

        Reset-GuardFixture 'guard-power'
        $source = 'ac'
        $guardState = (Get-BladeState)['guard']
        $guardState['lastSource'] = 'ac'
        foreach ($minute in 0, 1, 2, 3) {
            $script:GuardValues.testGA = 'a'
            $source = if ($source -eq 'ac') { 'battery' } else { 'ac' }
            $null = Invoke-BladeGuardian -Source $source -Now $startTime.AddMinutes($minute)
        }
        $guardian = Get-BladeGuardian
        Assert-That ($guardian.Conflicts.Count -eq 0 -and $guardian.Corrections.Count -eq 4 -and $guardian.Corrections[-1].Reason -eq 'power') 'corrections on power-source changes are the expected answer to Synapse and never a conflict'

        # Automatic switch on a power-source change (the source is injected, Windows is not faked).
        Reset-GuardFixture 'guard-auto'
        $config = Get-BladeConfig
        $config['profiles']['testAutoAC'] = [ordered]@{ name = 'T AC'; settings = [ordered]@{ testGA = 'c' } }
        $config['profiles']['testAutoBat'] = [ordered]@{ name = 'T Bat'; settings = [ordered]@{ testGB = 'c' } }
        Set-BladeConfigOverride -Section 'auto' -Values ([ordered]@{ enabled = $true; onAC = 'testAutoAC'; onBattery = 'testAutoBat' })
        (Get-BladeState)['guard']['lastSource'] = 'battery'
        $script:GuardValues.testGA = 'a'
        $r = @(Invoke-BladeGuardian -Source ac -Now $startTime)
        Assert-That ($script:GuardValues.testGA -eq 'c' -and (Get-BladeState)['lastProfile'] -eq 'testAutoAC') 'a power-source change applies the profile of the new source'
        Assert-That ((Get-BladeIntent).Count -eq 1 -and (Get-BladeIntent)['testGA'] -eq 'c') 'the automatic profile replaces the intent'
        $script:GuardValues.testGA = 'a'
        $null = Invoke-BladeGuardian -Source ac -Now $startTime.AddMinutes(5)
        Assert-That ($script:GuardValues.testGA -eq 'c') 'on a timer run the guardian restores the profile instead of re-applying another'
        (Get-BladeState)['lastProfile'] = 'testManual'
        $null = Invoke-BladeGuardian -Source ac -Now $startTime.AddMinutes(10)
        Assert-That ((Get-BladeState)['lastProfile'] -eq 'testManual') 'a profile chosen by hand is respected until the source changes'
        Set-BladeConfigOverride -Section 'auto' -Values ([ordered]@{ enabled = $false })
        (Get-BladeState)['guard']['lastSource'] = 'battery'
        $null = Invoke-BladeGuardian -Source ac -Now $startTime.AddMinutes(15)
        Assert-That ((Get-BladeState)['lastProfile'] -eq 'testManual') 'with the automatic switch off a source change applies no profile'
        $config['profiles'].Remove('testAutoAC')
        $config['profiles'].Remove('testAutoBat')

        # Pause and resume.
        Reset-GuardFixture 'guard-pause'
        $r = Suspend-BladeGuardian -Minutes 30
        $guardian = Get-BladeGuardian
        Assert-That ($r.Status -eq 'ok' -and $guardian.PausedUntil -gt (Get-Date).AddMinutes(25)) "pausing sets PausedUntil ($($r.Detail))"
        $r = @(Invoke-BladeGuardian -Source ac)
        Assert-That ($r.Count -eq 1 -and $r[0].Status -eq 'info' -and $r[0].Detail -match 'En pausa' -and $script:GuardValues.testGA -eq 'a') 'a paused guardian reports it and changes nothing'
        $r = Resume-BladeGuardian
        Assert-That ($r.Status -eq 'ok' -and $null -eq (Get-BladeGuardian).PausedUntil) 'resuming clears the pause'
        $r = Resume-BladeGuardian
        Assert-That ($r.Status -eq 'skip') 'resuming when not paused is a skip'
        $null = Invoke-BladeGuardian -Source ac
        Assert-That ($script:GuardValues.testGA -eq 'b') 'after resuming the guardian corrects again'
        Assert-Throws { Suspend-BladeGuardian -Minutes 0 } 'a pause of zero minutes is refused'
        Reset-GuardFixture 'guard-pause-off' -Enabled $false
        Assert-That ((Suspend-BladeGuardian).Status -eq 'skip') 'pausing a disabled guardian is a skip'

        Reset-GuardFixture 'guard-state-reload'
        $globalPauseUntil = $startTime.AddMinutes(30)
        $conflictPauseUntil = $startTime.AddHours(2)
        Set-BladeGuardState -Values @{
            pausedUntil = $globalPauseUntil.ToString('s')
            lastRun = $startTime.ToString('s')
            conflicts = @{
                testGA = @{
                    count = 3
                    firstAt = $startTime.ToString('s')
                    pausedUntil = $conflictPauseUntil.ToString('s')
                }
            }
            corrections = @(
                @{ at = $startTime.ToString('s'); id = 'testGA'; from = 'a'; to = 'b'; reason = 'timer' }
            )
        }
        $script:BladeState = $null
        $guardian = Get-BladeGuardian
        Assert-That ($guardian.PausedUntil -eq $globalPauseUntil) 'state reload preserves the guardian pause'
        Assert-That ($guardian.LastRun -eq $startTime) 'state reload preserves the last guardian run'
        Assert-That (
            $guardian.Conflicts.Count -eq 1 -and $guardian.Conflicts[0].Id -eq 'testGA' -and
            $guardian.Conflicts[0].Count -eq 3 -and $guardian.Conflicts[0].PausedUntil -eq $conflictPauseUntil
        ) 'state reload preserves the conflict and its pause'
        Assert-That (
            $guardian.Corrections.Count -eq 1 -and $guardian.Corrections[0].At -eq $startTime
        ) 'state reload preserves the correction timestamp'

        # Enable and disable go through the (faked) task sync and the configuration.
        Reset-GuardFixture 'guard-switch' -Enabled $false
        $script:SyncCalls.Clear()
        $r = Enable-BladeGuardian
        $saved = Read-BladeJsonFile -Path (Get-BladeConfigPath)
        Assert-That ($r.Status -eq 'ok' -and $saved['guardian']['enabled'] -eq $true -and $script:SyncCalls[-1] -eq $true) 'enabling saves the configuration and asks for the task'
        Assert-That ((Get-BladeGuardian).Enabled) 'the guardian reads as enabled'
        $r = Disable-BladeGuardian
        Assert-That ($r.Status -eq 'ok' -and $script:SyncCalls[-1] -eq $false -and -not (Get-BladeGuardian).Enabled) 'disabling removes the task when the automatic switch is off too'
        $null = Enable-BladeAuto
        $null = Enable-BladeGuardian
        $r = Disable-BladeGuardian
        Assert-That ($script:SyncCalls[-1] -eq $true) 'disabling the guardian keeps the task while the automatic switch needs it'
        $r = Disable-BladeAuto
        Assert-That ($r.Status -eq 'ok' -and $script:SyncCalls[-1] -eq $false -and -not (Get-BladeAuto).Enabled) 'switching the automatic switch off with the guardian off removes the task'
        Assert-That ((Disable-BladeAuto).Status -eq 'skip') 'disabling twice is a skip'

        # Simulation writes nothing.
        Reset-GuardFixture 'guard-sim'
        $stateBefore = Get-Content -LiteralPath (Get-BladeStatePath) -Raw
        $callsBefore = $script:SyncCalls.Count
        $env:BLADE_SIMULATE = '1'
        try {
            $r = @(Invoke-BladeGuardian -Source ac -Now $startTime)
            Assert-That ($script:GuardValues.testGA -eq 'a' -and @($r | Where-Object Status -eq 'sim').Count -ge 1) 'a simulated run reports what it would correct and writes nothing'
            $simResults = @(Enable-BladeGuardian), @(Disable-BladeGuardian), @(Suspend-BladeGuardian), @(Resume-BladeGuardian), @(Enable-BladeAuto), @(Disable-BladeAuto)
            $notSim = @($simResults | ForEach-Object { $_ } | Where-Object { $_.Status -notin 'sim', 'skip' })
            Assert-That ($notSim.Count -eq 0 -and $script:SyncCalls.Count -eq $callsBefore) 'in simulation no switch changes anything and no task is touched'
        }
        finally { $env:BLADE_SIMULATE = $null }
        $stateAfter = Get-Content -LiteralPath (Get-BladeStatePath) -Raw
        Assert-That ($stateBefore -eq $stateAfter -and (Get-BladeGuardian).Corrections.Count -eq 0) 'simulation leaves state.json untouched'
        $simConfig = Read-BladeJsonFile -Path (Get-BladeConfigPath)
        Assert-That ($simConfig['guardian']['enabled'] -eq $true -and -not $simConfig.Contains('auto')) 'simulation leaves config.json untouched'
    }
    finally {
        Set-Item -Path 'Function:\Sync-BladeGuardianTask' -Value $realSync
        Remove-Item -Path 'Function:\Reset-GuardFixture' -ErrorAction SilentlyContinue
        foreach ($id in 'testGA', 'testGB', 'testGC', 'testGMode', 'testGLevel') { $script:BladeControls.Remove($id) }
    }
    Assert-That ((Get-Command Sync-BladeGuardianTask -CommandType Function).ScriptBlock.ToString() -eq $realSync.ToString()) 'the real task sync is back after the guardian section'
    Assert-That ((Test-BladeTaskRegistered -Name $script:BladeTaskName) -eq $taskBefore) 'the suite never registered or removed the guardian task'

    Write-Section 'Synapse (fake processes) and the profile notice'
    $realSynapse = (Get-Command Get-BladeSynapseProcess -CommandType Function).ScriptBlock
    try {
        $liveSynapse = Get-BladeSynapse
        Assert-That ($liveSynapse.Running -is [bool] -and $liveSynapse.WindowOpen -is [bool]) "Get-BladeSynapse reads: running=$($liveSynapse.Running), window=$($liveSynapse.WindowOpen)"
        $script:FakeSynapse = @()
        $script:StoppedIds = [System.Collections.Generic.List[int]]::new()
        $script:StopFails = $false
        function Get-BladeSynapseProcess { $script:FakeSynapse }
        function Stop-Process {
            [CmdletBinding()]
            param([int]$Id, [switch]$Force)
            if ($script:StopFails) { throw 'acceso denegado' }
            $script:StoppedIds.Add($Id)
        }
        Assert-That ((Get-Command Stop-Process).CommandType -eq 'Function') 'Stop-Process is faked: no real process can be stopped'
        Assert-That (-not (Get-BladeSynapse).Running) 'no processes: Synapse is not running'
        $r = Stop-BladeSynapse
        Assert-That ($r.Status -eq 'skip' -and $script:StoppedIds.Count -eq 0) 'stopping Synapse when it is not running is a skip'
        $script:FakeSynapse = @([pscustomobject]@{ Id = 2000000001; MainWindowHandle = 0 }, [pscustomobject]@{ Id = 2000000002; MainWindowHandle = 77 })
        $state = Get-BladeSynapse
        Assert-That ($state.Running -and $state.WindowOpen) 'processes with a main window: running and window open'
        $env:BLADE_SIMULATE = '1'
        try { $r = Stop-BladeSynapse }
        finally { $env:BLADE_SIMULATE = $null }
        Assert-That ($r.Status -eq 'sim' -and $script:StoppedIds.Count -eq 0) 'in simulation nothing is stopped'
        $r = Stop-BladeSynapse
        Assert-That ($r.Status -eq 'ok' -and ($script:StoppedIds -join ',') -eq '2000000001,2000000002' -and $r.Detail -match 'próximo inicio de sesión') 'stopping Synapse stops its processes and says until when'
        $script:StopFails = $true
        $r = Stop-BladeSynapse
        Assert-That ($r.Status -eq 'fail' -and $r.Detail -match 'denegado') 'a process that cannot be stopped is a failure with its message'

        Use-TestData 'synapse-notice'
        $notice = Get-BladeSynapseNotice
        Assert-That ($notice.Status -eq 'info' -and $notice.Detail -match 'blade -guardian on') 'with Synapse running and the guardian off a profile warns about it'
        Set-BladeConfigOverride -Section 'guardian' -Values ([ordered]@{ enabled = $true })
        Assert-That ($null -eq (Get-BladeSynapseNotice)) 'with the guardian on there is nothing to warn about'
        Set-BladeConfigOverride -Section 'guardian' -Values ([ordered]@{ enabled = $false })
        $script:FakeSynapse = @()
        Assert-That ($null -eq (Get-BladeSynapseNotice)) 'with Synapse not running there is nothing to warn about'
    }
    finally {
        Remove-Item -Path 'Function:\Stop-Process' -ErrorAction SilentlyContinue
        Set-Item -Path 'Function:\Get-BladeSynapseProcess' -Value $realSynapse
    }
    Assert-That ((Get-Command Stop-Process).CommandType -eq 'Cmdlet') 'the real Stop-Process cmdlet is back'

    Write-Section 'AMD (ADL read-only, fake adapter buffer)'
    $entrySize = [Blade.Native.Adl]::AdapterInfoSize
    Assert-That ($entrySize -eq 1572) 'AdapterInfo is 1572 bytes'
    $buffer = [byte[]]::new($entrySize * 3)
    $fakeAdapters = @(
        @{ Index = 0; Vendor = 1002; Name = 'AMD Radeon(TM) Graphics'; Present = 1 }
        @{ Index = 1; Vendor = 0x1002; Name = 'AMD Radeon Second'; Present = 1 }
        @{ Index = 2; Vendor = 4318; Name = 'NVIDIA GeForce'; Present = 1 }
    )
    for ($i = 0; $i -lt 3; $i++) {
        $start = $i * $entrySize
        $entry = $fakeAdapters[$i]
        [BitConverter]::GetBytes([int]$entry.Index).CopyTo($buffer, $start + 4)
        [BitConverter]::GetBytes([int]$entry.Vendor).CopyTo($buffer, $start + 276)
        [Text.Encoding]::ASCII.GetBytes($entry.Name).CopyTo($buffer, $start + 280)
        [BitConverter]::GetBytes([int]$entry.Present).CopyTo($buffer, $start + 792)
    }
    $parsed = [Blade.Native.Adl]::ParseAdapterInfo($buffer, 3)
    Assert-That ($parsed.Count -eq 3 -and $parsed[0].Name -eq 'AMD Radeon(TM) Graphics' -and $parsed[0].VendorId -eq 1002 -and $parsed[2].Index -eq 2 -and $parsed[1].Present) 'AdapterInfo is read from a raw buffer by offset'
    foreach ($adapter in $parsed) { $adapter.Active = $true }
    $parsed[0].Active = $false
    $picked = Select-BladeAmdAdapter -Adapter $parsed
    Assert-That ($picked.Index -eq 1) 'the first present, active AMD adapter is picked (0x1002 or decimal 1002, never NVIDIA)'
    $parsed[1].Active = $false
    Assert-That ($null -eq (Select-BladeAmdAdapter -Adapter $parsed)) 'with no active AMD adapter nothing is picked'
    Assert-That ($null -eq (Select-BladeAmdAdapter -Adapter @())) 'an empty adapter list picks nothing'

    $realAmd = $script:BladeAmd
    try {
        $script:BladeAmd = @{ Checked = $true; Adapter = $null; VariBrightSupported = $false; Error = 'AMD no disponible: prueba' }
        Assert-That ((Test-BladeControl -Id amdVariBright) -match 'prueba') 'the Vari-Bright control reports why ADL is unavailable'
        $r = Set-BladeControlValue -Id amdVariBright -Value off
        Assert-That ($r.Status -eq 'skip' -and $r.Detail -match 'No disponible') 'a write to an unavailable AMD control is skipped, never attempted'
        $summary = Get-BladeAmdSummary
        Assert-That (-not $summary.Available -and $null -eq $summary.VariBright) 'the summary says AMD is unavailable'
        $script:BladeAmd = @{ Checked = $true; Adapter = $parsed[0]; VariBrightSupported = $false; Error = $null }
        Assert-That ((Test-BladeControl -Id amdVariBright) -match 'no admite') 'a panel without Vari-Bright makes the control unavailable'
    }
    finally { $script:BladeAmd = $realAmd }
    $amd = Get-BladeAmdSummary
    Write-Host "  AMD (real read): available=$($amd.Available), adapter=$($amd.AdapterName), variBrightSupported=$($amd.VariBrightSupported), variBright=$($amd.VariBright), wizard=$($amd.WizardProfile)"
    Assert-That ($null -ne $amd.PSObject.Properties['DriverFlags'] -and $null -ne $amd.PSObject.Properties['WizardProfile']) 'the AMD summary has its documented shape'
    if ($amd.VariBrightSupported) { Assert-That ($amd.VariBright -in 'on', 'off') 'a supported Vari-Bright reads as on or off' }
    Assert-That ((Get-BladeProfile -Id ultra).Settings['amdVariBright'] -eq 'off' -and (Get-BladeProfile -Id eco).Settings['amdVariBright'] -eq 'on' -and -not (Get-BladeProfile -Id medio).Settings.Contains('amdVariBright')) 'Vari-Bright is off for the performance profiles, on for eco and untouched elsewhere'

    Write-Section 'Intent: a profile replaces it'
    Use-TestData 'intent-replace'
    Set-BladeIntent -Values ([ordered]@{ somethingOld = 'x'; other = 'y' })
    Set-BladeIntent -Values ([ordered]@{ more = 'z' })
    Assert-That ((Get-BladeIntent).Count -eq 3) 'Set-BladeIntent adds and updates entries'
    Set-BladeIntent -Values ([ordered]@{ only = 'one' }) -Replace
    Assert-That ((Get-BladeIntent).Count -eq 1 -and (Get-BladeIntent)['only'] -eq 'one') '-Replace replaces the whole map'

    Write-Section 'Command-line parsing'
    $parseCases = @(
        @{ Words = @('ultra', 'simular'); Command = 'ultra'; Simulate = $true; Operands = @() }
        @{ Words = @('-ultra', '-n'); Command = 'ultra'; Simulate = $true; Operands = @() }
        @{ Words = @('/simular', 'eco'); Command = 'eco'; Simulate = $true; Operands = @() }
        @{ Words = @('--dry-run', '-ultra'); Command = 'ultra'; Simulate = $true; Operands = @() }
        @{ Words = @('-ULTRA', '-SIMULACIÓN'); Command = 'ultra'; Simulate = $true; Operands = @() }
        @{ Words = @('-eco', '-sim'); Command = 'eco'; Simulate = $false; Operands = @('-sim') }
        @{ Words = @('ultra', 'n'); Command = 'ultra'; Simulate = $false; Operands = @('n') }
        @{ Words = @('-ultra', ([string][char]0x2013 + 'simular')); Command = 'ultra'; Simulate = $false; Operands = @(([string][char]0x2013 + 'simular')) }
        @{ Words = @('-perfil', 'eco', '-simular'); Command = 'profile'; Simulate = $true; Operands = @('eco') }
        @{ Words = @('-ventilador', '4000', '-n'); Command = 'fan'; Simulate = $true; Operands = @('4000') }
        @{ Words = @('', '  ', '-eco'); Command = 'eco'; Simulate = $false; Operands = @() }
        @{ Words = @(); Command = 'menu'; Simulate = $false; Operands = @() }
        @{ Words = @('nope'); Command = 'unknown'; Simulate = $false; Operands = @('nope') }
        @{ Words = @('-'); Command = 'unknown'; Simulate = $false; Operands = @('-') }
        @{ Words = @('-nope', '-simular'); Command = 'unknown'; Simulate = $true; Operands = @('-nope') }
    )
    foreach ($case in $parseCases) {
        $parsed = Read-BladeArguments -Arguments $case.Words
        $label = "'$($case.Words -join ' ')'"
        $sameOperands = ($parsed.Operands -join '|') -eq ($case.Operands -join '|')
        Assert-That ($parsed.Command -eq $case.Command -and $parsed.Simulate -eq $case.Simulate -and $sameOperands) "$label → $($case.Command), simulate=$($case.Simulate), operands=[$($case.Operands -join ',')]"
    }
    foreach ($words in @(@('-eco', '-sim'), @('ultra', 'n'), @('-ultra', ([string][char]0x2013 + 'simular')))) {
        $parsed = Read-BladeArguments -Arguments $words
        Assert-That ($null -ne (Get-BladeUnexpectedOperand -Request $parsed)) "'$($words -join ' ')' is rejected by the dispatcher as an unexpected operand"
    }
    $parsed = Read-BladeArguments -Arguments @('-perfil', 'eco')
    Assert-That ($null -eq (Get-BladeUnexpectedOperand -Request $parsed)) '-perfil eco has no unexpected operand'
    $parsed = Read-BladeArguments -Arguments @('-perfil', 'eco', 'extra')
    Assert-That ((Get-BladeUnexpectedOperand -Request $parsed) -eq 'extra') '-perfil eco extra: the second operand is unexpected'
    $parsed = Read-BladeArguments -Arguments @('-auto', 'on')
    Assert-That ($null -eq (Get-BladeUnexpectedOperand -Request $parsed)) '-auto takes one operand'
    $parsed = Read-BladeArguments -Arguments @('-json', '-estado')
    Assert-That ($parsed.Command -eq 'status' -and $parsed.Json) '-json before the command still applies'
    foreach ($words in @(@('-probar', '-confirmar'), @('-probar', '-s'), @('probar', 'yes'))) {
        Assert-That ((Read-BladeArguments -Arguments $words).Yes) "'$($words -join ' ')' confirms"
    }
    Assert-That (-not (Read-BladeArguments -Arguments @('probar', 's')).Yes) 'a bare s is an operand, not a confirmation'

    $profileCases = @(
        @{ Words = @('-gaming'); Command = 'gaming' }, @{ Words = @('-Jugar'); Command = 'gaming' }
        @{ Words = @('-dev'); Command = 'developer' }, @{ Words = @('-programar'); Command = 'developer' }
        @{ Words = @('-diario'); Command = 'daily' }, @{ Words = @('-reunión'); Command = 'meeting' }
        @{ Words = @('-llamada'); Command = 'meeting' }, @{ Words = @('-verifica'); Command = 'unknown' }
        @{ Words = @('-silencio'); Command = 'unknown' }, @{ Words = @('-comprobar'); Command = 'verify' }
    )
    foreach ($case in $profileCases) {
        $mapped = (Read-BladeArguments -Arguments $case.Words).Command
        Assert-That ($mapped -eq $case.Command) "'$($case.Words -join ' ')' maps to '$($case.Command)' (got '$mapped')"
    }
    $knownIds = Get-BladeProfileId
    $parsed = Read-BladeArguments -Arguments @('-cine', '-n') -ProfileId ($knownIds + 'cine')
    Assert-That ($parsed.Command -eq 'profile' -and $parsed.Operands -contains 'cine' -and $parsed.Simulate) 'a user-defined profile id is a command (simulation kept)'
    $parsed = Read-BladeArguments -Arguments @('-DISEÑO') -ProfileId @('diseño')
    Assert-That ($parsed.Command -eq 'profile' -and $parsed.Operands[0] -eq 'diseño') 'profile ids are matched without accents or case and resolve to the real id'
    $parsed = Read-BladeArguments -Arguments @('-estado') -ProfileId @('estado')
    Assert-That ($parsed.Command -eq 'status') 'a profile id that collides with a command word loses to the command'
    $parsed = Read-BladeArguments -Arguments @('-dev') -ProfileId @('dev')
    Assert-That ($parsed.Command -eq 'developer') 'a profile id that collides with a built-in alias loses to the command'
    foreach ($words in @(@('-cine', '-simulr'), @('-cine', 'extra'), @('-gaming', '-simulr'))) {
        $parsed = Read-BladeArguments -Arguments $words -ProfileId ($knownIds + 'cine')
        Assert-That ($null -ne (Get-BladeUnexpectedOperand -Request $parsed)) "'$($words -join ' ')' is rejected: a mistyped modifier never becomes a real change"
    }
    $parsed = Read-BladeArguments -Arguments @('-nope') -ProfileId $knownIds
    Assert-That ($parsed.Command -eq 'unknown') 'a word that is neither command nor profile stays unknown'
    $parsed = Read-BladeArguments -Arguments @('-verificar', 'eco')
    Assert-That ($parsed.Command -eq 'verify' -and $null -eq (Get-BladeUnexpectedOperand -Request $parsed)) '-verificar takes one profile id'
    $parsed = Read-BladeArguments -Arguments @('-verificar', 'eco', 'x')
    Assert-That ((Get-BladeUnexpectedOperand -Request $parsed) -eq 'x') '-verificar rejects a second operand'
    $parsed = Read-BladeArguments -Arguments @('-guardian', 'pausa', '30')
    Assert-That ($parsed.Command -eq 'guardian' -and $null -eq (Get-BladeUnexpectedOperand -Request $parsed)) '-guardian pausa 30 is one command with two operands'
    $parsed = Read-BladeArguments -Arguments @('-guardian', 'pausa', '30', 'x')
    Assert-That ((Get-BladeUnexpectedOperand -Request $parsed) -eq 'x') '-guardian takes at most two operands'
    $parsed = Read-BladeArguments -Arguments @('-guardian-run')
    Assert-That ($parsed.Command -eq 'guardianrun' -and $null -eq (Get-BladeUnexpectedOperand -Request $parsed)) '-guardian-run is the internal headless command'
    $parsed = Read-BladeArguments -Arguments @('-guardian-run', 'extra')
    Assert-That ((Get-BladeUnexpectedOperand -Request $parsed) -eq 'extra') '-guardian-run takes no operands'
    Assert-That ((Read-BladeArguments -Arguments @('-auto-aplicar')).Command -eq 'unknown') 'the version 1.0 -auto-aplicar command is gone'

    $claimed = @{}
    foreach ($command in $script:BladeCommandAliases.Keys) {
        foreach ($alias in $script:BladeCommandAliases[$command]) {
            if ($claimed.ContainsKey($alias)) { $claimed[$alias] += $command } else { $claimed[$alias] = @($command) }
            foreach ($form in $alias, "-$alias", "--$alias", "/$alias") {
                $mapped = (Read-BladeArguments -Arguments @($form)).Command
                Assert-That ($mapped -eq $command) "alias '$form' maps to '$command' (got '$mapped')"
            }
        }
    }
    $duplicated = @($claimed.Keys | Where-Object { $claimed[$_].Count -gt 1 })
    Assert-That ($duplicated.Count -eq 0) "no alias belongs to two commands$(if ($duplicated) { ": $($duplicated -join ', ')" })"
    Assert-That ((Read-BladeArguments -Arguments @('-diagnóstico')).Command -eq 'doctor') 'accents are ignored in command words'
    Assert-That ((Read-BladeArguments -Arguments @('-batería')).Command -eq 'charge') 'accents are ignored (batería)'
    Assert-That ((Read-BladeArguments -Arguments @('-Config')).Command -eq 'menu') 'command words are case-insensitive'

    # Last on purpose: it redefines engine functions with fakes and puts the real ones back.
    Write-Section 'Fan routes (fake embedded controller)'
    Use-TestData 'fan'
    $fakedNames = 'Get-BladeEcPerformance', 'Set-BladeEcPerformance', 'Get-BladeEcMaxFan', 'Set-BladeEcMaxFan',
        'Get-BladeEcFanSetpoint', 'Set-BladeEcFanSetpoint', 'Get-BladeFanRpm', 'Test-BladeEc', 'Wait-BladeFanSpeed'
    $realFunctions = @{}
    foreach ($name in $fakedNames) { $realFunctions[$name] = (Get-Command $name -CommandType Function).ScriptBlock }
    try {
        # The fake EC. ReportsFlag: the firmware reports the manual flag. TachFollows: the measured
        # speed follows the setpoint. MaxFanIgnoresWrites: the max-fan override cannot be changed.
        # StuckManual: the manual flag stays set when asked to go back to automatic.
        function Reset-FakeEc {
            param(
                [int]$Mode = 0, [bool]$Manual = $false, [int]$Setpoint = 3500, [bool]$MaxFan = $false,
                [bool]$ReportsFlag = $true, [bool]$TachFollows = $true, [bool]$MaxFanIgnoresWrites = $false,
                [bool]$StuckManual = $false, [bool]$MaxFanUnreadable = $false
            )
            $script:Ec = @{
                Mode = $Mode; Manual = $Manual; Setpoint = $Setpoint; MaxFan = $MaxFan
                ReportsFlag = $ReportsFlag; TachFollows = $TachFollows; MaxFanIgnoresWrites = $MaxFanIgnoresWrites
                StuckManual = $StuckManual; MaxFanUnreadable = $MaxFanUnreadable; MaxFanWrites = 0
            }
        }
        function Get-FakeRpm {
            if (-not $script:Ec.TachFollows) { return 2400 }
            if ($script:Ec.MaxFan) { return 5400 }
            if ($script:Ec.Manual) { return $script:Ec.Setpoint }
            2400
        }
        function Test-BladeEc { $null }
        function Get-BladeEcPerformance {
            param([int]$Zone = 1)
            @{ Mode = $script:Ec.Mode; FanManual = [bool]($script:Ec.Manual -and $script:Ec.ReportsFlag) }
        }
        function Set-BladeEcPerformance {
            param([int]$Mode, [bool]$FanManual)
            $script:Ec.Mode = $Mode
            if (-not ($script:Ec.StuckManual -and -not $FanManual)) { $script:Ec.Manual = $FanManual }
        }
        function Get-BladeEcMaxFan {
            if ($script:Ec.MaxFanUnreadable) { throw 'El controlador integrado no admite esta orden en este modelo.' }
            $script:Ec.MaxFan
        }
        function Set-BladeEcMaxFan {
            param([bool]$Enabled)
            $script:Ec.MaxFanWrites++
            if ($script:Ec.MaxFanUnreadable) { throw 'El controlador integrado no admite esta orden en este modelo.' }
            if (-not $script:Ec.MaxFanIgnoresWrites) { $script:Ec.MaxFan = $Enabled }
        }
        function Get-BladeEcFanSetpoint {
            param([int]$Zone = 1)
            $script:Ec.Setpoint
        }
        function Set-BladeEcFanSetpoint {
            param([int]$Rpm)
            $script:Ec.Setpoint = [int]([math]::Round($Rpm / 100) * 100)
        }
        function Get-BladeFanRpm {
            $rpm = Get-FakeRpm
            @($rpm, $rpm)
        }
        function Wait-BladeFanSpeed {
            param([int]$Rpm, [switch]$AtLeast, [int]$TimeoutSeconds = 10)
            Test-BladeFanSpeed -Rpm $Rpm -AtLeast:$AtLeast
        }
        function Set-TestIntent { param($Intent) (Get-BladeState)['fanIntent'] = $Intent }
        function Get-TestIntent { (Get-BladeState)['fanIntent'] }

        Reset-FakeEc -ReportsFlag $true
        Set-TestIntent 'auto'
        $r = Set-BladeControlValue -Id fan -Value 4000
        Assert-That ($r.Status -eq 'ok' -and "$(Get-TestIntent)" -eq '4000' -and $script:Ec.Manual) "flag reported → ok, intent remembered ($($r.Detail))"

        Reset-FakeEc -ReportsFlag $false -TachFollows $true
        Set-TestIntent 'auto'
        $r = Set-BladeControlValue -Id fan -Value 4000
        Assert-That ($r.Status -eq 'ok' -and $r.Detail -match 'tacómetro' -and "$(Get-TestIntent)" -eq '4000') "flag not reported but the tachometer matches → verified ok ($($r.Detail))"

        Reset-FakeEc -ReportsFlag $false -TachFollows $false
        Set-TestIntent 'auto'
        $r = Set-BladeControlValue -Id fan -Value 'max'
        Assert-That ($r.Status -eq 'ok' -and $script:Ec.MaxFan -and (Get-TestIntent) -eq 'max' -and $r.Detail -match 'al máximo') "tachometer fails for max → max-fan route ($($r.Detail))"

        Reset-FakeEc -MaxFan $true -ReportsFlag $false -TachFollows $false
        Set-TestIntent 'auto'
        $r = Set-BladeControlValue -Id fan -Value 4000
        $isRolledBack = -not $script:Ec.Manual -and $script:Ec.MaxFan
        Assert-That ($r.Status -eq 'fail' -and $r.Detail -match 'no confirmó') "everything fails → fail ($($r.Detail))"
        Assert-That ((Get-TestIntent) -eq 'auto') 'on failure the remembered intent is unchanged'
        Assert-That $isRolledBack 'on failure the EC is rolled back: flag automatic, max-fan back on as it was'

        Reset-FakeEc -MaxFanUnreadable $true -ReportsFlag $false -TachFollows $false
        Set-TestIntent 'auto'
        $r = Set-BladeControlValue -Id fan -Value 4000
        $logText = Get-Content -LiteralPath (Join-Path $env:BLADE_HOME 'blade.log') -Raw
        Assert-That ($r.Status -eq 'fail' -and -not $script:Ec.Manual) "unreadable max-fan register: the manual attempt still fails cleanly ($($r.Detail))"
        Assert-That ($script:Ec.MaxFanWrites -eq 0) 'the rollback does not touch a max-fan register that was not on'
        Assert-That ($logText -notmatch 'roll back') 'no misleading "could not roll back" is logged'

        Reset-FakeEc -MaxFan $false -ReportsFlag $false -TachFollows $false -MaxFanIgnoresWrites $true
        Set-TestIntent 'auto'
        $r = Set-BladeControlValue -Id fan -Value 'max'
        Assert-That ($r.Status -eq 'fail' -and (Get-TestIntent) -eq 'auto' -and -not $script:Ec.Manual -and -not $script:Ec.MaxFan) "max fails on both routes → fail and the EC is rolled back ($($r.Detail))"

        Reset-FakeEc -Manual $false -Setpoint 3500 -TachFollows $true
        Set-TestIntent 'max'
        Assert-That ((Get-BladeControlValue -Id fan) -eq 'auto') 'Get ignores a stale max intent when the setpoint and tachometer disagree'
        Reset-FakeEc -Manual $true -Setpoint 5400 -ReportsFlag $false -TachFollows $true
        Set-TestIntent 'max'
        Assert-That ((Get-BladeControlValue -Id fan) -eq 'max') 'Get trusts a max intent that the setpoint and tachometer confirm'
        Reset-FakeEc -Manual $true -Setpoint 4000 -ReportsFlag $false -TachFollows $true
        Set-TestIntent 4000
        Assert-That ("$(Get-BladeControlValue -Id fan)" -eq '4000') 'Get trusts an rpm intent that the setpoint and tachometer confirm'
        Reset-FakeEc -Manual $true -Setpoint 3500 -ReportsFlag $false -TachFollows $true
        Set-TestIntent 4000
        Assert-That ((Get-BladeControlValue -Id fan) -eq 'auto') 'Get ignores an rpm intent when the setpoint differs'

        Reset-FakeEc -Mode 4 -Manual $true -Setpoint 4000 -ReportsFlag $true -TachFollows $true
        Set-TestIntent 4000
        $r = Set-BladeControlValue -Id fan -Value 'auto'
        Assert-That ($r.Status -eq 'ok' -and -not $script:Ec.Manual -and (Get-TestIntent) -eq 'auto') "auto in custom mode after a manual intent → ok ($($r.Detail))"
        Reset-FakeEc -Mode 4 -Manual $true -Setpoint 4000 -ReportsFlag $true -TachFollows $true -StuckManual $true
        Set-TestIntent 4000
        $r = Set-BladeControlValue -Id fan -Value 'auto'
        Assert-That ($r.Status -eq 'fail' -and $r.Detail -match 'informa') "auto while the EC keeps reporting manual → fail ($($r.Detail))"
        Reset-FakeEc -Mode 4 -ReportsFlag $false
        Set-TestIntent 'auto'
        $r = Set-BladeControlValue -Id fan -Value 'auto'
        Assert-That ($r.Status -eq 'ok') "auto in custom mode with no manual intent → ok ($($r.Detail))"
        Reset-FakeEc -Mode 0 -Manual $true -Setpoint 4000 -ReportsFlag $true
        Set-TestIntent 4000
        $r = Set-BladeControlValue -Id fan -Value 'auto'
        Assert-That ($r.Status -eq 'ok' -and -not $script:Ec.Manual) "auto in balanced mode after a manual intent → ok ($($r.Detail))"

        Reset-FakeEc -Mode 4 -Manual $true -Setpoint 4000 -ReportsFlag $true
        Set-TestIntent 4000
        $r = Set-BladeControlValue -Id razerMode -Value 'balanced'
        Assert-That ($r.Status -eq 'ok' -and $script:Ec.Mode -eq 0 -and -not $script:Ec.Manual) "changing the Razer mode hands the fans back ($($r.Detail))"
        Assert-That ((Get-TestIntent) -eq 'auto') 'changing the Razer mode resets the remembered fan intent'
    }
    finally {
        foreach ($name in $fakedNames) { Set-Item -Path "Function:\$name" -Value $realFunctions[$name] }
        Remove-Item -Path 'Function:\Reset-FakeEc', 'Function:\Get-FakeRpm', 'Function:\Set-TestIntent', 'Function:\Get-TestIntent' -ErrorAction SilentlyContinue
    }
    $stillFaked = @($fakedNames | Where-Object {
        (Get-Command $_ -CommandType Function).ScriptBlock.ToString() -ne $realFunctions[$_].ToString()
    })
    Assert-That ($stillFaked.Count -eq 0) "the real EC functions are back after the fake section$(if ($stillFaked) { ": $($stillFaked -join ', ')" })"
}
catch {
    $script:Failed.Add("Unhandled exception: $($_.Exception.Message) @ $($_.ScriptStackTrace -split "`n" | Select-Object -First 1)")
    Write-Host "  EXCEPTION: $($_.Exception.Message)" -ForegroundColor Red
    Write-Host $_.ScriptStackTrace -ForegroundColor DarkGray
}
finally {
    $env:BLADE_HOME = $null
    Remove-Item -LiteralPath $testHome -Recurse -Force -ErrorAction SilentlyContinue
}

Write-Host ''
if ($script:Failed.Count -eq 0) {
    Write-Host "RESULT: $script:Passed checks passed, 0 failures" -ForegroundColor Green
    exit 0
}
Write-Host "RESULT: $script:Passed passed, $($script:Failed.Count) FAILURES" -ForegroundColor Red
$script:Failed | ForEach-Object { Write-Host "  - $_" -ForegroundColor Red }
exit 1
