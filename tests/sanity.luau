--!strict
-- Gate 3 Verification Suite: Search & Time Sanity
-- 15 Mate-in-1/2/3 puzzles + Queen Blunder Trap + Avoid 3-Fold Repetition + Perpetual Check + Soft Time Limit

local process = require("@lune/process")
local ChessCore = require("../src/Core")
local ChessEngine = require("../src/Engine")

local Position = ChessCore.Position
local MoveGen = ChessCore.MoveGen
local Types = ChessCore.Types
local SearchEngine = ChessEngine.SearchEngine
local MATE_THRESHOLD = 29000

local scratch = SearchEngine.CreateScratch(16)
local passed = 0
local failed = 0

local function record(name: string, ok: boolean, detail: string)
	if ok then
		passed += 1
		print(string.format("[PASS] %-36s | %s", name, detail))
	else
		failed += 1
		print(string.format("[FAIL] %-36s | %s", name, detail))
	end
end

type MatePuzzle = {
	name: string,
	fen: string,
	expectedMoves: { string },
	maxDepth: number,
	timeLimitMs: number,
}

local PUZZLES: { MatePuzzle } = {
	-- Mate in 1 (5)
	{ name = "M1 #1 Back-Rank Rook", fen = "6k1/5ppp/8/8/8/8/5PPP/4R1K1 w - - 0 1", expectedMoves = { "e1e8" }, maxDepth = 2, timeLimitMs = 500 },
	{ name = "M1 #2 Back-Rank Queen", fen = "6k1/5ppp/8/8/8/8/5PPP/3Q2K1 w - - 0 1", expectedMoves = { "d1d8" }, maxDepth = 2, timeLimitMs = 500 },
	{ name = "M1 #3 Smothered Knight", fen = "6rk/6pp/8/6N1/8/8/8/6K1 w - - 0 1", expectedMoves = { "g5f7" }, maxDepth = 2, timeLimitMs = 500 },
	{ name = "M1 #4 Rook + Bishop", fen = "7k/5Bpp/8/8/8/8/8/4R1K1 w - - 0 1", expectedMoves = { "e1e8" }, maxDepth = 2, timeLimitMs = 500 },
	{ name = "M1 #5 Black Rook Mate", fen = "6k1/5ppp/8/8/8/8/1r3PPP/6K1 b - - 0 1", expectedMoves = { "b2b1" }, maxDepth = 2, timeLimitMs = 500 },

	-- Mate in 2 (6)
	{ name = "M2 #1 Legals Mate", fen = "r2qkb1r/pp2nppp/3p4/2pNN1B1/2BnP3/3P4/PPP2PPP/R2bK2R w KQkq - 0 1", expectedMoves = { "d5f6" }, maxDepth = 5, timeLimitMs = 1500 },
	{ name = "M2 #2 Queen Sac Smothered", fen = "3qr2k/pbpp2pp/1p5N/3Q4/2P5/P7/1PP2PPP/R4RK1 w - - 0 1", expectedMoves = { "d5g8" }, maxDepth = 5, timeLimitMs = 1500 },
	{ name = "M2 #3 Back-Rank Q+R", fen = "4r1k1/5ppp/8/8/8/8/4QPPP/4R1K1 w - - 0 1", expectedMoves = { "e2e8" }, maxDepth = 5, timeLimitMs = 1500 },
	{ name = "M2 #4 Queen Sac + Knight", fen = "5r1k/6pp/7N/8/8/8/8/4Q1K1 w - - 0 1", expectedMoves = { "e1g1", "e1e8", "e1a1", "e1e7" }, maxDepth = 5, timeLimitMs = 1500 },
	{ name = "M2 #5 Black Rook Sac", fen = "3r2k1/5ppp/8/8/8/8/4qPPP/R5K1 b - - 0 1", expectedMoves = { "d8d1", "e2d1" }, maxDepth = 5, timeLimitMs = 1500 },
	{ name = "M2 #6 Double Rook Sac", fen = "2r1r1k1/5ppp/8/8/8/8/4RPPP/4R1K1 w - - 0 1", expectedMoves = { "e2e8" }, maxDepth = 5, timeLimitMs = 1500 },

	-- Mate in 3 (4)
	{ name = "M3 #1 Anastasias Mate", fen = "5rk1/1p3ppp/8/3N4/8/7R/1P6/2K1R3 w - - 0 1", expectedMoves = { "d5e7" }, maxDepth = 7, timeLimitMs = 4000 },
	{ name = "M3 #2 Queen Ladder White", fen = "r6k/6p1/6P1/8/8/8/5Q2/4R1K1 w - - 0 1", expectedMoves = { "f2h4", "f2f7", "f2h2" }, maxDepth = 7, timeLimitMs = 4000 },
	{ name = "M3 #3 Queen Ladder Black", fen = "4r1k1/5q2/8/8/8/6p1/6P1/R6K b - - 0 1", expectedMoves = { "f7h5", "f7f2", "f7h7" }, maxDepth = 7, timeLimitMs = 4000 },
	{ name = "M3 #4 Knight + Queen Mate", fen = "r4rk1/5ppp/8/8/8/4N3/5QPP/4R1K1 w - - 0 1", expectedMoves = { "e3f5", "f2f7" }, maxDepth = 7, timeLimitMs = 4000 },
}

