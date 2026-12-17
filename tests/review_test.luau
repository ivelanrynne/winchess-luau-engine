--!strict
-- Pure Lune Verification Suite for MoveClassifier (Lichess Win% + MultiPV=2 Great/Brilliant)

local process = require("@lune/process")
local ChessCore = require("../src/Core")
local MoveClassifier = require("../src/Analysis/MoveClassifier")
local SearchEngine = require("../src/Engine/SearchEngine")

local Position = ChessCore.Position
local MoveGen = ChessCore.MoveGen
local Types = ChessCore.Types

local passed = 0
local failed = 0

local function assertCase(name: string, cond: boolean, detail: string)
	if cond then
		passed += 1
		print(string.format("[PASS] %-36s | %s", name, detail))
	else
		failed += 1
		print(string.format("[FAIL] %-36s | %s", name, detail))
	end
end

-- 1. Lichess Win% & Mate mapping
do
	local w0 = MoveClassifier.CpToWinPercent(0)
	local wMate = MoveClassifier.CpToWinPercent(29998)
	local wMated = MoveClassifier.CpToWinPercent(-29998)
	local wPos = MoveClassifier.CpToWinPercent(300)
	local wNeg = MoveClassifier.CpToWinPercent(-300)
	assertCase(
		"Win% Formula & Mate Bounds",
		math.abs(w0 - 50) < 0.001 and wMate == 100 and wMated == 0 and math.abs((wPos + wNeg) - 100) < 0.001,
		string.format("w(0)=%.2f w(+300)=%.2f w(mate)=%.0f w(-mate)=%.0f", w0, wPos, wMate, wMated)
	)
end

local posStart = Position.Start()
local e2e4 = MoveGen.FindLegalMove(posStart, Types.AlgebraicToSquare("e2") :: number, Types.AlgebraicToSquare("e4") :: number) :: Types.Move
local posAfterE4 = Position.Clone(posStart)
Position.MakeMove(posAfterE4, e2e4)

local function testLabel(name: string, expected: MoveClassifier.MoveLabel, bestCp: number, playedCp: number, opts: { isBest: boolean?, secondBestCp: number?, isBook: boolean? }?)
	local o = opts or {}
	local res = MoveClassifier.ClassifyMove({
		ply = 1,
		posBefore = posStart,
		posAfter = posAfterE4,
		fromSq = e2e4.from,
		toSq = e2e4.to,
		isBestMove = o.isBest == true,
		bestCp = bestCp,
		playedCp = playedCp,
		secondBestCp = o.secondBestCp,
		legalMoveCount = 20,
		isBookMove = o.isBook == true,
		flags = e2e4.flags,
		promo = e2e4.promo,
	})
	assertCase(
		name,
		res.label == expected,
		string.format("label=%s (expected=%s) winDrop=%.2f%% pre=%.1f%% post=%.1f%%", res.label, expected, res.winDrop, res.preWinPct, res.postWinPct)
	)
end

testLabel("Book Move", "Book", 30, 30, { isBest = true, isBook = true })
testLabel("Best Move (PV1)", "Best", 30, 30, { isBest = true, secondBestCp = 10 })
testLabel("Excellent Move (winDrop <= 3%)", "Excellent", 50, 20) -- 54.6% -> 51.8% (drop 2.8%)
testLabel("Good Move (winDrop <= 6%)", "Good", 50, 0) -- 54.6% -> 50.0% (drop 4.6%)
testLabel("Inaccuracy (winDrop <= 11%)", "Inaccuracy", 50, -40) -- 54.6% -> 46.3% (drop 8.3%)
testLabel("Mistake (winDrop <= 20%)", "Mistake", 50, -120) -- 54.6% -> 39.1% (drop 15.5%)
testLabel("Blunder (winDrop > 20%)", "Blunder", 50, -250) -- 54.6% -> 28.5% (drop 26.1%)
testLabel("Blunder into Mate", "Blunder", 0, -29996)
testLabel("Winning +800 -> +600 NOT Blunder", "Good", 800, 600) -- 95.0% -> 90.1% (drop 4.9% -> Good!)
testLabel("Great Move (MultiPV gap >= 12%)", "Great", 150, 150, { isBest = true, secondBestCp = -50 }) -- 63.6% vs 45.4% (gap 18.2%)

-- Brilliant Move: Sacrifice with SEE < 0 + MultiPV gap >= 12% + maintains advantage (postWinPct >= 45%)
do
	-- White Queen on f2 captures f7 defended by Black King on e8? No, sacrifice Bxh7+!
	-- Position: 4k2r/5ppp/8/8/8/3B4/8/4K3 w - - 0 1 (Bishop d3 takes h7 defended by King? No, King on g8: 5rk1/5ppp/8/8/8/3B4/8/4K3 w - - 0 1 -> Bxh7+ Kxh7, SEE < 0!)
	local posBril = Position.FromFEN("5rk1/5ppp/8/8/8/3B4/8/4K3 w - - 0 1") :: Types.Position
	local bxh7 = MoveGen.FindLegalMove(posBril, Types.AlgebraicToSquare("d3") :: number, Types.AlgebraicToSquare("h7") :: number) :: Types.Move
	local posBrilAfter = Position.Clone(posBril)
	Position.MakeMove(posBrilAfter, bxh7)

	local res = MoveClassifier.ClassifyMove({
		ply = 25,
		posBefore = posBril,
		posAfter = posBrilAfter,
		fromSq = bxh7.from,
		toSq = bxh7.to,
		isBestMove = true,
		bestCp = 250,
		playedCp = 250,
		secondBestCp = 0, -- gap = 71.5% - 50.0% = 21.5% >= 12%
		legalMoveCount = 20,
		isBookMove = false,
		flags = bxh7.flags,
		promo = bxh7.promo,
	})
	assertCase(
		"Brilliant Move (Sac SEE<0 + Gap>=12%)",
		res.label == "Brilliant",
		string.format("label=%s pre=%.1f%% post=%.1f%%", res.label, res.preWinPct, res.postWinPct)
	)

	-- MultiPV=2 SearchEngine regression: secondBestMove must be populated & distinct from bestMove
	local scratch = SearchEngine.CreateScratch(4)
	local sRes = SearchEngine.Search(posBril, { maxDepth = 4, multiPV = 2 }, scratch)
	local evalPly = (scratch.evaluator :: any).ply
	assertCase(
		"SearchEngine MultiPV=2 secondBestMove",
		sRes.bestMove ~= 0 and sRes.secondBestMove ~= 0 and sRes.secondBestMove ~= sRes.bestMove and sRes.secondBestScore <= sRes.score and evalPly == 0,
		string.format("best=%d second=%d s1=%d s2=%d ply=%s", sRes.bestMove, sRes.secondBestMove, sRes.score, sRes.secondBestScore, tostring(evalPly))
	)
end

print(string.format("\nReview Test Summary: %d passed, %d failed", passed, failed))
if failed > 0 then
	process.exit(1)
end
process.exit(0)
