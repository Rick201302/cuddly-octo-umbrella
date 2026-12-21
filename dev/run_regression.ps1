param(
    # Comma-separated or array of suite names. Empty = default suite list.
    [string[]]$Suite = @(),
    # Per-suite hard timeout in seconds. 0 = per-suite default in $Manifest.
    [int]$Timeout = 0,
    # Godot executable (absolute path).
    [string]$Godot = 'D:\steam\steamapps\common\Godot Engine\godot.windows.opt.tools.64.exe',
    # Base log directory. Logs go to <LogDir>\<run-stamp>\ ; never into the repo.
    [string]$LogDir = '',
    # Extra user args passed to career_live_check after "--" (e.g. "--slots=2,60 --seed=7727").
    [string]$CareerArgs = '',
    # Stop at first failing/timed-out suite instead of running the rest.
    [switch]$FailFast,
    # Only print the manifest and exit.
    [switch]$List
)

$ErrorActionPreference = 'Stop'
$ProjectRoot = Split-Path -Parent $PSScriptRoot

# Ordered manifest: name -> scene + default per-suite timeout (seconds).
$Manifest = [ordered]@{
    'lint'                = @{ Scene = 'dev/lint.tscn';                Timeout = 180 }
    'dlc_check'           = @{ Scene = 'dev/dlc_check.tscn';           Timeout = 180 }
    'ai_behavior_check'   = @{ Scene = 'dev/ai_behavior_check.tscn';   Timeout = 600 }
    'ai_tactics_check'    = @{ Scene = 'dev/ai_tactics_check.tscn';    Timeout = 180 }
    'ai_command_check'    = @{ Scene = 'dev/ai_command_check.tscn';    Timeout = 180 }
    'career_check'        = @{ Scene = 'dev/career_check.tscn';        Timeout = 900 }
    'career_live'         = @{ Scene = 'dev/career_live_check.tscn';   Timeout = 900 }
    'smoke'               = @{ Scene = 'dev/smoke.tscn';               Timeout = 1800 }
    'campaign_flow_check' = @{ Scene = 'dev/campaign_flow_check.tscn'; Timeout = 600 }
    'career_gray_run'     = @{ Scene = 'dev/career_gray_run.tscn';     Timeout = 600 }
    'building_kit_check'  = @{ Scene = 'dev/building_kit_check.tscn';  Timeout = 120 }
    'facade_layout_check' = @{ Scene = 'dev/facade_layout_check.tscn'; Timeout = 180 }
    'music_check'         = @{ Scene = 'dev/music_check.tscn';          Timeout = 240 }
    'character_appearance_check' = @{ Scene = 'dev/character_appearance_check.tscn'; Timeout = 180 }
    'character_rig_check' = @{ Scene = 'dev/character_rig_check.tscn';  Timeout = 180 }
    'pvis_check'          = @{ Scene = 'dev/pvis_check.tscn';           Timeout = 180 }
    'character_booth_check' = @{ Scene = 'dev/character_booth_check.tscn'; Timeout = 180 }
    'new_tiles_check'     = @{ Scene = 'dev/new_tiles_check.tscn';      Timeout = 180 }
    'ruined_map_check'    = @{ Scene = 'dev/ruined_map_check.tscn';     Timeout = 240 }
    'ind04_map_check'     = @{ Scene = 'dev/ind04_map_check.tscn';      Timeout = 240 }
    'ragdoll_check'       = @{ Scene = 'dev/ragdoll_check.tscn';        Timeout = 180 }
    'boss_encounter_check'= @{ Scene = 'dev/boss_encounter_check.tscn'; Timeout = 240 }
    'product_fixes_check' = @{ Scene = 'dev/product_fixes_check.tscn';  Timeout = 240 }
    'loadout_check'       = @{ Scene = 'dev/loadout_check.tscn';        Timeout = 240 }
'career_tree_check'   = @{ Scene = 'dev/career_tree_check.tscn';    Timeout = 120 }
'medical_menu_check'  = @{ Scene = 'dev/medical_menu_check.tscn';   Timeout = 120 }
'weapon_grid_check'   = @{ Scene = 'dev/weapon_grid_check.tscn';    Timeout = 180 }
'shop_check'          = @{ Scene = 'dev/shop_check.tscn';           Timeout = 120 }
'deploy_grid_check'   = @{ Scene = 'dev/deploy_grid_check.tscn';    Timeout = 180 }
'aa12_check'          = @{ Scene = 'dev/aa12_check.tscn';           Timeout = 120 }
'training_check'      = @{ Scene = 'dev/training_check.tscn';       Timeout = 180 }
'range_armor_check'   = @{ Scene = 'dev/range_armor_check.tscn';   Timeout = 180 }
'tree_graph_check'    = @{ Scene = 'dev/tree_graph_check.tscn';     Timeout = 120 }
'upgrade_tree_check'  = @{ Scene = 'dev/upgrade_tree_check.tscn';   Timeout = 180 }
'tarkov_loadout_check'= @{ Scene = 'dev/tarkov_loadout_check.tscn'; Timeout = 240 }
'loadout_menu_check'  = @{ Scene = 'dev/loadout_menu_check.tscn';    Timeout = 180 }
'insurance_gear_check'= @{ Scene = 'dev/insurance_gear_check.tscn'; Timeout = 180 }
'mcode_supply_gear_check' = @{ Scene = 'dev/mcode_supply_gear_check.tscn'; Timeout = 180 }
'supply_app_check'    = @{ Scene = 'dev/supply_app_check.tscn';     Timeout = 180 }
'gear_conservation_check' = @{ Scene = 'dev/gear_conservation_check.tscn'; Timeout = 180 }
'weapon_bench_check' = @{ Scene = 'dev/weapon_bench_check.tscn'; Timeout = 180 }
    'hitfx_material_check' = @{ Scene = 'dev/hitfx_material_check.tscn'; Timeout = 180 }
    'facet_characters_check' = @{ Scene = 'dev/facet_characters_check.tscn'; Timeout = 180 }
    'debug_console_check' = @{ Scene = 'dev/debug_console_check.tscn'; Timeout = 180 }
    'dehardcore_check'    = @{ Scene = 'dev/dehardcore_check.tscn';    Timeout = 180 }
    'slide_check'         = @{ Scene = 'dev/slide_check.tscn';         Timeout = 180 }
    'audio_license_check' = @{ Scene = 'dev/audio_license_check.tscn'; Timeout = 180 }
}
$DefaultSuites = @('lint', 'dlc_check', 'ai_behavior_check', 'ai_tactics_check', 'ai_command_check', 'building_kit_check', 'facade_layout_check', 'music_check', 'character_rig_check', 'loadout_check', 'career_tree_check', 'medical_menu_check', 'weapon_grid_check', 'shop_check', 'deploy_grid_check', 'aa12_check', 'training_check', 'tree_graph_check', 'upgrade_tree_check', 'tarkov_loadout_check', 'loadout_menu_check', 'insurance_gear_check', 'mcode_supply_gear_check', 'supply_app_check', 'gear_conservation_check', 'weapon_bench_check', 'product_fixes_check', 'hitfx_material_check', 'facet_characters_check', 'debug_console_check', 'dehardcore_check', 'slide_check', 'audio_license_check', 'career_check', 'career_live')

