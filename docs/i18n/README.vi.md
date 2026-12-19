<p align="center">
  <a href="../../README.md">English</a> |
  <strong>Tiếng Việt</strong> |
  <a href="README.zh-Hans.md">简体中文</a> |
  <a href="README.ja.md">日本語</a> |
  <a href="README.ko.md">한국어</a> |
  <a href="README.es.md">Español</a> |
  <a href="README.pt.md">Português</a> |
  <a href="README.fr.md">Français</a> |
  <a href="README.de.md">Deutsch</a>
</p>

<p align="center">
  <img src="../../assets/logo.png" alt="Win-Chess Luau Engine Logo" width="160" style="border-radius: 20px;" />
</p>

<h1 align="center">winchess-luau-engine</h1>

<p align="center">
  <strong>Chess Engine Pure Luau cho Roblox Studio &amp; Lune CLI — NNUE Gen 3 • ~2700 Elo • Không cần API ngoài</strong>
</p>

<p align="center">
  <a href="https://github.com/ivelanrynne/winchess-luau-engine/actions/workflows/ci.yml"><img src="https://github.com/ivelanrynne/winchess-luau-engine/actions/workflows/ci.yml/badge.svg" alt="CI" /></a>
  <a href="../../LICENSE"><img src="https://img.shields.io/badge/License-MIT-blue.svg" alt="License: MIT" /></a>
  <a href="#kiến-trúc-architecture"><img src="https://img.shields.io/badge/Language-Pure%20Luau%20--!strict%20--!native-00a2ff.svg" alt="Pure Luau" /></a>
  <a href="https://github.com/ivelanrynne/winchess-luau-engine/releases"><img src="https://img.shields.io/badge/Release-winchess--luau--engine.rbxm-f59e0b.svg" alt="Release .rbxm" /></a>
  <a href="https://ivelanrynne.github.io/winchess-luau-engine/"><img src="https://img.shields.io/badge/Web%20Demo-Play%20vs%20Bot-10b981.svg" alt="Web Demo" /></a>
</p>

---

**winchess-luau-engine** là chess engine viết hoàn toàn bằng **Pure Luau** không phụ thuộc thư viện hay server ngoài, chạy trực tiếp trong **Roblox Studio** ở mức **60 FPS** mượt mà nhờ Parallel Luau Actors và trên **Lune CLI** (hỗ trợ đầy đủ chuẩn UCI). Tích hợp **NNUE Gen 3**, **Game Review MultiPV=2**, **KPK Bitbase** chính xác và **Opening Book 1.967 thế cờ**.

## Play & Explore Web Demo

Trải nghiệm trang giới thiệu dark mode, hướng dẫn copy-paste nhanh và **bàn cờ đánh thử kiểu Chess.com** ngay trên trình duyệt:

