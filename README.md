<p align="center">
  <strong>English</strong> |
  <a href="docs/i18n/README.vi.md">Tiếng Việt</a> |
  <a href="docs/i18n/README.zh-Hans.md">简体中文</a> |
  <a href="docs/i18n/README.ja.md">日本語</a> |
  <a href="docs/i18n/README.ko.md">한국어</a> |
  <a href="docs/i18n/README.es.md">Español</a> |
  <a href="docs/i18n/README.pt.md">Português</a> |
  <a href="docs/i18n/README.fr.md">Français</a> |
  <a href="docs/i18n/README.de.md">Deutsch</a>
</p>

<p align="center">
  <img src="assets/logo.png" alt="Win-Chess Luau Engine Logo" width="160" style="border-radius: 20px;" />
</p>

<h1 align="center">winchess-luau-engine</h1>

<p align="center">
  <strong>Pure Luau Chess Engine for Roblox Studio &amp; Lune CLI — NNUE Gen 3 • ~2700 Elo • Zero External APIs</strong>
</p>

<p align="center">
  <a href="https://github.com/ivelanrynne/winchess-luau-engine/actions/workflows/ci.yml"><img src="https://github.com/ivelanrynne/winchess-luau-engine/actions/workflows/ci.yml/badge.svg" alt="CI" /></a>
  <a href="LICENSE"><img src="https://img.shields.io/badge/License-MIT-blue.svg" alt="License: MIT" /></a>
  <a href="#architecture"><img src="https://img.shields.io/badge/Language-Pure%20Luau%20--!strict%20--!native-00a2ff.svg" alt="Pure Luau" /></a>
  <a href="https://github.com/ivelanrynne/winchess-luau-engine/releases"><img src="https://img.shields.io/badge/Release-winchess--luau--engine.rbxm-f59e0b.svg" alt="Release .rbxm" /></a>
  <a href="https://ivelanrynne.github.io/winchess-luau-engine/"><img src="https://img.shields.io/badge/Web%20Demo-Play%20vs%20Bot-10b981.svg" alt="Web Demo" /></a>
</p>

---

A high-performance, zero-dependency **Pure Luau** chess engine engineered to run natively inside **Roblox Studio** (at a smooth **60 FPS** via Parallel Luau Actors) and **Lune CLI** (with full UCI protocol support). Features **NNUE Gen 3**, **MultiPV=2 Game Review**, exact **KPK Bitbase**, and a **1,967-position Opening Book** — no backend server, no HttpService, no API costs.

## Play & Explore Web Demo

Try the interactive dark-mode showcase, copy-paste quick-start guide, and **Chess.com-style playable board** directly in your browser:

