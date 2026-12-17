--!native
--!optimize 2
--!strict
-- Pure Luau Tiny NNUE Evaluator Gen 3: (4 x 768 -> 256)x2 -> 8 Output Buckets (SCReLU, int16)
-- Horizontal Mirroring + 4 King Buckets + Single-Perspective Refresh, Fused 8x-Unrolled, Zero Heap Allocations.

local Types = require("../../Core/Types")
local EvalInterface = require("./EvalInterface")
local Weights01 = require("./NNUEWeights_01")
local Weights02 = require("./NNUEWeights_02")
local Weights03 = require("./NNUEWeights_03")
local Weights04 = require("./NNUEWeights_04")
local Weights05 = require("./NNUEWeights_05")
local Weights06 = require("./NNUEWeights_06")
local Weights07 = require("./NNUEWeights_07")
local Weights08 = require("./NNUEWeights_08")
local Weights09 = require("./NNUEWeights_09")
local Weights10 = require("./NNUEWeights_10")
local Weights11 = require("./NNUEWeights_11")
local Weights12 = require("./NNUEWeights_12")
local Weights13 = require("./NNUEWeights_13")
local Weights14 = require("./NNUEWeights_14")
local Weights15 = require("./NNUEWeights_15")
local Weights16 = require("./NNUEWeights_16")
local KPKBitbase = require("./KPKBitbase")

local NNUE = {}

local band = bit32.band
local bxor = bit32.bxor
local lshift = bit32.lshift
local rshift = bit32.rshift
local abs = math.abs
local max = math.max
local clamp = math.clamp
local floor = math.floor
local readi8 = buffer.readi8
local readu8 = buffer.readu8
local readu16 = buffer.readu16
local readi16 = buffer.readi16
local readstring = buffer.readstring
local writei16 = buffer.writei16
local writeu8 = buffer.writeu8
local bufCopy = buffer.copy

local CENTER_DIST = buffer.create(64)
for sq = 0, 63 do
	local f = sq % 8
	local r = floor(sq / 8)
	writeu8(CENTER_DIST, sq, max(3 - f, f - 4) + max(3 - r, r - 4))
end

local ADV_PAWN_BONUS = { 0, 0, 4, 10, 22, 45 }
local PASSED_PAWN_BONUS = { 0, 4, 10, 22, 45, 85 }

local FLAG_PROMOTION = Types.FLAG_PROMOTION
local FLAG_CASTLE_K = Types.FLAG_CASTLE_K
local FLAG_CASTLE_Q = Types.FLAG_CASTLE_Q

local HIDDEN = 256
local ROW_BYTES = 512 -- HIDDEN * 2 bytes (i16)
local N_KING_BUCKETS = 4
local INPUT_SIZE = N_KING_BUCKETS * 768 -- 3072
local BUCKET_BYTES = 768 * ROW_BYTES -- 393216
local N_BUCKETS = 8
local QA = 255
local QB = 64
local SCALE = 400
local QAB = QA * QB -- 16320

local FT_WEIGHT_OFFSET = 16
local FT_BIAS_OFFSET = 1572880 -- 16 + 3072 * 256 * 2
local OUT_WEIGHT_OFFSET = 1573392 -- 1572880 + 256 * 2
local OUT_BIAS_OFFSET = 1581584 -- 1573392 + 8 * 512 * 2
local CHUNK_RAW_BYTES = 98850
local EXPECTED_WEIGHT_BYTES = 1581600 -- 1581584 + 8 * 2

local MAX_ACC_PLY = 256
local ACC_STRIDE = 1024 -- 512 bytes (White) + 512 bytes (Black)

-- Pure Luau Base64 decoder (module-level, runs once on require)
local B64_MAP = table.create(256, -1)
for i = 0, 25 do
	B64_MAP[65 + i + 1] = i -- 'A'..'Z'
	B64_MAP[97 + i + 1] = 26 + i -- 'a'..'z'
end
for i = 0, 9 do
	B64_MAP[48 + i + 1] = 52 + i -- '0'..'9'
end
B64_MAP[43 + 1] = 62 -- '+'
B64_MAP[47 + 1] = 63 -- '/'
B64_MAP[61 + 1] = -2 -- '='

