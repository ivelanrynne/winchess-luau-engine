--!native
--!optimize 2
--!strict
-- Static Exchange Evaluation (SEE) — Zero-allocation, Pure Luau Dual-Runtime

local ChessCore = require("../Core")
local Types = ChessCore.Types
local AttackTables = require("../Core/AttackTables")

local SEE = {}

local band = bit32.band
local rshift = bit32.rshift
local readu8 = buffer.readu8

local KNIGHT_COUNT = AttackTables.KNIGHT_COUNT
local KNIGHT_TARGETS = AttackTables.KNIGHT_TARGETS
local KING_COUNT = AttackTables.KING_COUNT
local KING_TARGETS = AttackTables.KING_TARGETS
local PAWN_ATK_COUNT = AttackTables.PAWN_ATK_COUNT
local PAWN_ATK_TARGETS = AttackTables.PAWN_ATK_TARGETS
local RAY_DELTA = AttackTables.RAY_DELTA
local RAY_LEN = AttackTables.RAY_LEN

local PAWN = Types.PAWN
local KNIGHT = Types.KNIGHT
local BISHOP = Types.BISHOP
local ROOK = Types.ROOK
local QUEEN = Types.QUEEN
local KING = Types.KING
local FLAG_EN_PASSANT = Types.FLAG_EN_PASSANT
local FLAG_PROMOTION = Types.FLAG_PROMOTION

-- Standard centipawn values indexed by piece type (1..6)
local PIECE_VALUES = {
	100, -- Pawn
	320, -- Knight
	330, -- Bishop
	500, -- Rook
	900, -- Queen
	20000, -- King
}

-- Pre-allocated scratch buffers (zero runtime heap allocations)
local simBoard: { number } = table.create(64, 0)
local gain: { number } = table.create(32, 0)

local function findSmallestAttacker(sq: number, isWhite: boolean): (number, number)
	-- 1. Pawns (value 100) via reverse pawn attack table
	local targetPawn = if isWhite then PAWN else -PAWN
	local revColorOffset = if isWhite then 64 else 0
	local pCnt = readu8(PAWN_ATK_COUNT, revColorOffset + sq)
	local pBase = (revColorOffset + sq) * 2
	for i = 0, pCnt - 1 do
		local pSq = readu8(PAWN_ATK_TARGETS, pBase + i)
		if simBoard[pSq + 1] == targetPawn then
			return pSq, PAWN
		end
	end

	-- 2. Knights (value 320)
	local targetKnight = if isWhite then KNIGHT else -KNIGHT
	local knCnt = readu8(KNIGHT_COUNT, sq)
	local knBase = sq * 8
	for i = 0, knCnt - 1 do
		local nSq = readu8(KNIGHT_TARGETS, knBase + i)
		if simBoard[nSq + 1] == targetKnight then
			return nSq, KNIGHT
		end
	end

	-- 3. Bishops (330), Rooks (500), Queens (900)
	local targetBishop = if isWhite then BISHOP else -BISHOP
	local targetRook = if isWhite then ROOK else -ROOK
	local targetQueen = if isWhite then QUEEN else -QUEEN
	local queenSq = -1
	local rBase = sq * 8

	-- Diagonal rays (d = 1..4)
	for d = 1, 4 do
		local maxS = readu8(RAY_LEN, rBase + (d - 1))
		if maxS > 0 then
			local delta = RAY_DELTA[d]
			local cSq = sq
			for _ = 1, maxS do
				cSq += delta
				local p = simBoard[cSq + 1]
				if p ~= 0 then
					if p == targetBishop then
						return cSq, BISHOP
					elseif p == targetQueen and queenSq == -1 then
						queenSq = cSq
					end
					break
				end
			end
		end
	end

	-- Orthogonal rays (d = 5..8)
	for d = 5, 8 do
		local maxS = readu8(RAY_LEN, rBase + (d - 1))
		if maxS > 0 then
			local delta = RAY_DELTA[d]
			local cSq = sq
			for _ = 1, maxS do
				cSq += delta
				local p = simBoard[cSq + 1]
				if p ~= 0 then
					if p == targetRook then
						return cSq, ROOK
					elseif p == targetQueen and queenSq == -1 then
						queenSq = cSq
					end
					break
				end
			end
		end
	end

	if queenSq ~= -1 then
		return queenSq, QUEEN
	end

	-- 4. King (20000)
	local targetKing = if isWhite then KING else -KING
	local kgCnt = readu8(KING_COUNT, sq)
	for i = 0, kgCnt - 1 do
		local kSq = readu8(KING_TARGETS, knBase + i)
		if simBoard[kSq + 1] == targetKing then
			return kSq, KING
		end
	end

	return -1, 0
