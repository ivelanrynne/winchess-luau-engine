--!native
--!optimize 2
--!strict
-- Step 3.2 PeSTO (Rofchade) Tapered Evaluation + Strategic Terms + Endgame Mop-up
-- Zero-Allocation, pre-computed O(1) flat lookup tables, 100% compatible with Eval Bar & Negamax.

local Types = require("./Types")

local Eval = {}

local band = bit32.band
local floor = math.floor
local abs = math.abs

local PAWN = Types.PAWN
local KNIGHT = Types.KNIGHT
local BISHOP = Types.BISHOP
local ROOK = Types.ROOK
local QUEEN = Types.QUEEN
local KING = Types.KING

local WP = Types.WP
local WB = Types.WB
local WR = Types.WR
local BP = Types.BP
local BB = Types.BB
local BR = Types.BR

-- Standard centipawn & point tables kept for MVV-LVA ordering and "+3" UI badges
local PIECE_CP = {
	[PAWN] = 100,
	[KNIGHT] = 320,
	[BISHOP] = 330,
	[ROOK] = 500,
	[QUEEN] = 900,
	[KING] = 0,
}

local PIECE_POINTS = {
	[PAWN] = 1,
	[KNIGHT] = 3,
	[BISHOP] = 3,
	[ROOK] = 5,
	[QUEEN] = 9,
	[KING] = 0,
}

Eval.PIECE_CP = PIECE_CP
Eval.PIECE_POINTS = PIECE_POINTS

-- ============================================================================
-- PeSTO (Rofchade) Piece Values & 12 Piece-Square Tables (Rank 8 -> Rank 1)
-- ============================================================================

local MG_VALUE = {
	[PAWN] = 82,
	[KNIGHT] = 337,
	[BISHOP] = 365,
	[ROOK] = 477,
	[QUEEN] = 1025,
	[KING] = 0,
}

local EG_VALUE = {
	[PAWN] = 94,
	[KNIGHT] = 281,
	[BISHOP] = 297,
	[ROOK] = 512,
	[QUEEN] = 936,
	[KING] = 0,
}

local MG_PAWN_PST = {
	  0,   0,   0,   0,   0,   0,   0,   0,
	 98, 134,  61,  95,  68, 126,  34, -11,
	 -6,   7,  26,  31,  65,  56,  25, -20,
	-14,  13,   6,  21,  23,  12,  17, -23,
	-27,  -2,  -5,  12,  17,   6,  10, -25,
	-26,  -4,  -4, -10,   3,   3,  33, -12,
	-35,  -1, -20, -23, -15,  24,  38, -22,
	  0,   0,   0,   0,   0,   0,   0,   0,
}

local EG_PAWN_PST = {
	  0,   0,   0,   0,   0,   0,   0,   0,
	178, 173, 158, 134, 147, 132, 165, 187,
	 94, 100,  85,  67,  56,  53,  82,  84,
	 32,  24,  13,   5,  -2,   4,  17,  17,
	 13,   9,  -3,  -7,  -7,  -8,   3,  -1,
	  4,   7,  -6,   1,   0,  -5,  -1,  -8,
	 13,   8,   8,  10,  13,   0,   2,  -7,
	  0,   0,   0,   0,   0,   0,   0,   0,
}

local MG_KNIGHT_PST = {
	-167, -89, -34, -49,  61, -97, -15, -107,
	 -73, -41,  72,  36,  23,  62,   7,  -17,
	 -47,  60,  37,  65,  84, 129,  73,   44,
	  -9,  17,  19,  53,  37,  69,  18,   22,
	 -13,   4,  16,  13,  28,  19,  21,   -8,
	 -23,  -9,  12,  10,  19,  17,  25,  -16,
	 -29, -53, -12,  -3,  -1,  18, -14,  -19,
	-105, -21, -58, -33, -17, -28, -19,  -23,
}

local EG_KNIGHT_PST = {
	-58, -38, -13, -28, -31, -27, -63, -99,
	-25,  -8, -25,  -2,  -9, -25, -24, -52,
	-24, -20,  10,   9,  -1,  -9, -19, -41,
	-17,   3,  22,  22,  22,  11,   8, -18,
	-18,  -6,  16,  25,  16,  17,   4, -18,
	-23,  -3,  -1,  15,  10,  -3, -20, -22,
	-42, -20, -10,  -5,  -2, -20, -23, -44,
	-29, -51, -23, -15, -22, -18, -50, -64,
}