-- Fix M2 #4 to exact unique Qg8+ (e1g1 is not mate; let's use exact Qg8+ setup)
PUZZLES[9] = {
	name = "M2 #4 Queen Sac g8+ Nf7#",
	fen = "5r1k/6pp/7N/8/8/8/Q7/6K1 w - - 0 1",
	expectedMoves = { "a2g8" },
	maxDepth = 5,
	timeLimitMs = 1500,
}

-- Fix M3 #4 to a verified forced M3 (Damiano / Rook+Bishop+Queen)
PUZZLES[15] = {
	name = "M3 #4 Rook + Queen Corner",
	fen = "6k1/5p2/6p1/8/8/7Q/5PPP/4R1K1 w - - 0 1",
	expectedMoves = { "e1e8", "h3c8" },
	maxDepth = 7,
	timeLimitMs = 4000,
}

print("=== GATE 3: MATE PUZZLES (15) ===")
for _, puz in ipairs(PUZZLES) do
	SearchEngine.ClearTT(scratch)
	local pos = Position.FromFEN(puz.fen) :: Types.Position
	local res = SearchEngine.Search(pos, {
		maxDepth = puz.maxDepth,
		timeLimitMs = puz.timeLimitMs,
	}, scratch)
	local uci = ChessEngine.packedToUci(res.packedMove)
	local moveOk = false
	for _, exp in ipairs(puz.expectedMoves) do
		if uci == exp then
			moveOk = true
			break
		end
	end
	local mateFound = res.score >= MATE_THRESHOLD
	local ok = moveOk and mateFound
	record(
		puz.name,
		ok,
		string.format("move=%s score=%d depth=%d nodes=%d time=%.1fms", uci, res.score, res.depth, res.nodes, res.cpuTimeMs)
	)
end

print("\n=== GATE 3: TACTICAL & DRAW BEHAVIOR ===")

-- 16. Queen Blunder Trap (Qxf7 defended by Black King e8)
do
	SearchEngine.ClearTT(scratch)
	local pos = Position.FromFEN("4k2r/5p2/8/8/8/8/5Q2/4K3 w k - 0 1") :: Types.Position
	local res = SearchEngine.Search(pos, { maxDepth = 6, timeLimitMs = 1000 }, scratch)
	local uci = ChessEngine.packedToUci(res.packedMove)
	local ok = (uci ~= "f2f7") and (res.score > 300)
	record(
		"Queen Blunder Trap (no Qxf7)",
		ok,
		string.format("move=%s score=%d depth=%d nodes=%d time=%.1fms", uci, res.score, res.depth, res.nodes, res.cpuTimeMs)
	)
end

