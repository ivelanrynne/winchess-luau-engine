--!native
--!optimize 2
--!strict
-- Pure Luau Hand-Crafted Evaluation (HCE) implementing EvalInterface
-- Base: Tapered PeSTO (MG/EG) + 6 Strategic Terms:
--   1. Endgame Mop-up (CMD + King Proximity)
--   2. Passed Pawns
--   3. Doubled & Isolated Pawns
--   4. Bishop Pair
--   5. Rook on Open / Semi-Open File
--   6. King Pawn Shield (MG)
-- Zero heap allocations inside evaluate().

local Types = require("../../Core/Types")
local EvalInterface = require("./EvalInterface")
local PeSTO = require("./PeSTO")

local HCE = {}

local band = bit32.band
local rshift = bit32.rshift
local floor = math.floor
local abs = math.abs
local max = math.max
local min = math.min
local readi8 = buffer.readi8

local PAWN = Types.PAWN
local BISHOP = Types.BISHOP
local ROOK = Types.ROOK

local MG_FLAT = PeSTO.MG_FLAT
local EG_FLAT = PeSTO.EG_FLAT
local PHASE_WEIGHT = PeSTO.PHASE_WEIGHT

-- Center Manhattan Distance for each square (0..63, indexed sq + 1)
-- 0 on d4/d5/e4/e5, 6 on corners a1/h1/a8/h8
local CMD: { number } = table.create(64, 0)
for sq = 0, 63 do
	local f = sq % 8
	local r = floor(sq / 8)
	local df = math.max(3 - f, f - 4)
	local dr = math.max(3 - r, r - 4)
	CMD[sq + 1] = df + dr
end

-- Strategic constants
local PASSED_MG = { 0, 5, 10, 20, 35, 60, 100, 0 }
local PASSED_EG = { 0, 10, 20, 45, 80, 135, 220, 0 }

local DOUBLED_MG = -12
local DOUBLED_EG = -18
local ISOLATED_MG = -10
local ISOLATED_EG = -12

local BISHOP_PAIR_MG = 28
local BISHOP_PAIR_EG = 45

local ROOK_OPEN_MG = 18
local ROOK_OPEN_EG = 10
local ROOK_SEMI_MG = 10
local ROOK_SEMI_EG = 5

local SHIELD_CLOSE_MG = 12
local SHIELD_FAR_MG = 6
local SHIELD_MISSING_MG = -14

local MAT_CP = { 100, 320, 330, 500, 900, 0 }

-- Pre-allocated scratch arrays (zero allocation per evaluate call)
local wPawnCount = table.create(8, 0)
local bPawnCount = table.create(8, 0)
local wMinRank = table.create(8, 8)
local bMaxRank = table.create(8, -1)
local wPawnSq = table.create(16, 0)
local bPawnSq = table.create(16, 0)
local wRookFile = table.create(16, 0)
local bRookFile = table.create(16, 0)

