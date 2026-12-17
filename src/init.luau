--!strict
-- Layer 2: Public Facade for winchess-luau-engine (Dual-Runtime: Roblox + Lune 0.11.2)
-- Wraps Core + Engine + Analysis into a clean, stable, high-level API.

local Core = require("@self/Core")
local EngineModule = require("@self/Engine")
local Analysis = require("@self/Analysis")

local Types = Core.Types
local Position = Core.Position
local MoveGen = Core.MoveGen
local SearchEngine = EngineModule.SearchEngine
local NNUE = EngineModule.NNUE
local HCE = EngineModule.HCE
local OpeningBook = EngineModule.OpeningBook
local BotProfiles = EngineModule.BotProfiles
local MoveClassifier = Analysis.MoveClassifier
local GameReviewer = Analysis.GameReviewer

local PROMO_CHAR_MAP: { [string]: number } = {
	n = Types.KNIGHT,
	b = Types.BISHOP,
	r = Types.ROOK,
	q = Types.QUEEN,
}

local function applyUciMove(pos: Types.Position, uci: string): boolean
	if #uci < 4 then
		return false
	end
	local fromSq = Types.AlgebraicToSquare(string.sub(uci, 1, 2))
	local toSq = Types.AlgebraicToSquare(string.sub(uci, 3, 4))
	if not fromSq or not toSq then
		return false
	end
	local promo: number? = nil
	if #uci >= 5 then
		promo = PROMO_CHAR_MAP[string.lower(string.sub(uci, 5, 5))]
	end
	local mv = MoveGen.FindLegalMove(pos, fromSq, toSq, promo)
	if not mv then
		return false
	end
	Position.MakeMove(pos, mv)
	return true
end

export type EngineConfig = {
	hashMB: number?,
	useNNUE: boolean?,
	useBook: boolean?,
}

export type SearchParams = {
	movetimeMs: number?,
	depth: number?,
	elo: number?,
	multiPV: number?,
	useBook: boolean?,
}

export type SearchOutput = {
	bestMove: string,
	secondBestMove: string?,
	scoreCp: number,
	secondBestScoreCp: number?,
	depth: number,
	nodes: number,
	nps: number,
	pv: { string },
}

local Engine = {}
Engine.__index = Engine

-- Re-export submodules for advanced users
Engine.Core = Core
Engine.Engine = EngineModule
Engine.Search = SearchEngine
Engine.NNUE = NNUE
Engine.HCE = HCE
Engine.OpeningBook = OpeningBook
Engine.BotProfiles = BotProfiles
Engine.Analysis = Analysis
Engine.MoveClassifier = MoveClassifier
Engine.GameReviewer = GameReviewer
Engine.packedToUci = EngineModule.packedToUci

function Engine.new(config: EngineConfig?)
	local cfg = config or ({} :: EngineConfig)
	local useNNUE = if cfg.useNNUE ~= nil then cfg.useNNUE else true
	local evalInst = if useNNUE then NNUE.new() else HCE.new()
	local scratch = SearchEngine.CreateScratch(cfg.hashMB or 16, evalInst)

	local self = setmetatable({
		scratch = scratch,
		evaluator = evalInst,
		pos = Position.Start(),
		useBook = if cfg.useBook ~= nil then cfg.useBook else false,
	}, Engine)
	return self
end

function Engine:reset()
	self.pos = Position.Start()
	SearchEngine.ClearTT(self.scratch)
end

function Engine:setPosition(fen: string, movesUci: { string }?): boolean
	local parsed = if fen == "startpos" then Position.Start() else Position.FromFEN(fen)
	if not parsed then
		return false
	end
	if movesUci then
		for _, uci in ipairs(movesUci) do
			if not applyUciMove(parsed, uci) then
				return false
			end
		end
	end
	self.pos = parsed
	return true
end

function Engine:getLegalMoves(): { string }
	local moves = MoveGen.LegalMoves(self.pos)
	local out = table.create(#moves)
	for i, m in ipairs(moves) do
		local packed = Types.PackMove(m.from, m.to, m.promo or 0, m.flags)
		out[i] = EngineModule.packedToUci(packed)
	end
	return out
end

function Engine:evaluate(): number
	self.evaluator:reset(self.pos)
	return self.evaluator:evaluate(self.pos)
end

function Engine:search(opts: SearchParams?): SearchOutput
	local o = opts or ({} :: SearchParams)
	local allowBook = (o.useBook == true) or (o.useBook == nil and self.useBook)

	if allowBook and not o.multiPV then
		local bookPacked, bookUci = OpeningBook.Probe(self.pos.hashLo, self.pos.hashHi)
		if bookPacked and bookUci then
			return {
				bestMove = bookUci,
				secondBestMove = nil,
				scoreCp = 0,
				secondBestScoreCp = nil,
				depth = 0,
				nodes = 0,
				nps = 0,
				pv = { bookUci },
			}
		end
	end

	local searchOpts: SearchEngine.SearchOptions = {
		maxDepth = o.depth,
		timeLimitMs = o.movetimeMs,
		multiPV = o.multiPV,
	}

	if o.elo then
		local prof = BotProfiles.GetConfigForElo(o.elo)
		searchOpts.maxDepth = o.depth or prof.maxDepth
		searchOpts.timeLimitMs = o.movetimeMs or prof.timeLimitMs
		searchOpts.qMaxPly = prof.qMaxPly
		searchOpts.temperature = prof.temperature
		searchOpts.maxCpDrop = prof.maxCpDrop
		searchOpts.blunderRate = prof.blunderRate
		searchOpts.allowMateBlunder = prof.allowMateBlunder
	end

	local res = SearchEngine.Search(self.pos, searchOpts, self.scratch)
	local elapsedSec = math.max(res.cpuTimeMs / 1000, 0.001)
	local pvUci = table.create(#res.pv)
	for i, mv in ipairs(res.pv) do
		pvUci[i] = EngineModule.packedToUci(mv)
	end

	return {
		bestMove = EngineModule.packedToUci(res.bestMove),
		secondBestMove = if res.secondBestMove ~= 0 then EngineModule.packedToUci(res.secondBestMove) else nil,
		scoreCp = res.score,
		secondBestScoreCp = if res.secondBestMove ~= 0 then res.secondBestScore else nil,
		depth = res.depth,
		nodes = res.nodes,
		nps = math.floor(res.nodes / elapsedSec),
		pv = pvUci,
	}
end

function Engine:getHints(opts: { movetimeMs: number?, depth: number?, multiPV: number? }?): SearchOutput
	local o = opts or {}
	return self:search({
		movetimeMs = o.movetimeMs or 250,
		depth = o.depth or 10,
		multiPV = o.multiPV or 2,
		useBook = false,
	})
end

function Engine:reviewGame(
	movesUci: { string },
	opts: GameReviewer.ReviewOptions?
): GameReviewer.ReviewResult
	return GameReviewer.ReviewGame(movesUci, opts, self.scratch)
end

return Engine
