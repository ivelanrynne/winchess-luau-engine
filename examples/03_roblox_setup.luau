--!strict
-- Example 03: Roblox Client 60 FPS Setup using Parallel Luau Actors
-- Place WinChessEngine in ReplicatedStorage and require ClientEnginePool from a LocalScript.

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local WinChessEngine = ReplicatedStorage:WaitForChild("WinChessEngine")
local ClientEnginePool = require(WinChessEngine:WaitForChild("Adapters"):WaitForChild("Roblox"):WaitForChild("ClientEnginePool"))

-- 1. Initialize 1 Interactive Actor (16 MB TT, 3.5 ms yield) + 1..2 Review Actors (3 ms yield)
ClientEnginePool.Init()

-- 2. Request a Bot move asynchronously (60 FPS non-blocking)
local startFen = "rnbqkbnr/pppppppp/8/8/4P3/8/PPPP1PPP/RNBQKBNR b KQkq e3 0 1"
ClientEnginePool.AnalyzeBotMove(startFen, 2400, 1, function(res)
	if res then
		print(string.format("Bot move: %d -> %d (promo=%s, eval=%d cp, depth=%d)", res.from, res.to, tostring(res.promo), res.whiteCp, res.depth or 0))
	end
end)

-- 3. Request a Hint
ClientEnginePool.getHints(startFen, 250, function(hint)
	if hint then
		print(string.format("Hint: %d -> %d (%d cp)", hint.from, hint.to, hint.scoreCp))
	end
end)

-- 4. Cancel all active background jobs if the player starts a new game
-- ClientEnginePool.cancelAll()