- **Live GitHub Pages:** [https://ivelanrynne.github.io/winchess-luau-engine/](https://ivelanrynne.github.io/winchess-luau-engine/)
- **Run locally:** open `index.html` directly in any modern browser, or serve the repo root with a static server (e.g. `python -m http.server 8000` and visit `http://localhost:8000`).

The web demo ships with an offline JavaScript engine mode out of the box and supports an optional local Luau bridge at `http://localhost:8080` to play directly against the real **NNUE Gen 3 Luau Engine**.

---

## Verified CI Metrics & Benchmarks

| Metric | Verified Result |
| :--- | :--- |
| **Perft (MoveGen)** | **1.6M–1.86M NPS** (26/26 standard positions exact) |
| **Sanity Suite** | **32/32** (15 mate puzzles, tactics, draw logic, time limits, root legality) |
| **NNUE Gen 3 Golden** | **132/132** bit-exact parity (`(4 × 768 → 256) × 2 → 8`) |
| **Review Test** | **13/13** (Win%, accuracy, Brilliant/Great/Blunder, MultiPV=2) |
| **Staged MoveGen** | **12,977 / 12,977** assertions passed |
| **Strength (Lune VM)** | **~2700 Elo** vs Stockfish 19.0 (240-game gauntlet, `8+0.08`, `16 MB` Hash) |
| **Roblox Runtime** | **4.08 ms** init (16 weight chunks), **+17.5 MB RAM**, **60 FPS** Parallel Actors |

### 240-Game Gauntlet vs Stockfish 19.0 (`Lune 0.11.2`, `8+0.08`, `16 MB` Hash, `openings_balanced.epd`)

| Opponent | Games | W - D - L | Score | Elo Diff | Est. Elo |
| :--- | :---: | :---: | :---: | :---: | :---: |
| Stockfish 19.0 (`UCI_Elo=2700`) | 60 | 27 - 12 - 21 | 55.00% | +34.9 | ~2735 |
| Stockfish 19.0 (`UCI_Elo=2800`) | 60 | 12 - 15 - 33 | 32.50% | -127.0 | ~2673 |
| Stockfish 19.0 (`UCI_Elo=2900`) | 60 | 4 - 14 - 42 | 18.33% | -259.5 | ~2640 |
| Stockfish 19.0 (`UCI_Elo=3000`) | 60 | 3 - 14 - 43 | 16.67% | -279.6 | ~2720 |

---

## Method 1 — Direct Roblox Studio Setup (No Git / Rojo / Lune Required)

### Step 1: Download `winchess-luau-engine.rbxm`
Download the latest prebuilt **`winchess-luau-engine.rbxm`** from [GitHub Releases](https://github.com/ivelanrynne/winchess-luau-engine/releases) *(or build it locally with `rojo build default.project.json -o winchess-luau-engine.rbxm`)*.

### Step 2: Import into `ReplicatedStorage`
Open **Roblox Studio**, then drag and drop `winchess-luau-engine.rbxm` into **`ReplicatedStorage`** (or right-click `ReplicatedStorage` → **Insert from File**). The root ModuleScript will appear as **`WinChessEngine`**.

### Step 3: Understand `Core` (Server) vs `ClientEnginePool` (Client)
- **Server (`ServerScriptService` → `Script`):** Require `WinChessEngine.Core` to run deterministic **FIDE rule validation** (checkmate, stalemate, threefold repetition, 50-move rule, insufficient material) with zero cheating risk.
- **Client (`StarterPlayerScripts` → `LocalScript`):** Require `WinChessEngine.Adapters.Roblox.ClientEnginePool` to run Bot search, Hints, Evaluation, and Game Review inside **Parallel Luau Actors** — keeping your game locked at **60 FPS**.

#### Client Example (`StarterPlayerScripts` → `LocalScript`)
```luau
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local WinChessEngine = ReplicatedStorage:WaitForChild("WinChessEngine")
local ClientEnginePool = require(
	WinChessEngine:WaitForChild("Adapters"):WaitForChild("Roblox"):WaitForChild("ClientEnginePool")
)

-- Initialize 1 Interactive Actor (16 MB TT, 3.5 ms yield) + 1..2 Review Actors (3 ms yield)
ClientEnginePool.Init()

-- Request a Bot move asynchronously (60 FPS non-blocking)
local fen = "rnbqkbnr/pppppppp/8/8/4P3/8/PPPP1PPP/RNBQKBNR b KQkq e3 0 1"
ClientEnginePool.AnalyzeBotMove(fen, 2400, 1, function(res)
	if res then
		print(string.format(
			"Bot move: %d -> %d (promo=%s, eval=%d cp, depth=%d)",
			res.from, res.to, tostring(res.promo), res.whiteCp, res.depth or 0
		))
	end
end)

-- Request a Hint (alias: ClientEnginePool.AnalyzeHint)
ClientEnginePool.getHints(fen, 250, function(hint)
	if hint then
		print(string.format("Hint: %d -> %d (%d cp)", hint.from, hint.to, hint.scoreCp))
	end
end)

-- Cancel all active background jobs when starting a new match:
-- ClientEnginePool.cancelAll()
```

#### Server Validation Example (`ServerScriptService` → `Script`)
```luau
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Core = require(ReplicatedStorage:WaitForChild("WinChessEngine"):WaitForChild("Core"))

local pos = Core.Position.Start()
local fromSq = Core.Types.AlgebraicToSquare("e2")
local toSq = Core.Types.AlgebraicToSquare("e4")

if fromSq and toSq then
	local move = Core.MoveGen.FindLegalMove(pos, fromSq, toSq, nil)
	if move then
		Core.Position.MakeMove(pos, move)
		local status = Core.GameRules.Status(pos)
		print("FEN:", Core.Position.ToFEN(pos), "| Over:", status.over, "| InCheck:", status.inCheck)
	end
end
```

#### `ClientEnginePool` Async API Reference

| Function | Parameters | Callback / Result |
| :--- | :--- | :--- |
| `Init()` | — | Boots Interactive & Review Parallel Actors |
| `AnalyzeBotMove` | `fen, elo, plyCount, onComplete` | `{ from, to, promo?, whiteCp, depth?, nodes?, timeMs?, isBook? }` |
| `AnalyzeHint` (`getHints`) | `fen, timeLimitMs?, onComplete` | `{ from, to, promo?, scoreCp, depth }` |
| `evaluate` | `fen, onComplete` | `whiteCp?, evalFraction?` |
| `AnalyzePosition` (`search`) | `fen, { maxDepth?, timeLimitMs? }?, onComplete` | `{ whiteCp, evalFraction, bestFrom?, bestTo?, bestSan?, depth, nodes, yields }` |
| `AnalyzeGame` (`reviewGame`) | `initialFen, moves, opts?, onPlyProgress?, onComplete?` | Full MultiPV=2 parallel game review |
| `CancelAll` (`cancelAll`) | — | Cancels active Interactive & Review jobs |

---

## Method 2 — Git / Rojo / Lune CLI Developers

Requires [Lune 0.11.2](https://github.com/lune-org/lune/releases/tag/v0.11.2) and optionally [Rojo 7.7.1](https://github.com/rojo-rbx/rojo/releases/tag/v7.7.1).

```bash
git clone https://github.com/ivelanrynne/winchess-luau-engine.git
cd winchess-luau-engine

# Play / search example
lune run examples/01_play_bot.luau

# Full MultiPV=2 Game Review example
lune run examples/02_game_review.luau

# Build Roblox model (.rbxm)
rojo build default.project.json -o winchess-luau-engine.rbxm
```

### Add as a Git Submodule in a Rojo Project

```bash
git submodule add https://github.com/ivelanrynne/winchess-luau-engine.git vendor/winchess-luau-engine
```

Reference `src` inside your project's `default.project.json`:

```json
{
  "name": "MyChessGame",
  "tree": {
    "$className": "DataModel",
    "ReplicatedStorage": {
      "WinChessEngine": {
        "$path": "vendor/winchess-luau-engine/src"
      }
    }
  }
}
```

### Public Facade API (`src/init.luau`)

```luau
local Engine = require("../src")

local engine = Engine.new({ hashMB = 16, useNNUE = true, useBook = false })
engine:setPosition("startpos", { "e2e4", "c7c5" })
print(engine:evaluate())      -- Static NNUE evaluation (cp)
print(engine:getLegalMoves()) -- Legal moves in UCI notation

local res = engine:search({ movetimeMs = 250, depth = 8, elo = 2400, multiPV = 2 })
-- res = { bestMove, secondBestMove?, scoreCp, secondBestScoreCp?, depth, nodes, nps, pv }
```

| Method | Parameters | Returns |
| :--- | :--- | :--- |
| `Engine.new` | `{ hashMB?, useNNUE?, useBook? }?` | Engine instance |
| `:reset()` | — | — |
| `:setPosition` | `fen` (or `"startpos"`), `movesUci?` | `boolean` |
| `:getLegalMoves` | — | `{ string }` (UCI) |
| `:evaluate` | — | `number` (cp) |
| `:search` | `{ movetimeMs?, depth?, elo?, multiPV?, useBook? }?` | `SearchOutput` |
| `:getHints` | `{ movetimeMs?, depth?, multiPV? }?` (default: 250ms, depth 10, MultiPV 2) | `SearchOutput` |
| `:reviewGame` | `movesUci`, `ReviewOptions?` (`depth`, `movetimeMs`, `onProgress`) | `ReviewResult` |

### Core Tests & UCI Engine

```bash
lune run tests/perft.luau
lune run tests/rules_edge_test.luau
lune run tests/sanity.luau
lune run tests/nnue_golden.luau
lune run tests/review_test.luau
lune run tests/staged_movegen_test.luau

# Launch UCI protocol (for Fastchess / Arena / BanksiaGUI)
lune run src/Adapters/Lune/uci.luau
```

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

## License

MIT License — Copyright (c) 2026 Vu Quang Vinh. See [LICENSE](LICENSE).