function HCE.evaluateWhiteCP(pos: Types.Position): number
	local boardBuf = pos.boardBuf
	local mgScore = 0
	local egScore = 0
	local phase = 0
	local matDiff = 0

	for f = 1, 8 do
		wPawnCount[f] = 0
		bPawnCount[f] = 0
		wMinRank[f] = 8
		bMaxRank[f] = -1
	end

	local wBishops = 0
	local bBishops = 0
	local wPawnN = 0
	local bPawnN = 0
	local wRookN = 0
	local bRookN = 0

	-- 1. Scan living White pieces
	local wPieces = pos.wPieces
	for i = 1, pos.wCount do
		local sq = wPieces[i]
		local p = readi8(boardBuf, sq)
		local off = p * 64 + sq + 1
		mgScore += MG_FLAT[off]
		egScore += EG_FLAT[off]
		phase += PHASE_WEIGHT[p]
		matDiff += MAT_CP[p]

		if p == PAWN then
			local fIdx = band(sq, 7) + 1
			local r = rshift(sq, 3)
			wPawnCount[fIdx] += 1
			if r < wMinRank[fIdx] then
				wMinRank[fIdx] = r
			end
			wPawnN += 1
			wPawnSq[wPawnN] = sq
		elseif p == BISHOP then
			wBishops += 1
		elseif p == ROOK then
			wRookN += 1
			wRookFile[wRookN] = band(sq, 7) + 1
		end
	end

	-- 2. Scan living Black pieces
	local bPieces = pos.bPieces
	for i = 1, pos.bCount do
		local sq = bPieces[i]
		local p = readi8(boardBuf, sq)
		local pt = -p
		local idx12 = 6 + pt
		local off = idx12 * 64 + sq + 1
		mgScore += MG_FLAT[off]
		egScore += EG_FLAT[off]
		phase += PHASE_WEIGHT[idx12]
		matDiff -= MAT_CP[pt]

		if pt == PAWN then
			local fIdx = band(sq, 7) + 1
			local r = rshift(sq, 3)
			bPawnCount[fIdx] += 1
			if r > bMaxRank[fIdx] then
				bMaxRank[fIdx] = r
			end
			bPawnN += 1
			bPawnSq[bPawnN] = sq
		elseif pt == BISHOP then
			bBishops += 1
		elseif pt == ROOK then
			bRookN += 1
			bRookFile[bRookN] = band(sq, 7) + 1
		end
	end

	-- 3. Bishop Pair
	if wBishops >= 2 then
		mgScore += BISHOP_PAIR_MG
		egScore += BISHOP_PAIR_EG
	end
	if bBishops >= 2 then
		mgScore -= BISHOP_PAIR_MG
		egScore -= BISHOP_PAIR_EG
	end

	-- 4. Pawn Structure (Doubled & Isolated)
	for f = 1, 8 do
		local wc = wPawnCount[f]
		if wc > 0 then
			if wc > 1 then
				local extra = wc - 1
				mgScore += DOUBLED_MG * extra
				egScore += DOUBLED_EG * extra
			end
			local hasAdj = (f > 1 and wPawnCount[f - 1] > 0) or (f < 8 and wPawnCount[f + 1] > 0)
			if not hasAdj then
				mgScore += ISOLATED_MG * wc
				egScore += ISOLATED_EG * wc
			end
		end

		local bc = bPawnCount[f]
		if bc > 0 then
			if bc > 1 then
				local extra = bc - 1
				mgScore -= DOUBLED_MG * extra
				egScore -= DOUBLED_EG * extra
			end
			local hasAdj = (f > 1 and bPawnCount[f - 1] > 0) or (f < 8 and bPawnCount[f + 1] > 0)
			if not hasAdj then
				mgScore -= ISOLATED_MG * bc
				egScore -= ISOLATED_EG * bc
			end
		end
	end

	-- 5. Passed Pawns
	for k = 1, wPawnN do
		local sq = wPawnSq[k]
		local fIdx = band(sq, 7) + 1
		local r = rshift(sq, 3)
		local passed = bMaxRank[fIdx] <= r
		if passed and fIdx > 1 and bMaxRank[fIdx - 1] > r then
			passed = false
		end
		if passed and fIdx < 8 and bMaxRank[fIdx + 1] > r then
			passed = false
		end
		if passed then
			local adv = r + 1
			mgScore += PASSED_MG[adv]
			egScore += PASSED_EG[adv]
		end
	end

	for k = 1, bPawnN do
		local sq = bPawnSq[k]
		local fIdx = band(sq, 7) + 1
		local r = rshift(sq, 3)
		local passed = wMinRank[fIdx] >= r
		if passed and fIdx > 1 and wMinRank[fIdx - 1] < r then
			passed = false
		end
		if passed and fIdx < 8 and wMinRank[fIdx + 1] < r then
			passed = false
		end
		if passed then
			local adv = 8 - r
			mgScore -= PASSED_MG[adv]
			egScore -= PASSED_EG[adv]
		end
	end

	-- 6. Rook on Open / Semi-Open File
	for k = 1, wRookN do
		local fIdx = wRookFile[k]
		if wPawnCount[fIdx] == 0 then
			if bPawnCount[fIdx] == 0 then
				mgScore += ROOK_OPEN_MG
				egScore += ROOK_OPEN_EG
			else
				mgScore += ROOK_SEMI_MG
				egScore += ROOK_SEMI_EG
			end
		end
	end

	for k = 1, bRookN do
		local fIdx = bRookFile[k]
		if bPawnCount[fIdx] == 0 then
			if wPawnCount[fIdx] == 0 then
				mgScore -= ROOK_OPEN_MG
				egScore -= ROOK_OPEN_EG
			else
				mgScore -= ROOK_SEMI_MG
				egScore -= ROOK_SEMI_EG
			end
		end
	end

	-- 7. King Pawn Shield (MG)
	local wKSq = pos.whiteKingSq
	local wKf = band(wKSq, 7)
	local wKr = rshift(wKSq, 3)
	if wKr <= 1 and (wKf <= 2 or wKf >= 5) then
		local startF = math.max(0, wKf - 1)
		local endF = math.min(7, wKf + 1)
		for f = startF, endF do
			local r1 = readi8(boardBuf, (wKr + 1) * 8 + f)
			if r1 == PAWN then
				mgScore += SHIELD_CLOSE_MG
			else
				local r2 = if wKr + 2 <= 7 then readi8(boardBuf, (wKr + 2) * 8 + f) else 0
				if r2 == PAWN then
					mgScore += SHIELD_FAR_MG
				elseif wPawnCount[f + 1] == 0 then
					mgScore += SHIELD_MISSING_MG
				end
			end
		end
	end

	local bKSq = pos.blackKingSq
	local bKf = band(bKSq, 7)
	local bKr = rshift(bKSq, 3)
	if bKr >= 6 and (bKf <= 2 or bKf >= 5) then
		local startF = math.max(0, bKf - 1)
		local endF = math.min(7, bKf + 1)
		for f = startF, endF do
			local r1 = readi8(boardBuf, (bKr - 1) * 8 + f)
			if r1 == -PAWN then
				mgScore -= SHIELD_CLOSE_MG
			else
				local r2 = if bKr - 2 >= 0 then readi8(boardBuf, (bKr - 2) * 8 + f) else 0
				if r2 == -PAWN then
					mgScore -= SHIELD_FAR_MG
				elseif bPawnCount[f + 1] == 0 then
					mgScore -= SHIELD_MISSING_MG
				end
			end
		end
	end

	-- 8. Endgame Mop-up Evaluation
	if phase > 24 then
		phase = 24
	end
	local egWeight = 24 - phase
	if egWeight >= 14 and abs(matDiff) >= 200 then
		local kingDist = abs(wKf - bKf) + abs(wKr - bKr)
		if matDiff >= 200 then
			egScore += 12 * CMD[bKSq + 1] + 5 * (14 - kingDist)
		else
			egScore -= 12 * CMD[wKSq + 1] + 5 * (14 - kingDist)
		end
	end

	local raw = mgScore * phase + egScore * egWeight
	if raw >= 0 then
		return floor(raw / 24)
	else
		return -floor(-raw / 24)
	end
end

function HCE.new(): EvalInterface.Evaluator
	local evaluator: EvalInterface.Evaluator = {
		name = "HCE",
		reset = function(_self: EvalInterface.Evaluator, _pos: Types.Position) end,
		onMakeMove = function(_self: EvalInterface.Evaluator, _pos: Types.Position, _packedMove: number) end,
		onUnmakeMove = function(_self: EvalInterface.Evaluator, _pos: Types.Position, _packedMove: number) end,
		evaluate = function(_self: EvalInterface.Evaluator, pos: Types.Position): number
			local whiteCp = HCE.evaluateWhiteCP(pos)
			return if pos.turn == "White" then whiteCp else -whiteCp
		end,
	}
	return evaluator
end

return HCE