local function decodeBase64Into(b64: string, out: buffer, baseOffset: number, expectedChunkLen: number)
	local outIdx = baseOffset
	local q0, q1, q2, q3 = 0, 0, 0, 0
	local qCount = 0

	for i = 1, #b64 do
		local b = string.byte(b64, i)
		local v = B64_MAP[b + 1]
		if v ~= -1 then
			if qCount == 0 then
				q0 = v
				qCount = 1
			elseif qCount == 1 then
				q1 = v
				qCount = 2
			elseif qCount == 2 then
				q2 = v
				qCount = 3
			else
				q3 = v
				qCount = 0

				writeu8(out, outIdx, band(lshift(q0, 2) + rshift(q1, 4), 255))
				outIdx += 1
				if q2 ~= -2 then
					writeu8(out, outIdx, band(lshift(q1, 4) + rshift(q2, 2), 255))
					outIdx += 1
					if q3 ~= -2 then
						writeu8(out, outIdx, band(lshift(q2, 6) + q3, 255))
						outIdx += 1
					end
				end
			end
		end
	end

	local written = outIdx - baseOffset
	assert(written == expectedChunkLen, string.format("NNUEWeights decode length mismatch: expected %d, got %d", expectedChunkLen, written))
end

local WEIGHT_CHUNKS = {
	Weights01, Weights02, Weights03, Weights04,
	Weights05, Weights06, Weights07, Weights08,
	Weights09, Weights10, Weights11, Weights12,
	Weights13, Weights14, Weights15, Weights16,
}

local WEIGHTS_BUF = buffer.create(EXPECTED_WEIGHT_BYTES)
for ci = 1, 16 do
	decodeBase64Into(WEIGHT_CHUNKS[ci], WEIGHTS_BUF, (ci - 1) * CHUNK_RAW_BYTES, CHUNK_RAW_BYTES)
end

assert(readstring(WEIGHTS_BUF, 0, 4) == "WCNN", "NNUE header magic mismatch")
assert(readu16(WEIGHTS_BUF, 4) == 3, "NNUE header version mismatch")
assert(readu16(WEIGHTS_BUF, 6) == INPUT_SIZE, "NNUE header inputSize mismatch")
assert(readu16(WEIGHTS_BUF, 8) == HIDDEN, "NNUE header hiddenSize mismatch")
assert(readu16(WEIGHTS_BUF, 10) == N_BUCKETS, "NNUE header numBuckets mismatch")
assert(readu16(WEIGHTS_BUF, 12) == QA, "NNUE header QA mismatch")
assert(readu16(WEIGHTS_BUF, 14) == QB, "NNUE header QB mismatch")

-- Precomputed King Bucket & Horizontal Mirror lookup tables (O(1), 64 entries each)
local W_KING_STATE = buffer.create(64)
local B_KING_STATE = buffer.create(64)
for sq = 0, 63 do
	local f = band(sq, 7)
	local wr = rshift(sq, 3)
	local br = 7 - wr
	local mir = if f >= 4 then 7 else 0
	local mFile = bxor(f, mir)
	local mirBit = if mir == 7 then 1 else 0

	local wKB = if wr <= 1 then (if mFile <= 1 then 0 else 1) elseif wr <= 3 then 2 else 3
	local bKB = if br <= 1 then (if mFile <= 1 then 0 else 1) elseif br <= 3 then 2 else 3

	writeu8(W_KING_STATE, sq, wKB * 2 + mirBit)
	writeu8(B_KING_STATE, sq, bKB * 2 + mirBit)
end

local STATE_BASE_OFF = table.create(8, 0)
local W_STATE_FLIP = table.create(8, 0)
local B_STATE_FLIP = table.create(8, 56)
for st = 0, 7 do
	local kb = rshift(st, 1)
	local mir = if band(st, 1) ~= 0 then 7 else 0
	STATE_BASE_OFF[st + 1] = FT_WEIGHT_OFFSET + kb * BUCKET_BYTES
	W_STATE_FLIP[st + 1] = mir
	B_STATE_FLIP[st + 1] = 56 + mir
end

local function featureRowWhite(piece: number, sq: number, wBase: number, wFlip: number): number
	local fSq = bxor(sq, wFlip)
	if piece > 0 then
		return wBase + ((piece - 1) * 64 + fSq) * ROW_BYTES
	else
		return wBase + (384 + (-piece - 1) * 64 + fSq) * ROW_BYTES
	end
end