local MG_BISHOP_PST = {
	-29,   4, -82, -37, -25, -42,   7,  -8,
	-26,  16, -18, -13,  30,  59,  18, -47,
	-16,  37,  43,  40,  35,  50,  37,  -2,
	 -4,   5,  19,  50,  37,  37,   7,  -2,
	 -6,  13,  13,  26,  34,  12,  10,   4,
	  0,  15,  15,  15,  14,  27,  18,  10,
	  4,  15,  16,   0,   7,  21,  33,   1,
	-33,  -3, -14, -21, -13, -12, -39, -21,
}

local EG_BISHOP_PST = {
	-14, -21, -11,  -8,  -7,  -9, -17, -24,
	 -8,  -4,   7, -12,  -3, -13,  -4, -14,
	  2,  -8,   0,  -1,  -2,   6,   0,   4,
	 -3,   9,  12,   9,  14,  10,   3,   2,
	 -6,   3,  13,  19,   7,  10,  -3,  -9,
	-12,  -3,   8,  10,  13,   3,  -7, -15,
	-14, -18,  -7,  -1,   4,  -9, -15, -27,
	-23,  -9, -23,  -5,  -9, -16,  -5, -17,
}

local MG_ROOK_PST = {
	 32,  42,  32,  51,  63,   9,  31,  43,
	 27,  32,  58,  62,  80,  67,  26,  44,
	 -5,  19,  26,  36,  17,  45,  61,  16,
	-24, -11,   7,  26,  24,  35,  -8, -20,
	-36, -26, -12,  -1,   9,  -7,   6, -23,
	-45, -25, -16, -17,   3,   0,  -5, -33,
	-44, -16, -20,  -9,  -1,  11,  -6, -71,
	-19, -13,   1,  17,  16,   7, -37, -26,
}

local EG_ROOK_PST = {
	 13,  10,  18,  15,  12,  12,   8,   5,
	 11,  13,  13,  11,  -3,   3,   8,   3,
	  7,   7,   7,   5,   4,  -3,  -5,  -3,
	  4,   3,  13,   1,   2,   1,  -1,   2,
	  3,   5,   8,   4,  -5,  -6,  -8, -11,
	 -4,   0,  -5,  -1,  -7, -12,  -8, -16,
	 -6,  -6,   0,   2,  -9,  -9, -11,  -3,
	 -9,   2,   3,  -1,  -5, -13,   4, -20,
}

local MG_QUEEN_PST = {
	-28,   0,  29,  12,  59,  44,  43,  45,
	-24, -39,  -5,   1, -16,  57,  28,  54,
	-13, -17,   7,   8,  29,  56,  47,  57,
	-27, -27, -16, -16,  -1,  17,  -2,   1,
	 -9, -26,  -9, -10,  -2,  -4,   3,  -3,
	-14,   2, -11,  -2,  -5,   2,  14,   5,
	-35,  -8,  11,   2,   8,  15,  -3,   1,
	 -1, -18,  -9,  10, -15, -25, -31, -50,
}

local EG_QUEEN_PST = {
	 -9,  22,  22,  27,  27,  19,  10,  20,
	-17,  20,  32,  41,  58,  25,  30,   0,
	-20,   6,   9,  49,  47,  35,  19,   9,
	  3,  22,  24,  45,  57,  40,  57,  36,
	-18,  28,  19,  47,  31,  34,  39,  23,
	-16, -27,  15,   6,   9,  17,  10,   5,
	-22, -23, -30, -16, -16, -23, -36, -32,
	-33, -28, -22, -43,  -5, -32, -20, -41,
}

local MG_KING_PST = {
	-65,  23,  16, -15, -56, -34,   2,  13,
	 29,  -1, -20,  -7,  -8,  -4, -38, -29,
	 -9,  24,   2, -16, -20,   6,  22, -22,
	-17, -20, -12, -27, -30, -25, -14, -36,
	-49,  -1, -27, -39, -46, -44, -33, -51,
	-14, -14, -22, -46, -44, -30, -15, -27,
	  1,   7,  -8, -64, -43, -16,   9,   8,
	-15,  36,  12, -54,   8, -28,  24,  14,
}

