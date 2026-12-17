--!strict
-- Example 02: Full MultiPV=2 Game Review & Move Classification on Lune CLI
-- Usage: lune run examples/02_game_review.luau

local Engine = require("../src")

local engine = Engine.new({ hashMB = 16, useNNUE = true })
local sampleGame = { "e2e4", "e7e5", "g1f3", "b8c6", "f1b5", "a7a6", "b5a4", "g8f6", "e1g1", "f8e7" }

print("=== Game Review (MultiPV=2) ===")
local review = engine:reviewGame(sampleGame, {
	depth = 6,
	movetimeMs = 150,
	onProgress = function(ply, report)
		print(string.format(
			"Ply %2d (%-5s) %-6s | %-10s | Acc=%5.1f%% | Eval=%+.2f | Best=%s",
			ply,
			report.color,
			report.san,
			report.classification.label,
			report.classification.accuracy,
			report.whiteCp / 100,
			report.bestMove
		))
	end,
})

print(string.format(
	"Summary: White Acc=%.1f%% (Est %d) | Black Acc=%.1f%% (Est %d)",
	review.summary.whiteAccuracy,
	review.summary.whiteRating,
	review.summary.blackAccuracy,
	review.summary.blackRating
))