end

local SEE = {}

function SEE.Evaluate(pos: Types.Position, fromSq: number, toSq: number, flags: number?, promo: number?): number
	local boardBuf = pos.boardBuf
	if boardBuf ~= nil then
		for sq = 0, 63 do
			simBoard[sq + 1] = buffer.readi8(boardBuf, sq)
		end
	else
		local board = pos.board
		for i = 1, 64 do
			simBoard[i] = board[i]
		end
	end

	local moverPiece = simBoard[fromSq + 1]
	if moverPiece == 0 then
		return 0
	end

	local moverIsWhite = (moverPiece > 0)
	local moverType = if moverPiece < 0 then -moverPiece else moverPiece

	local capturedPiece = simBoard[toSq + 1]
	if flags ~= nil and band(flags, FLAG_EN_PASSANT) ~= 0 then
		local epCapSq = if moverIsWhite then (toSq - 8) else (toSq + 8)
		capturedPiece = simBoard[epCapSq + 1]
		simBoard[epCapSq + 1] = 0
	end

	local capType = if capturedPiece < 0 then -capturedPiece else capturedPiece
	local capVal = if capturedPiece ~= 0 then PIECE_VALUES[capType] else 0
	local isPromo = promo ~= nil and promo >= KNIGHT and promo <= QUEEN

	local attackerValue: number
	if isPromo and promo ~= nil then
		local promoVal = PIECE_VALUES[promo]
		gain[1] = capVal + promoVal - PIECE_VALUES[PAWN]
		attackerValue = promoVal
	else
		gain[1] = capVal
		attackerValue = PIECE_VALUES[moverType]
	end

	simBoard[fromSq + 1] = 0
	simBoard[toSq + 1] = 0

	local toRank = rshift(toSq, 3)
	local sideIsWhite = not moverIsWhite
	local depth = 1

	for d = 2, 32 do
		local attSq, attType = findSmallestAttacker(toSq, sideIsWhite)
		if attSq == -1 then
			break
		end

		depth = d
		local nextGain = attackerValue - gain[d - 1]
		local nextAttackerVal = PIECE_VALUES[attType]

		if attType == PAWN and (toRank == 0 or toRank == 7) then
			nextGain += PIECE_VALUES[QUEEN] - PIECE_VALUES[PAWN]
			nextAttackerVal = PIECE_VALUES[QUEEN]
		end

		gain[d] = nextGain
		attackerValue = nextAttackerVal
		simBoard[attSq + 1] = 0
		sideIsWhite = not sideIsWhite

		if math.max(-gain[d - 1], gain[d]) < 0 then
			break
		end
	end

	for i = depth, 2, -1 do
		gain[i - 1] = -math.max(-gain[i - 1], gain[i])
	end

	return gain[1]
end

function SEE.EvaluatePacked(pos: Types.Position, packedMove: number): number
	local fromSq = band(packedMove, 63)
	local toSq = band(rshift(packedMove, 6), 63)
	local flags = rshift(packedMove, 15)
	local promo: number? = nil
	if band(flags, FLAG_PROMOTION) ~= 0 then
		promo = band(rshift(packedMove, 12), 7)
	end
	return SEE.Evaluate(pos, fromSq, toSq, flags, promo)
end

-- Fast zero-alloc SEE >= threshold check with O(1) quiet-move early exit.
function SEE.GEPacked(pos: Types.Position, packedMove: number, threshold: number): boolean
	local fromSq = band(packedMove, 63)
	local toSq = band(rshift(packedMove, 6), 63)
	local flags = rshift(packedMove, 15)
	local isPromo = band(flags, FLAG_PROMOTION) ~= 0

	if band(flags, Types.FLAG_CAPTURE) == 0 and not isPromo and threshold < 0 then
		local boardBuf = pos.boardBuf
		local moverPiece = if boardBuf ~= nil then buffer.readi8(boardBuf, fromSq) else pos.board[fromSq + 1]
		if moverPiece == 0 then
			return 0 >= threshold
		end
		local moverType = if moverPiece < 0 then -moverPiece else moverPiece
		local toRank = rshift(toSq, 3)
		if toRank > 0 and toRank < 7 and moverType ~= KING and PIECE_VALUES[moverType] <= -threshold then
			return true
		end
	end

	local promo: number? = if isPromo then band(rshift(packedMove, 12), 7) else nil
	return SEE.Evaluate(pos, fromSq, toSq, flags, promo) >= threshold
end

return SEE