if ($List) {
    Write-Host ("Default suites: " + ($DefaultSuites -join ','))
    foreach ($k in $Manifest.Keys) {
        $m = $Manifest[$k]
        Write-Host ("  {0,-20} {1,-32} default timeout {2}s" -f $k, $m.Scene, $m.Timeout)
    }
    exit 0
}

# ---- Resolve suite list (accept -Suite a,b and -Suite "a,b" and -Suite a b).
$Selected = New-Object System.Collections.Generic.List[string]
foreach ($raw in $Suite) {
    foreach ($tok in ([string]$raw -split '[,\s]+')) {
        $name = $tok.Trim().ToLowerInvariant()
        if ($name -eq '') { continue }
        if ($name -eq 'all') {
            foreach ($k in $Manifest.Keys) { if (-not $Selected.Contains($k)) { $Selected.Add($k) } }
            continue
        }
        if (-not $Manifest.Contains($name)) {
            Write-Host ("REGRESSION: unknown suite '{0}'. Known: {1}" -f $name, (($Manifest.Keys) -join ','))
            exit 2
        }
        if (-not $Selected.Contains($name)) { $Selected.Add($name) }
    }
}
if ($Selected.Count -eq 0) { foreach ($k in $DefaultSuites) { $Selected.Add($k) } }
if ($Timeout -lt 0) { Write-Host 'REGRESSION: -Timeout must be >= 0'; exit 2 }
if (-not (Test-Path -LiteralPath $Godot)) { Write-Host ("REGRESSION: Godot not found: {0}" -f $Godot); exit 2 }

# ---- Prepare log directory under TEMP (never inside the repo).
if ([string]::IsNullOrWhiteSpace($LogDir)) { $LogDir = Join-Path $env:TEMP 'ts_regression' }
$stamp = Get-Date -Format 'yyyyMMdd-HHmmss'
$RunDir = Join-Path $LogDir $stamp
$null = New-Item -ItemType Directory -Path $RunDir -Force

Write-Host ("REGRESSION: project={0}" -f $ProjectRoot)
Write-Host ("REGRESSION: godot={0}" -f $Godot)
Write-Host ("REGRESSION: suites={0} timeout={1} logdir={2}" -f ($Selected -join ','), $(if ($Timeout -gt 0) { "${Timeout}s" } else { 'per-suite default' }), $RunDir)

$Results = New-Object System.Collections.Generic.List[object]
$RunSw = [System.Diagnostics.Stopwatch]::StartNew()
$OverallCode = 0