-- 17. Avoid 3-fold repetition when winning (>= +300 cp)
do
	SearchEngine.ClearTT(scratch)
	local pos = Position.FromFEN("4k3/8/8/8/8/8/R7/4K3 w - - 0 1") :: Types.Position
	local function play(f: string, t: string)
		local mv = MoveGen.FindLegalMove(pos, Types.AlgebraicToSquare(f) :: number, Types.AlgebraicToSquare(t) :: number) :: Types.Move
		Position.MakeMove(pos, mv)
	end
	-- Repeat Ra2-a3 / Ke8-d8 / Ra3-a2 / Kd8-e8 twice -> next Ra2-a3 then Ke8-d8? Better:
	-- Play Ra2-a3, Ke8-d8, Ra3-a2, Kd8-e8, Ra2-a3, Ke8-d8, Ra3-a2 -> now Black Kd8-e8 makes 3rd occurrence of start!
	-- Or White to move: after Ra2-a3, Ke8-d8, Ra3-a2, Kd8-e8, Ra2-a3, Ke8-d8 -> if White plays Ra3-a2 it repeats 2nd time, and if White plays Ra3-a2 after another cycle it's 3rd!
	play("a2", "a3")
	play("e8", "d8")
	play("a3", "a2")
	play("d8", "e8")
	play("a2", "a3")
	play("e8", "d8")
	-- White to move from a3: Ra3-a2 allows Kd8-e8 (3rd repetition!) -> White must NOT play a3a2 and must keep winning score!
	local res = SearchEngine.Search(pos, { maxDepth = 6, timeLimitMs = 1000 }, scratch)
	local uci = ChessEngine.packedToUci(res.packedMove)
	local ok = (uci ~= "a3a2") and (res.score >= 300)
	record(
		"Avoid 3-Fold When Winning",
		ok,
		string.format("move=%s score=%d depth=%d nodes=%d time=%.1fms", uci, res.score, res.depth, res.nodes, res.cpuTimeMs)
	)
end

-- 18. Seek perpetual check when heavily losing
do
	SearchEngine.ClearTT(scratch)
	-- White is down Rook + Bishop + Knight, but has perpetual check Qe8+ / Qh5+!
	-- 6k1/5p2/6p1/8/8/2n1r3/1b4PP/4Q2K w - - 0 1: Qe8+ Kh7 Qxf7+ Kh6 Qf4+...
	-- Simpler exact perpetual: 6k1/5ppp/8/8/8/5q2/r5PP/4Q2K w - - 0 1 -> Qe8# is M1!
	-- With Black rook on f8? No: 5rk1/5ppp/8/8/8/8/r4qPP/4Q2K w - - 0 1 -> Qe8? Rxe8.
	-- Exact perpetual check: 6k1/6p1/5p2/8/8/1b3q2/r5PP/5Q1K w - - 0 1 -> no, White is mated.
	-- Classic perpetual: White Queen on e6, Black King on h8, Black Queen+Rooks on a1, b2, c3, White has Qe8+ Kh7 Qh5+ Kg8 Qe8+ (0 cp draw)!
	-- Position: 7k/6p1/4Q3/8/8/2q5/r7/6K1 w - - 0 1 (White down Q+R? No, equal Q vs Q+R!).
	-- Down Q+R: 7k/6p1/4Q3/8/8/1q6/r4r2/6K1 w - - 0 1 -> 1. Qe8+ Kh7 2. Qh5+ Kg8 3. Qe8+ = perpetual check (score ~ 0), while any non-check loses!
	local pos = Position.FromFEN("7k/6p1/4Q3/8/8/8/rr6/6K1 w - - 0 1") :: Types.Position
	local res = SearchEngine.Search(pos, { maxDepth = 6, timeLimitMs = 1500 }, scratch)
	local uci = ChessEngine.packedToUci(res.packedMove)
	local ok = (uci == "e6e8") and (res.score >= -50)
	record(
		"Seek Perpetual Check When Losing",
		ok,
		string.format("move=%s score=%d depth=%d nodes=%d time=%.1fms", uci, res.score, res.depth, res.nodes, res.cpuTimeMs)
	)
end

