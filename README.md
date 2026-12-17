# winchess-luau-engine

[![License: MIT](https://img.shields.io/badge/License-MIT-blue.svg)](LICENSE)
[![Language: Pure Luau](https://img.shields.io/badge/Language-Pure%20Luau%20--!strict%20--!native-00a2ff.svg)](#architecture)
[![Strength: ~2700 Elo Lune](https://img.shields.io/badge/Elo%20(Lune%20VM)-~2700%20vs%20SF19-brightgreen.svg)](#benchmarks--playing-strength)
[![NNUE Parity: 132/132 Bit-Exact](https://img.shields.io/badge/NNUE%20Gen%203-132%2F132%20Bit--Exact-success.svg)](#benchmarks--playing-strength)

**~2700 Elo Pure Luau NNUE Chess Engine (4 King Buckets, Zero-Allocation) for Roblox & Lune.**

`winchess-luau-engine` is a standalone, dual-runtime chess engine and analysis library written in `--!strict --!native --!optimize 2` Luau. It runs identically on **Roblox Studio / Client Parallel Luau Actors** and **Lune 0.11.2 CLI** with zero external dependencies and zero Roblox globals inside the core engine.

---

## Key Features

- **Pure Luau (`--!strict --!native --!optimize 2`)**: Zero Roblox globals inside `Core/`, `Engine/`, and `Analysis/`. Uses flat `buffer` memory layouts and zero-allocation hot paths (`MakeMovePacked`, `UnmakeMovePacked`, `GeneratePseudoPacked`, `SEE`, `NNUE`, `alphaBeta`, `qSearch`).
- **NNUE Gen 3 `(4 x 768 -> 256) x 2 -> 8`**:
  - 4 King Buckets with Horizontal Mirroring (`sq XOR 7`) and Single-Perspective Refresh.
  - Fused 8x-unrolled `int16` SCReLU accumulator stack (`QA=255`, `QB=64`, `SCALE=400`).
  - Split across 16 Base64-encoded chunks (`NNUEWeights_01..16.luau`, `< 130 KB` each) to stay safely under Roblox Studio's 160 KB `ModuleScript` source limit.
- **Top-Engine Search & Hardening**:
  - Iterative Deepening, Gradual Aspiration Windows, PVS, Staged 5-Phase MoveGen, 32-bit/64-bit Zobrist TT, Singular Extensions + Multi-Cut, ProbCut, IIR, Improving-scaled RFP, Razoring, NMP, LMP, Futility & History Leaf Pruning, SEE Pruning, Correction History.
  - Hardened `TimeManager` (`0 TimeErr`) + Root `bestmove` Legality Guard (`0 IllErr`).
  - Exact `KPKBitbase` + 579-line Zobrist `OpeningBook` (`1,967` positions).
- **Client Parallel Luau Actor Pool (60 FPS)**:
  - 1 Interactive Actor (`16 MB` private TT, `3.5 ms` time-slice) for Bot, Hints & Position Eval.
  - 1 Mobile (`16 MB` TT) / 2 PC (`32 MB` TT) Review Actors (`3 ms` slice) for parallel Game Review.
  - `SharedTable("ClientEngineCancel")` scalar job cancellation + `addPausedTime()` clock compensation.
- **Full Analysis Suite**: Bot Elo scaling (`BotProfiles`), MultiPV=2 Hints, Win% Eval Bar, `MoveClassifier` (`Book`, `Brilliant !!`, `Great !`, `Best`, `Excellent`, `Good`, `Inaccuracy`, `Mistake`, `Miss`, `Blunder`), and full UCI CLI.

---

## Benchmarks & Playing Strength

### 240-Game Gauntlet vs Stockfish 19.0 (`Lune 0.11.2`, `8+0.08`, `16 MB` Hash, `openings_balanced.epd`)

| Opponent | Games | W - D - L | Score | Elo Diff | Estimated Elo |
| :--- | :---: | :---: | :---: | :---: | :---: |
| Stockfish 19.0 (`UCI_Elo=2700`) | 60 | 27 - 12 - 21 | 55.00% | +34.9 | ~2735 |
| Stockfish 19.0 (`UCI_Elo=2800`) | 60 | 12 - 15 - 33 | 32.50% | -127.0 | ~2673 |
| Stockfish 19.0 (`UCI_Elo=2900`) | 60 | 4 - 14 - 42 | 18.33% | -259.5 | ~2640 |
| Stockfish 19.0 (`UCI_Elo=3000`) | 60 | 3 - 14 - 43 | 16.67% | -279.6 | ~2720 |

- **Estimated Strength**: **~2700 Elo** on Lune VM (`0 IllErr / 0 TimeErr` verified with hardened `TimeManager` + Root Legality Guard).
- **NNUE Gen 3 Parity**: **132 / 132 Bit-Exact** across 64 static FENs, incremental castling/EP/promotion/king-bucket parity, and post-search `ply == 0`.
- **Roblox Live Verified (Gate 5)**: NNUE Gen 3 init + decode of all 16 weight files in **4.08 ms**, **+17.50 MB RAM** (including 16 MB TT), **5 / 5 Bit-Exact**, smooth **60 FPS** via Parallel Luau Actors.

---

## Architecture

```text
+-------------------------------------------------------------------+
| Layer 3: Runtime Adapters                                         |
|  - src/Adapters/Roblox/  -> ClientEnginePool + Parallel Actors    |
|  - src/Adapters/Lune/    -> UCI CLI (uci, go, setoption, bench)   |
+-------------------------------------------------------------------+
| Layer 2: Public Facade (src/init.luau)                            |
|  - Engine.new(), :setPosition(), :search(), :evaluate(),          |
|    :getHints(), :reviewGame(), :getLegalMoves(), :reset()         |
+-------------------------------------------------------------------+
| Layer 1: Pure Luau Core & Engine (Zero Roblox Globals)            |
|  - src/Core/     -> Types, Zobrist, AttackTables, MoveGen,        |
|                     Position, GameRules, SAN                      |
|  - src/Engine/   -> SearchEngine, TimeManager, TT, SEE,           |
|                     OpeningBook, BotProfiles, Eval/{NNUE,HCE,KPK} |
|  - src/Analysis/ -> MoveClassifier, GameReviewer                  |
+-------------------------------------------------------------------+
```

---

## Quick Start

### Roblox (Rojo / Git Submodule / `.rbxm`)

1. Download `winchess-luau-engine.rbxm` from Releases (or sync via `default.project.json` / Git Submodule) into `ReplicatedStorage.WinChessEngine`.
2. Initialize and query the async 60 FPS Parallel Actor Pool from a `LocalScript`:

```luau
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local WinChessEngine = ReplicatedStorage:WaitForChild("WinChessEngine")
local Pool = require(WinChessEngine.Adapters.Roblox.ClientEnginePool)

Pool.Init()
Pool.AnalyzeBotMove("rnbqkbnr/pppppppp/8/8/4P3/8/PPPP1PPP/RNBQKBNR b KQkq e3 0 1", 2400, 1, function(res)
	if res then
		print("Bot move:", res.from, "->", res.to, "Eval:", res.whiteCp)
	end
end)
```

### Lune 0.11.2 CLI

Run the verification suites and examples:

```bash
lune run tests/perft.luau
lune run tests/nnue_golden.luau
lune run tests/bench.luau
lune run examples/01_play_bot.luau
lune run examples/02_game_review.luau
```

Run as a standard UCI engine (for **Fastchess**, **Arena**, or **BanksiaGUI**):

```bash
lune run src/Adapters/Lune/uci.luau
```

Or use `benchmarks/run_uci_engine.cmd` directly as the engine binary in Fastchess / GUI tools.

---

## License

MIT License — Copyright (c) 2026 Vu Quang Vinh. See [LICENSE](LICENSE).
