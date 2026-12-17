--!strict
-- Pure Lune CLI Perft Runner & Divide Debugger
-- Usage:
--   lune run tests/perft.luau [-- --max-depth <N>]
--   lune run tests/perft.luau -- divide "<FEN>" <depth>

local process = require("@lune/process")
local ChessCore = require("../src/Core")
local FenSuite = require("./fen_suite")

local Types = ChessCore.Types
local Position = ChessCore.Position
local MoveGen = ChessCore.MoveGen

local PROMO_CHARS: { [number]: string } = {
	[Types.KNIGHT] = "n",
	[Types.BISHOP] = "b",
	[Types.ROOK] = "r",
	[Types.QUEEN] = "q",
}

local function packedToUci(mv: number): string
	local fromSq = Types.UnpackFrom(mv)
	local toSq = Types.UnpackTo(mv)
	local promo = Types.UnpackPromo(mv)
	local uci = Types.SquareToAlgebraic(fromSq) .. Types.SquareToAlgebraic(toSq)
	if promo ~= 0 then
		uci ..= PROMO_CHARS[promo] or ""
	end
	return uci
end

local function perftRec(
	pos: Types.Position,
	depth: number,
	ply: number,
	pseudoBuf: { number },
	undoStack: Types.FastUndoStack
): number
	if depth <= 0 then
		return 1
	end

	local startIdx = (ply - 1) * 256 + 1
	local pEnd = MoveGen.GeneratePseudoPacked(pos, pseudoBuf, startIdx)
	local moverIsWhite = (pos.turn == "White")
	local oppIsWhite = not moverIsWhite
	local board = (pos :: any).boardBuf or pos.board
	local nodes = 0

	if depth == 1 then
		for i = startIdx, pEnd do
			Position.MakeMovePacked(pos, pseudoBuf[i], undoStack, ply)
			local kSq = if moverIsWhite then pos.whiteKingSq else pos.blackKingSq
			if not MoveGen.IsAttackedByWhite(board, kSq, oppIsWhite) then
				nodes += 1
			end
			Position.UnmakeMovePacked(pos, undoStack, ply)
		end
		return nodes
	end

	for i = startIdx, pEnd do
		Position.MakeMovePacked(pos, pseudoBuf[i], undoStack, ply)
		local kSq = if moverIsWhite then pos.whiteKingSq else pos.blackKingSq
		if not MoveGen.IsAttackedByWhite(board, kSq, oppIsWhite) then
			nodes += perftRec(pos, depth - 1, ply + 1, pseudoBuf, undoStack)
		end
		Position.UnmakeMovePacked(pos, undoStack, ply)
	end
	return nodes
end

local function runPerft(fen: string, depth: number): number
	local pos, err = Position.FromFEN(fen)
	assert(pos ~= nil, "Invalid FEN: " .. tostring(err))
	local maxPly = math.max(16, depth + 2)
	local pseudoBuf = table.create(maxPly * 256, 0)
	local undoStack = Types.CreateFastUndoStack(maxPly)
	return perftRec(pos, depth, 1, pseudoBuf, undoStack)
end

local function runDivide(fen: string, depth: number)
	assert(depth >= 1, "divide depth must be >= 1")
	local pos, err = Position.FromFEN(fen)
	assert(pos ~= nil, "Invalid FEN: " .. tostring(err))

	local maxPly = math.max(16, depth + 2)
	local pseudoBuf = table.create(maxPly * 256, 0)
	local undoStack = Types.CreateFastUndoStack(maxPly)

	local pEnd = MoveGen.GeneratePseudoPacked(pos, pseudoBuf, 1)
	local moverIsWhite = (pos.turn == "White")
	local oppIsWhite = not moverIsWhite
	local board = (pos :: any).boardBuf or pos.board

	local entries: { { uci: string, nodes: number } } = {}
	local total = 0

	for i = 1, pEnd do
		local mv = pseudoBuf[i]
		Position.MakeMovePacked(pos, mv, undoStack, 1)
		local kSq = if moverIsWhite then pos.whiteKingSq else pos.blackKingSq
		if not MoveGen.IsAttackedByWhite(board, kSq, oppIsWhite) then
			local subNodes = if depth == 1 then 1 else perftRec(pos, depth - 1, 2, pseudoBuf, undoStack)
			total += subNodes
			table.insert(entries, {
				uci = packedToUci(mv),
				nodes = subNodes,
			})
		end
		Position.UnmakeMovePacked(pos, undoStack, 1)
	end

	table.sort(entries, function(a, b)
		return a.uci < b.uci
	end)

	for _, entry in ipairs(entries) do
		print(string.format("%s: %d", entry.uci, entry.nodes))
	end
	print("")
	print(string.format("Nodes searched: %d", total))
end

-- Parse CLI arguments (strip optional leading "--")
local rawArgs = process.args
local args: { string } = {}
for i, a in ipairs(rawArgs) do
	if i == 1 and a == "--" then
		continue
	end
	table.insert(args, a)
end

if args[1] == "divide" then
	local fen = args[2]
	local depth = tonumber(args[3])
	if not fen or not depth then
		print("Usage: lune run tests/perft.luau -- divide \"<FEN>\" <depth>")
		process.exit(1)
		return
	end
	runDivide(fen, math.floor(depth))
	process.exit(0)
	return
end

local maxDepth = math.huge
local idx = 1
while idx <= #args do
	if args[idx] == "--max-depth" and args[idx + 1] then
		local parsed = tonumber(args[idx + 1])
		if parsed then
			maxDepth = math.floor(parsed)
		end
		idx += 2
	else
		idx += 1
	end
end

local passedCount = 0
local failedCount = 0

for _, testCase in ipairs(FenSuite) do
	local depths: { number } = {}
	for d in pairs(testCase.expected) do
		if d <= maxDepth then
			table.insert(depths, d)
		end
	end
	table.sort(depths)

	for _, d in ipairs(depths) do
		local expected = testCase.expected[d]
		local t0 = os.clock()
		local actual = runPerft(testCase.fen, d)
		local dt = math.max(0.0001, os.clock() - t0)
		local nps = math.floor(actual / dt)

		if actual == expected then
			passedCount += 1
			print(string.format(
				"[PASS] %-24s D%d | nodes=%d | %.1f ms | %d NPS",
				testCase.name,
				d,
				actual,
				dt * 1000,
				nps
			))
		else
			failedCount += 1
			print(string.format(
				"[FAIL] %-24s D%d | expected=%d got=%d | %.1f ms",
				testCase.name,
				d,
				expected,
				actual,
				dt * 1000
			))
		end
	end
end

print(string.format("\nSummary: %d passed, %d failed", passedCount, failedCount))
if failedCount > 0 then
	process.exit(1)
end
process.exit(0)
