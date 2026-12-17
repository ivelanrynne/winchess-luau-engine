--!native
--!optimize 2
--!strict
-- 16 bytes / entry:
-- +0  (u32): keyHi
-- +4  (u32): bestMove
-- +8  (i16): score
-- +10 (i16): staticEval
-- +12 (i8) : depth
-- +13 (u8) : bound (0=NONE, 1=EXACT, 2=LOWER, 3=UPPER)
-- +14 (u8) : age
-- +15 (u8) : reserved

local ENTRY_SIZE = 16
local MATE_SCORE = 30000
local MATE_THRESHOLD = 29000
local EVAL_NONE = -32768

local band = bit32.band
local clamp = math.clamp
local readu32 = buffer.readu32
local readi16 = buffer.readi16
local readi8 = buffer.readi8
local readu8 = buffer.readu8
local writeu32 = buffer.writeu32
local writei16 = buffer.writei16
local writei8 = buffer.writei8
local writeu8 = buffer.writeu8

export type TT = {
	buf: buffer,
	mask: number,
	entries: number,
	age: number,
	clear: (self: TT) -> (),
	newSearch: (self: TT) -> (),
	probe: (self: TT, hashLo: number, hashHi: number, ply: number) -> (boolean, number, number, number, number, number),
	store: (self: TT, hashLo: number, hashHi: number, depth: number, bound: number, score: number, bestMove: number, staticEval: number, ply: number) -> (),
}

local TT = {}
TT.__index = TT

local function largestPowerOfTwo(n: number): number
	local p = 1
	while p * 2 <= n do
		p *= 2
	end
	return p
end

local function encodeMateScore(score: number, ply: number): number
	if score > MATE_THRESHOLD then
		return math.clamp(score + ply, -32767, 32767)
	elseif score < -MATE_THRESHOLD then
		return math.clamp(score - ply, -32767, 32767)
	end
	return math.clamp(score, -32767, 32767)
end

local function decodeMateScore(score: number, ply: number): number
	if score > MATE_THRESHOLD then
		return score - ply
	elseif score < -MATE_THRESHOLD then
		return score + ply
	end
	return score
end

function TT.new(sizeMB: number?): TT
	local mb = math.max(1, math.floor(sizeMB or 16))
	local maxEntries = math.floor((mb * 1024 * 1024) / ENTRY_SIZE)
	local entries = math.max(1024, largestPowerOfTwo(maxEntries))
	local self: TT = setmetatable({
		buf = buffer.create(entries * ENTRY_SIZE),
		mask = entries - 1,
		entries = entries,
		age = 1,
	}, TT) :: any
	return self
end

function TT:clear()
	buffer.fill(self.buf, 0, 0, self.entries * ENTRY_SIZE)
	self.age = 1
end

function TT:newSearch()
	self.age += 1
	if self.age > 250 then
		self.age = 1
	end
end

function TT:probe(hashLo: number, hashHi: number, ply: number): (boolean, number, number, number, number, number)
	local buf = self.buf
	local offset = band(hashLo, self.mask) * ENTRY_SIZE
	local storedHi = readu32(buf, offset)
	if storedHi ~= hashHi then
		return false, 0, 0, 0, EVAL_NONE, 0
	end
	local bound = readu8(buf, offset + 13)
	if bound == 0 then
		return false, 0, 0, 0, EVAL_NONE, 0
	end
	local bestMove = readu32(buf, offset + 4)
	local rawScore = readi16(buf, offset + 8)
	local staticEval = readi16(buf, offset + 10)
	local depth = readi8(buf, offset + 12)
	return true, depth, bound, decodeMateScore(rawScore, ply), staticEval, bestMove
end

function TT:store(
	hashLo: number,
	hashHi: number,
	depth: number,
	bound: number,
	score: number,
	bestMove: number,
	staticEval: number,
	ply: number
)
	local buf = self.buf
	local offset = band(hashLo, self.mask) * ENTRY_SIZE
	local oldHi = readu32(buf, offset)
	local oldDepth = readi8(buf, offset + 12)
	local oldBound = readu8(buf, offset + 13)
	local oldAge = readu8(buf, offset + 14)
	local oldMove = readu32(buf, offset + 4)

	local replace = false
	if oldBound == 0 then
		replace = true
	elseif oldHi ~= hashHi then
		if oldAge ~= self.age or depth >= oldDepth - 1 then
			replace = true
		end
	else
		if bound == 1 or oldAge ~= self.age or depth >= oldDepth then
			replace = true
		end
	end

	if not replace then
		return
	end

	local finalMove = bestMove
	if finalMove == 0 and oldHi == hashHi and oldMove ~= 0 then
		finalMove = oldMove
	end

	writeu32(buf, offset, hashHi)
	writeu32(buf, offset + 4, finalMove)
	writei16(buf, offset + 8, encodeMateScore(score, ply))
	writei16(buf, offset + 10, clamp(staticEval, -32767, 32767))
	writei8(buf, offset + 12, clamp(depth, -127, 127))
	writeu8(buf, offset + 13, bound)
	writeu8(buf, offset + 14, self.age)
	writeu8(buf, offset + 15, 0)
end

return {
	TT = TT,
	MATE_SCORE = MATE_SCORE,
	EVAL_NONE = EVAL_NONE,
}