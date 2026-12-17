--!strict
-- Public Facade for Unified Pure Luau ChessEngine (Dual-Runtime: Lune CLI + Roblox)

local ChessCore = require("./Core")
local SearchEngine = require("@self/SearchEngine")
local TranspositionTable = require("@self/TranspositionTable")
local TimeManager = require("@self/TimeManager")
local PeSTO = require("@self/Eval/PeSTO")
local HCE = require("@self/Eval/HCE")
local NNUE = require("@self/Eval/NNUE")
local EvalInterface = require("@self/Eval/EvalInterface")
local BotProfiles = require("@self/BotProfiles")
local OpeningBook = require("@self/OpeningBook")
local MoveClassifier = require("./Analysis/MoveClassifier")

local Types = ChessCore.Types
local MATE_SCORE = TranspositionTable.MATE_SCORE
local MATE_THRESHOLD = 29000

local PROMO_CHARS: { [number]: string } = {
	[Types.KNIGHT] = "n",
	[Types.BISHOP] = "b",
	[Types.ROOK] = "r",
	[Types.QUEEN] = "q",
}

local function packedToUci(mv: number): string
	if mv == 0 then
		return "0000"
	end
	local fromSq = Types.UnpackFrom(mv)
	local toSq = Types.UnpackTo(mv)
	local promo = Types.UnpackPromo(mv)
	local s = Types.SquareToAlgebraic(fromSq) .. Types.SquareToAlgebraic(toSq)
	if promo ~= 0 then
		s ..= PROMO_CHARS[promo] or ""
	end
	return s
end

local ChessEngine = {
	SearchEngine = SearchEngine,
	TranspositionTable = TranspositionTable,
	TimeManager = TimeManager,
	PeSTO = PeSTO,
	HCE = HCE,
	NNUE = NNUE,
	EvalInterface = EvalInterface,
	BotProfiles = BotProfiles,
	OpeningBook = OpeningBook,
	MoveClassifier = MoveClassifier,
	packedToUci = packedToUci,
}

function ChessEngine.create(config: { hashMB: number?, evaluator: (EvalInterface.Evaluator | string)?, useBook: boolean? }?)
	local cfg = config or {}
	local scratch = SearchEngine.CreateScratch(cfg.hashMB or 16, cfg.evaluator)
	local useBook = if cfg.useBook ~= nil then cfg.useBook else false

	local instance = {}

	function instance:newGame()
		SearchEngine.ClearTT(scratch)
	end

	function instance:setHashMB(mb: number)
		scratch.tt = TranspositionTable.TT.new(mb)
	end

	function instance:setUseBook(enabled: boolean)
		useBook = enabled
	end

	function instance:setEvaluator(evalOrName: (EvalInterface.Evaluator | string)?)
		scratch.evaluator = SearchEngine.ResolveEvaluator(evalOrName)
		SearchEngine.ClearTT(scratch)
	end

	function instance:go(
		pos: Types.Position,
		limits: (SearchEngine.SearchOptions & { useBook: boolean? })?,
		hooks: SearchEngine.SearchHooks?
	): (string?, SearchEngine.SearchResult?)
		local allowBook = useBook and (limits == nil or limits.useBook ~= false)
		if allowBook then
			local bookPacked, bookUci = OpeningBook.Probe(pos.hashLo, pos.hashHi)
			if bookPacked ~= nil and bookUci ~= nil then
				if hooks and hooks.onProgress then
					hooks.onProgress({
						depth = 0,
						score = 0,
						nodes = 0,
						timeMs = 0,
						nps = 0,
						pv = { bookPacked },
						bestMove = bookPacked,
					})
				elseif not hooks then
					print(string.format("info depth 0 score cp 0 nodes 0 time 0 pv %s", bookUci))
				end
				return bookUci, nil
			end
		end
		local mergedHooks: SearchEngine.SearchHooks = {
			shouldStop = if hooks then hooks.shouldStop else nil,
			onProgress = if hooks and hooks.onProgress
				then hooks.onProgress
				else function(info: SearchEngine.SearchProgress)
					local scoreStr: string
					if math.abs(info.score) >= MATE_THRESHOLD then
						local dist = MATE_SCORE - math.abs(info.score)
						local mateIn = math.max(1, math.ceil(dist / 2))
						scoreStr = if info.score > 0 then ("mate " .. tostring(mateIn)) else ("mate -" .. tostring(mateIn))
					else
						scoreStr = "cp " .. tostring(math.floor(info.score))
					end

					local pvParts: { string } = {}
					for _, mv in ipairs(info.pv) do
						table.insert(pvParts, packedToUci(mv))
					end
					local pvStr = if #pvParts > 0 then (" pv " .. table.concat(pvParts, " ")) else ""
					print(string.format(
						"info depth %d score %s nodes %d time %d nps %d%s",
						info.depth,
						scoreStr,
						info.nodes,
						info.timeMs,
						info.nps,
						pvStr
					))
				end,
		}

		local res = SearchEngine.Search(pos, limits, scratch, mergedHooks)
		local bestStr = if res.packedMove ~= 0 then packedToUci(res.packedMove) else nil
		return bestStr, res
	end

	return instance
end

return ChessEngine