local EG_KING_PST = {
	-74, -35, -18, -18, -11,  15,   4, -17,
	-12,  17,  14,  17,  17,  38,  23,  11,
	 10,  17,  23,  15,  20,  45,  44,  13,
	 -8,  22,  24,  27,  26,  33,  26,   3,
	-18,  -4,  21,  24,  27,  23,   9, -11,
	-19,  -3,  11,  21,  23,  16,   7,  -9,
	-27, -11,   4,  13,  14,   4,  -5, -17,
	-53, -34, -21, -11, -28, -14, -24, -43,
}

local MG_PST_BY_TYPE: { { number } } = {
	[PAWN] = MG_PAWN_PST,
	[KNIGHT] = MG_KNIGHT_PST,
	[BISHOP] = MG_BISHOP_PST,
	[ROOK] = MG_ROOK_PST,
	[QUEEN] = MG_QUEEN_PST,
	[KING] = MG_KING_PST,
}

local EG_PST_BY_TYPE: { { number } } = {
	[PAWN] = EG_PAWN_PST,
	[KNIGHT] = EG_KNIGHT_PST,
	[BISHOP] = EG_BISHOP_PST,
	[ROOK] = EG_ROOK_PST,
	[QUEEN] = EG_QUEEN_PST,
	[KING] = EG_KING_PST,
}

-- ============================================================================
-- Pre-computed Flat Lookup Tables (O(1) at runtime, signed for White(+) / Black(-))
-- Board coordinate system: sq = rank * 8 + file (0..63), boardIdx = sq + 1 (1..64)
--   a1 = 0 (rank 0, file 0), h8 = 63 (rank 7, file 7)
-- PeSTO table order: rank 8 (1..8) down to rank 1 (57..64)
--   White piece at (file, rank) -> pestoIdx = (7 - rank) * 8 + file + 1
--   Black piece at (file, rank) -> pestoIdx = rank * 8 + file + 1
-- ============================================================================

local MG_FLAT: { number } = table.create(15 * 64, 0)
local EG_FLAT: { number } = table.create(15 * 64, 0)
local PHASE_WEIGHT: { number } = table.create(15, 0)

local TYPE_PHASE = {
	[PAWN] = 0,
	[KNIGHT] = 1,
	[BISHOP] = 1,
	[ROOK] = 2,
	[QUEEN] = 4,
	[KING] = 0,
}

for pt = 1, 6 do
	local mgVal = MG_VALUE[pt]
	local egVal = EG_VALUE[pt]
	local mgPst = MG_PST_BY_TYPE[pt]
	local egPst = EG_PST_BY_TYPE[pt]
	local wp = pt
	local bp = 6 + pt

	PHASE_WEIGHT[wp] = TYPE_PHASE[pt]
	PHASE_WEIGHT[bp] = TYPE_PHASE[pt]

	local wBase = wp * 64
	local bBase = bp * 64

	for sq = 0, 63 do
		local file = sq % 8
		local rank = floor(sq / 8)
		local boardIdx = sq + 1

		local pestoW = (7 - rank) * 8 + file + 1
		local pestoB = rank * 8 + file + 1

		MG_FLAT[wBase + boardIdx] = mgVal + mgPst[pestoW]
		EG_FLAT[wBase + boardIdx] = egVal + egPst[pestoW]

		MG_FLAT[bBase + boardIdx] = -(mgVal + mgPst[pestoB])
		EG_FLAT[bBase + boardIdx] = -(egVal + egPst[pestoB])
	end
end

-- Passed pawn bonus by relative advancement rank (0..7, indexed +1 -> 1..8)
-- White uses (rank + 1); Black uses (8 - rank)
local PASSED_MG = { 0, 5, 10, 20, 35, 60, 100, 0 }
local PASSED_EG = { 0, 10, 20, 40, 70, 120, 200, 0 }

-- Strategic constants
local BISHOP_PAIR_MG = 30
local BISHOP_PAIR_EG = 50
local DOUBLED_PAWN_PENALTY = 12
local ROOK_OPEN_FILE_BONUS = 20
local ROOK_SEMI_OPEN_FILE_BONUS = 10

-- Pre-computed Manhattan distance from the 4 center squares (d4/d5/e4/e5): 0..6
local CENTER_MANHATTAN_DIST: { number } = table.create(64, 0)
for sq = 0, 63 do
	local f = sq % 8
	local r = floor(sq / 8)
	local df = if f < 3 then (3 - f) elseif f > 4 then (f - 4) else 0
	local dr = if r < 3 then (3 - r) elseif r > 4 then (r - 4) else 0
	CENTER_MANHATTAN_DIST[sq + 1] = df + dr
