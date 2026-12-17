--!native
--!optimize 2
--!strict
-- Chess Move Generation: Mailbox + Piece Lists on 64-byte i8 buffer (Zero-Allocation PackedMove API + LegalMoves API)

local Types = require("./Types")
local Position = require("./Position")
local AttackTables = require("./AttackTables")

local MoveGen = {}

local band = bit32.band
local bor = bit32.bor
local lshift = bit32.lshift
local rshift = bit32.rshift
local readi8 = buffer.readi8
local readu8 = buffer.readu8

local KNIGHT_COUNT = AttackTables.KNIGHT_COUNT
local KNIGHT_TARGETS = AttackTables.KNIGHT_TARGETS
local KING_COUNT = AttackTables.KING_COUNT
local KING_TARGETS = AttackTables.KING_TARGETS
local PAWN_ATK_COUNT = AttackTables.PAWN_ATK_COUNT
local PAWN_ATK_TARGETS = AttackTables.PAWN_ATK_TARGETS
local RAY_DELTA = AttackTables.RAY_DELTA
local RAY_LEN = AttackTables.RAY_LEN
local DIR_STEP = AttackTables.DIR_STEP
local DIR_KIND = AttackTables.DIR_KIND

local PAWN = Types.PAWN
local KNIGHT = Types.KNIGHT
local BISHOP = Types.BISHOP
local ROOK = Types.ROOK
local QUEEN = Types.QUEEN
local KING = Types.KING

local FLAG_NONE = Types.FLAG_NONE
local FLAG_CAPTURE = Types.FLAG_CAPTURE
local FLAG_DOUBLE_PUSH = Types.FLAG_DOUBLE_PUSH
local FLAG_EN_PASSANT = Types.FLAG_EN_PASSANT
local FLAG_CASTLE_K = Types.FLAG_CASTLE_K
local FLAG_CASTLE_Q = Types.FLAG_CASTLE_Q
local FLAG_PROMOTION = Types.FLAG_PROMOTION

local CASTLE_WK = Types.CASTLE_WK
local CASTLE_WQ = Types.CASTLE_WQ
local CASTLE_BK = Types.CASTLE_BK
local CASTLE_BQ = Types.CASTLE_BQ

