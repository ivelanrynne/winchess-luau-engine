--!native
--!optimize 2
--!strict
-- Deterministic 2x32-bit Zobrist Hashing for Luau (52-bit exact double key)

local Types = require("./Types")

local Zobrist = {}

-- Deterministic xorshift32 PRNG with fixed seed so Client & Server compute identical hashes
local rngState = 0x9E3779B9
local function nextU32(): number
	local x = rngState
	x = bit32.bxor(x, bit32.lshift(x, 13))
	x = bit32.bxor(x, bit32.rshift(x, 17))
	x = bit32.bxor(x, bit32.lshift(x, 5))
	rngState = x
	return x
end

-- Piece keys: [pieceIdx12][sq + 1] AND flat 1D [(pieceIdx12 - 1) * 64 + sq + 1]
local PIECE_HI: { { number } } = table.create(12)
local PIECE_LO: { { number } } = table.create(12)
local PIECE_HI_FLAT: { number } = table.create(12 * 64, 0)
local PIECE_LO_FLAT: { number } = table.create(12 * 64, 0)
for p = 1, 12 do
	local hiRow = table.create(64)
	local loRow = table.create(64)
	local base = (p - 1) * 64
	for sq = 1, 64 do
		local h = nextU32()
		local l = nextU32()
		hiRow[sq] = h
		loRow[sq] = l
		PIECE_HI_FLAT[base + sq] = h
		PIECE_LO_FLAT[base + sq] = l
	end
	PIECE_HI[p] = hiRow
	PIECE_LO[p] = loRow
end

-- Castling keys: [0..15] (indexed +1 -> 1..16)
local CASTLE_HI: { number } = table.create(16)
local CASTLE_LO: { number } = table.create(16)
for i = 1, 16 do
	CASTLE_HI[i] = nextU32()
	CASTLE_LO[i] = nextU32()
end

-- En passant file keys: [0..7] (indexed +1 -> 1..8)
local EP_HI: { number } = table.create(8)
local EP_LO: { number } = table.create(8)
for f = 1, 8 do
	EP_HI[f] = nextU32()
	EP_LO[f] = nextU32()
end

-- Side-to-move (XOR when Black to move)
local SIDE_HI = nextU32()
local SIDE_LO = nextU32()

Zobrist.PIECE_HI = PIECE_HI
Zobrist.PIECE_LO = PIECE_LO
Zobrist.PIECE_HI_FLAT = PIECE_HI_FLAT
Zobrist.PIECE_LO_FLAT = PIECE_LO_FLAT
Zobrist.CASTLE_HI = CASTLE_HI
Zobrist.CASTLE_LO = CASTLE_LO
Zobrist.EP_HI = EP_HI
Zobrist.EP_LO = EP_LO
Zobrist.SIDE_HI = SIDE_HI
Zobrist.SIDE_LO = SIDE_LO

-- Combines into an exact 52-bit IEEE-754 integer key (20 high bits * 2^32 + 32 low bits)
function Zobrist.MakeKey(hi: number, lo: number): number
	return bit32.band(hi, 0xFFFFF) * 4294967296 + lo
end

-- True if an enemy pawn sits on an adjacent file capable of pseudo-legally capturing onto epSq
function Zobrist.HasEnPassantPawnBuf(boardBuf: buffer, turn: Types.Color, epSq: number?): boolean
	if not epSq then
		return false
	end
	local f = epSq % 8
	local r = math.floor(epSq / 8)
	local pawnRank = if turn == "White" then r - 1 else r + 1
	local enemyPawn = if turn == "White" then Types.WP else Types.BP
	if pawnRank < 0 or pawnRank > 7 then
		return false
	end
	if f > 0 and buffer.readi8(boardBuf, pawnRank * 8 + (f - 1)) == enemyPawn then
		return true
	end
	if f < 7 and buffer.readi8(boardBuf, pawnRank * 8 + (f + 1)) == enemyPawn then
		return true
	end
	return false
end

function Zobrist.HasEnPassantPawn(boardOrBuf: any, turn: Types.Color, epSq: number?): boolean
	if typeof(boardOrBuf) == "buffer" then
		return Zobrist.HasEnPassantPawnBuf(boardOrBuf, turn, epSq)
	end
	if not epSq then
		return false
	end
	local f = epSq % 8
	local r = math.floor(epSq / 8)
	local pawnRank = if turn == "White" then r - 1 else r + 1
	local enemyPawn = if turn == "White" then Types.WP else Types.BP
	if pawnRank < 0 or pawnRank > 7 then
		return false
	end
	if f > 0 and boardOrBuf[pawnRank * 8 + (f - 1) + 1] == enemyPawn then
		return true
	end
	if f < 7 and boardOrBuf[pawnRank * 8 + (f + 1) + 1] == enemyPawn then
		return true
	end
	return false
end

function Zobrist.ComputeHash(pos: Types.Position): (number, number)
	local hi = 0
	local lo = 0
	local boardBuf = pos.boardBuf
	for sq = 0, 63 do
		local p = buffer.readi8(boardBuf, sq)
		if p ~= 0 then
			local idx = Types.PieceIndex12(p)
			hi = bit32.bxor(hi, PIECE_HI[idx][sq + 1])
			lo = bit32.bxor(lo, PIECE_LO[idx][sq + 1])
		end
	end
	local cIdx = pos.castling + 1
	hi = bit32.bxor(hi, CASTLE_HI[cIdx])
	lo = bit32.bxor(lo, CASTLE_LO[cIdx])

	if pos.epSquare and Zobrist.HasEnPassantPawnBuf(boardBuf, pos.turn, pos.epSquare) then
		local fIdx = (pos.epSquare % 8) + 1
		hi = bit32.bxor(hi, EP_HI[fIdx])
		lo = bit32.bxor(lo, EP_LO[fIdx])
	end

	if pos.turn == "Black" then
		hi = bit32.bxor(hi, SIDE_HI)
		lo = bit32.bxor(lo, SIDE_LO)
	end

	return hi, lo
end

function Zobrist.ComputePawnHash(pos: Types.Position): number
	local pawnLo = 0
	local boardBuf = pos.boardBuf
	for sq = 0, 63 do
		local p = buffer.readi8(boardBuf, sq)
		if p == Types.WP then
			pawnLo = bit32.bxor(pawnLo, PIECE_LO_FLAT[sq + 1])
		elseif p == Types.BP then
			pawnLo = bit32.bxor(pawnLo, PIECE_LO_FLAT[384 + sq + 1])
		end
	end
	return pawnLo
end

return Zobrist