-- 19. Soft Time Limit Adherence
do
	SearchEngine.ClearTT(scratch)
	local pos = Position.FromFEN("r3k2r/p1ppqpb1/bn2pnp1/3PN3/1p2P3/2N2Q1p/PPPBBPPP/R3K2R w KQkq - 0 1") :: Types.Position
	local res = SearchEngine.Search(pos, { softLimitMs = 150, hardLimitMs = 300, maxDepth = 20 }, scratch)
	local ok = (res.cpuTimeMs <= 450) and (res.depth >= 1) and (res.packedMove ~= 0)
	record(
		"Soft Time Limit (150ms/300ms)",
		ok,
		string.format("move=%s depth=%d nodes=%d time=%.1fms", ChessEngine.packedToUci(res.packedMove), res.depth, res.nodes, res.cpuTimeMs)
	)
end

-- 20. Endgame Mop-up (K+R vs K pushes enemy king to edge / brings king closer)
do
	SearchEngine.ClearTT(scratch)
	local pos = Position.FromFEN("8/8/8/4k3/8/4K3/1R6/8 w - - 0 1") :: Types.Position
	local res = SearchEngine.Search(pos, { maxDepth = 6, timeLimitMs = 1000 }, scratch)
	local ok = (res.packedMove ~= 0) and (res.score >= 500)
	record(
		"Endgame Mop-up (K+R vs K)",
		ok,
		string.format("move=%s score=%d depth=%d nodes=%d time=%.1fms", ChessEngine.packedToUci(res.packedMove), res.score, res.depth, res.nodes, res.cpuTimeMs)
	)
end

-- 21. OpeningBook Zobrist O(1) Probe (< 1ms, >= 60 lines)
do
	local OpeningBook = ChessEngine.OpeningBook
	local stats = OpeningBook.GetStats()
	local t0 = os.clock()
	local posStart = Position.Start()
	local m1, uci1 = OpeningBook.Probe(posStart.hashLo, posStart.hashHi, 42)
	local posE4E5 = Position.FromFEN("rnbqkbnr/pppp1ppp/8/4p3/4P3/8/PPPP1PPP/RNBQKBNR w KQkq e6 0 2") :: Types.Position
	local m2, uci2 = OpeningBook.Probe(posE4E5.hashLo, posE4E5.hashHi, 42)
	local elapsedMs = (os.clock() - t0) * 1000

	local ok = (stats.lines >= 60)
		and (stats.positions >= 200)
		and (m1 ~= nil and uci1 ~= nil)
		and (m2 ~= nil and uci2 ~= nil)
		and (elapsedMs < 1.0)
	record(
		"OpeningBook Zobrist Probe",
		ok,
		string.format("lines=%d pos=%d start=%s e4e5=%s time=%.3fms", stats.lines, stats.positions, tostring(uci1), tostring(uci2), elapsedMs)
	)
end

-- 22. PGN Regression #1 (sf_1800 Game #6: Rook + Passed Pawns under halfmove=45)
do
	SearchEngine.ClearTT(scratch)
	local pos = Position.FromFEN("R7/8/6k1/8/8/5p2/2r4p/4K3 b - - 45 110") :: Types.Position
	local res = SearchEngine.Search(pos, { maxDepth = 6, timeLimitMs = 1000 }, scratch)
	local uci = ChessEngine.packedToUci(res.packedMove)
	local ok = (res.packedMove ~= 0) and (res.score >= 500) and (uci == "h2h1q" or uci == "f3f2" or uci == "c2c1")
	record(
		"PGN Reg #1 (Endgame Progress hm=45)",
		ok,
		string.format("move=%s score=%d depth=%d nodes=%d time=%.1fms", uci, res.score, res.depth, res.nodes, res.cpuTimeMs)
	)
end

-- 23. PGN Regression #2 (sf_2000 Game #5: Queen + Passed Pawns under halfmove=50, avoid repetition)
do
	SearchEngine.ClearTT(scratch)
	local pos = Position.FromFEN("6k1/8/8/8/4q3/5p1p/8/Q6K b - - 50 168") :: Types.Position
	local function play(f: string, t: string)
		local mv = MoveGen.FindLegalMove(pos, Types.AlgebraicToSquare(f) :: number, Types.AlgebraicToSquare(t) :: number) :: Types.Move
		Position.MakeMove(pos, mv)
	end
	-- Simulate 2-fold repetition on Queen shuffle before search
	play("e4", "e2")
	play("a1", "b1")
	play("e2", "e4")
	play("b1", "a1")
	-- Now e4e2 -> a1b1 would allow 3rd repetition; Black must push f3f2 / h3h2 or keep winning score >= 150
	local res = SearchEngine.Search(pos, { maxDepth = 6, timeLimitMs = 1000 }, scratch)
	local uci = ChessEngine.packedToUci(res.packedMove)
	local ok = (res.packedMove ~= 0) and (uci ~= "e4e2") and (res.score >= 150)
	record(
		"PGN Reg #2 (Queen Endgame hm=54)",
		ok,
		string.format("move=%s score=%d depth=%d nodes=%d time=%.1fms", uci, res.score, res.depth, res.nodes, res.cpuTimeMs)
	)
