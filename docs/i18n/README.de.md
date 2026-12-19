<p align="center">
  <a href="../../README.md">English</a> |
  <a href="README.vi.md">Tiếng Việt</a> |
  <a href="README.zh-Hans.md">简体中文</a> |
  <a href="README.ja.md">日本語</a> |
  <a href="README.ko.md">한국어</a> |
  <a href="README.es.md">Español</a> |
  <a href="README.pt.md">Português</a> |
  <a href="README.fr.md">Français</a> |
  <strong>Deutsch</strong>
</p>

<p align="center">
  <img src="../../assets/logo.png" alt="Win-Chess Luau Engine Logo" width="160" style="border-radius: 20px;" />
</p>

<h1 align="center">winchess-luau-engine</h1>

<p align="center">
  <strong>Pure-Luau-Schachengine für Roblox Studio &amp; Lune CLI — NNUE Gen 3 • ~2700 Elo • Keine externen APIs</strong>
</p>

<p align="center">
  <a href="https://github.com/ivelanrynne/winchess-luau-engine/actions/workflows/ci.yml"><img src="https://github.com/ivelanrynne/winchess-luau-engine/actions/workflows/ci.yml/badge.svg" alt="CI" /></a>
  <a href="../../LICENSE"><img src="https://img.shields.io/badge/License-MIT-blue.svg" alt="License: MIT" /></a>
  <a href="#architektur"><img src="https://img.shields.io/badge/Language-Pure%20Luau%20--!strict%20--!native-00a2ff.svg" alt="Pure Luau" /></a>
  <a href="https://github.com/ivelanrynne/winchess-luau-engine/releases"><img src="https://img.shields.io/badge/Release-winchess--luau--engine.rbxm-f59e0b.svg" alt="Release .rbxm" /></a>
  <a href="https://ivelanrynne.github.io/winchess-luau-engine/"><img src="https://img.shields.io/badge/Web%20Demo-Play%20vs%20Bot-10b981.svg" alt="Web Demo" /></a>
</p>

---

Eine abhängigkeitsfreie **Pure-Luau-Schachengine** für **Roblox Studio** (**60 FPS** via Parallel Luau Actors) und **Lune CLI** (vollständiges UCI-Protokoll). Mit **NNUE Gen 3**, **MultiPV=2 Game Review**, exakter **KPK Bitbase** und **1.967-Positionen-Eröffnungsbuch**.

## Play & Explore Web Demo

- **GitHub Pages:** [https://ivelanrynne.github.io/winchess-luau-engine/](https://ivelanrynne.github.io/winchess-luau-engine/)
- **Lokal starten:** `index.html` direkt im Browser öffnen oder `python -m http.server 8000` ausführen und `http://localhost:8000` besuchen.

---

## Verifizierte CI-Ergebnisse

| Metrik | Verifiziertes Ergebnis |
| :--- | :--- |
| **Perft (MoveGen)** | **1.6M–1.86M NPS** (26/26 Standardpositionen exakt) |
| **Sanity Suite** | **32/32** (15 Mattaufgaben, Taktik, Remis, Zeitsteuerung, Legalität) |
| **NNUE Gen 3 Golden** | **132/132** bit-exakt (`(4 × 768 → 256) × 2 → 8`) |
| **Review Test** | **13/13** (Win%, Genauigkeit, Brilliant/Great/Blunder, MultiPV=2) |
| **Staged MoveGen** | **12.977/12.977** Assertions bestanden |
| **Spielstärke (Lune VM)** | **~2700 Elo** vs Stockfish 19.0 (240 Partien, `8+0.08`, `16 MB` Hash) |
| **Roblox Runtime** | **4.08 ms** Init (16 Chunks), **+17.5 MB RAM**, **60 FPS** Parallel Actors |

---

## Methode 1 — Direkt in Roblox Studio (Ohne Git / Rojo / Lune)

### Schritt 1: `winchess-luau-engine.rbxm` herunterladen
Lade **`winchess-luau-engine.rbxm`** von [GitHub Releases](https://github.com/ivelanrynne/winchess-luau-engine/releases) herunter *(oder baue sie mit `rojo build default.project.json -o winchess-luau-engine.rbxm`)*.

### Schritt 2: In `ReplicatedStorage` importieren
Öffne **Roblox Studio** und ziehe `winchess-luau-engine.rbxm` in **`ReplicatedStorage`** (oder Rechtsklick → **Insert from File**). Das Hauptmodul heißt **`WinChessEngine`**.

### Schritt 3: `Core` (Server) vs `ClientEnginePool` (Client)
- **Server (`ServerScriptService` → `Script`):** `WinChessEngine.Core` übernimmt die manipulationssichere FIDE-Regelprüfung.
- **Client (`StarterPlayerScripts` → `LocalScript`):** `WinChessEngine.Adapters.Roblox.ClientEnginePool` führt Bot, Hinweise und Analyse auf **Parallel Luau Actors** bei **60 FPS** aus.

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

## Methode 2 — Git / Rojo / Lune Entwickler

Benötigt [Lune 0.11.2](https://github.com/lune-org/lune/releases/tag/v0.11.2).

```bash
git clone https://github.com/ivelanrynne/winchess-luau-engine.git
cd winchess-luau-engine
lune run examples/01_play_bot.luau
lune run examples/02_game_review.luau
rojo build default.project.json -o winchess-luau-engine.rbxm
```

### Git Submodule in Rojo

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

## Architektur

```text
Layer 3: Runtime Adapters  -> src/Adapters/Roblox/ (Actors), src/Adapters/Lune/ (UCI)
Layer 2: Public Facade     -> src/init.luau (Engine.new, :search, :evaluate, :getHints, :reviewGame)
Layer 1: Pure Luau Core    -> src/Core/, src/Engine/ (Search, NNUE, HCE, KPK), src/Analysis/
```

## License

MIT License — Copyright (c) 2026 Vu Quang Vinh. Siehe [LICENSE](../../LICENSE).
