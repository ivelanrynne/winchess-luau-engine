<p align="center">
  <a href="../../README.md">English</a> |
  <a href="README.vi.md">Tiếng Việt</a> |
  <a href="README.zh-Hans.md">简体中文</a> |
  <a href="README.ja.md">日本語</a> |
  <strong>한국어</strong> |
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
  <strong>Roblox Studio &amp; Lune CLI용 Pure Luau 체스 엔진 — NNUE Gen 3 • ~2700 Elo • 외부 API 제로</strong>
</p>

<p align="center">
  <a href="https://github.com/ivelanrynne/winchess-luau-engine/actions/workflows/ci.yml"><img src="https://github.com/ivelanrynne/winchess-luau-engine/actions/workflows/ci.yml/badge.svg" alt="CI" /></a>
  <a href="../../LICENSE"><img src="https://img.shields.io/badge/License-MIT-blue.svg" alt="License: MIT" /></a>
  <a href="#아키텍처"><img src="https://img.shields.io/badge/Language-Pure%20Luau%20--!strict%20--!native-00a2ff.svg" alt="Pure Luau" /></a>
  <a href="https://github.com/ivelanrynne/winchess-luau-engine/releases"><img src="https://img.shields.io/badge/Release-winchess--luau--engine.rbxm-f59e0b.svg" alt="Release .rbxm" /></a>
  <a href="https://ivelanrynne.github.io/winchess-luau-engine/"><img src="https://img.shields.io/badge/Web%20Demo-Play%20vs%20Bot-10b981.svg" alt="Web Demo" /></a>
</p>

---

**winchess-luau-engine**은 외부 서버나 API 없이 **Roblox Studio**(Parallel Luau Actors 기반 **60 FPS**)와 **Lune CLI**(UCI 지원)에서 동작하는 **Pure Luau** 체스 엔진입니다. **NNUE Gen 3**, **MultiPV=2 게임 리뷰**, **KPK Bitbase**, **1,967개 포지션 오프닝 북**을 내장하고 있습니다.

## Play & Explore Web Demo

브라우저에서 다크 모드 소개 페이지, 빠른 시작 가이드 및 **Chess.com 스타일 체스판**을 바로 체험해 보세요:

- **GitHub Pages:** [https://ivelanrynne.github.io/winchess-luau-engine/](https://ivelanrynne.github.io/winchess-luau-engine/)
- **로컬 실행:** `index.html`을 직접 열거나 `python -m http.server 8000` 후 `http://localhost:8000`으로 접속하세요.

---

## CI 검증 지표 및 벤치마크

| 항목 | 검증 결과 |
| :--- | :--- |
| **Perft (MoveGen)** | **1.6M–1.86M NPS** (26/26 표준 포지션 정확) |
| **Sanity 테스트** | **32/32** (메이트 퍼즐 15개, 전술, 무승부, 시간 제어, 합법 수 보장) |
| **NNUE Gen 3 Golden** | **132/132** 비트 단위 일치 (`(4 × 768 → 256) × 2 → 8`) |
| **Review 테스트** | **13/13** (승률, 정확도, Brilliant/Great/Blunder, MultiPV=2) |
| **Staged MoveGen** | **12,977 / 12,977** 어서션 통과 |
| **기력 (Lune VM)** | **~2700 Elo** vs Stockfish 19.0 (240판, `8+0.08`, `16 MB` Hash) |
| **Roblox 런타임** | 16개 가중치 청크 **4.08 ms** 초기화, **+17.5 MB RAM**, **60 FPS** |

---

## 방법 1 — Roblox Studio에 바로 적용 (Git / Rojo / Lune 불필요)

### 1단계: `winchess-luau-engine.rbxm` 다운로드
[GitHub Releases](https://github.com/ivelanrynne/winchess-luau-engine/releases)에서 **`winchess-luau-engine.rbxm`** 파일을 다운로드합니다(또는 `rojo build default.project.json -o winchess-luau-engine.rbxm`).

### 2단계: `ReplicatedStorage`에 드래그 앤 드롭
**Roblox Studio**를 열고 `winchess-luau-engine.rbxm`을 **`ReplicatedStorage`**에 넣으면 루트 모듈이 **`WinChessEngine`**으로 추가됩니다.

### 3단계: `Core`(서버) vs `ClientEnginePool`(클라이언트)
- **서버 (`ServerScriptService` → `Script`):** `WinChessEngine.Core`로 FIDE 규칙 검증을 수행합니다.
- **클라이언트 (`StarterPlayerScripts` → `LocalScript`):** `WinChessEngine.Adapters.Roblox.ClientEnginePool`로 Bot/힌트/평가/리뷰를 Parallel Luau Actors에서 60 FPS로 실행합니다.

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

## 방법 2 — Git / Rojo / Lune 개발자

[Lune 0.11.2](https://github.com/lune-org/lune/releases/tag/v0.11.2)가 필요합니다.

```bash
git clone https://github.com/ivelanrynne/winchess-luau-engine.git
cd winchess-luau-engine
lune run examples/01_play_bot.luau
lune run examples/02_game_review.luau
rojo build default.project.json -o winchess-luau-engine.rbxm
```

### Rojo 프로젝트 Git Submodule 연동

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

## 아키텍처

```text
Layer 3: Runtime Adapters  -> src/Adapters/Roblox/ (Actors), src/Adapters/Lune/ (UCI)
Layer 2: Public Facade     -> src/init.luau (Engine.new, :search, :evaluate, :getHints, :reviewGame)
Layer 1: Pure Luau Core    -> src/Core/, src/Engine/ (Search, NNUE, HCE, KPK), src/Analysis/
```

## License

MIT License — Copyright (c) 2026 Vu Quang Vinh. [LICENSE](../../LICENSE)를 참조하세요.
