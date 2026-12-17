--!strict
-- Step 4.1 Calibrated Continuous Bot Difficulty Profiles (250 - 2400+ Elo)
-- Shared across Client UI (ModeMenuUI, BotEloPanel, HUD) and Server (ChessProtocol, TableController, Match, SearchEngine).

export type BotProfileId = "beginner" | "casual" | "club" | "expert" | "master" | "grandmaster" | "custom"

export type BotProfileConfig = {
	id: BotProfileId,
	name: string,
	elo: number,
	eloLabel: string,
	tierKey: string,
	useBook: boolean,
	bookMaxPlies: number, -- max half-moves (plies) from game start to probe book (99 = full book)
	maxDepth: number,
	qMaxPly: number, -- 0 = Quiescence OFF (<800), 1-2 = shallow Q (800-1099), 64 = full Q (>=1100)
	timeLimitMs: number,
	temperature: number, -- Softmax temperature in centipawns at root (0 = pure greedy)
	maxCpDrop: number, -- normal CP-loss window from best safe root move
	blunderRate: number, -- 0..1 chance to widen CP-loss window for human-like mistakes
	evalNoise: number, -- legacy compatibility field (0 when temperature-driven)
	blunderChance: number, -- legacy compatibility alias for blunderRate
	allowMateBlunder: boolean, -- true only at very low Elo (< 600)
}

local BotProfiles = {}

BotProfiles.MIN_ELO = 250
BotProfiles.MAX_ELO = 2400
BotProfiles.ELO_STEP = 50
BotProfiles.DEFAULT_ELO = 1200
BotProfiles.DEFAULT_ID = "club" :: BotProfileId

type EloAnchor = {
	elo: number,
	maxDepth: number,
	timeLimitMs: number,
	temperature: number,
	maxCpDrop: number,
	blunderRate: number,
	bookMaxPlies: number,
}

local ANCHORS: { EloAnchor } = {
	{ elo = 250, maxDepth = 1, timeLimitMs = 150, temperature = 280, maxCpDrop = 450, blunderRate = 0.40, bookMaxPlies = 0 },
	{ elo = 400, maxDepth = 1, timeLimitMs = 150, temperature = 230, maxCpDrop = 380, blunderRate = 0.34, bookMaxPlies = 0 },
	{ elo = 600, maxDepth = 1, timeLimitMs = 180, temperature = 175, maxCpDrop = 290, blunderRate = 0.24, bookMaxPlies = 0 },
	{ elo = 800, maxDepth = 2, timeLimitMs = 220, temperature = 135, maxCpDrop = 220, blunderRate = 0.16, bookMaxPlies = 0 },
	{ elo = 1000, maxDepth = 2, timeLimitMs = 300, temperature = 95, maxCpDrop = 160, blunderRate = 0.10, bookMaxPlies = 4 },
	{ elo = 1200, maxDepth = 3, timeLimitMs = 380, temperature = 72, maxCpDrop = 120, blunderRate = 0.07, bookMaxPlies = 6 },
	{ elo = 1400, maxDepth = 4, timeLimitMs = 500, temperature = 48, maxCpDrop = 80, blunderRate = 0.03, bookMaxPlies = 8 },
	{ elo = 1600, maxDepth = 5, timeLimitMs = 600, temperature = 24, maxCpDrop = 45, blunderRate = 0.01, bookMaxPlies = 12 },
	{ elo = 1800, maxDepth = 6, timeLimitMs = 800, temperature = 12, maxCpDrop = 25, blunderRate = 0.00, bookMaxPlies = 99 },
	{ elo = 2000, maxDepth = 8, timeLimitMs = 1000, temperature = 0, maxCpDrop = 0, blunderRate = 0.00, bookMaxPlies = 99 },
	{ elo = 2200, maxDepth = 10, timeLimitMs = 1500, temperature = 0, maxCpDrop = 0, blunderRate = 0.00, bookMaxPlies = 99 },
	{ elo = 2400, maxDepth = 14, timeLimitMs = 2000, temperature = 0, maxCpDrop = 0, blunderRate = 0.00, bookMaxPlies = 99 },
}

local function lerp(a: number, b: number, t: number): number
	return a + (b - a) * t
end

function BotProfiles.ClampElo(elo: any): number
	if typeof(elo) ~= "number" or elo ~= elo then
		return BotProfiles.DEFAULT_ELO
	end
	return math.clamp(math.floor(elo + 0.5), BotProfiles.MIN_ELO, BotProfiles.MAX_ELO)
end

function BotProfiles.GetTierInfo(elo: number): (BotProfileId, string, string)
	local e = BotProfiles.ClampElo(elo)
	if e < 600 then
		return "beginner", "Beginner", "chess.elo.desc_beginner"
	elseif e < 1000 then
		return "casual", "Novice", "chess.elo.desc_novice"
	elseif e < 1400 then
		return "club", "Club Player", "chess.elo.desc_club"
	elseif e < 1800 then
		return "expert", "Expert", "chess.elo.desc_expert"
	elseif e < 2200 then
		return "master", "Master", "chess.elo.desc_master"
	else
		return "grandmaster", "Grandmaster", "chess.elo.desc_gm"
	end
end

