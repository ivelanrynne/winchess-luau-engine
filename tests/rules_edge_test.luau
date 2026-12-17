--!strict
-- Gate 2 Verification Suite: Draw Rules, Edge Cases & Make/Unmake Integrity
-- Tests all 7 Gate 2 scenarios strictly via ChessCore Public API.

local process = require("@lune/process")
local ChessCore = require("../src/Core")

local Types = ChessCore.Types
local Position = ChessCore.Position
local MoveGen = ChessCore.MoveGen
local GameRules = ChessCore.GameRules
local Zobrist = ChessCore.Zobrist

local passed = 0
local failed = 0

local function assertEq(actual: any, expected: any, msg: string)
	if actual ~= expected then
		error(string.format("%s (expected=%s, got=%s)", msg, tostring(expected), tostring(actual)), 2)
	end
end

local function assertTrue(cond: boolean, msg: string)
	if not cond then
		error(msg, 2)
	end
end

local function playAlg(pos: Types.Position, fromAlg: string, toAlg: string, promo: number?)
	local fSq = Types.AlgebraicToSquare(fromAlg) :: number
	local tSq = Types.AlgebraicToSquare(toAlg) :: number
	assertTrue(fSq ~= nil and tSq ~= nil, "Bad algebraic square: " .. fromAlg .. toAlg)
	local mv = MoveGen.FindLegalMove(pos, fSq, tSq, promo)
	assertTrue(mv ~= nil, "Illegal move: " .. fromAlg .. "->" .. toAlg)
	Position.MakeMove(pos, mv :: Types.Move)
end

local function runCase(name: string, fn: () -> ())
	local ok, err = pcall(fn)
	if ok then
		passed += 1
		print("[PASS] " .. name)
	else
		failed += 1
		print("[FAIL] " .. name .. " -> " .. tostring(err))
	end
end

-- 1. Threefold repetition (same pieces + turn + castling + EP -> draw; different castling -> not draw)
runCase("1. Threefold repetition", function()
	local pos = Position.Start()
	for _ = 1, 2 do
		playAlg(pos, "g1", "f3")
		playAlg(pos, "g8", "f6")
		playAlg(pos, "f3", "g1")
		playAlg(pos, "f6", "g8")
	end
	local st = GameRules.Status(pos)
	assertEq(st.over, true, "Threefold should end game")
	assertEq(st.result, "Draw", "Threefold result should be Draw")
	assertEq(st.reason, "ThreefoldRepetition", "Threefold reason")

	-- Different castling rights must NOT count as repetition
	local posCastle = Position.FromFEN("r3k2r/8/8/8/8/8/8/R3K2R w KQkq - 0 1") :: Types.Position
	playAlg(posCastle, "h1", "g1")
	playAlg(posCastle, "h8", "g8")
	playAlg(posCastle, "g1", "h1")
	playAlg(posCastle, "g8", "h8") -- now lost K/k castling rights
	playAlg(posCastle, "a1", "b1")
	playAlg(posCastle, "a8", "b8")
	playAlg(posCastle, "b1", "a1")
	playAlg(posCastle, "b8", "a8")
	local stC = GameRules.Status(posCastle)
	assertEq(stC.over, false, "Different castling rights must not trigger threefold")
end)

-- 2. 50-move rule (halfmove == 100 -> draw, BUT checkmate on 100th halfmove takes priority!)
runCase("2. 50-move rule & Checkmate priority", function()
	local pos50 = Position.FromFEN("4k3/8/8/8/8/8/8/R3K3 w - - 100 60") :: Types.Position
	local st50 = GameRules.Status(pos50)
	assertEq(st50.over, true, "halfmove=100 should be over")
	assertEq(st50.result, "Draw", "halfmove=100 result")
	assertEq(st50.reason, "FiftyMoveRule", "halfmove=100 reason")

	-- Checkmate on halfmove=100: White Queen on g7, King on g6, Black King on h8 -> Checkmate!
	local posMate100 = Position.FromFEN("7k/6Q1/6K1/8/8/8/8/8 b - - 100 60") :: Types.Position
	local stMate = GameRules.Status(posMate100)
	assertEq(stMate.over, true, "Checkmate at halfmove=100 should be over")
	assertEq(stMate.result, "White", "Checkmate priority over 50-move rule")
	assertEq(stMate.reason, "Checkmate", "Checkmate reason priority")
end)