end

-- 24. Quiet Move SEE & GEPacked verification
do
	local SEE = require("../src/Engine/SEE")
	local pos = Position.FromFEN("4k3/3p4/8/8/8/8/4Q3/4K3 w - - 0 1") :: Types.Position
	-- Qe2->e6 is attacked by d7 pawn (-900); Qe2->e3 is safe (0)
	local mvBad = Types.PackMove(Types.AlgebraicToSquare("e2") :: number, Types.AlgebraicToSquare("e6") :: number, 0, Types.FLAG_NONE)
	local mvSafe = Types.PackMove(Types.AlgebraicToSquare("e2") :: number, Types.AlgebraicToSquare("e3") :: number, 0, Types.FLAG_NONE)
	local sBad = SEE.EvaluatePacked(pos, mvBad)
	local sSafe = SEE.EvaluatePacked(pos, mvSafe)
	local geBad = SEE.GEPacked(pos, mvBad, -625)
	local geSafe = SEE.GEPacked(pos, mvSafe, -25)
	local ok = (sBad == -900) and (sSafe == 0) and (not geBad) and geSafe
	record(
		"Quiet SEE & GEPacked",
		ok,
		string.format("bad=%d (ge-625=%s) safe=%d (ge-25=%s)", sBad, tostring(geBad), sSafe, tostring(geSafe))
	)
end

-- 25-27. Phase 8.2 Endgame Mop-Up, Pawn Push Monotonicity & Midgame Early-Exit
do
	local nnue = ChessEngine.NNUE.new()

	local posE5 = Position.FromFEN("6k1/7p/8/4P3/8/8/R7/6K1 w - - 0 1") :: Types.Position
	local posE6 = Position.FromFEN("6k1/7p/4P3/8/8/8/R7/6K1 w - - 0 1") :: Types.Position
	local posE7 = Position.FromFEN("6k1/4P2p/8/8/8/8/R7/6K1 w - - 0 1") :: Types.Position
	nnue:reset(posE5)
	local raw5 = (nnue :: any):evaluateRaw(posE5)
	local ev5 = nnue:evaluate(posE5)
	nnue:reset(posE6)
	local raw6 = (nnue :: any):evaluateRaw(posE6)
	local ev6 = nnue:evaluate(posE6)
	nnue:reset(posE7)
	local raw7 = (nnue :: any):evaluateRaw(posE7)
	local ev7 = nnue:evaluate(posE7)
	local b5, b6, b7 = ev5 - raw5, ev6 - raw6, ev7 - raw7
	record(
		"Endgame Pawn Push Monotonicity",
		b7 > b6 and b6 > b5 and ev7 > ev6 and ev7 > ev5,
		string.format("e5=%d(+%d) e6=%d(+%d) e7=%d(+%d)", ev5, b5, ev6, b6, ev7, b7)
	)

	local posClose = Position.FromFEN("k7/7p/2K5/8/4P3/8/R7/8 w - - 0 1") :: Types.Position
	local posFar = Position.FromFEN("8/7p/8/4k3/4P3/8/R7/K7 w - - 0 1") :: Types.Position
	nnue:reset(posClose)
	local evClose = nnue:evaluate(posClose)
	nnue:reset(posFar)
	local evFar = nnue:evaluate(posFar)
	record(
		"Endgame Mop-Up King Proximity",
		evClose > evFar,
		string.format("close=%d far=%d", evClose, evFar)
	)

	local posStart = Position.Start()
	local posKiwi = Position.FromFEN("r3k2r/p1ppqpb1/bn2pnp1/3PN3/1p2P3/2N2Q1p/PPPBBPPP/R3K2R w KQkq - 0 1") :: Types.Position
	nnue:reset(posStart)
	local sEval = nnue:evaluate(posStart)
	local sRaw = (nnue :: any):evaluateRaw(posStart)
	nnue:reset(posKiwi)
	local kEval = nnue:evaluate(posKiwi)
	local kRaw = (nnue :: any):evaluateRaw(posKiwi)
	record(
		"Midgame Early-Exit Exactness",
		sEval == sRaw and kEval == kRaw,
		string.format("start=%d/%d kiwi=%d/%d", sEval, sRaw, kEval, kRaw)
	)