local PRESET_DEFS: { { id: BotProfileId, name: string, elo: number, eloLabel: string } } = {
	{ id = "beginner", name = "Beginner", elo = 400, eloLabel = "400" },
	{ id = "casual", name = "Casual", elo = 800, eloLabel = "800" },
	{ id = "club", name = "Club Player", elo = 1200, eloLabel = "1200" },
	{ id = "expert", name = "Expert", elo = 1600, eloLabel = "1600" },
	{ id = "master", name = "Master", elo = 2000, eloLabel = "2000" },
	{ id = "grandmaster", name = "Grandmaster", elo = 2400, eloLabel = "2400+" },
}

local presetByElo: { [number]: { id: BotProfileId, name: string, elo: number, eloLabel: string } } = {}
for _, def in ipairs(PRESET_DEFS) do
	presetByElo[def.elo] = def
end

-- Continuous Elo -> SearchEngine configuration (supports any Elo from 250 to 2400+)
function BotProfiles.GetConfigForElo(elo: number): BotProfileConfig
	local e = BotProfiles.ClampElo(elo)

	local lo = ANCHORS[1]
	local hi = ANCHORS[#ANCHORS]
	for i = 1, #ANCHORS - 1 do
		if e >= ANCHORS[i].elo and e <= ANCHORS[i + 1].elo then
			lo = ANCHORS[i]
			hi = ANCHORS[i + 1]
			break
		end
	end

	local span = math.max(1, hi.elo - lo.elo)
	local t = math.clamp((e - lo.elo) / span, 0, 1)

	local maxDepth = math.floor(lerp(lo.maxDepth, hi.maxDepth, t) + 0.5)
	local timeLimitMs = math.floor(lerp(lo.timeLimitMs, hi.timeLimitMs, t) + 0.5)
	local temperature = math.floor(lerp(lo.temperature, hi.temperature, t) + 0.5)
	local maxCpDrop = math.floor(lerp(lo.maxCpDrop, hi.maxCpDrop, t) + 0.5)
	local blunderRate = math.floor(lerp(lo.blunderRate, hi.blunderRate, t) * 1000 + 0.5) / 1000
	local bookMaxPlies = math.floor(lerp(lo.bookMaxPlies, hi.bookMaxPlies, t) + 0.5)
	local useBook = (e >= 1000 and bookMaxPlies > 0)

	-- Strict Quiescence gating for realistic low-Elo play:
	--   < 800: OFF (0) | 800..949: 1 ply | 950..1099: 2 ply | >= 1100: Full (64)
	local qMaxPly = 64
	if e < 800 then
		qMaxPly = 0
	elseif e < 950 then
		qMaxPly = 1
	elseif e < 1100 then
		qMaxPly = 2
	end

	-- 2200+ Grandmaster tier runs 100% pure zero-overhead Native search
	if e >= 2200 then
		temperature = 0
		maxCpDrop = 0
		blunderRate = 0
	end

	local preset = presetByElo[e]
	local tierId, tierName, tierKey = BotProfiles.GetTierInfo(e)
	local id: BotProfileId = if preset then preset.id else tierId
	local name = if preset then preset.name else tierName
	local eloLabel = if preset then preset.eloLabel else (if e >= 2400 then "2400+" else tostring(e))

	return {
		id = id,
		name = name,
		elo = e,
		eloLabel = eloLabel,
		tierKey = tierKey,
		useBook = useBook,
		bookMaxPlies = bookMaxPlies,
		maxDepth = maxDepth,
		qMaxPly = qMaxPly,
		timeLimitMs = timeLimitMs,
		temperature = temperature,
		maxCpDrop = maxCpDrop,
		blunderRate = blunderRate,
		evalNoise = 0,
		blunderChance = blunderRate,
		allowMateBlunder = (e < 600),
	}
end

-- Build the 6 Preset Bot profiles from the calibrated curve
BotProfiles.List = {} :: { BotProfileConfig }
local byId: { [string]: BotProfileConfig } = {}
for _, def in ipairs(PRESET_DEFS) do
	local cfg = BotProfiles.GetConfigForElo(def.elo)
	table.insert(BotProfiles.List, cfg)
	byId[def.id] = cfg
end

function BotProfiles.IsValidId(id: any): boolean
	return typeof(id) == "string" and byId[id] ~= nil
end

function BotProfiles.IsValidElo(elo: any): boolean
	return typeof(elo) == "number" and elo == elo and elo >= BotProfiles.MIN_ELO and elo <= BotProfiles.MAX_ELO
end

function BotProfiles.Get(id: any): BotProfileConfig
	if typeof(id) == "string" and byId[id] ~= nil then
		return byId[id]
	end
	return byId[BotProfiles.DEFAULT_ID]
end

function BotProfiles.FindPresetByElo(elo: number): BotProfileConfig?
	local e = BotProfiles.ClampElo(elo)
	local def = presetByElo[e]
	if def then
		return byId[def.id]
	end
	return nil
end

function BotProfiles.FormatDisplayName(profile: BotProfileConfig): string
	return string.format("%s (%s)", profile.name, profile.eloLabel)
end

function BotProfiles.FormatEloDisplay(elo: number): string
	local cfg = BotProfiles.GetConfigForElo(elo)
	return BotProfiles.FormatDisplayName(cfg)
end

return BotProfiles