end

-- ============================================================================
-- Pre-allocated Zero-Allocation Scratch Buffers (per-VM / per-Actor isolated)
-- ============================================================================

local wPawnCount: { number } = table.create(8, 0)
local bPawnCount: { number } = table.create(8, 0)
local wPawnMinRank: { number } = table.create(8, 8)
local bPawnMaxRank: { number } = table.create(8, -1)

local wPawnSq: { number } = table.create(64, 0)
local bPawnSq: { number } = table.create(64, 0)
local wRookFile: { number } = table.create(64, 0)
local bRookFile: { number } = table.create(64, 0)

-- Full PeSTO Tapered + Strategic + Mop-up evaluation from White's perspective (+White ahead, -Black ahead)
function Eval.EvaluateWhiteCP(pos: Types.Position): number
	local board = pos.board
	local mgScore = 0
	local egScore = 0
	local phase = 0

	local wBishops = 0
	local bBishops = 0
	local wPawnN = 0
	local bPawnN = 0
	local wRookN = 0
	local bRookN = 0

	-- Reset 8-file scratch arrays (zero heap allocations)
	for f = 1, 8 do
		wPawnCount[f] = 0
		bPawnCount[f] = 0
		wPawnMinRank[f] = 8
		bPawnMaxRank[f] = -1
	end

	-- Single 64-square scan: accumulate PeSTO MG/EG, game phase, pawn/rook/bishop features
	local boardBuf = pos.boardBuf
	for sq = 0, 63 do
		local p = buffer.readi8(boardBuf, sq)
		if p ~= 0 then
			local idx12 = if p > 0 then p else (6 - p)
			local off = idx12 * 64 + sq + 1
			mgScore += MG_FLAT[off]
			egScore += EG_FLAT[off]
			phase += PHASE_WEIGHT[idx12]

			if p == WP then
				local fIdx = (sq % 8) + 1
				local r = floor(sq / 8)
				wPawnCount[fIdx] += 1
				if r < wPawnMinRank[fIdx] then
					wPawnMinRank[fIdx] = r
				end
				wPawnN += 1
				wPawnSq[wPawnN] = sq
			elseif p == BP then
				local fIdx = (sq % 8) + 1
				local r = floor(sq / 8)
				bPawnCount[fIdx] += 1
				if r > bPawnMaxRank[fIdx] then
					bPawnMaxRank[fIdx] = r
				end
				bPawnN += 1
				bPawnSq[bPawnN] = sq
			elseif p == WB then
				wBishops += 1
			elseif p == BB then
				bBishops += 1
			elseif p == WR then
				wRookN += 1
				wRookFile[wRookN] = (sq % 8) + 1
			elseif p == BR then
				bRookN += 1
				bRookFile[bRookN] = (sq % 8) + 1
			end
		end
	end

	-- 1. Bishop Pair (+30 MG / +50 EG)
	if wBishops >= 2 then
		mgScore += BISHOP_PAIR_MG
		egScore += BISHOP_PAIR_EG
	end
	if bBishops >= 2 then
		mgScore -= BISHOP_PAIR_MG
		egScore -= BISHOP_PAIR_EG
	end

	-- 2. Doubled Pawns (-12 per extra pawn on the same file)
	for f = 1, 8 do
		local wc = wPawnCount[f]
		if wc > 1 then
			local pen = (wc - 1) * DOUBLED_PAWN_PENALTY
			mgScore -= pen
			egScore -= pen
		end
		local bc = bPawnCount[f]
		if bc > 1 then
			local pen = (bc - 1) * DOUBLED_PAWN_PENALTY
			mgScore += pen
			egScore += pen
		end
	end

	-- 3. Passed Pawns (no enemy pawn ahead on same or adjacent files)
	for k = 1, wPawnN do
		local sq = wPawnSq[k]
		local fIdx = (sq % 8) + 1
		local r = floor(sq / 8)
		local isPassed = bPawnMaxRank[fIdx] <= r
		if isPassed and fIdx > 1 and bPawnMaxRank[fIdx - 1] > r then
			isPassed = false
		end
		if isPassed and fIdx < 8 and bPawnMaxRank[fIdx + 1] > r then
			isPassed = false
		end
		if isPassed then
			mgScore += PASSED_MG[r + 1]
			egScore += PASSED_EG[r + 1]
		end
	end

	for k = 1, bPawnN do
		local sq = bPawnSq[k]
		local fIdx = (sq % 8) + 1
		local r = floor(sq / 8)
		local isPassed = wPawnMinRank[fIdx] >= r
		if isPassed and fIdx > 1 and wPawnMinRank[fIdx - 1] < r then
			isPassed = false
		end
		if isPassed and fIdx < 8 and wPawnMinRank[fIdx + 1] < r then
			isPassed = false
		end
		if isPassed then
			local relIdx = 8 - r -- Black rank 6 -> 2, rank 1 -> 7
			mgScore -= PASSED_MG[relIdx]
			egScore -= PASSED_EG[relIdx]
		end
	end

	-- 4. Rook on Open (+20) / Semi-Open (+10) File
	for k = 1, wRookN do
		local fIdx = wRookFile[k]
		if wPawnCount[fIdx] == 0 then
			local bonus = if bPawnCount[fIdx] == 0 then ROOK_OPEN_FILE_BONUS else ROOK_SEMI_OPEN_FILE_BONUS
			mgScore += bonus
			egScore += bonus
		end
	end

	for k = 1, bRookN do
		local fIdx = bRookFile[k]
		if bPawnCount[fIdx] == 0 then
			local bonus = if wPawnCount[fIdx] == 0 then ROOK_OPEN_FILE_BONUS else ROOK_SEMI_OPEN_FILE_BONUS
			mgScore -= bonus
			egScore -= bonus
		end
	end

	-- Tapered interpolation between Middlegame (mgPhase = 24) and Endgame (egPhase = 24)
	-- Truncate toward zero so White/Black mirrored positions are 100% anti-symmetric to 1 cp
	local mgPhase = if phase > 24 then 24 else phase
	local egPhase = 24 - mgPhase
	local blended = mgScore * mgPhase + egScore * egPhase
	local score = if blended >= 0 then (blended // 24) else -((-blended) // 24)

	-- 5. Endgame Mop-up Evaluation (drive losing king to corner & bring winning king close)
	if mgPhase <= 6 then
		if score >= 250 then
			local wK = pos.whiteKingSq
			local bK = pos.blackKingSq
			local cmd = CENTER_MANHATTAN_DIST[bK + 1]
			local kingDist = abs((wK % 8) - (bK % 8)) + abs(floor(wK / 8) - floor(bK / 8))
			score += cmd * 10 + (14 - kingDist) * 4
		elseif score <= -250 then
			local wK = pos.whiteKingSq
			local bK = pos.blackKingSq
			local cmd = CENTER_MANHATTAN_DIST[wK + 1]
			local kingDist = abs((wK % 8) - (bK % 8)) + abs(floor(wK / 8) - floor(bK / 8))
			score -= cmd * 10 + (14 - kingDist) * 4
		end
	end

	return score
end

-- Negamax-compatible evaluation from side-to-move's perspective (+side-to-move ahead)
function Eval.Evaluate(pos: Types.Position): number
	local whiteCp = Eval.EvaluateWhiteCP(pos)
	return if pos.turn == "White" then whiteCp else -whiteCp
end

-- Public Eval Bar & Hint compatibility entrypoint (White's perspective in centipawns)
function Eval.EvaluateMaterialCP(pos: Types.Position): number
	return Eval.EvaluateWhiteCP(pos)
end

-- Smooth logistic mapping to [0.04, 0.96] for Eval Bar White fill fraction (0.5 = equal)
function Eval.EvalBarFraction(cp: number): number
	local frac = 1 / (1 + math.exp(-cp / 400))
	return math.clamp(frac, 0.04, 0.96)
end

-- Returns standard point difference (White - Black) for "+3" UI badges
function Eval.MaterialPointDiff(pos: Types.Position): number
	local diff = 0
	local boardBuf = pos.boardBuf
	for sq = 0, 63 do
		local p = buffer.readi8(boardBuf, sq)
		if p ~= 0 then
			local pt = if p < 0 then -p else p
			local v = PIECE_POINTS[pt] or 0
			if p > 0 then
				diff += v
			else
				diff -= v
			end
		end
	end
	return diff
end

return Eval