-- 3. Insufficient material
runCase("3. Insufficient material", function()
	assertEq(GameRules.IsInsufficientMaterial(Position.FromFEN("4k3/8/8/8/8/8/8/4K3 w - - 0 1") :: Types.Position), true, "K vs K")
	assertEq(GameRules.IsInsufficientMaterial(Position.FromFEN("4k3/8/8/8/8/8/8/4KN2 w - - 0 1") :: Types.Position), true, "K+N vs K")
	assertEq(GameRules.IsInsufficientMaterial(Position.FromFEN("4k3/8/8/8/8/8/8/4KB2 w - - 0 1") :: Types.Position), true, "K+B vs K")
	-- Same square color bishops: c1 (2+0=2 even) & f8 (5+7=12 even)
	assertEq(GameRules.IsInsufficientMaterial(Position.FromFEN("4kb2/8/8/8/8/8/8/2B1K3 w - - 0 1") :: Types.Position), true, "K+B vs K+B same color")
	-- Opposite square color bishops: f1 (5+0=5 odd) & f8 (5+7=12 even)
	assertEq(GameRules.IsInsufficientMaterial(Position.FromFEN("4kb2/8/8/8/8/8/8/4KB2 w - - 0 1") :: Types.Position), false, "K+B vs K+B opp color")
	-- K+N+N vs K
	assertEq(GameRules.IsInsufficientMaterial(Position.FromFEN("4k3/8/8/8/8/8/8/3NKN2 w - - 0 1") :: Types.Position), false, "K+N+N vs K")
end)

-- 4. Stalemate vs Checkmate
runCase("4. Stalemate vs Checkmate", function()
	local posStale = Position.FromFEN("7k/5Q2/6K1/8/8/8/8/8 b - - 0 1") :: Types.Position
	local stS = GameRules.Status(posStale)
	assertEq(stS.over, true, "Stalemate over")
	assertEq(stS.result, "Draw", "Stalemate Draw")
	assertEq(stS.reason, "Stalemate", "Stalemate reason")

	local posMate = Position.FromFEN("7k/6Q1/6K1/8/8/8/8/8 b - - 0 1") :: Types.Position
	local stM = GameRules.Status(posMate)
	assertEq(stM.over, true, "Checkmate over")
	assertEq(stM.result, "White", "Checkmate White")
	assertEq(stM.reason, "Checkmate", "Checkmate reason")
end)

-- 5. Castling right lost when Rook is captured on home square without moving
runCase("5. Castling right lost on home rook capture", function()
	local pos = Position.FromFEN("r3k2r/8/8/8/8/8/1b6/R3K2R b KQkq - 0 1") :: Types.Position
	playAlg(pos, "b2", "a1")
	assertEq(bit32.band(pos.castling, Types.CASTLE_WQ), 0, "White Q-side castling must be cleared")
	assertTrue(bit32.band(pos.castling, Types.CASTLE_WK) ~= 0, "White K-side castling must remain")

	local pos2 = Position.FromFEN("r3k2r/6B1/8/8/8/8/8/R3K2R w KQkq - 0 1") :: Types.Position
	playAlg(pos2, "g7", "h8")
	assertEq(bit32.band(pos2.castling, Types.CASTLE_BK), 0, "Black K-side castling must be cleared")
	assertTrue(bit32.band(pos2.castling, Types.CASTLE_BQ) ~= 0, "Black Q-side castling must remain")
end)

