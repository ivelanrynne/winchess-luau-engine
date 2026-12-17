--!native
--!optimize 2
--!strict
-- Precomputed Flat-Buffer Attack, Ray & Collinearity Tables (Pure Luau Dual-Runtime, < 10 KB RAM)
-- Initialized once at module load; zero runtime heap allocations.

local AttackTables = {}

local writeu8 = buffer.writeu8
local writei8 = buffer.writei8
local floor = math.floor

-- 1. Knight & King Jump Tables (preserving exact direction order from MoveGen)
local KNIGHT_COUNT = buffer.create(64)
local KNIGHT_TARGETS = buffer.create(64 * 8)
local KING_COUNT = buffer.create(64)
local KING_TARGETS = buffer.create(64 * 8)

-- 2. Pawn Attack Tables: colorIdx 0 = White, 1 = Black
local PAWN_ATK_COUNT = buffer.create(2 * 64)
local PAWN_ATK_TARGETS = buffer.create(2 * 64 * 2)

-- 3. Sliding Ray Length Table (8 dirs: 1..4 Diag {-9,-7,7,9}, 5..8 Ortho {-8,8,-1,1})
local RAY_DELTA: { number } = { -9, -7, 7, 9, -8, 8, -1, 1 }
local RAY_LEN = buffer.create(64 * 8)

-- 4. Collinear Direction Tables (64 x 64):
--    DIR_STEP: step delta (-9,-8,-7,-1,1,7,8,9) or 0
--    DIR_KIND: 1 = orthogonal (Rook/Queen), 2 = diagonal (Bishop/Queen), 0 = none
local DIR_STEP = buffer.create(64 * 64)
local DIR_KIND = buffer.create(64 * 64)

do
	local knightDf = { -2, -1, 1, 2, -2, -1, 1, 2 }
	local knightDr = { -1, -2, -2, -1, 1, 2, 2, 1 }
	local kingDf = { -1, 0, 1, -1, 1, -1, 0, 1 }
	local kingDr = { -1, -1, -1, 0, 0, 1, 1, 1 }

	for sq = 0, 63 do
		local f = sq % 8
		local r = floor(sq / 8)

		local kCnt = 0
		local kBase = sq * 8
		for i = 1, 8 do
			local nf = f + knightDf[i]
			local nr = r + knightDr[i]
			if nf >= 0 and nf <= 7 and nr >= 0 and nr <= 7 then
				writeu8(KNIGHT_TARGETS, kBase + kCnt, nr * 8 + nf)
				kCnt += 1
			end
		end
		writeu8(KNIGHT_COUNT, sq, kCnt)

		local kgCnt = 0
		for i = 1, 8 do
			local nf = f + kingDf[i]
			local nr = r + kingDr[i]
			if nf >= 0 and nf <= 7 and nr >= 0 and nr <= 7 then
				writeu8(KING_TARGETS, kBase + kgCnt, nr * 8 + nf)
				kgCnt += 1
			end
		end
		writeu8(KING_COUNT, sq, kgCnt)

		-- White pawn attacks (colorIdx = 0)
		local wCnt = 0
		local wBase = sq * 2
		if r < 7 then
			if f > 0 then
				writeu8(PAWN_ATK_TARGETS, wBase + wCnt, sq + 7)
				wCnt += 1
			end
			if f < 7 then
				writeu8(PAWN_ATK_TARGETS, wBase + wCnt, sq + 9)
				wCnt += 1
			end
		end
		writeu8(PAWN_ATK_COUNT, sq, wCnt)

		-- Black pawn attacks (colorIdx = 1)
		local bCnt = 0
		local bBase = (64 + sq) * 2
		if r > 0 then
			if f > 0 then
				writeu8(PAWN_ATK_TARGETS, bBase + bCnt, sq - 9)
				bCnt += 1
			end
			if f < 7 then
				writeu8(PAWN_ATK_TARGETS, bBase + bCnt, sq - 7)
				bCnt += 1
			end
		end
		writeu8(PAWN_ATK_COUNT, 64 + sq, bCnt)

		-- Sliding ray lengths
		local rBase = sq * 8
		writeu8(RAY_LEN, rBase + 0, math.min(f, r)) -- -9 SW
		writeu8(RAY_LEN, rBase + 1, math.min(7 - f, r)) -- -7 SE
		writeu8(RAY_LEN, rBase + 2, math.min(f, 7 - r)) -- +7 NW
		writeu8(RAY_LEN, rBase + 3, math.min(7 - f, 7 - r)) -- +9 NE
		writeu8(RAY_LEN, rBase + 4, r) -- -8 S
		writeu8(RAY_LEN, rBase + 5, 7 - r) -- +8 N
		writeu8(RAY_LEN, rBase + 6, f) -- -1 W
		writeu8(RAY_LEN, rBase + 7, 7 - f) -- +1 E
	end

	-- 64x64 Collinear direction & step lookup
	for from = 0, 63 do
		local f1 = from % 8
		local r1 = floor(from / 8)
		local rowBase = from * 64
		for to = 0, 63 do
			if from ~= to then
				local df = (to % 8) - f1
				local dr = floor(to / 8) - r1
				local adf = if df < 0 then -df else df
				local adr = if dr < 0 then -dr else dr
				if df == 0 or dr == 0 then
					local stepF = if df > 0 then 1 elseif df < 0 then -1 else 0
					local stepR = if dr > 0 then 1 elseif dr < 0 then -1 else 0
					writei8(DIR_STEP, rowBase + to, stepR * 8 + stepF)
					writeu8(DIR_KIND, rowBase + to, 1)
				elseif adf == adr then
					local stepF = if df > 0 then 1 else -1
					local stepR = if dr > 0 then 1 else -1
					writei8(DIR_STEP, rowBase + to, stepR * 8 + stepF)
					writeu8(DIR_KIND, rowBase + to, 2)
				end
			end
		end
	end
end

AttackTables.KNIGHT_COUNT = KNIGHT_COUNT
AttackTables.KNIGHT_TARGETS = KNIGHT_TARGETS
AttackTables.KING_COUNT = KING_COUNT
AttackTables.KING_TARGETS = KING_TARGETS
AttackTables.PAWN_ATK_COUNT = PAWN_ATK_COUNT
AttackTables.PAWN_ATK_TARGETS = PAWN_ATK_TARGETS
AttackTables.RAY_DELTA = RAY_DELTA
AttackTables.RAY_LEN = RAY_LEN
AttackTables.DIR_STEP = DIR_STEP
AttackTables.DIR_KIND = DIR_KIND

return AttackTables
