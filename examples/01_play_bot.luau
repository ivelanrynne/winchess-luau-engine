--!strict
-- Example 01: Play against the Pure Luau NNUE Engine on Lune CLI
-- Usage: lune run examples/01_play_bot.luau

local Engine = require("../src")

local engine = Engine.new({ hashMB = 16, useNNUE = true, useBook = false })
engine:setPosition("startpos", { "e2e4", "c7c5", "g1f3", "d7d6" })

print("Static NNUE Eval (cp):", engine:evaluate())
print("Legal moves count:", #engine:getLegalMoves())

local result = engine:search({ movetimeMs = 250, depth = 8 })
print(string.format(
	"BestMove=%s | Score=%d cp | Depth=%d | Nodes=%d | NPS=%d | PV=%s",
	result.bestMove,
	result.scoreCp,
	result.depth,
	result.nodes,
	result.nps,
	table.concat(result.pv, " ")
))

local hints = engine:getHints({ movetimeMs = 200, multiPV = 2 })
print(string.format("Hints: #1=%s (%d cp), #2=%s (%s cp)", hints.bestMove, hints.scoreCp, tostring(hints.secondBestMove), tostring(hints.secondBestScoreCp)))