local function featureRowBlack(piece: number, sq: number, bBase: number, bFlip: number): number
	local fSq = bxor(sq, bFlip)
	if piece > 0 then
		return bBase + (384 + (piece - 1) * 64 + fSq) * ROW_BYTES
	else
		return bBase + ((-piece - 1) * 64 + fSq) * ROW_BYTES
	end
end

local function addFeatureSingle(accStack: buffer, dstBase: number, rowOffset: number)
	for off = 0, 496, 16 do
		local d = dstBase + off
		local r = rowOffset + off

		writei16(accStack, d, readi16(accStack, d) + readi16(WEIGHTS_BUF, r))
		writei16(accStack, d + 2, readi16(accStack, d + 2) + readi16(WEIGHTS_BUF, r + 2))
		writei16(accStack, d + 4, readi16(accStack, d + 4) + readi16(WEIGHTS_BUF, r + 4))
		writei16(accStack, d + 6, readi16(accStack, d + 6) + readi16(WEIGHTS_BUF, r + 6))
		writei16(accStack, d + 8, readi16(accStack, d + 8) + readi16(WEIGHTS_BUF, r + 8))
		writei16(accStack, d + 10, readi16(accStack, d + 10) + readi16(WEIGHTS_BUF, r + 10))
		writei16(accStack, d + 12, readi16(accStack, d + 12) + readi16(WEIGHTS_BUF, r + 12))
		writei16(accStack, d + 14, readi16(accStack, d + 14) + readi16(WEIGHTS_BUF, r + 14))
	end
end

local function copySubAdd(accStack: buffer, dst: number, src: number, subRow: number, addRow: number)
	for off = 0, 496, 16 do
		local d = dst + off
		local s = src + off
		local sr = subRow + off
		local ar = addRow + off

		writei16(accStack, d, readi16(accStack, s) - readi16(WEIGHTS_BUF, sr) + readi16(WEIGHTS_BUF, ar))
		writei16(accStack, d + 2, readi16(accStack, s + 2) - readi16(WEIGHTS_BUF, sr + 2) + readi16(WEIGHTS_BUF, ar + 2))
		writei16(accStack, d + 4, readi16(accStack, s + 4) - readi16(WEIGHTS_BUF, sr + 4) + readi16(WEIGHTS_BUF, ar + 4))
		writei16(accStack, d + 6, readi16(accStack, s + 6) - readi16(WEIGHTS_BUF, sr + 6) + readi16(WEIGHTS_BUF, ar + 6))
		writei16(accStack, d + 8, readi16(accStack, s + 8) - readi16(WEIGHTS_BUF, sr + 8) + readi16(WEIGHTS_BUF, ar + 8))
		writei16(accStack, d + 10, readi16(accStack, s + 10) - readi16(WEIGHTS_BUF, sr + 10) + readi16(WEIGHTS_BUF, ar + 10))
		writei16(accStack, d + 12, readi16(accStack, s + 12) - readi16(WEIGHTS_BUF, sr + 12) + readi16(WEIGHTS_BUF, ar + 12))
		writei16(accStack, d + 14, readi16(accStack, s + 14) - readi16(WEIGHTS_BUF, sr + 14) + readi16(WEIGHTS_BUF, ar + 14))
	end
end

local function copySubSubAdd(accStack: buffer, dst: number, src: number, sub1Row: number, sub2Row: number, addRow: number)
	for off = 0, 496, 16 do
		local d = dst + off
		local s = src + off
		local s1 = sub1Row + off
		local s2 = sub2Row + off
		local ar = addRow + off

		writei16(accStack, d, readi16(accStack, s) - readi16(WEIGHTS_BUF, s1) - readi16(WEIGHTS_BUF, s2) + readi16(WEIGHTS_BUF, ar))
		writei16(accStack, d + 2, readi16(accStack, s + 2) - readi16(WEIGHTS_BUF, s1 + 2) - readi16(WEIGHTS_BUF, s2 + 2) + readi16(WEIGHTS_BUF, ar + 2))
		writei16(accStack, d + 4, readi16(accStack, s + 4) - readi16(WEIGHTS_BUF, s1 + 4) - readi16(WEIGHTS_BUF, s2 + 4) + readi16(WEIGHTS_BUF, ar + 4))
		writei16(accStack, d + 6, readi16(accStack, s + 6) - readi16(WEIGHTS_BUF, s1 + 6) - readi16(WEIGHTS_BUF, s2 + 6) + readi16(WEIGHTS_BUF, ar + 6))
		writei16(accStack, d + 8, readi16(accStack, s + 8) - readi16(WEIGHTS_BUF, s1 + 8) - readi16(WEIGHTS_BUF, s2 + 8) + readi16(WEIGHTS_BUF, ar + 8))
		writei16(accStack, d + 10, readi16(accStack, s + 10) - readi16(WEIGHTS_BUF, s1 + 10) - readi16(WEIGHTS_BUF, s2 + 10) + readi16(WEIGHTS_BUF, ar + 10))
		writei16(accStack, d + 12, readi16(accStack, s + 12) - readi16(WEIGHTS_BUF, s1 + 12) - readi16(WEIGHTS_BUF, s2 + 12) + readi16(WEIGHTS_BUF, ar + 12))
		writei16(accStack, d + 14, readi16(accStack, s + 14) - readi16(WEIGHTS_BUF, s1 + 14) - readi16(WEIGHTS_BUF, s2 + 14) + readi16(WEIGHTS_BUF, ar + 14))
	end