-- 6. En passant horizontal pin
runCase("6. En passant horizontal pin", function()
	-- White King on a5, Black pawn d5, White pawn e5, Black Rook h5, EP square d6 -> exd6 exposes King on rank 5!
	local posPin = Position.FromFEN("4k3/8/8/K2pP2r/8/8/8/8 w - d6 0 1") :: Types.Position
	local e5 = Types.AlgebraicToSquare("e5") :: number
	local d6 = Types.AlgebraicToSquare("d6") :: number
	assertEq(MoveGen.FindLegalMove(posPin, e5, d6), nil, "Horizontally pinned EP capture must be illegal")

	-- Also verify Position 3 root legal move count (14)
	local pos3 = Position.FromFEN("8/2p5/3p4/KP5r/1R3p1k/8/4P1P1/8 w - - 0 1") :: Types.Position
	assertEq(#MoveGen.LegalMoves(pos3), 14, "Position 3 root legal moves")
end)

-- 7. Make/Unmake byte-level & state invariance (2-ply Kiwipete traversal)
runCase("7. Make/Unmake state & Zobrist invariance", function()
	local pos = Position.FromFEN("r3k2r/p1ppqpb1/bn2pnp1/3PN3/1p2P3/2N2Q1p/PPPBBPPP/R3K2R w KQkq - 0 1") :: Types.Position

	local function snapshotBoard(p: Types.Position): { number }
		local snap = table.create(64, 0)
		local buf = (p :: any).boardBuf
		if buf ~= nil then
			for sq = 0, 63 do
				snap[sq + 1] = buffer.readi8(buf, sq)
			end
		else
			for sq = 0, 63 do
				snap[sq + 1] = p.board[sq + 1]
			end
		end
		return snap
	end

	local origBoard = snapshotBoard(pos)
	local origHashHi = pos.hashHi
	local origHashLo = pos.hashLo
	local origPawnHashLo = pos.pawnHashLo
	assertEq(origPawnHashLo, Zobrist.ComputePawnHash(pos), "Initial Kiwipete pawnHashLo mismatch")
	local origCastling = pos.castling
	local origEp = pos.epSquare
	local origHalfmove = pos.halfmove
	local origWCount = (pos :: any).wCount
	local origBCount = (pos :: any).bCount

	local pseudoBuf = table.create(4 * 256, 0)
	local undoStack = Types.CreateFastUndoStack(4)

	local pEnd1 = MoveGen.GeneratePseudoPacked(pos, pseudoBuf, 1)
	for i = 1, pEnd1 do
		Position.MakeMovePacked(pos, pseudoBuf[i], undoStack, 1)
		local moverWasWhite = (pos.turn == "Black")
		local kSq1 = if moverWasWhite then pos.whiteKingSq else pos.blackKingSq
		local bTarget1 = (pos :: any).boardBuf or pos.board
		if not MoveGen.IsAttackedByWhite(bTarget1, kSq1, pos.turn == "White") then
			local cHi1, cLo1 = Zobrist.ComputeHash(pos)
			assertEq(pos.hashHi, cHi1, "Ply 1 incremental hashHi mismatch")
			assertEq(pos.hashLo, cLo1, "Ply 1 incremental hashLo mismatch")
			assertEq(pos.pawnHashLo, Zobrist.ComputePawnHash(pos), "Ply 1 incremental pawnHashLo mismatch")

			local pEnd2 = MoveGen.GeneratePseudoPacked(pos, pseudoBuf, 257)
			for j = 257, pEnd2 do
				Position.MakeMovePacked(pos, pseudoBuf[j], undoStack, 2)
				local cHi2, cLo2 = Zobrist.ComputeHash(pos)
				assertEq(pos.hashHi, cHi2, "Ply 2 incremental hashHi mismatch")
				assertEq(pos.hashLo, cLo2, "Ply 2 incremental hashLo mismatch")
				assertEq(pos.pawnHashLo, Zobrist.ComputePawnHash(pos), "Ply 2 incremental pawnHashLo mismatch")
				Position.UnmakeMovePacked(pos, undoStack, 2)
			end
		end
		Position.UnmakeMovePacked(pos, undoStack, 1)

		local curBoard = snapshotBoard(pos)
		for sq = 1, 64 do
			assertEq(curBoard[sq], origBoard[sq], "Board byte mismatch at idx " .. sq)
		end
		assertEq(pos.hashHi, origHashHi, "Restored hashHi")
		assertEq(pos.hashLo, origHashLo, "Restored hashLo")
		assertEq(pos.pawnHashLo, origPawnHashLo, "Restored pawnHashLo")
		assertEq(pos.castling, origCastling, "Restored castling")
		assertEq(pos.epSquare, origEp, "Restored epSquare")
		assertEq(pos.halfmove, origHalfmove, "Restored halfmove")
		if origWCount ~= nil then
			assertEq((pos :: any).wCount, origWCount, "Restored wCount")
			assertEq((pos :: any).bCount, origBCount, "Restored bCount")
		end
	end

	-- Explicit En Passant pawnHashLo invariance (MakeMove/UnmakeMove & MakeMovePacked/UnmakeMovePacked)
	local posEp = Position.FromFEN("4k3/8/8/3pP3/8/8/8/4K3 w - d6 0 1") :: Types.Position
	local origEpPawn = posEp.pawnHashLo
	assertEq(origEpPawn, Zobrist.ComputePawnHash(posEp), "Initial EP pawnHashLo")
	local epMove = MoveGen.FindLegalMove(posEp, Types.AlgebraicToSquare("e5") :: number, Types.AlgebraicToSquare("d6") :: number) :: Types.Move
	Position.MakeMove(posEp, epMove)
	assertEq(posEp.pawnHashLo, Zobrist.ComputePawnHash(posEp), "EP MakeMove pawnHashLo")
	Position.UnmakeMove(posEp)
	assertEq(posEp.pawnHashLo, origEpPawn, "EP UnmakeMove pawnHashLo")
	local epPacked = Types.PackMove(epMove.from, epMove.to, epMove.promo or 0, epMove.flags)
	Position.MakeMovePacked(posEp, epPacked, undoStack, 1)
	assertEq(posEp.pawnHashLo, Zobrist.ComputePawnHash(posEp), "EP MakeMovePacked pawnHashLo")
	Position.UnmakeMovePacked(posEp, undoStack, 1)
	assertEq(posEp.pawnHashLo, origEpPawn, "EP UnmakeMovePacked pawnHashLo")

	-- Explicit Promotion & Promotion-Capture pawnHashLo invariance
	local posPromo = Position.FromFEN("3rk3/4P3/8/8/8/8/8/4K3 w - - 0 1") :: Types.Position
	local origPromoPawn = posPromo.pawnHashLo
	assertEq(origPromoPawn, Zobrist.ComputePawnHash(posPromo), "Initial Promo pawnHashLo")
	for _, mv in ipairs(MoveGen.LegalMoves(posPromo)) do
		Position.MakeMove(posPromo, mv)
		assertEq(posPromo.pawnHashLo, Zobrist.ComputePawnHash(posPromo), "Promo MakeMove pawnHashLo")
		Position.UnmakeMove(posPromo)
		assertEq(posPromo.pawnHashLo, origPromoPawn, "Promo UnmakeMove pawnHashLo")
		local pm = Types.PackMove(mv.from, mv.to, mv.promo or 0, mv.flags)
		Position.MakeMovePacked(posPromo, pm, undoStack, 1)
		assertEq(posPromo.pawnHashLo, Zobrist.ComputePawnHash(posPromo), "Promo MakeMovePacked pawnHashLo")
		Position.UnmakeMovePacked(posPromo, undoStack, 1)
		assertEq(posPromo.pawnHashLo, origPromoPawn, "Promo UnmakeMovePacked pawnHashLo")
	end
end)

print(string.format("\nGate 2 Summary: %d passed, %d failed", passed, failed))
if failed > 0 then
	process.exit(1)
end
process.exit(0)
