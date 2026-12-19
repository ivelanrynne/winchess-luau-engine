<p align="center">
  <a href="../../README.md">English</a> |
  <a href="README.vi.md">Tiếng Việt</a> |
  <a href="README.zh-Hans.md">简体中文</a> |
  <a href="README.ja.md">日本語</a> |
  <a href="README.ko.md">한국어</a> |
  <strong>Español</strong> |
  <a href="README.pt.md">Português</a> |
  <a href="README.fr.md">Français</a> |
  <a href="README.de.md">Deutsch</a>
</p>

<p align="center">
  <img src="../../assets/logo.png" alt="Win-Chess Luau Engine Logo" width="160" style="border-radius: 20px;" />
</p>

<h1 align="center">winchess-luau-engine</h1>

<p align="center">
  <strong>Motor de ajedrez Pure Luau para Roblox Studio y Lune CLI — NNUE Gen 3 • ~2700 Elo • Cero APIs externas</strong>
</p>

<p align="center">
  <a href="https://github.com/ivelanrynne/winchess-luau-engine/actions/workflows/ci.yml"><img src="https://github.com/ivelanrynne/winchess-luau-engine/actions/workflows/ci.yml/badge.svg" alt="CI" /></a>
  <a href="../../LICENSE"><img src="https://img.shields.io/badge/License-MIT-blue.svg" alt="License: MIT" /></a>
  <a href="#arquitectura"><img src="https://img.shields.io/badge/Language-Pure%20Luau%20--!strict%20--!native-00a2ff.svg" alt="Pure Luau" /></a>
  <a href="https://github.com/ivelanrynne/winchess-luau-engine/releases"><img src="https://img.shields.io/badge/Release-winchess--luau--engine.rbxm-f59e0b.svg" alt="Release .rbxm" /></a>
  <a href="https://ivelanrynne.github.io/winchess-luau-engine/"><img src="https://img.shields.io/badge/Web%20Demo-Play%20vs%20Bot-10b981.svg" alt="Web Demo" /></a>
</p>

---

Motor de ajedrez **Pure Luau** sin dependencias ni APIs externas, diseñado para **Roblox Studio** (a **60 FPS** fluidos mediante Parallel Luau Actors) y **Lune CLI** (protocolo UCI completo). Incluye **NNUE Gen 3**, **Game Review MultiPV=2**, **KPK Bitbase** exacto y un **libro de aperturas de 1.967 posiciones**.

## Play & Explore Web Demo

- **GitHub Pages:** [https://ivelanrynne.github.io/winchess-luau-engine/](https://ivelanrynne.github.io/winchess-luau-engine/)
- **Ejecutar en local:** abre `index.html` directamente en tu navegador o ejecuta `python -m http.server 8000` y visita `http://localhost:8000`.

---

## Métricas Verificadas en CI

| Métrica | Resultado Verificado |
| :--- | :--- |
| **Perft (MoveGen)** | **1.6M–1.86M NPS** (26/26 posiciones estándar exactas) |
| **Sanity Suite** | **32/32** (15 mates, táctica, tablas, tiempo y legalidad) |
| **NNUE Gen 3 Golden** | **132/132** bit-exact (`(4 × 768 → 256) × 2 → 8`) |
| **Review Test** | **13/13** (Win%, precisión, Brilliant/Great/Blunder, MultiPV=2) |
| **Staged MoveGen** | **12.977/12.977** assertions pasadas |
| **Fuerza (Lune VM)** | **~2700 Elo** vs Stockfish 19.0 (240 partidas, `8+0.08`, `16 MB` Hash) |
| **Roblox Runtime** | **4.08 ms** init (16 chunks), **+17.5 MB RAM**, **60 FPS** Parallel Actors |

---

## Método 1 — Directamente en Roblox Studio (Sin Git / Rojo / Lune)

### Paso 1: Descargar `winchess-luau-engine.rbxm`
Descarga **`winchess-luau-engine.rbxm`** desde [GitHub Releases](https://github.com/ivelanrynne/winchess-luau-engine/releases) *(o compílalo con `rojo build default.project.json -o winchess-luau-engine.rbxm`)*.

### Paso 2: Arrastrar a `ReplicatedStorage`
Abre **Roblox Studio** y arrastra `winchess-luau-engine.rbxm` dentro de **`ReplicatedStorage`** (o clic derecho → **Insert from File**). El módulo raíz se llamará **`WinChessEngine`**.

### Paso 3: `Core` (Servidor) vs `ClientEnginePool` (Cliente)
- **Servidor (`ServerScriptService` → `Script`):** `WinChessEngine.Core` valida reglas FIDE sin posibilidad de trampas.
- **Cliente (`StarterPlayerScripts` → `LocalScript`):** `WinChessEngine.Adapters.Roblox.ClientEnginePool` ejecuta Bot, pistas y análisis en **Parallel Luau Actors** sin bajar de **60 FPS**.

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

## Método 2 — Desarrolladores Git / Rojo / Lune

Requiere [Lune 0.11.2](https://github.com/lune-org/lune/releases/tag/v0.11.2).

```bash
git clone https://github.com/ivelanrynne/winchess-luau-engine.git
cd winchess-luau-engine
lune run examples/01_play_bot.luau
lune run examples/02_game_review.luau
rojo build default.project.json -o winchess-luau-engine.rbxm
```

### Submódulo Git en Rojo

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

## Arquitectura

```text
Layer 3: Runtime Adapters  -> src/Adapters/Roblox/ (Actors), src/Adapters/Lune/ (UCI)
Layer 2: Public Facade     -> src/init.luau (Engine.new, :search, :evaluate, :getHints, :reviewGame)
Layer 1: Pure Luau Core    -> src/Core/, src/Engine/ (Search, NNUE, HCE, KPK), src/Analysis/
```

## License

MIT License — Copyright (c) 2026 Vu Quang Vinh. Consulta [LICENSE](../../LICENSE).