foreach ($name in $Selected) {
    $meta = $Manifest[$name]
    $scenePath = Join-Path $ProjectRoot ($meta.Scene -replace '/', '\')
    if (-not (Test-Path -LiteralPath $scenePath)) {
        Write-Host ("[SUITE] {0} FAIL scene missing: {1}" -f $name, $scenePath)
        $Results.Add([pscustomobject]@{ Name = $name; Status = 'FAIL'; ExitCode = $null; Seconds = 0.0; Log = '' })
        $OverallCode = 1
        if ($FailFast) { break }
        continue
    }
    $limitSec = if ($Timeout -gt 0) { $Timeout } else { [int]$meta.Timeout }
    $limitMs = [int]($limitSec * 1000)
    $logFile = Join-Path $RunDir ($name + '.log')
    $outFile = Join-Path $RunDir ($name + '.out.txt')
    $errFile = Join-Path $RunDir ($name + '.err.txt')
    $argLine = '--headless --path "{0}" --log-file "{1}" "res://{2}"' -f $ProjectRoot, $logFile, $meta.Scene
    if ($name -eq 'career_live') {
        $extra = $CareerArgs
        if ($extra -notmatch '--timeout=') {
            $inner = [math]::Max(5, $limitSec - 10)
            $extra = ($extra + " --timeout=$inner").Trim()
        }
        if (-not [string]::IsNullOrWhiteSpace($extra)) { $argLine = $argLine + ' -- ' + $extra }
    }
    Write-Host ("[SUITE] {0} RUN timeout={1}s ..." -f $name, $limitSec)
    $sw = [System.Diagnostics.Stopwatch]::StartNew()
    $status = 'FAIL'
    $code = $null
    $proc = $null
    try {
        $proc = Start-Process -FilePath $Godot -ArgumentList $argLine -PassThru -NoNewWindow -RedirectStandardOutput $outFile -RedirectStandardError $errFile
    } catch {
        Write-Host ("[SUITE] {0} FAIL start error: {1}" -f $name, $_.Exception.Message)
        $Results.Add([pscustomobject]@{ Name = $name; Status = 'FAIL'; ExitCode = $null; Seconds = 0.0; Log = $outFile })
        $OverallCode = 1
        if ($FailFast) { break }
        continue
    }
    $null = $proc.Handle  # cache handle so ExitCode stays readable
    $exited = $proc.WaitForExit($limitMs)
    if (-not $exited) {
        $status = 'TIMEOUT'
        try { $proc.Kill() } catch { }
        try { $null = $proc.WaitForExit(5000) } catch { }
        try { if (-not $proc.HasExited) { Stop-Process -Id $proc.Id -Force -ErrorAction SilentlyContinue } } catch { }
    } else {
        $proc.WaitForExit()
        try { $proc.Refresh() } catch { }
        $code = $proc.ExitCode
        if ($code -eq 0) { $status = 'PASS' } else { $status = 'FAIL' }
    }
    $sw.Stop()
    $secs = [math]::Round($sw.Elapsed.TotalSeconds, 2)
    $tailSource = $null
    if (Test-Path -LiteralPath $logFile) { $tailSource = $logFile }
    elseif (Test-Path -LiteralPath $outFile) { $tailSource = $outFile }
    $logShown = if (Test-Path -LiteralPath $logFile) { $logFile } else { $outFile }
    Write-Host ("[SUITE] {0} {1} exit={2} elapsed={3}s log={4}" -f $name, $status, $(if ($null -eq $code) { 'n/a' } else { $code }), $secs, $logShown)
    if ($status -ne 'PASS') {
        $OverallCode = 1
        if ($tailSource -ne $null) {
            $tail = Get-Content -LiteralPath $tailSource -Tail 15 -Encoding UTF8 -ErrorAction SilentlyContinue
            if ($tail) { foreach ($ln in $tail) { Write-Host ("    | " + $ln) } }
        }
        $errText = Get-Content -LiteralPath $errFile -Tail 8 -Encoding UTF8 -ErrorAction SilentlyContinue
        if ($errText) { foreach ($ln in $errText) { Write-Host ("    ! " + $ln) } }
    }
    $Results.Add([pscustomobject]@{ Name = $name; Status = $status; ExitCode = $code; Seconds = $secs; Log = $logShown })
    if ($FailFast -and $status -ne 'PASS') { break }
}

$RunSw.Stop()
Write-Host ''
Write-Host ('REGRESSION SUMMARY')
foreach ($r in $Results) {
    Write-Host ("  {0,-20} {1,-8} exit={2,-4} {3,8:N2}s  {4}" -f $r.Name, $r.Status, $(if ($null -eq $r.ExitCode) { 'n/a' } else { $r.ExitCode }), $r.Seconds, $r.Log)
}
$nPass = @($Results | Where-Object { $_.Status -eq 'PASS' }).Count
$nFail = @($Results | Where-Object { $_.Status -eq 'FAIL' }).Count
$nTo = @($Results | Where-Object { $_.Status -eq 'TIMEOUT' }).Count
Write-Host ("REGRESSION: pass={0} fail={1} timeout={2} total={3:N2}s exit={4}" -f $nPass, $nFail, $nTo, $RunSw.Elapsed.TotalSeconds, $OverallCode)
Write-Host ("REGRESSION: logs in {0}" -f $RunDir)
exit $OverallCode