local function isAttackedBuf(boardBuf: buffer, sq: number, isByWhite: boolean): boolean
	local ePawn = if isByWhite then PAWN else -PAWN
	local eKnight = if isByWhite then KNIGHT else -KNIGHT
	local eBishop = if isByWhite then BISHOP else -BISHOP
	local eRook = if isByWhite then ROOK else -ROOK
	local eQueen = if isByWhite then QUEEN else -QUEEN
	local eKing = if isByWhite then KING else -KING

	-- 1. Pawns (reverse lookup: sq attacked by White pawn <=> White pawn on Black's attack squares from sq)
	local revColorOffset = if isByWhite then 64 else 0
	local pCnt = readu8(PAWN_ATK_COUNT, revColorOffset + sq)
	local pBase = (revColorOffset + sq) * 2
	for i = 0, pCnt - 1 do
		if readi8(boardBuf, readu8(PAWN_ATK_TARGETS, pBase + i)) == ePawn then
			return true
		end
	end

	-- 2. Knights
	local kBase = sq * 8
	local knCnt = readu8(KNIGHT_COUNT, sq)
	for i = 0, knCnt - 1 do
		if readi8(boardBuf, readu8(KNIGHT_TARGETS, kBase + i)) == eKnight then
			return true
		end
	end

	-- 3. King
	local kgCnt = readu8(KING_COUNT, sq)
	for i = 0, kgCnt - 1 do
		if readi8(boardBuf, readu8(KING_TARGETS, kBase + i)) == eKing then
			return true
		end
	end

	-- 4. Diagonal rays (Bishop / Queen)
	for d = 1, 4 do
		local maxS = readu8(RAY_LEN, kBase + (d - 1))
		if maxS > 0 then
			local delta = RAY_DELTA[d]
			local cur = sq
			for _ = 1, maxS do
				cur += delta
				local p = readi8(boardBuf, cur)
				if p ~= 0 then
					if p == eBishop or p == eQueen then
						return true
					end
					break
				end
			end
		end
	end

	-- 5. Orthogonal rays (Rook / Queen)
	for d = 5, 8 do
		local maxS = readu8(RAY_LEN, kBase + (d - 1))
		if maxS > 0 then
			local delta = RAY_DELTA[d]
			local cur = sq
			for _ = 1, maxS do
				cur += delta
				local p = readi8(boardBuf, cur)
				if p ~= 0 then
					if p == eRook or p == eQueen then
						return true
					end
					break
				end
			end
		end
	end

	return false
end

local function isAttackedTable(board: { number }, sq: number, isByWhite: boolean): boolean
	local ePawn = if isByWhite then PAWN else -PAWN
	local eKnight = if isByWhite then KNIGHT else -KNIGHT
	local eBishop = if isByWhite then BISHOP else -BISHOP
	local eRook = if isByWhite then ROOK else -ROOK
	local eQueen = if isByWhite then QUEEN else -QUEEN
	local eKing = if isByWhite then KING else -KING

	local revColorOffset = if isByWhite then 64 else 0
	local pCnt = readu8(PAWN_ATK_COUNT, revColorOffset + sq)
	local pBase = (revColorOffset + sq) * 2
	for i = 0, pCnt - 1 do
		if board[readu8(PAWN_ATK_TARGETS, pBase + i) + 1] == ePawn then
			return true
		end
	end

	local kBase = sq * 8
	local knCnt = readu8(KNIGHT_COUNT, sq)
	for i = 0, knCnt - 1 do
		if board[readu8(KNIGHT_TARGETS, kBase + i) + 1] == eKnight then
			return true
		end
	end

	local kgCnt = readu8(KING_COUNT, sq)
	for i = 0, kgCnt - 1 do
		if board[readu8(KING_TARGETS, kBase + i) + 1] == eKing then
			return true
		end
	end

	for d = 1, 4 do
		local maxS = readu8(RAY_LEN, kBase + (d - 1))
		if maxS > 0 then
			local delta = RAY_DELTA[d]
			local cur = sq
			for _ = 1, maxS do
				cur += delta
				local p = board[cur + 1]
				if p ~= 0 then
					if p == eBishop or p == eQueen then
						return true
					end
					break
				end
			end
		end
	end

	for d = 5, 8 do
		local maxS = readu8(RAY_LEN, kBase + (d - 1))
		if maxS > 0 then
			local delta = RAY_DELTA[d]
			local cur = sq
			for _ = 1, maxS do
				cur += delta
				local p = board[cur + 1]
				if p ~= 0 then
					if p == eRook or p == eQueen then
						return true
					end
					break
				end
			end
		end
	end

	return false
end

function MoveGen.IsAttackedPos(pos: Types.Position, sq: number, isByWhite: boolean): boolean
	return isAttackedBuf(pos.boardBuf, sq, isByWhite)
end

function MoveGen.IsAttacked(pos: Types.Position, sq: number, byColor: Types.Color): boolean
	return isAttackedBuf(pos.boardBuf, sq, byColor == "White")
end

function MoveGen.IsAttackedByWhite(boardOrBuf: any, sq: number, isByWhite: boolean): boolean
	if typeof(boardOrBuf) == "buffer" then
		return isAttackedBuf(boardOrBuf, sq, isByWhite)
	end
	return isAttackedTable(boardOrBuf, sq, isByWhite)
end

function MoveGen.InCheck(pos: Types.Position, color: Types.Color?): boolean
	local targetColor = color or pos.turn
	local kSq = if targetColor == "White" then pos.whiteKingSq else pos.blackKingSq
	return isAttackedBuf(pos.boardBuf, kSq, targetColor == "Black")
end

-- Generates all pseudo-legal moves into `outBuf[startIdx..endIdx]` as packed 21-bit integers.
-- Zero heap allocation; iterates only living pieces in wPieces/bPieces.
function MoveGen.GeneratePseudoPacked(pos: Types.Position, outBuf: { number }, startIdx: number): number
	local boardBuf = pos.boardBuf
	local isWhite = (pos.turn == "White")
	local epSq = pos.epSquare
	local castling = pos.castling
	local count = startIdx - 1

	local pieceList = if isWhite then pos.wPieces else pos.bPieces
	local pieceCount = if isWhite then pos.wCount else pos.bCount

	local promoRank = if isWhite then 6 else 1
	local startRank = if isWhite then 1 else 6
	local pushDelta = if isWhite then 8 else -8
	local doubleDelta = if isWhite then 16 else -16

	for idx = 1, pieceCount do
		local from = pieceList[idx]
		local p = readi8(boardBuf, from)
		local pt = if p < 0 then -p else p

		if pt == PAWN then
			local f = band(from, 7)
			local r = rshift(from, 3)

			-- Single push
			local oneStep = from + pushDelta
			if readi8(boardBuf, oneStep) == 0 then
				if r == promoRank then
					local base = bor(from, lshift(oneStep, 6), lshift(FLAG_PROMOTION, 15))
					count += 1
					outBuf[count] = bor(base, lshift(QUEEN, 12))
					count += 1
					outBuf[count] = bor(base, lshift(ROOK, 12))
					count += 1
					outBuf[count] = bor(base, lshift(BISHOP, 12))
					count += 1
					outBuf[count] = bor(base, lshift(KNIGHT, 12))
				else
					count += 1
					outBuf[count] = bor(from, lshift(oneStep, 6)) -- FLAG_NONE = 0, promo = 0

					-- Double push
					if r == startRank then
						local twoStep = from + doubleDelta
						if readi8(boardBuf, twoStep) == 0 then
							count += 1
							outBuf[count] = bor(from, lshift(twoStep, 6), lshift(FLAG_DOUBLE_PUSH, 15))
						end
					end
				end
			end

			-- Captures (left & right)
			local capLeft = if isWhite then from + 7 else from - 9
			if f > 0 then
				local occ = readi8(boardBuf, capLeft)
				if (isWhite and occ < 0) or (not isWhite and occ > 0) then
					if r == promoRank then
						local base = bor(from, lshift(capLeft, 6), lshift(bor(FLAG_CAPTURE, FLAG_PROMOTION), 15))
						count += 1
						outBuf[count] = bor(base, lshift(QUEEN, 12))
						count += 1
						outBuf[count] = bor(base, lshift(ROOK, 12))
						count += 1
						outBuf[count] = bor(base, lshift(BISHOP, 12))
						count += 1
						outBuf[count] = bor(base, lshift(KNIGHT, 12))
					else
						count += 1
						outBuf[count] = bor(from, lshift(capLeft, 6), lshift(FLAG_CAPTURE, 15))
					end
				elseif epSq == capLeft then
					count += 1
					outBuf[count] = bor(from, lshift(capLeft, 6), lshift(bor(FLAG_CAPTURE, FLAG_EN_PASSANT), 15))
				end
			end

			local capRight = if isWhite then from + 9 else from - 7
			if f < 7 then
				local occ = readi8(boardBuf, capRight)
				if (isWhite and occ < 0) or (not isWhite and occ > 0) then
					if r == promoRank then
						local base = bor(from, lshift(capRight, 6), lshift(bor(FLAG_CAPTURE, FLAG_PROMOTION), 15))
						count += 1
						outBuf[count] = bor(base, lshift(QUEEN, 12))
						count += 1
						outBuf[count] = bor(base, lshift(ROOK, 12))
						count += 1
						outBuf[count] = bor(base, lshift(BISHOP, 12))
						count += 1
						outBuf[count] = bor(base, lshift(KNIGHT, 12))
					else
						count += 1
						outBuf[count] = bor(from, lshift(capRight, 6), lshift(FLAG_CAPTURE, 15))
					end
				elseif epSq == capRight then
					count += 1
					outBuf[count] = bor(from, lshift(capRight, 6), lshift(bor(FLAG_CAPTURE, FLAG_EN_PASSANT), 15))
				end
			end
		elseif pt == KNIGHT then
			local kBase = from * 8
			local knCnt = readu8(KNIGHT_COUNT, from)
			for i = 0, knCnt - 1 do
				local to = readu8(KNIGHT_TARGETS, kBase + i)
				local occ = readi8(boardBuf, to)
				if occ == 0 then
					count += 1
					outBuf[count] = bor(from, lshift(to, 6))
				elseif (isWhite and occ < 0) or (not isWhite and occ > 0) then
					count += 1
					outBuf[count] = bor(from, lshift(to, 6), lshift(FLAG_CAPTURE, 15))
				end
			end
		elseif pt == BISHOP then
			local rBase = from * 8
			for d = 1, 4 do
				local maxS = readu8(RAY_LEN, rBase + (d - 1))
				if maxS > 0 then
					local delta = RAY_DELTA[d]
					local to = from
					for _ = 1, maxS do
						to += delta
						local occ = readi8(boardBuf, to)
						if occ == 0 then
							count += 1
							outBuf[count] = bor(from, lshift(to, 6))
						else
							if (isWhite and occ < 0) or (not isWhite and occ > 0) then
								count += 1
								outBuf[count] = bor(from, lshift(to, 6), lshift(FLAG_CAPTURE, 15))
							end
							break
						end
					end
				end
			end
		elseif pt == ROOK then
			local rBase = from * 8
			for d = 5, 8 do
				local maxS = readu8(RAY_LEN, rBase + (d - 1))
				if maxS > 0 then
					local delta = RAY_DELTA[d]
					local to = from
					for _ = 1, maxS do
						to += delta
						local occ = readi8(boardBuf, to)
						if occ == 0 then
							count += 1
							outBuf[count] = bor(from, lshift(to, 6))
						else
							if (isWhite and occ < 0) or (not isWhite and occ > 0) then
								count += 1
								outBuf[count] = bor(from, lshift(to, 6), lshift(FLAG_CAPTURE, 15))
							end
							break
						end
					end
				end
			end
		elseif pt == QUEEN then
			local rBase = from * 8
			for d = 1, 8 do
				local maxS = readu8(RAY_LEN, rBase + (d - 1))
				if maxS > 0 then
					local delta = RAY_DELTA[d]
					local to = from
					for _ = 1, maxS do
						to += delta
						local occ = readi8(boardBuf, to)
						if occ == 0 then
							count += 1
							outBuf[count] = bor(from, lshift(to, 6))
						else
							if (isWhite and occ < 0) or (not isWhite and occ > 0) then
								count += 1
								outBuf[count] = bor(from, lshift(to, 6), lshift(FLAG_CAPTURE, 15))
							end
							break
						end
					end
				end
			end
		elseif pt == KING then
			local kBase = from * 8
			local kgCnt = readu8(KING_COUNT, from)
			for i = 0, kgCnt - 1 do
				local to = readu8(KING_TARGETS, kBase + i)
				local occ = readi8(boardBuf, to)
				if occ == 0 then
					count += 1
					outBuf[count] = bor(from, lshift(to, 6))
				elseif (isWhite and occ < 0) or (not isWhite and occ > 0) then
					count += 1
					outBuf[count] = bor(from, lshift(to, 6), lshift(FLAG_CAPTURE, 15))
				end
			end

			-- Castling
			if isWhite then
				if from == 4 then
					if band(castling, CASTLE_WK) ~= 0 then
						if readi8(boardBuf, 5) == 0 and readi8(boardBuf, 6) == 0 and readi8(boardBuf, 7) == Types.WR then
							if not isAttackedBuf(boardBuf, 4, false) and not isAttackedBuf(boardBuf, 5, false) and not isAttackedBuf(boardBuf, 6, false) then
								count += 1
								outBuf[count] = bor(4, lshift(6, 6), lshift(FLAG_CASTLE_K, 15))
							end
						end
					end
					if band(castling, CASTLE_WQ) ~= 0 then
						if readi8(boardBuf, 3) == 0 and readi8(boardBuf, 2) == 0 and readi8(boardBuf, 1) == 0 and readi8(boardBuf, 0) == Types.WR then
							if not isAttackedBuf(boardBuf, 4, false) and not isAttackedBuf(boardBuf, 3, false) and not isAttackedBuf(boardBuf, 2, false) then
								count += 1
								outBuf[count] = bor(4, lshift(2, 6), lshift(FLAG_CASTLE_Q, 15))
							end
						end
					end
				end
			else
				if from == 60 then
					if band(castling, CASTLE_BK) ~= 0 then
						if readi8(boardBuf, 61) == 0 and readi8(boardBuf, 62) == 0 and readi8(boardBuf, 63) == Types.BR then
							if not isAttackedBuf(boardBuf, 60, true) and not isAttackedBuf(boardBuf, 61, true) and not isAttackedBuf(boardBuf, 62, true) then
								count += 1
								outBuf[count] = bor(60, lshift(62, 6), lshift(FLAG_CASTLE_K, 15))
							end
						end
					end
					if band(castling, CASTLE_BQ) ~= 0 then
						if readi8(boardBuf, 59) == 0 and readi8(boardBuf, 58) == 0 and readi8(boardBuf, 57) == 0 and readi8(boardBuf, 56) == Types.BR then
							if not isAttackedBuf(boardBuf, 60, true) and not isAttackedBuf(boardBuf, 59, true) and not isAttackedBuf(boardBuf, 58, true) then
								count += 1
								outBuf[count] = bor(60, lshift(58, 6), lshift(FLAG_CASTLE_Q, 15))
							end
						end
					end
				end
			end
		end
	end

	return count
end

-- Generates ONLY pseudo-legal captures and promotions into `outBuf[startIdx..endIdx]`.
-- Zero heap allocation; preserves exact move ordering of GeneratePseudoPacked.
function MoveGen.GenerateCapturesPacked(pos: Types.Position, outBuf: { number }, startIdx: number): number
	local boardBuf = pos.boardBuf
	local isWhite = (pos.turn == "White")
	local epSq = pos.epSquare
	local count = startIdx - 1

	local pieceList = if isWhite then pos.wPieces else pos.bPieces
	local pieceCount = if isWhite then pos.wCount else pos.bCount

	local promoRank = if isWhite then 6 else 1
	local pushDelta = if isWhite then 8 else -8

	for idx = 1, pieceCount do
		local from = pieceList[idx]
		local p = readi8(boardBuf, from)
		local pt = if p < 0 then -p else p

		if pt == PAWN then
			local f = band(from, 7)
			local r = rshift(from, 3)

			-- Push promotions only
			if r == promoRank then
				local oneStep = from + pushDelta
				if readi8(boardBuf, oneStep) == 0 then
					local base = bor(from, lshift(oneStep, 6), lshift(FLAG_PROMOTION, 15))
					count += 1
					outBuf[count] = bor(base, lshift(QUEEN, 12))
					count += 1
					outBuf[count] = bor(base, lshift(ROOK, 12))
					count += 1
					outBuf[count] = bor(base, lshift(BISHOP, 12))
					count += 1
					outBuf[count] = bor(base, lshift(KNIGHT, 12))
				end
			end

			-- Captures (left & right)
			local capLeft = if isWhite then from + 7 else from - 9
			if f > 0 then
				local occ = readi8(boardBuf, capLeft)
				if (isWhite and occ < 0) or (not isWhite and occ > 0) then
					if r == promoRank then
						local base = bor(from, lshift(capLeft, 6), lshift(bor(FLAG_CAPTURE, FLAG_PROMOTION), 15))
						count += 1
						outBuf[count] = bor(base, lshift(QUEEN, 12))
						count += 1
						outBuf[count] = bor(base, lshift(ROOK, 12))
						count += 1
						outBuf[count] = bor(base, lshift(BISHOP, 12))
						count += 1
						outBuf[count] = bor(base, lshift(KNIGHT, 12))
					else
						count += 1
						outBuf[count] = bor(from, lshift(capLeft, 6), lshift(FLAG_CAPTURE, 15))
					end
				elseif epSq == capLeft then
					count += 1
					outBuf[count] = bor(from, lshift(capLeft, 6), lshift(bor(FLAG_CAPTURE, FLAG_EN_PASSANT), 15))
				end
			end

			local capRight = if isWhite then from + 9 else from - 7
			if f < 7 then
				local occ = readi8(boardBuf, capRight)
				if (isWhite and occ < 0) or (not isWhite and occ > 0) then
					if r == promoRank then
						local base = bor(from, lshift(capRight, 6), lshift(bor(FLAG_CAPTURE, FLAG_PROMOTION), 15))
						count += 1
						outBuf[count] = bor(base, lshift(QUEEN, 12))
						count += 1
						outBuf[count] = bor(base, lshift(ROOK, 12))
						count += 1
						outBuf[count] = bor(base, lshift(BISHOP, 12))
						count += 1
						outBuf[count] = bor(base, lshift(KNIGHT, 12))
					else
						count += 1
						outBuf[count] = bor(from, lshift(capRight, 6), lshift(FLAG_CAPTURE, 15))
					end
				elseif epSq == capRight then
					count += 1
					outBuf[count] = bor(from, lshift(capRight, 6), lshift(bor(FLAG_CAPTURE, FLAG_EN_PASSANT), 15))
				end
			end
		elseif pt == KNIGHT then
			local kBase = from * 8
			local knCnt = readu8(KNIGHT_COUNT, from)
			for i = 0, knCnt - 1 do
				local to = readu8(KNIGHT_TARGETS, kBase + i)
				local occ = readi8(boardBuf, to)
				if occ ~= 0 and ((isWhite and occ < 0) or (not isWhite and occ > 0)) then
					count += 1
					outBuf[count] = bor(from, lshift(to, 6), lshift(FLAG_CAPTURE, 15))
				end
			end
		elseif pt == BISHOP then
			local rBase = from * 8
			for d = 1, 4 do
				local maxS = readu8(RAY_LEN, rBase + (d - 1))
				if maxS > 0 then
					local delta = RAY_DELTA[d]
					local to = from
					for _ = 1, maxS do
						to += delta
						local occ = readi8(boardBuf, to)
						if occ ~= 0 then
							if (isWhite and occ < 0) or (not isWhite and occ > 0) then
								count += 1
								outBuf[count] = bor(from, lshift(to, 6), lshift(FLAG_CAPTURE, 15))
							end
							break
						end
					end
				end
			end
		elseif pt == ROOK then
			local rBase = from * 8
			for d = 5, 8 do
				local maxS = readu8(RAY_LEN, rBase + (d - 1))
				if maxS > 0 then
					local delta = RAY_DELTA[d]
					local to = from
					for _ = 1, maxS do
						to += delta
						local occ = readi8(boardBuf, to)
						if occ ~= 0 then
							if (isWhite and occ < 0) or (not isWhite and occ > 0) then
								count += 1
								outBuf[count] = bor(from, lshift(to, 6), lshift(FLAG_CAPTURE, 15))
							end
							break
						end
					end
				end
			end
		elseif pt == QUEEN then
			local rBase = from * 8
			for d = 1, 8 do
				local maxS = readu8(RAY_LEN, rBase + (d - 1))
				if maxS > 0 then
					local delta = RAY_DELTA[d]
					local to = from
					for _ = 1, maxS do
						to += delta
						local occ = readi8(boardBuf, to)
						if occ ~= 0 then
							if (isWhite and occ < 0) or (not isWhite and occ > 0) then
								count += 1
								outBuf[count] = bor(from, lshift(to, 6), lshift(FLAG_CAPTURE, 15))
							end
							break
						end
					end
				end
			end
		elseif pt == KING then
			local kBase = from * 8
			local kgCnt = readu8(KING_COUNT, from)
			for i = 0, kgCnt - 1 do
				local to = readu8(KING_TARGETS, kBase + i)
				local occ = readi8(boardBuf, to)
				if occ ~= 0 and ((isWhite and occ < 0) or (not isWhite and occ > 0)) then
					count += 1
					outBuf[count] = bor(from, lshift(to, 6), lshift(FLAG_CAPTURE, 15))
				end
			end
		end
	end

	return count
end

-- Generates ONLY pseudo-legal quiet moves (non-captures, non-promotions, including castling) into `outBuf[startIdx..endIdx]`.
-- Zero heap allocation; disjoint partition with GenerateCapturesPacked == GeneratePseudoPacked.
function MoveGen.GenerateQuietsPacked(pos: Types.Position, outBuf: { number }, startIdx: number): number
	local boardBuf = pos.boardBuf
	local isWhite = (pos.turn == "White")
	local castling = pos.castling
	local count = startIdx - 1

	local pieceList = if isWhite then pos.wPieces else pos.bPieces
	local pieceCount = if isWhite then pos.wCount else pos.bCount

	local promoRank = if isWhite then 6 else 1
	local startRank = if isWhite then 1 else 6
	local pushDelta = if isWhite then 8 else -8
	local doubleDelta = if isWhite then 16 else -16

	for idx = 1, pieceCount do
		local from = pieceList[idx]
		local p = readi8(boardBuf, from)
		local pt = if p < 0 then -p else p

		if pt == PAWN then
			local r = rshift(from, 3)
			if r ~= promoRank then
				local oneStep = from + pushDelta
				if readi8(boardBuf, oneStep) == 0 then
					count += 1
					outBuf[count] = bor(from, lshift(oneStep, 6))
					if r == startRank then
						local twoStep = from + doubleDelta
						if readi8(boardBuf, twoStep) == 0 then
							count += 1
							outBuf[count] = bor(from, lshift(twoStep, 6), lshift(FLAG_DOUBLE_PUSH, 15))
						end
					end
				end
			end
		elseif pt == KNIGHT then
			local kBase = from * 8
			local knCnt = readu8(KNIGHT_COUNT, from)
			for i = 0, knCnt - 1 do
				local to = readu8(KNIGHT_TARGETS, kBase + i)
				if readi8(boardBuf, to) == 0 then
					count += 1
					outBuf[count] = bor(from, lshift(to, 6))
				end
			end
		elseif pt == BISHOP then
			local rBase = from * 8
			for d = 1, 4 do
				local maxS = readu8(RAY_LEN, rBase + (d - 1))
				if maxS > 0 then
					local delta = RAY_DELTA[d]
					local to = from
					for _ = 1, maxS do
						to += delta
						if readi8(boardBuf, to) == 0 then
							count += 1
							outBuf[count] = bor(from, lshift(to, 6))
						else
							break
						end
					end
				end
			end
		elseif pt == ROOK then
			local rBase = from * 8
			for d = 5, 8 do
				local maxS = readu8(RAY_LEN, rBase + (d - 1))
				if maxS > 0 then
					local delta = RAY_DELTA[d]
					local to = from
					for _ = 1, maxS do
						to += delta
						if readi8(boardBuf, to) == 0 then
							count += 1
							outBuf[count] = bor(from, lshift(to, 6))
						else
							break
						end
					end
				end
			end
		elseif pt == QUEEN then
			local rBase = from * 8
			for d = 1, 8 do
				local maxS = readu8(RAY_LEN, rBase + (d - 1))
				if maxS > 0 then
					local delta = RAY_DELTA[d]
					local to = from
					for _ = 1, maxS do
						to += delta
						if readi8(boardBuf, to) == 0 then
							count += 1
							outBuf[count] = bor(from, lshift(to, 6))
						else
							break
						end
					end
				end
			end
		elseif pt == KING then
			local kBase = from * 8
			local kgCnt = readu8(KING_COUNT, from)
			for i = 0, kgCnt - 1 do
				local to = readu8(KING_TARGETS, kBase + i)
				if readi8(boardBuf, to) == 0 then
					count += 1
					outBuf[count] = bor(from, lshift(to, 6))
				end
			end

			if isWhite then
				if from == 4 then
					if band(castling, CASTLE_WK) ~= 0 then
						if readi8(boardBuf, 5) == 0 and readi8(boardBuf, 6) == 0 and readi8(boardBuf, 7) == Types.WR then
							if not isAttackedBuf(boardBuf, 4, false) and not isAttackedBuf(boardBuf, 5, false) and not isAttackedBuf(boardBuf, 6, false) then
								count += 1
								outBuf[count] = bor(4, lshift(6, 6), lshift(FLAG_CASTLE_K, 15))
							end
						end
					end
					if band(castling, CASTLE_WQ) ~= 0 then
						if readi8(boardBuf, 3) == 0 and readi8(boardBuf, 2) == 0 and readi8(boardBuf, 1) == 0 and readi8(boardBuf, 0) == Types.WR then
							if not isAttackedBuf(boardBuf, 4, false) and not isAttackedBuf(boardBuf, 3, false) and not isAttackedBuf(boardBuf, 2, false) then
								count += 1
								outBuf[count] = bor(4, lshift(2, 6), lshift(FLAG_CASTLE_Q, 15))
							end
						end
					end
				end
			else
				if from == 60 then
					if band(castling, CASTLE_BK) ~= 0 then
						if readi8(boardBuf, 61) == 0 and readi8(boardBuf, 62) == 0 and readi8(boardBuf, 63) == Types.BR then
							if not isAttackedBuf(boardBuf, 60, true) and not isAttackedBuf(boardBuf, 61, true) and not isAttackedBuf(boardBuf, 62, true) then
								count += 1
								outBuf[count] = bor(60, lshift(62, 6), lshift(FLAG_CASTLE_K, 15))
							end
						end
					end
					if band(castling, CASTLE_BQ) ~= 0 then
						if readi8(boardBuf, 59) == 0 and readi8(boardBuf, 58) == 0 and readi8(boardBuf, 57) == 0 and readi8(boardBuf, 56) == Types.BR then
							if not isAttackedBuf(boardBuf, 60, true) and not isAttackedBuf(boardBuf, 59, true) and not isAttackedBuf(boardBuf, 58, true) then
								count += 1
								outBuf[count] = bor(60, lshift(58, 6), lshift(FLAG_CASTLE_Q, 15))
							end
						end
					end
				end
			end
		end
	end

	return count
end

-- Fast zero-allocation pseudo-legality check for TT / Killer / Countermove validation.
function MoveGen.IsPseudoLegal(pos: Types.Position, packedMove: number): boolean
	if packedMove <= 0 or rshift(packedMove, 21) ~= 0 then
		return false
	end

	local from = band(packedMove, 63)
	local to = band(rshift(packedMove, 6), 63)
	if from == to then
		return false
	end

	local promo = band(rshift(packedMove, 12), 7)
	local flags = rshift(packedMove, 15)

	-- Only valid flag combinations emitted by MoveGen:
	-- 0 (NONE), 1 (CAP), 2 (DP), 5 (CAP|EP), 8 (CK), 16 (CQ), 32 (PROMO), 33 (CAP|PROMO)
	if
		flags ~= 0
		and flags ~= 1
		and flags ~= 2
		and flags ~= 5
		and flags ~= 8
		and flags ~= 16
		and flags ~= 32
		and flags ~= 33
	then
		return false
	end

	local isPromo = (band(flags, FLAG_PROMOTION) ~= 0)
	if isPromo then
		if promo < KNIGHT or promo > QUEEN then
			return false
		end
	elseif promo ~= 0 then
		return false
	end

	local boardBuf = pos.boardBuf
	local isWhite = (pos.turn == "White")
	local piece = readi8(boardBuf, from)
	if isWhite then
		if piece <= 0 then
			return false
		end
	else
		if piece >= 0 then
			return false
		end
	end

	local pt = if piece < 0 then -piece else piece
	local occ = readi8(boardBuf, to)
	if isWhite and occ > 0 then
		return false
	elseif not isWhite and occ < 0 then
		return false
	end

	local f1 = band(from, 7)
	local r1 = rshift(from, 3)
	local f2 = band(to, 7)
	local r2 = rshift(to, 3)
	local df = f2 - f1
	local dr = r2 - r1
	local adf = if df < 0 then -df else df
	local adr = if dr < 0 then -dr else dr

	if flags == 5 then
		-- En passant: FLAG_CAPTURE | FLAG_EN_PASSANT
		if pt ~= PAWN or pos.epSquare ~= to or occ ~= 0 then
			return false
		end
		local dir = if isWhite then 1 else -1
		if adf ~= 1 or dr ~= dir then
			return false
		end
		local capSq = if isWhite then (to - 8) else (to + 8)
		local enemyPawn = if isWhite then -PAWN else PAWN
		return readi8(boardBuf, capSq) == enemyPawn
	end

	local isCap = (band(flags, FLAG_CAPTURE) ~= 0)
	if isCap then
		if occ == 0 then
			return false
		end
	else
		if occ ~= 0 then
			return false
		end
	end

	if pt == PAWN then
		if flags == 8 or flags == 16 then
			return false
		end
		local dir = if isWhite then 1 else -1
		local promoRank = if isWhite then 6 else 1
		local startRank = if isWhite then 1 else 6
		if flags == 2 then
			return r1 == startRank and f1 == f2 and dr == 2 * dir and readi8(boardBuf, from + 8 * dir) == 0
		elseif isCap then
			return adf == 1 and dr == dir and ((r1 == promoRank) == isPromo)
		else
			return f1 == f2 and dr == dir and ((r1 == promoRank) == isPromo)
		end
	end

	if flags == 2 or isPromo then
		return false
	end

	if pt == KNIGHT then
		if flags == 8 or flags == 16 then
			return false
		end
		return (adf == 1 and adr == 2) or (adf == 2 and adr == 1)
	elseif pt == KING then
		if flags == 8 then
			if isWhite then
				return from == 4
					and to == 6
					and band(pos.castling, CASTLE_WK) ~= 0
					and readi8(boardBuf, 5) == 0
					and readi8(boardBuf, 6) == 0
					and readi8(boardBuf, 7) == Types.WR
					and not isAttackedBuf(boardBuf, 4, false)
					and not isAttackedBuf(boardBuf, 5, false)
					and not isAttackedBuf(boardBuf, 6, false)
			else
				return from == 60
					and to == 62
					and band(pos.castling, CASTLE_BK) ~= 0
					and readi8(boardBuf, 61) == 0
					and readi8(boardBuf, 62) == 0
					and readi8(boardBuf, 63) == Types.BR
					and not isAttackedBuf(boardBuf, 60, true)
					and not isAttackedBuf(boardBuf, 61, true)
					and not isAttackedBuf(boardBuf, 62, true)
			end
		elseif flags == 16 then
			if isWhite then
				return from == 4
					and to == 2
					and band(pos.castling, CASTLE_WQ) ~= 0
					and readi8(boardBuf, 3) == 0
					and readi8(boardBuf, 2) == 0
					and readi8(boardBuf, 1) == 0
					and readi8(boardBuf, 0) == Types.WR
					and not isAttackedBuf(boardBuf, 4, false)
					and not isAttackedBuf(boardBuf, 3, false)
					and not isAttackedBuf(boardBuf, 2, false)
			else
				return from == 60
					and to == 58
					and band(pos.castling, CASTLE_BQ) ~= 0
					and readi8(boardBuf, 59) == 0
					and readi8(boardBuf, 58) == 0
					and readi8(boardBuf, 57) == 0
					and readi8(boardBuf, 56) == Types.BR
					and not isAttackedBuf(boardBuf, 60, true)
					and not isAttackedBuf(boardBuf, 59, true)
					and not isAttackedBuf(boardBuf, 58, true)
			end
		end
		return adf <= 1 and adr <= 1
	end

	if flags == 8 or flags == 16 then
		return false
	end

	local pairIdx = lshift(from, 6) + to
	local kind = readu8(DIR_KIND, pairIdx)
	if pt == BISHOP then
		if kind ~= 2 then
			return false
		end
	elseif pt == ROOK then
		if kind ~= 1 then
			return false
		end
	elseif pt == QUEEN then
		if kind == 0 then
			return false
		end
	else
		return false
	end

	local step = readi8(DIR_STEP, pairIdx)
	local cur = from + step
	while cur ~= to do
		if readi8(boardBuf, cur) ~= 0 then
			return false
		end
		cur += step
	end

	return true
end

function MoveGen.GenerateLegalPacked(
	pos: Types.Position,
	pseudoBuf: { number },
	legalBuf: { number },
	startIdx: number,
	undoStack: Types.FastUndoStack,
	ply: number
): number
	local pEnd = MoveGen.GeneratePseudoPacked(pos, pseudoBuf, startIdx)
	local moverIsWhite = (pos.turn == "White")
	local oppIsWhite = not moverIsWhite
	local boardBuf = pos.boardBuf
	local lEnd = startIdx - 1

	for i = startIdx, pEnd do
		local pm = pseudoBuf[i]
		Position.MakeMovePacked(pos, pm, undoStack, ply)
		local kSq = if moverIsWhite then pos.whiteKingSq else pos.blackKingSq
		if not isAttackedBuf(boardBuf, kSq, oppIsWhite) then
			lEnd += 1
			legalBuf[lEnd] = pm
		end
		Position.UnmakeMovePacked(pos, undoStack, ply)
	end

	return lEnd
end

function MoveGen.HasAnyLegalMove(
	pos: Types.Position,
	pseudoBuf: { number },
	startIdx: number,
	undoStack: Types.FastUndoStack,
	ply: number
): boolean
	local pEnd = MoveGen.GeneratePseudoPacked(pos, pseudoBuf, startIdx)
	local moverIsWhite = (pos.turn == "White")
	local oppIsWhite = not moverIsWhite
	local boardBuf = pos.boardBuf

	for i = startIdx, pEnd do
		Position.MakeMovePacked(pos, pseudoBuf[i], undoStack, ply)
		local kSq = if moverIsWhite then pos.whiteKingSq else pos.blackKingSq
		local legal = not isAttackedBuf(boardBuf, kSq, oppIsWhite)
		Position.UnmakeMovePacked(pos, undoStack, ply)
		if legal then
			return true
		end
	end

	return false
end

local sharedPseudo: { number } = table.create(256, 0)
local sharedUndo: Types.FastUndoStack = Types.CreateFastUndoStack(2)

function MoveGen.LegalMoves(pos: Types.Position): { Types.Move }
	local pEnd = MoveGen.GeneratePseudoPacked(pos, sharedPseudo, 1)
	local moverIsWhite = (pos.turn == "White")
	local oppIsWhite = not moverIsWhite
	local boardBuf = pos.boardBuf
	local legal: { Types.Move } = {}

	for i = 1, pEnd do
		local pm = sharedPseudo[i]
		Position.MakeMovePacked(pos, pm, sharedUndo, 1)
		local kSq = if moverIsWhite then pos.whiteKingSq else pos.blackKingSq
		if not isAttackedBuf(boardBuf, kSq, oppIsWhite) then
			table.insert(legal, Types.UnpackToMoveTable(pm))
		end
		Position.UnmakeMovePacked(pos, sharedUndo, 1)
	end

	return legal
end

function MoveGen.LegalMovesFrom(pos: Types.Position, sq: number): { Types.Move }
	local pEnd = MoveGen.GeneratePseudoPacked(pos, sharedPseudo, 1)
	local moverIsWhite = (pos.turn == "White")
	local oppIsWhite = not moverIsWhite
	local boardBuf = pos.boardBuf
	local out: { Types.Move } = {}

	for i = 1, pEnd do
		local pm = sharedPseudo[i]
		if band(pm, 63) == sq then
			Position.MakeMovePacked(pos, pm, sharedUndo, 1)
			local kSq = if moverIsWhite then pos.whiteKingSq else pos.blackKingSq
			if not isAttackedBuf(boardBuf, kSq, oppIsWhite) then
				table.insert(out, Types.UnpackToMoveTable(pm))
			end
			Position.UnmakeMovePacked(pos, sharedUndo, 1)
		end
	end

	return out
end

function MoveGen.FindLegalMove(pos: Types.Position, from: number, to: number, promo: number?): Types.Move?
	local pEnd = MoveGen.GeneratePseudoPacked(pos, sharedPseudo, 1)
	local moverIsWhite = (pos.turn == "White")
	local oppIsWhite = not moverIsWhite
	local boardBuf = pos.boardBuf

	for i = 1, pEnd do
		local pm = sharedPseudo[i]
		if band(pm, 63) == from and band(rshift(pm, 6), 63) == to then
			local pmPromo = band(rshift(pm, 12), 7)
			local matchPromo = (promo == nil and pmPromo == 0) or (promo ~= nil and pmPromo == promo)
			if matchPromo then
				Position.MakeMovePacked(pos, pm, sharedUndo, 1)
				local kSq = if moverIsWhite then pos.whiteKingSq else pos.blackKingSq
				local isLegal = not isAttackedBuf(boardBuf, kSq, oppIsWhite)
				Position.UnmakeMovePacked(pos, sharedUndo, 1)
				if isLegal then
					return Types.UnpackToMoveTable(pm)
				end
			end
		end
	end

	return nil
end

return MoveGen
