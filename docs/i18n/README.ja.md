<p align="center">
  <a href="../../README.md">English</a> |
  <a href="README.vi.md">Tiếng Việt</a> |
  <a href="README.zh-Hans.md">简体中文</a> |
  <strong>日本語</strong> |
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
  <strong>Roblox Studio &amp; Lune CLI 向け Pure Luau チェスエンジン — NNUE Gen 3 • ~2700 Elo • 外部 API 不要</strong>
</p>

<p align="center">
  <a href="https://github.com/ivelanrynne/winchess-luau-engine/actions/workflows/ci.yml"><img src="https://github.com/ivelanrynne/winchess-luau-engine/actions/workflows/ci.yml/badge.svg" alt="CI" /></a>
  <a href="../../LICENSE"><img src="https://img.shields.io/badge/License-MIT-blue.svg" alt="License: MIT" /></a>
  <a href="#アーキテクチャ"><img src="https://img.shields.io/badge/Language-Pure%20Luau%20--!strict%20--!native-00a2ff.svg" alt="Pure Luau" /></a>
  <a href="https://github.com/ivelanrynne/winchess-luau-engine/releases"><img src="https://img.shields.io/badge/Release-winchess--luau--engine.rbxm-f59e0b.svg" alt="Release .rbxm" /></a>
  <a href="https://ivelanrynne.github.io/winchess-luau-engine/"><img src="https://img.shields.io/badge/Web%20Demo-Play%20vs%20Bot-10b981.svg" alt="Web Demo" /></a>
</p>

---

**winchess-luau-engine** は、外部サーバーや API を一切必要としない **Pure Luau** チェスエンジンです。Parallel Luau Actors により **Roblox Studio** で **60 FPS** を維持し、**Lune CLI** では UCI プロトコルに完全対応します。**NNUE Gen 3**、**MultiPV=2 ゲームレビュー**、**KPK Bitbase**、**1,967 局面の定跡ブック**を搭載しています。

## Play & Explore Web Demo

ブラウザ上でダークモード紹介ページ、コピー可能なクイックスタート、**Chess.com 風の対戦ボード**を試せます：

- **GitHub Pages:** [https://ivelanrynne.github.io/winchess-luau-engine/](https://ivelanrynne.github.io/winchess-luau-engine/)
- **ローカル起動:** `index.html` を直接ブラウザで開くか、`python -m http.server 8000` を実行して `http://localhost:8000` を開いてください。

---

## CI 検証結果とベンチマーク

| 項目 | 検証結果 |
| :--- | :--- |
| **Perft (MoveGen)** | **1.6M–1.86M NPS**（26/26 標準局面で完全一致） |
| **Sanity テスト** | **32/32**（詰み問題 15 問、戦術、引き分け、時間制御、合法手保証） |
| **NNUE Gen 3 Golden** | **132/132** ビット完全一致（`(4 × 768 → 256) × 2 → 8`） |
| **Review テスト** | **13/13**（勝率、精度、Brilliant/Great/Blunder、MultiPV=2） |
| **Staged MoveGen** | **12,977 / 12,977** アサーション合格 |
| **棋力 (Lune VM)** | **~2700 Elo** vs Stockfish 19.0（240 局、`8+0.08`、`16 MB` Hash） |
| **Roblox ランタイム** | 16 ウェイトチャンク **4.08 ms** 初期化、**+17.5 MB RAM**、**60 FPS** |

---

## 方法 1 — Roblox Studio に直接導入（Git / Rojo / Lune 不要）

### ステップ 1：`winchess-luau-engine.rbxm` をダウンロード
[GitHub Releases](https://github.com/ivelanrynne/winchess-luau-engine/releases) から **`winchess-luau-engine.rbxm`** を取得します（または `rojo build default.project.json -o winchess-luau-engine.rbxm` でビルド）。

### ステップ 2：`ReplicatedStorage` にインポート
**Roblox Studio** を開き、`winchess-luau-engine.rbxm` を **`ReplicatedStorage`** にドラッグ＆ドロップします（または右クリック → **Insert from File**）。ルートモジュール名は **`WinChessEngine`** です。

### ステップ 3：`Core`（サーバー）と `ClientEnginePool`（クライアント）
- **サーバー (`ServerScriptService` → `Script`)：** `WinChessEngine.Core` で FIDE ルール検証を実行。
- **クライアント (`StarterPlayerScripts` → `LocalScript`)：** `WinChessEngine.Adapters.Roblox.ClientEnginePool` で Bot 探索・ヒント・評価・レビューを Parallel Luau Actors 上で非同期実行。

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
		print(string.format("Bot move: %d -> %d (eval=%d cp, depth=%d)", res.from, res.to, res.whiteCp, res.depth or 0))
	end
end)

ClientEnginePool.getHints(fen, 250, function(hint)
	if hint then
		print(string.format("Hint: %d -> %d (%d cp)", hint.from, hint.to, hint.scoreCp))
	end
end)
```

---

## 方法 2 — Git / Rojo / Lune 開発者向け

[Lune 0.11.2](https://github.com/lune-org/lune/releases/tag/v0.11.2) が必要です。

```bash
git clone https://github.com/ivelanrynne/winchess-luau-engine.git
cd winchess-luau-engine
lune run examples/01_play_bot.luau
lune run examples/02_game_review.luau
rojo build default.project.json -o winchess-luau-engine.rbxm
```

### Rojo プロジェクトへの Git Submodule 追加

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

---

## アーキテクチャ

```text
Layer 3: Runtime Adapters  -> src/Adapters/Roblox/ (Actors), src/Adapters/Lune/ (UCI)
Layer 2: Public Facade     -> src/init.luau (Engine.new, :search, :evaluate, :getHints, :reviewGame)
Layer 1: Pure Luau Core    -> src/Core/, src/Engine/ (Search, NNUE, HCE, KPK), src/Analysis/
```

## License

MIT License — Copyright (c) 2026 Vu Quang Vinh. [LICENSE](../../LICENSE) をご覧ください。
