--!strict
-- Perft + Search Benchmark Runner (measures NPS, nodes at D6, and depth in 500ms)
-- Usage: lune run tests/bench.luau

local process = require("@lune/process")
local ChessCore = require("../src/Core")
local ChessEngine = require("../src/Engine")

local Types = ChessCore.Types
local Position = ChessCore.Position
local MoveGen = ChessCore.MoveGen
local SearchEngine = ChessEngine.SearchEngine

local BENCH_CASES = {
	{
		name = "Startpos D4",
		fen = "rnbqkbnr/pppppppp/8/8/8/8/PPPPPPPP/RNBQKBNR w KQkq - 0 1",
		depth = 4,
		expected = 197281,
	},
	{
		name = "Kiwipete D3",
		fen = "r3k2r/p1ppqpb1/bn2pnp1/3PN3/1p2P3/2N2Q1p/PPPBBPPP/R3K2R w KQkq - 0 1",
		depth = 3,
		expected = 97862,
	},
	{
		name = "Position 3 D4",
		fen = "8/2p5/3p4/KP5r/1R3p1k/8/4P1P1/8 w - - 0 1",
		depth = 4,
		expected = 43238,
	},
}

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
	local nodes = 0

	if depth == 1 then
		for i = startIdx, pEnd do
			Position.MakeMovePacked(pos, pseudoBuf[i], undoStack, ply)
			local kSq = if moverIsWhite then pos.whiteKingSq else pos.blackKingSq
			local boardTarget = (pos :: any).boardBuf or pos.board
			if not MoveGen.IsAttackedByWhite(boardTarget, kSq, oppIsWhite) then
				nodes += 1
			end
			Position.UnmakeMovePacked(pos, undoStack, ply)
		end
		return nodes
	end

	for i = startIdx, pEnd do
		Position.MakeMovePacked(pos, pseudoBuf[i], undoStack, ply)
		local kSq = if moverIsWhite then pos.whiteKingSq else pos.blackKingSq
		local boardTarget = (pos :: any).boardBuf or pos.board
		if not MoveGen.IsAttackedByWhite(boardTarget, kSq, oppIsWhite) then
			nodes += perftRec(pos, depth - 1, ply + 1, pseudoBuf, undoStack)
		end
		Position.UnmakeMovePacked(pos, undoStack, ply)
	end
	return nodes
end

print("=== 1. PERFT BENCHMARK ===")
print(string.format("%-18s | %-10s | %-10s | %-12s", "Benchmark", "Nodes", "Time (ms)", "NPS"))
print(string.rep("-", 58))

local totalNodes = 0
local totalSec = 0

for _, c in ipairs(BENCH_CASES) do
	local pos, err = Position.FromFEN(c.fen)
	assert(pos ~= nil, "Invalid FEN: " .. tostring(err))
	local maxPly = math.max(16, c.depth + 2)
	local pseudoBuf = table.create(maxPly * 256, 0)
	local undoStack = Types.CreateFastUndoStack(maxPly)

	local t0 = os.clock()
	local nodes = perftRec(pos, c.depth, 1, pseudoBuf, undoStack)
	local dt = math.max(0.00001, os.clock() - t0)
	local nps = math.floor(nodes / dt)

	assert(nodes == c.expected, string.format("%s mismatch: expected %d got %d", c.name, c.expected, nodes))

	totalNodes += nodes
	totalSec += dt

	print(string.format("%-18s | %-10d | %-10.2f | %-12d", c.name, nodes, dt * 1000, nps))
end

print(string.rep("-", 58))
local avgNps = math.floor(totalNodes / math.max(0.00001, totalSec))
print(string.format("%-18s | %-10d | %-10.2f | %-12d", "TOTAL / AVG", totalNodes, totalSec * 1000, avgNps))

local evalName = "nnue"
if process.env.WINCHESS_EVAL and process.env.WINCHESS_EVAL ~= "" then
	evalName = string.lower(process.env.WINCHESS_EVAL)
end
for idx, arg in ipairs(process.args) do
	if arg == "--eval" and process.args[idx + 1] then
		evalName = string.lower(process.args[idx + 1])
	end
end

print(string.format("\n=== 2. SEARCH BENCHMARK (Fixed Depth D6, Eval=%s) ===", evalName))
local SEARCH_POSITIONS = {
	{ name = "Startpos", fen = "rnbqkbnr/pppppppp/8/8/8/8/PPPPPPPP/RNBQKBNR w KQkq - 0 1" },
	{ name = "Kiwipete", fen = "r3k2r/p1ppqpb1/bn2pnp1/3PN3/1p2P3/2N2Q1p/PPPBBPPP/R3K2R w KQkq - 0 1" },
	{ name = "Middlegame", fen = "r1bq1rk1/pp2bppp/2n1pn2/3p4/2PP4/2N1PN2/PP2BPPP/R1BQ1RK1 w - - 2 7" },
}

local scratch = SearchEngine.CreateScratch(16, evalName)
print(string.format("%-14s | %-5s | %-10s | %-10s | %-10s | %-8s", "Position", "Depth", "Nodes", "Time (ms)", "NPS", "Best"))
print(string.rep("-", 70))

local totalSearchNodes = 0
local totalSearchMs = 0

for _, item in ipairs(SEARCH_POSITIONS) do
	SearchEngine.ClearTT(scratch)
	local pos = Position.FromFEN(item.fen) :: Types.Position
	local res = SearchEngine.Search(pos, { maxDepth = 6, timeLimitMs = 15000 }, scratch)
	local sec = math.max(0.0001, res.cpuTimeMs / 1000)
	local nps = math.floor(res.nodes / sec)
	totalSearchNodes += res.nodes
	totalSearchMs += res.cpuTimeMs
	print(string.format(
		"%-14s | D%-4d | %-10d | %-10.1f | %-10d | %-8s",
		item.name,
		res.depth,
		res.nodes,
		res.cpuTimeMs,
		nps,
		ChessEngine.packedToUci(res.packedMove)
	))
end
print(string.rep("-", 70))
print(string.format("TOTAL D6       |       | %-10d | %-10.1f | %-10d |", totalSearchNodes, totalSearchMs, math.floor(totalSearchNodes / math.max(0.0001, totalSearchMs / 1000))))

print("\n=== 3. SEARCH BENCHMARK (Fixed Time 500ms) ===")
print(string.format("%-14s | %-5s | %-10s | %-10s | %-10s | %-8s", "Position", "Depth", "Nodes", "Time (ms)", "NPS", "Best"))
print(string.rep("-", 70))

for _, item in ipairs(SEARCH_POSITIONS) do
	SearchEngine.ClearTT(scratch)
	local pos = Position.FromFEN(item.fen) :: Types.Position
	local res = SearchEngine.Search(pos, { movetime = 500, maxDepth = 64 }, scratch)
	local sec = math.max(0.0001, res.cpuTimeMs / 1000)
	local nps = math.floor(res.nodes / sec)
	print(string.format(
		"%-14s | D%-4d | %-10d | %-10.1f | %-10d | %-8s",
		item.name,
		res.depth,
		res.nodes,
		res.cpuTimeMs,
		nps,
		ChessEngine.packedToUci(res.packedMove)
	))
end

process.exit(0)