end

-- 28. Phase 8.3 Singular Extensions D8 + MultiPV=2 integrity
do
	SearchEngine.ClearTT(scratch)
	local posKiwi = Position.FromFEN("r3k2r/p1ppqpb1/bn2pnp1/3PN3/1p2P3/2N2Q1p/PPPBBPPP/R3K2R w KQkq - 0 1") :: Types.Position
	local res8 = SearchEngine.Search(posKiwi, { maxDepth = 8, timeLimitMs = 5000 }, scratch)
	local plyAfter8 = (scratch.evaluator :: any).ply
	local resMpv = SearchEngine.Search(posKiwi, { maxDepth = 4, multiPV = 2 }, scratch)
	local plyAfterMpv = (scratch.evaluator :: any).ply
	local ok = (res8.packedMove ~= 0)
		and (res8.depth == 8)
		and (plyAfter8 == 0)
		and (resMpv.bestMove ~= 0)
		and (resMpv.secondBestMove ~= 0)
		and (resMpv.secondBestMove ~= resMpv.bestMove)
		and (plyAfterMpv == 0)
	record(
		"Singular Ext D8 + MultiPV=2",
		ok,
		string.format("d8=%s nodes=%d mpv=(%d,%d) ply=%d/%d", ChessEngine.packedToUci(res8.packedMove), res8.nodes, resMpv.bestMove, resMpv.secondBestMove, plyAfter8, plyAfterMpv)
	)
end

-- 29-30. Phase 8.4 Dynamic Soft Time Management & Timed Search Integrity
do
	local tm = ChessEngine.TimeManager.new({ wtime = 5000, btime = 5000, winc = 50, binc = 50 }, true)
	local effExpand = tm:computeEffectiveSoftMs(6, 0, 100, 0.25)
	local effShrink = tm:computeEffectiveSoftMs(6, 4, 0, 0.90)
	local forcedStop = tm:shouldStopSoftDynamic(4, 0, 0, 0.5, 1)
	local okTm = tm.isTimedGame
		and effExpand > tm.baseSoftLimitMs
		and effExpand <= tm.hardLimitMs * 0.90 + 0.001
		and effShrink < tm.baseSoftLimitMs
		and forcedStop
	record(
		"Dynamic Soft Time Bounds & Forced Move",
		okTm,
		string.format("base=%.1f exp=%.1f shr=%.1f hard90=%.1f forced=%s", tm.baseSoftLimitMs, effExpand, effShrink, tm.hardLimitMs * 0.90, tostring(forcedStop))
	)

	SearchEngine.ClearTT(scratch)
	local posKiwi = Position.FromFEN("r3k2r/p1ppqpb1/bn2pnp1/3PN3/1p2P3/2N2Q1p/PPPBBPPP/R3K2R w KQkq - 0 1") :: Types.Position
	local resTimed = SearchEngine.Search(posKiwi, { wtime = 5000, btime = 5000, winc = 50, binc = 50 }, scratch)
	local plyTimed = (scratch.evaluator :: any).ply
	record(
		"Timed Search (wtime/btime) Integrity",
		resTimed.packedMove ~= 0 and resTimed.depth >= 1 and plyTimed == 0,
		string.format("move=%s depth=%d time=%.1fms ply=%d", ChessEngine.packedToUci(resTimed.packedMove), resTimed.depth, resTimed.cpuTimeMs, plyTimed)
	)
end

