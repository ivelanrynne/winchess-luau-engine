param(
    [string]$BaseCmd = "",
    [string]$DevCmd = "",
    [string]$BaseRef = "",
    [string]$TC = "5+0.05",
    [int]$Concurrency = 2,
    [double]$Elo0 = 0,
    [double]$Elo1 = 10,
    [int]$MaxGames = 200,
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

$repoRoot = (Resolve-Path (Join-Path $PSScriptRoot "..")).Path
if (-not $DevCmd -or $DevCmd.Trim() -eq "") {
    $DevCmd = Join-Path $repoRoot "benchmarks\run_uci_engine.cmd"
}

$openingsPath = if ([System.IO.Path]::IsPathRooted($Openings)) { $Openings } else { Join-Path $repoRoot $Openings }
if (-not (Test-Path $openingsPath)) {
    throw "Openings file not found: $openingsPath"
}

$outDir = Join-Path $repoRoot "benchmarks\gauntlet_results"
New-Item -ItemType Directory -Path $outDir -Force | Out-Null
$pgnFile = Join-Path $outDir ("sprt_" + (Get-Date -Format "yyyyMMdd_HHmmss") + ".pgn")
$rounds = [math]::Max(1, [math]::Ceiling($MaxGames / 2))

$tempWorktree = $null
try {
    if (-not $BaseCmd -or $BaseCmd.Trim() -eq "") {
        if (-not $BaseRef -or $BaseRef.Trim() -eq "") {
            $BaseRef = "HEAD"
        }
        $tempWorktree = Join-Path $env:TEMP ("winchess_sprt_base_" + [guid]::NewGuid().ToString("N").Substring(0, 8))
        Write-Host "Creating temporary base worktree ($BaseRef) at $tempWorktree ..." -ForegroundColor DarkGray
        git -C $repoRoot worktree add --detach $tempWorktree $BaseRef | Out-Null
        if ($LASTEXITCODE -ne 0) {
            throw "Failed to create git worktree for BaseRef=$BaseRef"
        }
        $BaseCmd = Join-Path $tempWorktree "benchmarks\run_uci_engine.cmd"
    }

    Write-Host "Fastchess : $fastchessExe" -ForegroundColor Cyan
    Write-Host "Dev Cmd   : $DevCmd" -ForegroundColor Cyan
    Write-Host "Base Cmd  : $BaseCmd" -ForegroundColor Cyan
    Write-Host "Openings  : $openingsPath" -ForegroundColor Cyan
    Write-Host "SPRT      : elo0=$Elo0 elo1=$Elo1 alpha=0.05 beta=0.05 | TC=$TC | MaxGames=$MaxGames (Rounds=$rounds x2) | Concurrency=$Concurrency" -ForegroundColor Cyan
    Write-Host ""

    $argsList = @(
        "-engine", "cmd=$DevCmd", "name=WinChess-Dev", "option.Hash=$HashMB",
        "-engine", "cmd=$BaseCmd", "name=WinChess-Base", "option.Hash=$HashMB",
        "-each", "tc=$TC",
        "-rounds", "$rounds",
        "-repeat",
        "-concurrency", "$Concurrency",
        "-openings", "file=$openingsPath", "format=epd", "order=random",
        "-sprt", "elo0=$Elo0", "elo1=$Elo1", "alpha=0.05", "beta=0.05",
        "-recover",
        "-pgnout", "file=$pgnFile"
    )

    & $fastchessExe @argsList
}
finally {
    if ($tempWorktree -and (Test-Path $tempWorktree)) {
        Write-Host "Cleaning up temporary base worktree ..." -ForegroundColor DarkGray
        git -C $repoRoot worktree remove --force $tempWorktree | Out-Null
    }
}
