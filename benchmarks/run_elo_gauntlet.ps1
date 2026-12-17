param(
    [int[]]$Elos = @(2500, 2600, 2700, 2800),
    [int]$RoundsPerElo = 30,
    [string]$TimeControl = "8+0.08",
    [int]$Concurrency = 2,
    [int]$HashMB = 16,
    [string]$Openings = "benchmarks/openings_balanced.epd"
)

$ErrorActionPreference = "Stop"

$fastchessExe = Get-Command fastchess.exe -ErrorAction SilentlyContinue | Select-Object -ExpandProperty Source -First 1
if (-not $fastchessExe -and (Test-Path "C:\Tools\fastchess\fastchess.exe")) {
    $fastchessExe = "C:\Tools\fastchess\fastchess.exe"
}
if (-not $fastchessExe) {
    throw "fastchess.exe not found. Install into C:\Tools\fastchess or add to PATH."
}

$stockfishExe = Get-Command stockfish.exe -ErrorAction SilentlyContinue | Select-Object -ExpandProperty Source -First 1
if (-not $stockfishExe) {
    $sfCandidate = Get-ChildItem -Path "$env:LOCALAPPDATA\Microsoft\WinGet\Packages" -Filter "stockfish*.exe" -Recurse -ErrorAction SilentlyContinue | Select-Object -First 1
    if ($sfCandidate) {
        $stockfishExe = $sfCandidate.FullName
    }
}
if (-not $stockfishExe) {
    throw "stockfish.exe not found. Verify Stockfish installation."
}

$repoRoot = (Resolve-Path (Join-Path $PSScriptRoot "..")).Path
$wrapperCmd = Join-Path $repoRoot "benchmarks\run_uci_engine.cmd"
$outDir = Join-Path $repoRoot "benchmarks\gauntlet_results"
New-Item -ItemType Directory -Path $outDir -Force | Out-Null

$openingsPath = ""
if ($Openings -and $Openings.Trim() -ne "") {
    $openingsPath = if ([System.IO.Path]::IsPathRooted($Openings)) { $Openings } else { Join-Path $repoRoot $Openings }
    if (-not (Test-Path $openingsPath)) {
        throw "Openings file not found: $openingsPath"
    }
}

Write-Host "Fastchess : $fastchessExe" -ForegroundColor Cyan
Write-Host "Stockfish : $stockfishExe" -ForegroundColor Cyan
Write-Host "Win-Chess : $wrapperCmd" -ForegroundColor Cyan
$openingsDisplay = if ($openingsPath -ne "") { $openingsPath } else { "(startpos)" }
Write-Host "Openings  : $openingsDisplay" -ForegroundColor Cyan
Write-Host "Settings  : TC=$TimeControl | Rounds=$RoundsPerElo (x2 with -repeat = $($RoundsPerElo * 2) games/Elo)" -ForegroundColor Cyan
Write-Host ""

$summary = @()

foreach ($elo in $Elos) {
    $pgnFile = Join-Path $outDir "winchess_vs_sf_${elo}_$(Get-Date -Format 'yyyyMMdd_HHmmss').pgn"
    $sfName = "SF19_Elo_$elo"

    Write-Host "=== Running Win-Chess vs $sfName ===" -ForegroundColor Yellow

    $argsList = @(
        "-engine", "cmd=$wrapperCmd", "name=Win-Chess", "option.Hash=$HashMB",
        "-engine", "cmd=$stockfishExe", "name=$sfName", "option.UCI_LimitStrength=true", "option.UCI_Elo=$elo", "option.Hash=16", "option.Threads=1",
        "-each", "tc=$TimeControl",
        "-rounds", "$RoundsPerElo",
        "-repeat",
        "-concurrency", "$Concurrency",
        "-pgnout", "file=$pgnFile"
    )
    if ($openingsPath -ne "") {
        $argsList += @("-openings", "file=$openingsPath", "format=epd", "order=random")
    }

    $outputLines = & $fastchessExe @argsList 2>&1
    $outputText = ($outputLines | ForEach-Object { $_.ToString() }) -join "`n"
    Write-Host $outputText

    $w = 0; $d = 0; $l = 0; $scorePct = "N/A"
    if ($outputText -match "Score of Win-Chess vs $sfName\s*:\s*(\d+)\s*-\s*(\d+)\s*-\s*(\d+)\s*\[([0-9.]+)\]") {
        $w = [int]$matches[1]
        $d = [int]$matches[2]
        $l = [int]$matches[3]
        $scorePct = "{0:P1}" -f ([double]$matches[4])
    }

    $summary += [PSCustomObject]@{
        TargetElo = $elo
        W         = $w
        D         = $d
        L         = $l
        Score     = $scorePct
        PGN       = (Split-Path $pgnFile -Leaf)
    }
}

Write-Host ""
Write-Host "=== WIN-CHESS ELO GAUNTLET SUMMARY ===" -ForegroundColor Green
$summary | Format-Table -AutoSize