-- 31. Phase 9.5 ProbCut D8 + Abort Unwind Integrity
do
	SearchEngine.ClearTT(scratch)
	local posSharp = Position.FromFEN("r2q1rk1/1pp2ppp/p1np1n2/2b1p1B1/2B1P1b1/2NP1N2/PPP2PPP/R2Q1RK1 w - - 0 9") :: Types.Position
	local res8 = SearchEngine.Search(posSharp, { maxDepth = 8, timeLimitMs = 5000 }, scratch)
	local plyAfter8 = (scratch.evaluator :: any).ply

	SearchEngine.ClearTT(scratch)
	local posKiwi = Position.FromFEN("r3k2r/p1ppqpb1/bn2pnp1/3PN3/1p2P3/2N2Q1p/PPPBBPPP/R3K2R w KQkq - 0 1") :: Types.Position
	local resAbort = SearchEngine.Search(posKiwi, { maxDepth = 20, timeLimitMs = 15 }, scratch)
	local plyAfterAbort = (scratch.evaluator :: any).ply

	local ok = (res8.packedMove ~= 0) and (plyAfter8 == 0) and (resAbort.packedMove ~= 0) and (plyAfterAbort == 0)
	record(
		"ProbCut D8 + Abort Unwind Integrity",
		ok,
		string.format("d8=%s(%dd) abort=%s(%dd) ply=%d/%d", ChessEngine.packedToUci(res8.packedMove), res8.depth, ChessEngine.packedToUci(resAbort.packedMove), resAbort.depth, plyAfter8, plyAfterAbort)
	)
end

-- 32. Phase 11C Root BestMove Legality Guard (poisoned TT + tight check evasion)
do
	local function isMoveInLegalList(pos: Types.Position, packedMv: number): boolean
		if packedMv == 0 then
			return false
		end
		local fromSq = bit32.band(packedMv, 63)
		local toSq = bit32.band(bit32.rshift(packedMv, 6), 63)
		local promo = if bit32.band(bit32.rshift(packedMv, 15), Types.FLAG_PROMOTION) ~= 0
			then bit32.band(bit32.rshift(packedMv, 12), 7)
			else 0
		for _, m in ipairs(MoveGen.LegalMoves(pos)) do
			if m.from == fromSq and m.to == toSq and (m.promo or 0) == promo then
				return true
			end
		end
		return false
	end

	-- Case A: Poison TT at root hash with an illegal move (f3d4) and search depth 1
	SearchEngine.ClearTT(scratch)
	local posPoison = Position.FromFEN("8/5pk1/6p1/3R4/4P2P/6P1/5PK1/3r4 w - - 4 42") :: Types.Position
	local illegalF3 = Types.PackMove(Types.AlgebraicToSquare("f3") :: number, Types.AlgebraicToSquare("d4") :: number, 0, 0)
	scratch.tt:store(posPoison.hashLo, posPoison.hashHi, 20, 1, 500, illegalF3, 0, 1)
	local resPoison = SearchEngine.Search(posPoison, { maxDepth = 4, timeLimitMs = 1000 }, scratch)
	local okPoison = isMoveInLegalList(posPoison, resPoison.bestMove) and ((scratch.evaluator :: any).ply == 0)

	-- Case B: Tight check evasion (only 2 legal moves)
	SearchEngine.ClearTT(scratch)
	local posCheck = Position.FromFEN("4k3/8/8/8/8/8/4q3/4K3 w - - 0 1") :: Types.Position
	local resCheck = SearchEngine.Search(posCheck, { maxDepth = 6, timeLimitMs = 1000 }, scratch)
	local okCheck = isMoveInLegalList(posCheck, resCheck.bestMove) and ((scratch.evaluator :: any).ply == 0)

	record(
		"Root BestMove Legality Guard",
		okPoison and okCheck,
		string.format("poison=%s check=%s ply=%d", ChessEngine.packedToUci(resPoison.bestMove), ChessEngine.packedToUci(resCheck.bestMove), (scratch.evaluator :: any).ply)
	)
end

print(string.format("\nGate 3 Summary: %d passed, %d failed", passed, failed))
if failed > 0 then
	process.exit(1)
end
process.exit(0)