- **GitHub Pages trực tuyến:** [https://ivelanrynne.github.io/winchess-luau-engine/](https://ivelanrynne.github.io/winchess-luau-engine/)
- **Chạy localhost:** mở trực tiếp file `index.html` bằng trình duyệt, hoặc chạy server tĩnh tại thư mục gốc (`python -m http.server 8000` rồi mở `http://localhost:8000`).

Web demo có sẵn engine JavaScript chạy offline ngay lập tức và hỗ trợ kết nối tùy chọn tới bridge Luau cục bộ tại `http://localhost:8080` để đấu trực tiếp với **NNUE Gen 3 Luau Engine** thật.

---

## Số liệu kiểm chứng thực tế từ CI

| Hạng mục | Kết quả kiểm chứng |
| :--- | :--- |
| **Perft (MoveGen)** | **1.6M–1.86M NPS** (26/26 thế cờ chuẩn chính xác tuyệt đối) |
| **Sanity Suite** | **32/32** (15 bài chiếu hết, chiến thuật, hòa, giới hạn thời gian, hợp lệ nước đi gốc) |
| **NNUE Gen 3 Golden** | **132/132** bit-exact (`(4 × 768 → 256) × 2 → 8`) |
| **Review Test** | **13/13** (Win%, độ chính xác, Brilliant/Great/Blunder, MultiPV=2) |
| **Staged MoveGen** | **12.977/12.977** assertions passed |
| **Độ mạnh (Lune VM)** | **~2700 Elo** đấu với Stockfish 19.0 (240 ván gauntlet, `8+0.08`, `16 MB` Hash) |
| **Roblox Runtime** | Khởi tạo 16 chunk trọng số trong **4.08 ms**, **+17.5 MB RAM**, **60 FPS** Parallel Actors |

### Gauntlet 240 ván vs Stockfish 19.0 (`Lune 0.11.2`, `8+0.08`, `16 MB` Hash, `openings_balanced.epd`)

| Đối thủ | Số ván | W - D - L | Điểm | Chênh Elo | Elo ước tính |
| :--- | :---: | :---: | :---: | :---: | :---: |
| Stockfish 19.0 (`UCI_Elo=2700`) | 60 | 27 - 12 - 21 | 55.00% | +34.9 | ~2735 |
| Stockfish 19.0 (`UCI_Elo=2800`) | 60 | 12 - 15 - 33 | 32.50% | -127.0 | ~2673 |
| Stockfish 19.0 (`UCI_Elo=2900`) | 60 | 4 - 14 - 42 | 18.33% | -259.5 | ~2640 |
| Stockfish 19.0 (`UCI_Elo=3000`) | 60 | 3 - 14 - 43 | 16.67% | -279.6 | ~2720 |

---

## Cách 1 — Áp dụng thẳng vào Roblox Studio (KHÔNG cần Git / Rojo / Lune)

### Bước 1: Tải file `winchess-luau-engine.rbxm`
Tải file **`winchess-luau-engine.rbxm`** mới nhất tại [GitHub Releases](https://github.com/ivelanrynne/winchess-luau-engine/releases) *(hoặc tự build bằng lệnh `rojo build default.project.json -o winchess-luau-engine.rbxm`)*.

### Bước 2: Kéo thả vào `ReplicatedStorage`
Mở **Roblox Studio** → kéo thả `winchess-luau-engine.rbxm` vào **`ReplicatedStorage`** (hoặc chuột phải `ReplicatedStorage` → **Insert from File**). Module gốc sẽ có tên **`WinChessEngine`**.

### Bước 3: Phân biệt `Core` (Server) và `ClientEnginePool` (Client)
- **Server (`ServerScriptService` → `Script`):** Dùng `WinChessEngine.Core` để kiểm tra luật FIDE (chiếu hết, hết nước đi, lặp nước 3 lần, luật 50 nước, không đủ lực lượng) chống gian lận.
- **Client (`StarterPlayerScripts` → `LocalScript`):** Dùng `WinChessEngine.Adapters.Roblox.ClientEnginePool` để chạy Bot, Hint, Eval và Game Review trên **Parallel Luau Actors**, giữ game mượt **60 FPS** không khựng khung hình.

#### Code Client (`StarterPlayerScripts` → `LocalScript`)
```luau
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local WinChessEngine = ReplicatedStorage:WaitForChild("WinChessEngine")
local ClientEnginePool = require(
	WinChessEngine:WaitForChild("Adapters"):WaitForChild("Roblox"):WaitForChild("ClientEnginePool")
)

-- Khởi tạo 1 Interactive Actor (16 MB TT, yield 3.5 ms) + 1..2 Review Actors (yield 3 ms)
ClientEnginePool.Init()

-- Gọi Bot tìm nước đi bất đồng bộ (không block 60 FPS)
local fen = "rnbqkbnr/pppppppp/8/8/4P3/8/PPPP1PPP/RNBQKBNR b KQkq e3 0 1"
ClientEnginePool.AnalyzeBotMove(fen, 2400, 1, function(res)
	if res then
		print(string.format(
			"Bot move: %d -> %d (promo=%s, eval=%d cp, depth=%d)",
			res.from, res.to, tostring(res.promo), res.whiteCp, res.depth or 0
		))
	end
end)

-- Gọi gợi ý nước đi (alias: ClientEnginePool.AnalyzeHint)
ClientEnginePool.getHints(fen, 250, function(hint)
	if hint then
		print(string.format("Hint: %d -> %d (%d cp)", hint.from, hint.to, hint.scoreCp))
	end
end)

-- Hủy toàn bộ tác vụ nền khi bắt đầu ván mới:
-- ClientEnginePool.cancelAll()
```

#### Code kiểm tra luật FIDE trên Server (`ServerScriptService` → `Script`)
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

#### Bảng hàm async `ClientEnginePool`

| Hàm | Tham số | Callback / Kết quả |
| :--- | :--- | :--- |
| `Init()` | — | Khởi tạo Interactive & Review Parallel Actors |
| `AnalyzeBotMove` | `fen, elo, plyCount, onComplete` | `{ from, to, promo?, whiteCp, depth?, nodes?, timeMs?, isBook? }` |
| `AnalyzeHint` (`getHints`) | `fen, timeLimitMs?, onComplete` | `{ from, to, promo?, scoreCp, depth }` |
| `evaluate` | `fen, onComplete` | `whiteCp?, evalFraction?` |
| `AnalyzePosition` (`search`) | `fen, { maxDepth?, timeLimitMs? }?, onComplete` | `{ whiteCp, evalFraction, bestFrom?, bestTo?, bestSan?, depth, nodes, yields }` |
| `AnalyzeGame` (`reviewGame`) | `initialFen, moves, opts?, onPlyProgress?, onComplete?` | Phân tích ván đấu MultiPV=2 song song |
| `CancelAll` (`cancelAll`) | — | Hủy mọi job đang chạy |

---

## Cách 2 — Dành cho Dev Git / Rojo / Lune

Yêu cầu [Lune 0.11.2](https://github.com/lune-org/lune/releases/tag/v0.11.2) và tùy chọn [Rojo 7.7.1](https://github.com/rojo-rbx/rojo/releases/tag/v7.7.1).

```bash
git clone https://github.com/ivelanrynne/winchess-luau-engine.git
cd winchess-luau-engine

# Chạy ví dụ tìm nước đi / Bot
lune run examples/01_play_bot.luau

# Chạy ví dụ Game Review MultiPV=2
lune run examples/02_game_review.luau

# Build file .rbxm cho Roblox Studio
rojo build default.project.json -o winchess-luau-engine.rbxm
```

### Gắn làm Git Submodule trong dự án Rojo

```bash
git submodule add https://github.com/ivelanrynne/winchess-luau-engine.git vendor/winchess-luau-engine
```

Cấu hình `default.project.json` trỏ vào `src`:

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
print(engine:evaluate())      -- Điểm đánh giá tĩnh NNUE (cp)
print(engine:getLegalMoves()) -- Danh sách nước đi hợp lệ dạng UCI

local res = engine:search({ movetimeMs = 250, depth = 8, elo = 2400, multiPV = 2 })
-- res = { bestMove, secondBestMove?, scoreCp, secondBestScoreCp?, depth, nodes, nps, pv }
```

| Hàm | Tham số | Trả về |
| :--- | :--- | :--- |
| `Engine.new` | `{ hashMB?, useNNUE?, useBook? }?` | instance |
| `:reset()` | — | — |
| `:setPosition` | `fen` (hoặc `"startpos"`), `movesUci?` | `boolean` |
| `:getLegalMoves` | — | `{ string }` (UCI) |
| `:evaluate` | — | `number` (cp) |
| `:search` | `{ movetimeMs?, depth?, elo?, multiPV?, useBook? }?` | `SearchOutput` |
| `:getHints` | `{ movetimeMs?, depth?, multiPV? }?` (mặc định 250ms, depth 10, MultiPV 2) | `SearchOutput` |
| `:reviewGame` | `movesUci`, `ReviewOptions?` (`depth`, `movetimeMs`, `onProgress`) | `ReviewResult` |

### Lệnh kiểm chứng & chạy UCI

```bash
lune run tests/perft.luau
lune run tests/rules_edge_test.luau
lune run tests/sanity.luau
lune run tests/nnue_golden.luau
lune run tests/review_test.luau
lune run tests/staged_movegen_test.luau

# Khởi chạy chuẩn UCI (Fastchess / Arena / BanksiaGUI)
lune run src/Adapters/Lune/uci.luau
```

---

## Kiến trúc (Architecture)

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

MIT License — Copyright (c) 2026 Vu Quang Vinh. Xem [LICENSE](../../LICENSE).
