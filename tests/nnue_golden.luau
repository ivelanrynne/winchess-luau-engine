--!strict
-- Bit-Exact Golden & Incremental Accumulator Verification Suite for Tiny NNUE
-- Usage: lune run tests/nnue_golden.luau

local process = require("@lune/process")
local ChessCore = require("../src/Core")
local NNUE = require("../src/Engine/Eval/NNUE")
local SearchEngine = require("../src/Engine/SearchEngine")
local goldenData = require("./nnue_golden_data")

local Types = ChessCore.Types
local Position = ChessCore.Position
local MoveGen = ChessCore.MoveGen

local passed = 0
local failed = 0

local PROMO_CHAR_MAP: { [string]: number } = {
	n = Types.KNIGHT,
	b = Types.BISHOP,
	r = Types.ROOK,
	q = Types.QUEEN,
}

local function parseUciToPacked(pos: Types.Position, uci: string): number
	local fromSq = Types.AlgebraicToSquare(string.sub(uci, 1, 2))
	local toSq = Types.AlgebraicToSquare(string.sub(uci, 3, 4))
	assert(fromSq ~= nil and toSq ~= nil, "Invalid UCI square: " .. uci)
	local promo: number? = nil
	if #uci >= 5 then
		promo = PROMO_CHAR_MAP[string.sub(uci, 5, 5)]
		assert(promo ~= nil, "Invalid UCI promo: " .. uci)
	end
	local mv = MoveGen.FindLegalMove(pos, fromSq, toSq, promo)
	assert(mv ~= nil, "Illegal UCI move: " .. uci .. " in FEN: " .. Position.ToFEN(pos))
	return Types.PackMove(mv.from, mv.to, mv.promo or 0, mv.flags)
end

local function assertExact(label: string, got: number, expected: number, extra: string?)
	if got == expected then
		passed += 1
		print(string.format("[PASS] %-34s | eval=%d (expected=%d)%s", label, got, expected, extra or ""))
	else
		failed += 1
		print(string.format("[FAIL] %-34s | eval=%d != expected=%d%s", label, got, expected, extra or ""))
	end
end

print("=== 1. NNUE BIT-EXACT STATIC FENS (64) ===")
local nnue = NNUE.new()
for i, item in ipairs(goldenData) do
	local pos = Position.FromFEN(item.fen)
	assert(pos ~= nil, "Bad FEN: " .. item.fen)
	nnue:reset(pos)
	local got = (nnue :: any):evaluateRaw(pos)
	assertExact(string.format("%2d. %s", i, item.fen), got, item.expected)
end