end

local function copySubSubAddAdd(
	accStack: buffer,
	dst: number,
	src: number,
	sub1Row: number,
	sub2Row: number,
	add1Row: number,
	add2Row: number
)
	for off = 0, 496, 16 do
		local d = dst + off
		local s = src + off
		local s1 = sub1Row + off
		local s2 = sub2Row + off
		local a1 = add1Row + off
		local a2 = add2Row + off

		writei16(accStack, d, readi16(accStack, s) - readi16(WEIGHTS_BUF, s1) - readi16(WEIGHTS_BUF, s2) + readi16(WEIGHTS_BUF, a1) + readi16(WEIGHTS_BUF, a2))
		writei16(accStack, d + 2, readi16(accStack, s + 2) - readi16(WEIGHTS_BUF, s1 + 2) - readi16(WEIGHTS_BUF, s2 + 2) + readi16(WEIGHTS_BUF, a1 + 2) + readi16(WEIGHTS_BUF, a2 + 2))
		writei16(accStack, d + 4, readi16(accStack, s + 4) - readi16(WEIGHTS_BUF, s1 + 4) - readi16(WEIGHTS_BUF, s2 + 4) + readi16(WEIGHTS_BUF, a1 + 4) + readi16(WEIGHTS_BUF, a2 + 4))
		writei16(accStack, d + 6, readi16(accStack, s + 6) - readi16(WEIGHTS_BUF, s1 + 6) - readi16(WEIGHTS_BUF, s2 + 6) + readi16(WEIGHTS_BUF, a1 + 6) + readi16(WEIGHTS_BUF, a2 + 6))
		writei16(accStack, d + 8, readi16(accStack, s + 8) - readi16(WEIGHTS_BUF, s1 + 8) - readi16(WEIGHTS_BUF, s2 + 8) + readi16(WEIGHTS_BUF, a1 + 8) + readi16(WEIGHTS_BUF, a2 + 8))
		writei16(accStack, d + 10, readi16(accStack, s + 10) - readi16(WEIGHTS_BUF, s1 + 10) - readi16(WEIGHTS_BUF, s2 + 10) + readi16(WEIGHTS_BUF, a1 + 10) + readi16(WEIGHTS_BUF, a2 + 10))
		writei16(accStack, d + 12, readi16(accStack, s + 12) - readi16(WEIGHTS_BUF, s1 + 12) - readi16(WEIGHTS_BUF, s2 + 12) + readi16(WEIGHTS_BUF, a1 + 12) + readi16(WEIGHTS_BUF, a2 + 12))
		writei16(accStack, d + 14, readi16(accStack, s + 14) - readi16(WEIGHTS_BUF, s1 + 14) - readi16(WEIGHTS_BUF, s2 + 14) + readi16(WEIGHTS_BUF, a1 + 14) + readi16(WEIGHTS_BUF, a2 + 14))
	end
end

local function refreshPerspectiveWhite(accStack: buffer, dstBase: number, pos: Types.Position, wState: number)
	bufCopy(accStack, dstBase, WEIGHTS_BUF, FT_BIAS_OFFSET, ROW_BYTES)
	local wBase = STATE_BASE_OFF[wState + 1]
	local wFlip = W_STATE_FLIP[wState + 1]
	local boardBuf = pos.boardBuf
	local wPieces = pos.wPieces
	for i = 1, pos.wCount do
		local sq = wPieces[i]
		addFeatureSingle(accStack, dstBase, featureRowWhite(readi8(boardBuf, sq), sq, wBase, wFlip))
	end
	local bPieces = pos.bPieces
	for i = 1, pos.bCount do
		local sq = bPieces[i]
		addFeatureSingle(accStack, dstBase, featureRowWhite(readi8(boardBuf, sq), sq, wBase, wFlip))
	end
