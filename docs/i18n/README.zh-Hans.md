<p align="center">
  <a href="../../README.md">English</a> |
  <a href="README.vi.md">Tiếng Việt</a> |
  <strong>简体中文</strong> |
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
  <strong>适用于 Roblox Studio 与 Lune CLI 的纯 Luau 国际象棋引擎 — NNUE Gen 3 • ~2700 Elo • 零外部 API</strong>
</p>

<p align="center">
  <a href="https://github.com/ivelanrynne/winchess-luau-engine/actions/workflows/ci.yml"><img src="https://github.com/ivelanrynne/winchess-luau-engine/actions/workflows/ci.yml/badge.svg" alt="CI" /></a>
  <a href="../../LICENSE"><img src="https://img.shields.io/badge/License-MIT-blue.svg" alt="License: MIT" /></a>
  <a href="#架构"><img src="https://img.shields.io/badge/Language-Pure%20Luau%20--!strict%20--!native-00a2ff.svg" alt="Pure Luau" /></a>
  <a href="https://github.com/ivelanrynne/winchess-luau-engine/releases"><img src="https://img.shields.io/badge/Release-winchess--luau--engine.rbxm-f59e0b.svg" alt="Release .rbxm" /></a>
  <a href="https://ivelanrynne.github.io/winchess-luau-engine/"><img src="https://img.shields.io/badge/Web%20Demo-Play%20vs%20Bot-10b981.svg" alt="Web Demo" /></a>
</p>

---

**winchess-luau-engine** 是一款零依赖的 **纯 Luau** 国际象棋引擎，可通过 **Parallel Luau Actors** 在 **Roblox Studio** 中稳定保持 **60 FPS**，同时支持 **Lune CLI**（完整 UCI 协议）。内置 **NNUE Gen 3**、**MultiPV=2 复盘分析**、精确 **KPK 残局库** 及 **1,967 局面开局库**，无需后端服务器或外部 API。

## Play & Explore Web Demo

在浏览器中直接体验深色主题展示页、一键复制快速入门与 **Chess.com 风格可交互棋盘**：

- **GitHub Pages 在线演示：** [https://ivelanrynne.github.io/winchess-luau-engine/](https://ivelanrynne.github.io/winchess-luau-engine/)
- **本地运行：** 直接用浏览器打开 `index.html`，或在仓库根目录执行 `python -m http.server 8000` 并访问 `http://localhost:8000`。

网页演示默认内置离线 JavaScript 引擎，也支持可选连接本地 `http://localhost:8080` Luau 桥接服务，直接挑战真正的 **NNUE Gen 3 Luau 引擎**。

---

## CI 实测数据与基准测试

| 项目 | 验证结果 |
| :--- | :--- |
| **Perft (MoveGen)** | **1.6M–1.86M NPS**（26/26 标准局面完全精确） |
| **Sanity 测试** | **32/32**（15 道将杀题、战术、和棋规则、时限与合法性检查） |
| **NNUE Gen 3 Golden** | **132/132** 位级完全一致（`(4 × 768 → 256) × 2 → 8`） |
| **Review 测试** | **13/13**（胜率、准确率、妙手/好棋/漏着、MultiPV=2） |
| **Staged MoveGen** | **12,977 / 12,977** 断言全部通过 |
| **棋力 (Lune VM)** | **~2700 Elo** vs Stockfish 19.0（240 局，`8+0.08`，`16 MB` Hash） |
| **Roblox 运行时** | **4.08 ms** 加载 16 个权重块，**+17.5 MB 内存**，**60 FPS** Parallel Actors |

---

## 方式 1 — 直接导入 Roblox Studio（无需 Git / Rojo / Lune）

### 步骤 1：下载 `winchess-luau-engine.rbxm`
从 [GitHub Releases](https://github.com/ivelanrynne/winchess-luau-engine/releases) 下载最新的 **`winchess-luau-engine.rbxm`**（或本地执行 `rojo build default.project.json -o winchess-luau-engine.rbxm` 生成）。

### 步骤 2：拖入 `ReplicatedStorage`
打开 **Roblox Studio**，将 `winchess-luau-engine.rbxm` 拖入 **`ReplicatedStorage`**（或右键 `ReplicatedStorage` → **Insert from File**）。根模块名为 **`WinChessEngine`**。

### 步骤 3：`Core`（服务端）与 `ClientEnginePool`（客户端）
- **服务端 (`ServerScriptService` → `Script`)：** 引入 `WinChessEngine.Core` 进行防作弊 **FIDE 规则校验**（将杀、逼和、三次重复、50 回合规则、子力不足）。
- **客户端 (`StarterPlayerScripts` → `LocalScript`)：** 引入 `WinChessEngine.Adapters.Roblox.ClientEnginePool`，通过 **Parallel Luau Actors** 在后台运行 Bot、提示、评估与复盘，保持 **60 FPS**。

#### 客户端示例 (`StarterPlayerScripts` → `LocalScript`)
```luau
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local WinChessEngine = ReplicatedStorage:WaitForChild("WinChessEngine")
local ClientEnginePool = require(
	WinChessEngine:WaitForChild("Adapters"):WaitForChild("Roblox"):WaitForChild("ClientEnginePool")
)

ClientEnginePool.Init()

local fen = "rnbqkbnr/pppppppp/8/8/4P3/8/PPPP1PPP/RNBQKBNR b KQkq e3 0 1"
ClientEnginePool.AnalyzeBotMove(fen, 2400, 1, function(res)
	if res then
		print(string.format(
			"Bot move: %d -> %d (promo=%s, eval=%d cp, depth=%d)",
			res.from, res.to, tostring(res.promo), res.whiteCp, res.depth or 0
		))
	end
end)

ClientEnginePool.getHints(fen, 250, function(hint)
	if hint then
		print(string.format("Hint: %d -> %d (%d cp)", hint.from, hint.to, hint.scoreCp))
	end
end)
```

#### 服务端校验示例 (`ServerScriptService` → `Script`)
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

---

## 方式 2 — Git / Rojo / Lune 开发者

需要 [Lune 0.11.2](https://github.com/lune-org/lune/releases/tag/v0.11.2)（可选 [Rojo 7.7.1](https://github.com/rojo-rbx/rojo/releases/tag/v7.7.1)）。

```bash
git clone https://github.com/ivelanrynne/winchess-luau-engine.git
cd winchess-luau-engine
lune run examples/01_play_bot.luau
lune run examples/02_game_review.luau
rojo build default.project.json -o winchess-luau-engine.rbxm
```

### 作为 Git Submodule 添加到 Rojo 项目

```bash
git submodule add https://github.com/ivelanrynne/winchess-luau-engine.git vendor/winchess-luau-engine
```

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

### 公共 API (`src/init.luau`)

```luau
local Engine = require("../src")

local engine = Engine.new({ hashMB = 16, useNNUE = true, useBook = false })
engine:setPosition("startpos", { "e2e4", "c7c5" })
print(engine:evaluate())
print(engine:getLegalMoves())
local res = engine:search({ movetimeMs = 250, depth = 8, elo = 2400, multiPV = 2 })
```

---

## 架构

```text
Layer 3: Runtime Adapters  -> src/Adapters/Roblox/ (Actors), src/Adapters/Lune/ (UCI)
Layer 2: Public Facade     -> src/init.luau (Engine.new, :search, :evaluate, :getHints, :reviewGame)
Layer 1: Pure Luau Core    -> src/Core/, src/Engine/ (Search, NNUE, HCE, KPK), src/Analysis/
```

## License

MIT License — Copyright (c) 2026 Vu Quang Vinh. 详见 [LICENSE](../../LICENSE)。