local function testSequence(seqName: string, seq: { fen: string, moves: { string } })
	print(string.format("\n=== %s ===", seqName))
	local pos = Position.FromFEN(seq.fen) :: Types.Position
	assert(pos ~= nil, "Bad sequence FEN")

	local nnueInc = NNUE.new()
	local nnueFresh = NNUE.new()
	local undoStack = Types.CreateFastUndoStack(16)
	local packedMoves: { number } = table.create(#seq.moves, 0)

	local savedScores: { number } = table.create(#seq.moves + 1, 0)
	nnueInc:reset(pos)
	local initScore = (nnueInc :: any):evaluateRaw(pos)
	savedScores[1] = initScore
	assertExact(seqName .. " [start]", initScore, initScore)

	for i, uci in ipairs(seq.moves) do
		local pm = parseUciToPacked(pos, uci)
		packedMoves[i] = pm
		Position.MakeMovePacked(pos, pm, undoStack, i)
		nnueInc:onMakeMove(pos, pm, undoStack, i)

		nnueFresh:reset(pos)
		local incScore = (nnueInc :: any):evaluateRaw(pos)
		local freshScore = (nnueFresh :: any):evaluateRaw(pos)
		savedScores[i + 1] = freshScore

		if incScore == freshScore then
			passed += 1
			print(string.format("[PASS] %-34s | inc=%d fresh=%d", seqName .. " after " .. uci, incScore, freshScore))
		else
			failed += 1
			print(string.format("[FAIL] %-34s | inc=%d fresh=%d", seqName .. " after " .. uci, incScore, freshScore))
		end
	end

	-- Unwind all moves and verify exact restoration
	for i = #seq.moves, 1, -1 do
		nnueInc:onUnmakeMove(pos, packedMoves[i])
		Position.UnmakeMovePacked(pos, undoStack, i)
		local unmadeScore = (nnueInc :: any):evaluateRaw(pos)
		assertExact(seqName .. " undo #" .. tostring(i), unmadeScore, savedScores[i])
	end
	assertExact(seqName .. " final ply == 0", nnueInc.ply, 0)
end

testSequence("2. INCREMENTAL CASTLING & CAPTURES", {
	fen = "r3k2r/p1ppqpb1/bn2pnp1/3PN3/1p2P3/2N2Q1p/PPPBBPPP/R3K2R w KQkq - 0 1",
	moves = { "e1g1", "e8c8", "d5e6", "f7e6", "e2a6" },
})
testSequence("3. INCREMENTAL EN PASSANT & PROMO", {
	fen = "8/1P2k3/8/3pP3/8/8/8/4K3 w - d6 0 1",
	moves = { "e5d6", "e7d7", "b7b8q" },
})

print("\n=== 4. POST-SEARCH NNUE ACCUMULATOR INTEGRITY (D6) ===")
local SEARCH_CHECK_FENS = {
	{ name = "Kiwipete", fen = "r3k2r/p1ppqpb1/bn2pnp1/3PN3/1p2P3/2N2Q1p/PPPBBPPP/R3K2R w KQkq - 0 1" },
	{ name = "Middlegame", fen = "r1bq1rk1/pp2bppp/2n1pn2/3p4/2PP4/2N1PN2/PP2BPPP/R1BQ1RK1 w - - 2 7" },
}

for _, item in ipairs(SEARCH_CHECK_FENS) do
	local pos = Position.FromFEN(item.fen) :: Types.Position
	local nnueSearch = NNUE.new()
	local scratch = SearchEngine.CreateScratch(16, nnueSearch)
	SearchEngine.Search(pos, { maxDepth = 6, timeLimitMs = 15000 }, scratch)

	local plyAfter = (nnueSearch :: any).ply
	if plyAfter == 0 then
		passed += 1
		print(string.format("[PASS] %-34s | ply=%d (expected=0)", item.name .. " ply==0", plyAfter))
	else
		failed += 1
		print(string.format("[FAIL] %-34s | ply=%d != 0", item.name .. " ply==0", plyAfter))
	end

	local incEval = (nnueSearch :: any):evaluateRaw(pos)
	local nnueFresh = NNUE.new()
	nnueFresh:reset(pos)
	local freshEval = (nnueFresh :: any):evaluateRaw(pos)
	assertExact(item.name .. " post-D6 eval", incEval, freshEval)
end

print("\n=== 5. INCREMENTAL CAPTURE-PROMOTION CONSISTENCY ===")
do
	local capPromoFen = "1r2k3/2P5/8/8/8/8/8/4K3 w - - 0 1"
	local pos = Position.FromFEN(capPromoFen) :: Types.Position
	local nnueInc = NNUE.new()
	local nnueFresh = NNUE.new()
	local undoStack = Types.CreateFastUndoStack(4)

	nnueInc:reset(pos)
	local startEval = (nnueInc :: any):evaluateRaw(pos)
	local pm = parseUciToPacked(pos, "c7b8q")
	Position.MakeMovePacked(pos, pm, undoStack, 1)
	nnueInc:onMakeMove(pos, pm, undoStack, 1)

	nnueFresh:reset(pos)
	local incEval = (nnueInc :: any):evaluateRaw(pos)
	local freshEval = (nnueFresh :: any):evaluateRaw(pos)
	assertExact("Capture-Promo c7b8q inc==fresh", incEval, freshEval)

	nnueInc:onUnmakeMove(pos, pm)
	Position.UnmakeMovePacked(pos, undoStack, 1)
	local unmadeEval = (nnueInc :: any):evaluateRaw(pos)
	assertExact("Capture-Promo c7b8q undo", unmadeEval, startEval)
end

testSequence("6A. GEN3 KING MIRROR & CASTLE PARITY", {
	fen = "r3k2r/p1ppqpb1/bn2pnp1/3PN3/1p2P3/2N2Q1p/PPPBBPPP/R3K2R w KQkq - 0 1",
	moves = { "e1c1", "e8g8", "c1b1", "g8h8", "b1c1", "h8g8", "d5e6", "f7e6" },
})
testSequence("6B. GEN3 ALL 4 KING BUCKETS & AXIS CROSS", {
	fen = "4k3/1P6/8/3pP3/8/8/8/R3K2R w KQ d6 0 1",
	moves = { "e5d6", "e8f7", "e1d2", "f7g6", "d2c3", "g6f5", "c3d4", "f5g5", "d4e5", "g5g4", "b7b8q" },
})

print(string.format("\nNNUE Golden Summary: %d passed, %d failed", passed, failed))
if failed > 0 then
	process.exit(1)
end
process.exit(0)