end

local function refreshPerspectiveBlack(accStack: buffer, dstBase: number, pos: Types.Position, bState: number)
	bufCopy(accStack, dstBase, WEIGHTS_BUF, FT_BIAS_OFFSET, ROW_BYTES)
	local bBase = STATE_BASE_OFF[bState + 1]
	local bFlip = B_STATE_FLIP[bState + 1]
	local boardBuf = pos.boardBuf
	local wPieces = pos.wPieces
	for i = 1, pos.wCount do
		local sq = wPieces[i]
		addFeatureSingle(accStack, dstBase, featureRowBlack(readi8(boardBuf, sq), sq, bBase, bFlip))
	end
	local bPieces = pos.bPieces
	for i = 1, pos.bCount do
		local sq = bPieces[i]
		addFeatureSingle(accStack, dstBase, featureRowBlack(readi8(boardBuf, sq), sq, bBase, bFlip))
	end
end

function NNUE.new(): EvalInterface.Evaluator
	local accStack = buffer.create(MAX_ACC_PLY * ACC_STRIDE)
	local wStateStack = buffer.create(MAX_ACC_PLY)
	local bStateStack = buffer.create(MAX_ACC_PLY)
	local accPly = 0
	local enemyPawnF = table.create(8, 0)
	local enemyPawnR = table.create(8, 0)

	local function evaluateRawImpl(pos: Types.Position): number
		local plyBase = accPly * ACC_STRIDE
		local isWhite = (pos.turn == "White")
		local usBase = if isWhite then plyBase else (plyBase + ROW_BYTES)
		local themBase = if isWhite then (plyBase + ROW_BYTES) else plyBase

		local nPieces = pos.wCount + pos.bCount
		local bucket = clamp(floor((nPieces - 2) / 4), 0, N_BUCKETS - 1)
		local wUsBase = OUT_WEIGHT_OFFSET + bucket * 1024
		local wThemBase = wUsBase + ROW_BYTES

		local total = 0
		for off = 0, 496, 16 do
			local u = usBase + off
			local wu = wUsBase + off
			local t = themBase + off
			local wt = wThemBase + off

			local vu0 = readi16(accStack, u)
			if vu0 > 0 then
				if vu0 > QA then vu0 = QA end
				total += vu0 * vu0 * readi16(WEIGHTS_BUF, wu)
			end
			local vu1 = readi16(accStack, u + 2)
			if vu1 > 0 then
				if vu1 > QA then vu1 = QA end
				total += vu1 * vu1 * readi16(WEIGHTS_BUF, wu + 2)
			end
			local vu2 = readi16(accStack, u + 4)
			if vu2 > 0 then
				if vu2 > QA then vu2 = QA end
				total += vu2 * vu2 * readi16(WEIGHTS_BUF, wu + 4)
			end
			local vu3 = readi16(accStack, u + 6)
			if vu3 > 0 then
				if vu3 > QA then vu3 = QA end
				total += vu3 * vu3 * readi16(WEIGHTS_BUF, wu + 6)
			end
			local vu4 = readi16(accStack, u + 8)
			if vu4 > 0 then
				if vu4 > QA then vu4 = QA end
				total += vu4 * vu4 * readi16(WEIGHTS_BUF, wu + 8)
			end
			local vu5 = readi16(accStack, u + 10)
			if vu5 > 0 then
				if vu5 > QA then vu5 = QA end
				total += vu5 * vu5 * readi16(WEIGHTS_BUF, wu + 10)
			end
			local vu6 = readi16(accStack, u + 12)
			if vu6 > 0 then
				if vu6 > QA then vu6 = QA end
				total += vu6 * vu6 * readi16(WEIGHTS_BUF, wu + 12)
			end
			local vu7 = readi16(accStack, u + 14)
			if vu7 > 0 then
				if vu7 > QA then vu7 = QA end
				total += vu7 * vu7 * readi16(WEIGHTS_BUF, wu + 14)
			end

			local vt0 = readi16(accStack, t)
			if vt0 > 0 then
				if vt0 > QA then vt0 = QA end
				total += vt0 * vt0 * readi16(WEIGHTS_BUF, wt)
			end
			local vt1 = readi16(accStack, t + 2)
			if vt1 > 0 then
				if vt1 > QA then vt1 = QA end
				total += vt1 * vt1 * readi16(WEIGHTS_BUF, wt + 2)
			end
			local vt2 = readi16(accStack, t + 4)
			if vt2 > 0 then
				if vt2 > QA then vt2 = QA end
				total += vt2 * vt2 * readi16(WEIGHTS_BUF, wt + 4)
			end
			local vt3 = readi16(accStack, t + 6)
			if vt3 > 0 then
				if vt3 > QA then vt3 = QA end
				total += vt3 * vt3 * readi16(WEIGHTS_BUF, wt + 6)
			end
			local vt4 = readi16(accStack, t + 8)
			if vt4 > 0 then
				if vt4 > QA then vt4 = QA end
				total += vt4 * vt4 * readi16(WEIGHTS_BUF, wt + 8)
			end
			local vt5 = readi16(accStack, t + 10)
			if vt5 > 0 then
				if vt5 > QA then vt5 = QA end
				total += vt5 * vt5 * readi16(WEIGHTS_BUF, wt + 10)
			end
			local vt6 = readi16(accStack, t + 12)
			if vt6 > 0 then
				if vt6 > QA then vt6 = QA end
				total += vt6 * vt6 * readi16(WEIGHTS_BUF, wt + 12)
			end
			local vt7 = readi16(accStack, t + 14)
			if vt7 > 0 then
				if vt7 > QA then vt7 = QA end
				total += vt7 * vt7 * readi16(WEIGHTS_BUF, wt + 14)
			end
		end

		local outBias = readi16(WEIGHTS_BUF, OUT_BIAS_OFFSET + bucket * 2)
		local output = (floor(total / QA) + outBias) * SCALE
		return floor(output / QAB)
	end

	local evaluator: EvalInterface.Evaluator = {
		name = "NNUE",
		ply = 0,

		reset = function(self: EvalInterface.Evaluator, pos: Types.Position)
			accPly = 0
			;(self :: any).ply = 0
			local wState = readu8(W_KING_STATE, pos.whiteKingSq)
			local bState = readu8(B_KING_STATE, pos.blackKingSq)
			writeu8(wStateStack, 0, wState)
			writeu8(bStateStack, 0, bState)
			refreshPerspectiveWhite(accStack, 0, pos, wState)
			refreshPerspectiveBlack(accStack, ROW_BYTES, pos, bState)
		end,

		onMakeMove = function(
			self: EvalInterface.Evaluator,
			pos: Types.Position,
			packedMove: number,
			undoStack: Types.FastUndoStack?,
			ply: number?
		)
			local prevPly = accPly
			local prevBase = prevPly * ACC_STRIDE
			local nextPly = prevPly + 1
			local nextBase = nextPly * ACC_STRIDE
			accPly = nextPly
			;(self :: any).ply = nextPly

			local prevWState = readu8(wStateStack, prevPly)
			local prevBState = readu8(bStateStack, prevPly)
			local newWState = readu8(W_KING_STATE, pos.whiteKingSq)
			local newBState = readu8(B_KING_STATE, pos.blackKingSq)
			writeu8(wStateStack, nextPly, newWState)
			writeu8(bStateStack, nextPly, newBState)

			local movedPiece = 0
			local capturedPiece = 0
			local capturedSq = 0

			if undoStack ~= nil and ply ~= nil then
				movedPiece = undoStack.movedPiece[ply]
				capturedPiece = undoStack.capturedPiece[ply]
				capturedSq = undoStack.capturedSq[ply]
			else
				local hist = pos.history
				local n = #hist
				if n > 0 then
					local u = hist[n]
					movedPiece = u.movedPiece
					capturedPiece = u.capturedPiece
					capturedSq = u.capturedSq
				else
					refreshPerspectiveWhite(accStack, nextBase, pos, newWState)
					refreshPerspectiveBlack(accStack, nextBase + ROW_BYTES, pos, newBState)
					return
				end
			end

			local from = band(packedMove, 63)
			local to = band(rshift(packedMove, 6), 63)
			local promo = band(rshift(packedMove, 12), 7)
			local flags = rshift(packedMove, 15)
			local isWhiteMover = movedPiece > 0
			local isCastleK = band(flags, FLAG_CASTLE_K) ~= 0
			local isCastleQ = band(flags, FLAG_CASTLE_Q) ~= 0

			-- 1. White perspective (refresh only if White King changed bucket/mirror)
			if newWState ~= prevWState then
				refreshPerspectiveWhite(accStack, nextBase, pos, newWState)
			else
				local wBase = STATE_BASE_OFF[newWState + 1]
				local wFlip = W_STATE_FLIP[newWState + 1]
				local subW1 = featureRowWhite(movedPiece, from, wBase, wFlip)
				if isCastleK then
					local rook = if isWhiteMover then 4 else -4
					local rookFrom = if isWhiteMover then 7 else 63
					local rookTo = if isWhiteMover then 5 else 61
					copySubSubAddAdd(
						accStack,
						nextBase,
						prevBase,
						subW1,
						featureRowWhite(rook, rookFrom, wBase, wFlip),
						featureRowWhite(movedPiece, to, wBase, wFlip),
						featureRowWhite(rook, rookTo, wBase, wFlip)
					)
				elseif isCastleQ then
					local rook = if isWhiteMover then 4 else -4
					local rookFrom = if isWhiteMover then 0 else 56
					local rookTo = if isWhiteMover then 3 else 59
					copySubSubAddAdd(
						accStack,
						nextBase,
						prevBase,
						subW1,
						featureRowWhite(rook, rookFrom, wBase, wFlip),
						featureRowWhite(movedPiece, to, wBase, wFlip),
						featureRowWhite(rook, rookTo, wBase, wFlip)
					)
				else
					local placedPiece = if band(flags, FLAG_PROMOTION) ~= 0
						then (if isWhiteMover then promo else -promo)
						else movedPiece
					local addW = featureRowWhite(placedPiece, to, wBase, wFlip)
					if capturedPiece ~= 0 then
						copySubSubAdd(
							accStack,
							nextBase,
							prevBase,
							subW1,
							featureRowWhite(capturedPiece, capturedSq, wBase, wFlip),
							addW
						)
					else
						copySubAdd(accStack, nextBase, prevBase, subW1, addW)
					end
				end
			end

			-- 2. Black perspective (refresh only if Black King changed bucket/mirror)
			local nextBBase = nextBase + ROW_BYTES
			if newBState ~= prevBState then
				refreshPerspectiveBlack(accStack, nextBBase, pos, newBState)
			else
				local prevBBase = prevBase + ROW_BYTES
				local bBase = STATE_BASE_OFF[newBState + 1]
				local bFlip = B_STATE_FLIP[newBState + 1]
				local subB1 = featureRowBlack(movedPiece, from, bBase, bFlip)
				if isCastleK then
					local rook = if isWhiteMover then 4 else -4
					local rookFrom = if isWhiteMover then 7 else 63
					local rookTo = if isWhiteMover then 5 else 61
					copySubSubAddAdd(
						accStack,
						nextBBase,
						prevBBase,
						subB1,
						featureRowBlack(rook, rookFrom, bBase, bFlip),
						featureRowBlack(movedPiece, to, bBase, bFlip),
						featureRowBlack(rook, rookTo, bBase, bFlip)
					)
				elseif isCastleQ then
					local rook = if isWhiteMover then 4 else -4
					local rookFrom = if isWhiteMover then 0 else 56
					local rookTo = if isWhiteMover then 3 else 59
					copySubSubAddAdd(
						accStack,
						nextBBase,
						prevBBase,
						subB1,
						featureRowBlack(rook, rookFrom, bBase, bFlip),
						featureRowBlack(movedPiece, to, bBase, bFlip),
						featureRowBlack(rook, rookTo, bBase, bFlip)
					)
				else
					local placedPiece = if band(flags, FLAG_PROMOTION) ~= 0
						then (if isWhiteMover then promo else -promo)
						else movedPiece
					local addB = featureRowBlack(placedPiece, to, bBase, bFlip)
					if capturedPiece ~= 0 then
						copySubSubAdd(
							accStack,
							nextBBase,
							prevBBase,
							subB1,
							featureRowBlack(capturedPiece, capturedSq, bBase, bFlip),
							addB
						)
					else
						copySubAdd(accStack, nextBBase, prevBBase, subB1, addB)
					end
				end
			end
		end,

		onUnmakeMove = function(self: EvalInterface.Evaluator, _pos: Types.Position, _packedMove: number)
			accPly -= 1
			;(self :: any).ply = accPly
		end,

		evaluateRaw = function(_self: EvalInterface.Evaluator, pos: Types.Position): number
			return evaluateRawImpl(pos)
		end,

		evaluate = function(_self: EvalInterface.Evaluator, pos: Types.Position): number
			local wCount = pos.wCount
			local bCount = pos.bCount
			local totalPieces = wCount + bCount

			-- 1. KPK Bitbase O(1)
			if totalPieces == 3 then
				local kpk = KPKBitbase.probe(pos)
				if kpk ~= nil then
					return kpk
				end
			end

			local score = evaluateRawImpl(pos)

			-- 2. Winning Endgame Mop-Up + Pawn Push Bonus (early-exit when balanced or > 12 pieces)
			if abs(score) >= 250 and totalPieces <= 12 then
				local turnIsWhite = (pos.turn == "White")
				local winIsWhite = if score > 0 then turnIsWhite else not turnIsWhite
				local winSign = if score > 0 then 1 else -1
				local boardBuf = pos.boardBuf

				local winPieces = if winIsWhite then pos.wPieces else pos.bPieces
				local winCount = if winIsWhite then wCount else bCount
				local losePieces = if winIsWhite then pos.bPieces else pos.wPieces
				local loseCount = if winIsWhite then bCount else wCount

				local wK = if winIsWhite then pos.whiteKingSq else pos.blackKingSq
				local lK = if winIsWhite then pos.blackKingSq else pos.whiteKingSq
				local cmd = readu8(CENTER_DIST, lK)
				local kingDist = abs(band(wK, 7) - band(lK, 7)) + abs(rshift(wK, 3) - rshift(lK, 3))

				local loseNonPawnCount = 0
				local enemyPawnN = 0
				local losePawnCode = if winIsWhite then -1 else 1
				local loseKingCode = if winIsWhite then -6 else 6
				for i = 1, loseCount do
					local sq = losePieces[i]
					local p = readi8(boardBuf, sq)
					if p == losePawnCode then
						if enemyPawnN < 8 then
							enemyPawnN += 1
							enemyPawnF[enemyPawnN] = band(sq, 7)
							enemyPawnR[enemyPawnN] = rshift(sq, 3)
						end
					elseif p ~= loseKingCode then
						loseNonPawnCount += 1
					end
				end

				-- Mop-Up: Case 1 = Lone King, Case 2 = King + Pawns only (<= 10 total pieces, >= 350 cp)
				if loseCount == 1 then
					score += winSign * (cmd * 16 + (14 - kingDist) * 7)
				elseif loseNonPawnCount == 0 and loseCount > 1 and totalPieces <= 10 and abs(score) >= 350 then
					score += winSign * (cmd * 6 + (14 - kingDist) * 3)
				end

				-- Pawn Push & Passed Pawn Bonus for winning side
				local winPawnCode = if winIsWhite then 1 else -1
				local pawnBonus = 0
				for i = 1, winCount do
					local sq = winPieces[i]
					if readi8(boardBuf, sq) == winPawnCode then
						local f = band(sq, 7)
						local r = rshift(sq, 3)
						local relRank = if winIsWhite then r else (7 - r)
						if relRank >= 1 and relRank <= 6 then
							local isPassed = true
							for j = 1, enemyPawnN do
								if abs(enemyPawnF[j] - f) <= 1 then
									if winIsWhite then
										if enemyPawnR[j] > r then
											isPassed = false
											break
										end
									else
										if enemyPawnR[j] < r then
											isPassed = false
											break
										end
									end
								end
							end
							pawnBonus += ADV_PAWN_BONUS[relRank]
							if isPassed then
								pawnBonus += PASSED_PAWN_BONUS[relRank]
							end
						end
					end
				end
				if pawnBonus > 220 then
					pawnBonus = 220
				end
				score += winSign * pawnBonus
			end

			-- 3. 50-Move Rule Scaling (hmc >= 40 only)
			local hmc = pos.halfmove
			if hmc >= 40 then
				local clampedHmc = if hmc > 100 then 100 else hmc
				score = floor(score * (140 - clampedHmc) / 100)
			end

			return clamp(score, -28900, 28900)
		end,
	}

	return evaluator
end

return NNUE
