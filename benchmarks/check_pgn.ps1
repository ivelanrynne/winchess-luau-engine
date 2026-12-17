param(
    [int]$Latest = 3,
    [int]$LongPlyThreshold = 180
)

$dir = Join-Path $PSScriptRoot "gauntlet_results"
if (-not (Test-Path $dir)) { throw "Folder not found: $dir" }

$files = Get-ChildItem -Path $dir -Filter "*.pgn" | Sort-Object LastWriteTime -Descending | Select-Object -First $Latest
if (-not $files) { throw "No PGN files found in $dir" }

$rows = @()
foreach ($f in $files) {
    $raw = Get-Content -Path $f.FullName -Raw
    $games = ($raw -split "(?m)(?=^\[Event )") | Where-Object { $_.Trim().Length -gt 0 }

    $w = 0; $d = 0; $l = 0
    $longGames = 0; $maxPly = 0
    $repDraws = 0; $fiftyDraws = 0; $timeForfeits = 0; $illegalMoves = 0

    foreach ($g in $games) {
        $white = if ($g -match '\[White "([^"]+)"\]') { $matches[1] } else { "" }
        $res   = if ($g -match '\[Result "([^"]+)"\]') { $matches[1] } else { "" }
        $term  = if ($g -match '\[Termination "([^"]+)"\]') { $matches[1] } else { "" }

        $isWinChessWhite = ($white -eq "Win-Chess")
        if ($res -eq "1-0") {
            if ($isWinChessWhite) { $w++ } else { $l++ }
        } elseif ($res -eq "0-1") {
            if ($isWinChessWhite) { $l++ } else { $w++ }
        } elseif ($res -eq "1/2-1/2") {
            $d++
            if ($g -match "(?i)repetition") { $repDraws++ }
            if ($g -match "(?i)fifty|50-move") { $fiftyDraws++ }
        }

        if ($term -match "(?i)time") { $timeForfeits++ }
        if ($term -match "(?i)illegal") { $illegalMoves++ }

        # Tach phan movetext (sau dong trong dau tien) va dem ply
        $parts = $g -split "\r?\n\r?\n", 2
        if ($parts.Length -eq 2) {
            $mv = $parts[1]
            $mv = [regex]::Replace($mv, "\{[^}]*\}", " ")
            $mv = [regex]::Replace($mv, "\d+\.+", " ")
            $mv = [regex]::Replace($mv, "(1-0|0-1|1/2-1/2|\*)", " ")
            $tokens = ($mv -split "\s+") | Where-Object { $_ -match "^[a-hKQRBNO]" }
            $ply = $tokens.Count
            if ($ply -gt $maxPly) { $maxPly = $ply }
            if ($ply -ge $LongPlyThreshold) { $longGames++ }
        }
    }

    $total = $w + $d + $l
    $scorePct = if ($total -gt 0) { [math]::Round((($w + 0.5 * $d) / $total) * 100, 1) } else { 0 }

    $rows += [PSCustomObject]@{
        File      = $f.Name
        WDL       = "$w-$d-$l"
        ScorePct  = "$scorePct%"
        Ge180Ply  = $longGames
        MaxPly    = $maxPly
        RepDraw   = $repDraws
        FiftyDraw = $fiftyDraws
        TimeErr   = $timeForfeits
        IllErr    = $illegalMoves
    }
}

$rows | Format-Table -AutoSize
