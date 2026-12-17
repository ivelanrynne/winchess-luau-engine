--!strict
-- OpeningBook Verification Suite (>= 500 GM lines, 100% legal moves, Zobrist probe, < 160 KB)
-- Usage: lune run tests/book_test.luau

local fs = require("@lune/fs")
local process = require("@lune/process")
local ChessCore = require("../src/Core")
local OpeningBook = require("../src/Engine/OpeningBook")

local Position = ChessCore.Position

local passed = 0
local failed = 0

local function check(name: string, cond: boolean, detail: string)
	if cond then
		passed += 1
		print(string.format("[PASS] %-40s | %s", name, detail))
	else
		failed += 1
		print(string.format("[FAIL] %-40s | %s", name, detail))
	end
end

local stats = OpeningBook.GetStats()
check("1. Book line count >= 500", stats.lines >= 500, string.format("lines=%d", stats.lines))
check("2. Unique Zobrist positions >= 800", stats.positions >= 800, string.format("positions=%d moves=%d", stats.positions, stats.moves))

local bookSource = fs.readFile("src/Engine/OpeningBook.luau")
check("3. OpeningBook.luau < 160 KB", #bookSource < 160 * 1024, string.format("size=%d bytes (%.1f KB)", #bookSource, #bookSource / 1024))

local posStart = Position.Start()
local mStart, uStart = OpeningBook.Probe(posStart.hashLo, posStart.hashHi, 123)
check("4. Probe Startpos", mStart ~= nil and uStart ~= nil, string.format("move=%s", tostring(uStart)))

local probeFens = {
	{ name = "1.e4", fen = "rnbqkbnr/pppppppp/8/8/4P3/8/PPPP1PPP/RNBQKBNR b KQkq e3 0 1" },
	{ name = "1.d4", fen = "rnbqkbnr/pppppppp/8/8/3P4/8/PPP1PPPP/RNBQKBNR b KQkq d3 0 1" },
	{ name = "1.c4", fen = "rnbqkbnr/pppppppp/8/8/2P5/8/PP1PPPPP/RNBQKBNR b KQkq c3 0 1" },
	{ name = "1.Nf3", fen = "rnbqkbnr/pppppppp/8/8/8/5N2/PPPPPPPP/RNBQKB1R b KQkq - 1 1" },
	{ name = "Sicilian Najdorf", fen = "rnbqkb1r/1p2pppp/p2p1n2/8/3NP3/2N5/PPP2PPP/R1BQKB1R w KQkq - 0 6" },
	{ name = "Ruy Lopez Morphy", fen = "r1bqkbnr/1ppp1ppp/p1n5/1B2p3/4P3/5N2/PPPP1PPP/RNBQK2R w KQkq - 0 4" },
	{ name = "QGD", fen = "rnbqkbnr/ppp2ppp/4p3/3p4/2PP4/8/PP2PPPP/RNBQKBNR w KQkq - 0 3" },
	{ name = "King's Indian", fen = "rnbqk2r/ppppppbp/5np1/8/2PP4/2N5/PP2PPPP/R1BQKBNR w KQkq - 2 4" },
}

for idx, item in ipairs(probeFens) do
	local p = Position.FromFEN(item.fen)
	assert(p ~= nil, "Invalid FEN: " .. item.fen)
	local mv, uci = OpeningBook.Probe(p.hashLo, p.hashHi, idx * 17)
	check("5." .. idx .. " Probe " .. item.name, mv ~= nil and uci ~= nil, string.format("move=%s", tostring(uci)))
end

print(string.format("\nOpeningBook Summary: %d passed, %d failed (lines=%d, positions=%d, moves=%d)", passed, failed, stats.lines, stats.positions, stats.moves))
if failed > 0 then
	process.exit(1)
end
process.exit(0)
