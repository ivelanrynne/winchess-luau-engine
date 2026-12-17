--!strict
-- Pure Lune Verification Suite for Phase 7.1 Staged MoveGen (GenerateCaptures + GenerateQuiets == GeneratePseudo, IsPseudoLegal)

local fs = require("@lune/fs")
local process = require("@lune/process")
local ChessCore = require("../src/Core")
local FenSuite = require("./fen_suite")

local Position = ChessCore.Position
local MoveGen = ChessCore.MoveGen
local Types = ChessCore.Types

local passed = 0
local failed = 0

local function check(name: string, cond: boolean, detail: string?)
	if cond then
		passed += 1
	else
		failed += 1
		print(string.format("[FAIL] %s | %s", name, detail or ""))
	end
end

local pseudoBuf = table.create(256, 0)
local capBuf = table.create(256, 0)
local quietBuf = table.create(256, 0)

local fens: { { name: string, fen: string } } = {}
for _, item in ipairs(FenSuite) do
	table.insert(fens, { name = item.name, fen = item.fen })
end

-- Extra edge FENs (EP, castling both sides, promotions, in-check)
local extraFens = {
	"rnbqkbnr/ppp1pppp/8/3pP3/8/8/PPPP1PPP/RNBQKBNR w KQkq d6 0 2",
	"r3k2r/8/8/8/8/8/8/R3K2R w KQkq - 0 1",
	"r3k2r/8/8/8/8/8/8/R3K2R b KQkq - 0 1",
	"1n2k3/P1P5/8/8/8/8/5p1p/4K1N1 w - - 0 1",
	"1n2k3/P1P5/8/8/8/8/5p1p/4K1N1 b - - 0 1",
	"4k3/8/8/8/8/8/4R3/4K3 b - - 0 1",
}
for i, fen in ipairs(extraFens) do
	table.insert(fens, { name = "Edge #" .. tostring(i), fen = fen })
end

local epdRaw = fs.readFile("benchmarks/openings_balanced.epd")
local epdCount = 0
for line in string.gmatch(epdRaw, "[^\r\n]+") do
	local trimmed = string.match(line, "^%s*(.-)%s*$") or ""
	if trimmed ~= "" then
		epdCount += 1
		table.insert(fens, { name = "EPD #" .. tostring(epdCount), fen = trimmed .. " 0 1" })
	end
end

local allSeenMoves: { number } = {}
local allPseudoSets: { { [number]: boolean } } = {}
local allPositions: { Types.Position } = {}

for _, entry in ipairs(fens) do
	local pos = Position.FromFEN(entry.fen) :: Types.Position
	assert(pos ~= nil, "Invalid FEN: " .. entry.fen)
	table.insert(allPositions, pos)

	local pEnd = MoveGen.GeneratePseudoPacked(pos, pseudoBuf, 1)
	local cEnd = MoveGen.GenerateCapturesPacked(pos, capBuf, 1)
	local qEnd = MoveGen.GenerateQuietsPacked(pos, quietBuf, 1)

	local pseudoSet: { [number]: boolean } = {}
	for i = 1, pEnd do
		local mv = pseudoBuf[i]
		pseudoSet[mv] = true
		if #allSeenMoves < 400 then
			table.insert(allSeenMoves, mv)
		end
		check(entry.name .. " IsPseudoLegal(pseudo)", MoveGen.IsPseudoLegal(pos, mv), string.format("mv=%d", mv))
	end
	table.insert(allPseudoSets, pseudoSet)

	local unionSet: { [number]: boolean } = {}
	local dupes = 0
	for i = 1, cEnd do
		local mv = capBuf[i]
		if unionSet[mv] then
			dupes += 1
		end
		unionSet[mv] = true
	end
	for i = 1, qEnd do
		local mv = quietBuf[i]
		if unionSet[mv] then
			dupes += 1
		end
		unionSet[mv] = true
	end

	check(
		entry.name .. " partition count & zero dupes",
		(cEnd + qEnd == pEnd) and dupes == 0,
		string.format("cap=%d quiet=%d pseudo=%d dupes=%d", cEnd, qEnd, pEnd, dupes)
	)

	local mismatch = false
	for mv in pairs(pseudoSet) do
		if not unionSet[mv] then
			mismatch = true
			break
		end
	end
	for mv in pairs(unionSet) do
		if not pseudoSet[mv] then
			mismatch = true
			break
		end
	end
	check(entry.name .. " partition set equality", not mismatch)
end

-- Cross-position fuzzing: moves from other FENs not in current pseudoSet must return false
local crossChecks = 0
for idx = 1, math.min(25, #allPositions) do
	local pos = allPositions[idx]
	local pSet = allPseudoSets[idx]
	for _, mv in ipairs(allSeenMoves) do
		if not pSet[mv] then
			crossChecks += 1
			check("Cross-pos IsPseudoLegal false", not MoveGen.IsPseudoLegal(pos, mv), string.format("pos=%d mv=%d", idx, mv))
		end
	end
end

-- Bit-mutation fuzzing (from, to, promo, flags, upper bits >= 21)
local mutChecks = 0
for idx = 1, math.min(12, #allPositions) do
	local pos = allPositions[idx]
	local pSet = allPseudoSets[idx]
	local pEnd = MoveGen.GeneratePseudoPacked(pos, pseudoBuf, 1)
	for i = 1, math.min(10, pEnd) do
		local mv = pseudoBuf[i]
		local muts = {
			0,
			bit32.bor(mv, bit32.lshift(1, 21)),
			bit32.bxor(mv, 1),
			bit32.bxor(mv, bit32.lshift(1, 6)),
			bit32.bxor(mv, bit32.lshift(5, 12)),
			bit32.bxor(mv, bit32.lshift(1, 15)),
			bit32.bxor(mv, bit32.lshift(8, 15)),
			bit32.bxor(mv, bit32.lshift(32, 15)),
		}
		for _, mm in ipairs(muts) do
			if not pSet[mm] then
				mutChecks += 1
				check("Mutated IsPseudoLegal false", not MoveGen.IsPseudoLegal(pos, mm), string.format("pos=%d mm=%d", idx, mm))
			end
		end
	end
end

print(string.format("Staged MoveGen Test Summary: %d assertions passed, %d failed (%d FENs, %d cross-pos, %d bit-mut)",
	passed, failed, #fens, crossChecks, mutChecks))
if failed > 0 then
	process.exit(1)
end
process.exit(0)
