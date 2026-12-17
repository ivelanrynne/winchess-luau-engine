--!native
--!optimize 2
--!strict
-- Unified Pure Luau SearchEngine (Dual-Runtime: Lune CLI + Roblox Client/Server)
-- Iterative Deepening + PVS (Alpha-Beta) + Quiescence (MVV-LVA) + Buffer TT + Killers + History + In-Tree Draw Detection

local ChessCore = require("../Core")
local TranspositionTable = require("./TranspositionTable")
local TimeManager = require("./TimeManager")
local PeSTO = require("./Eval/PeSTO")
local HCE = require("./Eval/HCE")
local NNUE = require("./Eval/NNUE")
local EvalInterface = require("./Eval/EvalInterface")
local SEE = require("./SEE")

local Types = ChessCore.Types
local Position = ChessCore.Position
local MoveGen = ChessCore.MoveGen
local GameRules = ChessCore.GameRules
local Zobrist = ChessCore.Zobrist

local TT = TranspositionTable.TT
local MATE_SCORE = TranspositionTable.MATE_SCORE
local EVAL_NONE = TranspositionTable.EVAL_NONE
local MATE_THRESHOLD = 29000
local INF = 31000
local MAX_PLY = 128

local BOUND_EXACT = 1
local BOUND_LOWER = 2
local BOUND_UPPER = 3

-- SPSA Tunable Search Parameters (primitive upvalues for zero-overhead hot-path reads)
local P_RFP_IMP = 65
local P_RFP_NONIMP = 85
local P_RAZOR_MARGIN = 250
local P_PROBCUT_MARGIN = 180
local P_FUTILITY_BASE = 100
local P_FUTILITY_STEP = 95
local P_HIST_LEAF_MULT = 2000
local P_SEE_QUIET = -25
local P_SEE_CAP = -90
local P_LMR_BASE_X100 = 75
local P_LMR_DIV_X100 = 225
local P_SINGULAR_X10 = 20

-- Precomputed LMR reduction table [depth 1..64][moveCount 1..64]
local LMR_TABLE: { { number } } = table.create(64)
for d = 1, 64 do
	LMR_TABLE[d] = table.create(64, 0)
end

local function rebuildLmrTable()
	local base = P_LMR_BASE_X100 / 100
	local div = P_LMR_DIV_X100 / 100
	for d = 1, 64 do
		local row = LMR_TABLE[d]
		local logD = math.log(d)
		for m = 1, 64 do
			row[m] = math.max(1, math.floor(base + logD * math.log(m) / div))
		end
	end
end

rebuildLmrTable()

local band = bit32.band
local rshift = bit32.rshift
local readi8 = buffer.readi8
local readi16 = buffer.readi16
local writei16 = buffer.writei16
local readu32 = buffer.readu32
local writeu32 = buffer.writeu32
local abs = math.abs
local min = math.min
local max = math.max
local floor = math.floor
local clamp = math.clamp

local MAX_HISTORY = 16384
local HIST_LMR_DIV = max(floor(MAX_HISTORY / 4), 1)
local CORR_TABLE_SIZE = 16384
local CORR_TABLE_MASK = 16383

local FLAG_CAPTURE = Types.FLAG_CAPTURE
local FLAG_EN_PASSANT = Types.FLAG_EN_PASSANT
local FLAG_PROMOTION = Types.FLAG_PROMOTION
local PAWN = Types.PAWN

local PIECE_CP = {
	[1] = 100,
	[2] = 320,
	[3] = 330,
	[4] = 500,
	[5] = 900,
	[6] = 20000,
}

export type SearchProgress = {
	depth: number,
	score: number,
	nodes: number,
	timeMs: number,
	nps: number,
	pv: { number },
	bestMove: number,
}

export type SearchHooks = {
	shouldStop: (() -> boolean)?,
	onProgress: ((info: SearchProgress) -> ())?,
	maybeYield: (() -> number?)?,
}

export type SearchOptions = {
	maxDepth: number?,
	minDepth: number?,
	timeLimitMs: number?,
	softLimitMs: number?,
	hardLimitMs: number?,
	movetime: number?,
	wtime: number?,
	btime: number?,
	winc: number?,
	binc: number?,
	maxNodes: number?,
	qMaxPly: number?,
	multiPV: number?,
	computeSecondBest: boolean?,
	temperature: number?,
	maxCpDrop: number?,
	blunderRate: number?,
	blunderChance: number?,
	allowMateBlunder: boolean?,
	seed: number?,
	jobId: number?,
	cancelTable: any?,
	cancelKey: string?,
	evaluator: EvalInterface.Evaluator?,
}

export type SearchScratch = {
	tt: TranspositionTable.TT,
	pseudoBuf: { number },
	scoreBuf: { number },
	undoStack: Types.FastUndoStack,
	killers1: { number },
	killers2: { number },
	history: { number },
	pathHashHi: { number },
	pathHashLo: { number },
	correctionTable: buffer,
	staticEvalStack: { number },
	quietTriedStack: { number },
	counterMoves: buffer,
	moveStack: { number },
	pvPseudoBuf: { number },
	rootMoveNodes: buffer,
	evaluator: EvalInterface.Evaluator,
}

export type SearchResult = {
	packedMove: number,
	bestMove: number,
	score: number,
	whiteScoreCp: number,
	secondBestMove: number,
	secondBestScore: number,
	legalMoveCount: number,
	depth: number,
	nodes: number,
	qNodes: number,
	ttHits: number,
	yields: number,
	aborted: boolean,
	cpuTimeMs: number,
	pv: { number },
}

local SearchEngine = {}

local function resolveEvaluator(evalOrName: (EvalInterface.Evaluator | string)?): EvalInterface.Evaluator
	if evalOrName == nil then
		return NNUE.new()
	elseif type(evalOrName) == "string" then
		if evalOrName == "nnue" then
			return NNUE.new()
		elseif evalOrName == "hce" then
			return HCE.new()
		elseif evalOrName == "pesto" then
			return PeSTO.new()
		end
		error("Unknown evaluator name: " .. evalOrName)
	end
	return evalOrName :: EvalInterface.Evaluator
end

function SearchEngine.ResolveEvaluator(evalOrName: (EvalInterface.Evaluator | string)?): EvalInterface.Evaluator
	return resolveEvaluator(evalOrName)
end

function SearchEngine.CreateScratch(ttSizeOrEntries: number?, evaluator: (EvalInterface.Evaluator | string)?): SearchScratch
	local mb = 16
	if ttSizeOrEntries ~= nil then
		if ttSizeOrEntries > 256 then
			mb = math.max(1, math.floor((ttSizeOrEntries * 16) / (1024 * 1024)))
		else
			mb = math.max(1, math.floor(ttSizeOrEntries))
		end
	end

	return {
		tt = TT.new(mb),
		pseudoBuf = table.create(MAX_PLY * 256, 0),
		scoreBuf = table.create(MAX_PLY * 256, 0),
		undoStack = Types.CreateFastUndoStack(MAX_PLY),
		killers1 = table.create(MAX_PLY, 0),
		killers2 = table.create(MAX_PLY, 0),
		history = table.create(12 * 64, 0),
		pathHashHi = table.create(MAX_PLY, 0),
		pathHashLo = table.create(MAX_PLY, 0),
		correctionTable = buffer.create(2 * CORR_TABLE_SIZE * 2),
		staticEvalStack = table.create(MAX_PLY, EVAL_NONE),
		quietTriedStack = table.create(MAX_PLY * 64, 0),
		counterMoves = buffer.create(2 * 4096 * 4),
		moveStack = table.create(MAX_PLY, 0),
		pvPseudoBuf = table.create(256, 0),
		rootMoveNodes = buffer.create(4096 * 4),
		evaluator = resolveEvaluator(evaluator),
	}
end

function SearchEngine.ClearTT(scratch: SearchScratch)
	scratch.tt:clear()
	buffer.fill(scratch.correctionTable, 0, 0)
	buffer.fill(scratch.counterMoves, 0, 0)
	for i = 1, MAX_PLY do
		scratch.killers1[i] = 0
		scratch.killers2[i] = 0
		scratch.staticEvalStack[i] = EVAL_NONE
		scratch.moveStack[i] = 0
	end
	for i = 1, 12 * 64 do
		scratch.history[i] = 0
	end
end

local function scoreMoveOrdering(
	pos: Types.Position,
	mv: number,
	ttMove: number,
	k1: number,
	k2: number,
	cmMove: number,
	history: { number }
): number
	if mv == ttMove then
		return 1000000
	end

	local flags = rshift(mv, 15)
	if band(flags, FLAG_CAPTURE) ~= 0 or band(flags, FLAG_PROMOTION) ~= 0 then
		local isPromo = band(flags, FLAG_PROMOTION) ~= 0
		local mvvLva = 0
		if band(flags, FLAG_CAPTURE) ~= 0 then
			local toSq = band(rshift(mv, 6), 63)
			local victim = readi8(pos.boardBuf, toSq)
			local victimType = if victim < 0 then -victim else victim
			if band(flags, FLAG_EN_PASSANT) ~= 0 then
				victimType = PAWN
			end
			local fromSq = band(mv, 63)
			local attacker = readi8(pos.boardBuf, fromSq)
			local attackerType = if attacker < 0 then -attacker else attacker
			local vVal = PIECE_CP[victimType] or 100
			local aVal = PIECE_CP[attackerType] or 100
			mvvLva = vVal * 16 - aVal
		end
		if isPromo then
			local promo = band(rshift(mv, 12), 7)
			return 300000 + mvvLva + (PIECE_CP[promo] or 900)
		end
		if SEE.EvaluatePacked(pos, mv) >= 0 then
			return 200000 + mvvLva
		end
		return -100000 + mvvLva
	end

	if mv == k1 then
		return 90000
	end
	if mv == k2 then
		return 80000
	end
	if cmMove ~= 0 and mv == cmMove then
		return 70000
	end

	local fromSq = band(mv, 63)
	local toSq = band(rshift(mv, 6), 63)
	local piece = readi8(pos.boardBuf, fromSq)
	if piece ~= 0 then
		local idx12 = if piece > 0 then piece else (6 - piece)
		return history[(idx12 - 1) * 64 + toSq + 1] or 0
	end
	return 0
end

local function pickBestMove(pseudoBuf: { number }, scoreBuf: { number }, startIdx: number, endIdx: number, curIdx: number): number
	local bestIdx = curIdx
	local bestScore = scoreBuf[curIdx]
	for j = curIdx + 1, endIdx do
		local s = scoreBuf[j]
		if s > bestScore then
			bestScore = s
			bestIdx = j
		end
	end
	if bestIdx ~= curIdx then
		local tmpM = pseudoBuf[curIdx]
		pseudoBuf[curIdx] = pseudoBuf[bestIdx]
		pseudoBuf[bestIdx] = tmpM
		scoreBuf[bestIdx] = scoreBuf[curIdx]
		scoreBuf[curIdx] = bestScore
	end
	return pseudoBuf[curIdx]
end

local function isRepetitionInSearch(
	pos: Types.Position,
	ply: number,
	pathHashHi: { number },
	pathHashLo: { number }
): boolean
	local curHi = pos.hashHi
	local curLo = pos.hashLo

	-- 2-fold within current search tree path
	for p = ply - 2, 1, -2 do
		if pathHashHi[p] == curHi and pathHashLo[p] == curLo then
			return true
		end
	end

	-- Also check game history up to last irreversible move (for 3-fold or 2-fold repetition into game history)
	local hist = pos.history
	local histCount = 0
	for i = #hist, 1, -1 do
		local u = hist[i]
		if u.hashHi == curHi and u.hashLo == curLo then
			histCount += 1
			if histCount >= 1 then
				-- Seen in game history AND now in search (at least 2nd time in search/game)
				return true
			end
		end
		if u.capturedPiece ~= 0 or Types.PieceType(u.movedPiece) == PAWN then
			break
		end
	end

	return false
end

local function extractPV(pos: Types.Position, scratch: SearchScratch, rootBestMove: number, maxLen: number): { number }
	local pv: { number } = {}
	if rootBestMove == 0 then
		return pv
	end

	local tt = scratch.tt
	local undoStack = scratch.undoStack
	local pseudo = scratch.pvPseudoBuf
	local pathHashHi = scratch.pathHashHi
	local pathHashLo = scratch.pathHashLo
	local limit = min(maxLen, MAX_PLY - 2)
	local applied = 0
	local curMove = rootBestMove

	for ply = 1, limit do
		if curMove == 0 then
			break
		end
		local curHi = pos.hashHi
		local curLo = pos.hashLo
		local repeated = false
		for k = 1, applied do
			if pathHashHi[k] == curHi and pathHashLo[k] == curLo then
				repeated = true
				break
			end
		end
		if repeated then
			break
		end
		pathHashHi[ply] = curHi
		pathHashLo[ply] = curLo

		-- Verify move is pseudo/legal in current pos
		local pEnd = MoveGen.GeneratePseudoPacked(pos, pseudo, 1)
		local found = false
		for i = 1, pEnd do
			if pseudo[i] == curMove then
				Position.MakeMovePacked(pos, curMove, undoStack, ply)
				local moverWasWhite = (pos.turn == "Black")
				local kSq = if moverWasWhite then pos.whiteKingSq else pos.blackKingSq
				if not MoveGen.IsAttackedByWhite(pos.boardBuf, kSq, pos.turn == "White") then
					found = true
					applied += 1
					table.insert(pv, curMove)
				else
					Position.UnmakeMovePacked(pos, undoStack, ply)
				end
				break
			end
		end
		if not found then
			break
		end

		local hit, _d, _b, _s, _se, ttMove = tt:probe(pos.hashLo, pos.hashHi, ply + 1)
		if not hit or ttMove == 0 then
			break
		end
		curMove = ttMove
	end

	for ply = applied, 1, -1 do
		Position.UnmakeMovePacked(pos, undoStack, ply)
	end

	return pv
end

function SearchEngine.Search(
	pos: Types.Position,
	opts: SearchOptions?,
	scratchArg: SearchScratch?,
	hooks: SearchHooks?
): SearchResult
	local options = opts or ({} :: SearchOptions)
	local scratch = scratchArg or SearchEngine.CreateScratch(16)
	local tt = scratch.tt
	local pseudoBuf = scratch.pseudoBuf
	local scoreBuf = scratch.scoreBuf
	local undoStack = scratch.undoStack
	local killers1 = scratch.killers1
	local killers2 = scratch.killers2
	local history = scratch.history
	local pathHashHi = scratch.pathHashHi
	local pathHashLo = scratch.pathHashLo
	local correctionTable = scratch.correctionTable
	local staticEvalStack = scratch.staticEvalStack
	local quietTriedStack = scratch.quietTriedStack
	local counterMoves = scratch.counterMoves
	local moveStack = scratch.moveStack
	local rootMoveNodes = scratch.rootMoveNodes
	buffer.fill(rootMoveNodes, 0, 0)
	local evaluator = options.evaluator or scratch.evaluator

	tt:newSearch()
	for i = 1, MAX_PLY do
		killers1[i] = 0
		killers2[i] = 0
		staticEvalStack[i] = EVAL_NONE
		moveStack[i] = 0
	end
	-- Decay history gently toward 0 between searches
	for i = 1, 12 * 64 do
		local h = history[i]
		if h > 0 then
			history[i] = floor(h / 2)
		elseif h < 0 then
			history[i] = -floor(-h / 2)
		end
	end

	evaluator:reset(pos)

	local externalStop = if hooks then hooks.shouldStop else nil
	local maybeYield = if hooks then hooks.maybeYield else nil
	local cancelTable = options.cancelTable
	local cancelKey = options.cancelKey
	local jobId = options.jobId

	local combinedStop: (() -> boolean)? = nil
	if externalStop ~= nil or (cancelTable ~= nil and cancelKey ~= nil and jobId ~= nil) then
		combinedStop = function(): boolean
			if externalStop and externalStop() then
				return true
			end
			if cancelTable ~= nil and cancelKey ~= nil and jobId ~= nil then
				if (cancelTable :: any)[cancelKey] ~= jobId then
					return true
				end
			end
			return false
		end
	end

	local timeMgr = TimeManager.new({
		movetime = options.movetime,
		timeLimitMs = options.timeLimitMs,
		softLimitMs = options.softLimitMs,
		hardLimitMs = options.hardLimitMs,
		wtime = options.wtime,
		btime = options.btime,
		winc = options.winc,
		binc = options.binc,
		maxDepth = options.maxDepth,
		maxNodes = options.maxNodes,
	}, pos.turn == "White", combinedStop, maybeYield)

	local maxDepth = math.clamp(options.maxDepth or 64, 1, MAX_PLY - 8)
	local qMaxPly = options.qMaxPly or 24
	local multiPV = if options.computeSecondBest then 2 else (options.multiPV or 1)

	local nodes = 0
	local qNodes = 0
	local ttHits = 0
	local rootDepth = 0
	local rootExcludedBestMove = 0
	local boardBuf = pos.boardBuf

	local function qSearch(alpha: number, beta: number, ply: number, qPly: number): number
		nodes += 1
		qNodes += 1
		if timeMgr:checkNodes(nodes) then
			return 0
		end
		if ply >= MAX_PLY - 2 or qPly >= qMaxPly then
			return evaluator:evaluate(pos)
		end

		local standPat = evaluator:evaluate(pos)
		if standPat >= beta then
			return beta
		end
		if standPat > alpha then
			alpha = standPat
		end

		local inCheck = MoveGen.InCheck(pos)
		local startIdx = (ply - 1) * 256 + 1
		local cEnd = MoveGen.GenerateCapturesPacked(pos, pseudoBuf, startIdx)
		local moverIsWhite = (pos.turn == "White")
		local oppIsWhite = not moverIsWhite

		-- Score captures/promotions only; prune losing captures (SEE < 0)
		local qEnd = startIdx - 1
		for i = startIdx, cEnd do
			local mv = pseudoBuf[i]
			local ord = scoreMoveOrdering(pos, mv, 0, 0, 0, 0, history)
			if ord >= 0 then
				qEnd += 1
				pseudoBuf[qEnd] = mv
				scoreBuf[qEnd] = ord
			end
		end

		for i = startIdx, qEnd do
			local mv = pickBestMove(pseudoBuf, scoreBuf, startIdx, qEnd, i)
			if not inCheck then
				local flags = rshift(mv, 15)
				if band(flags, FLAG_PROMOTION) == 0 then
					local victimType: number
					if band(flags, FLAG_EN_PASSANT) ~= 0 then
						victimType = PAWN
					else
						local victim = readi8(boardBuf, band(rshift(mv, 6), 63))
						victimType = if victim < 0 then -victim else victim
					end
					if standPat + (PIECE_CP[victimType] or 100) + 200 < alpha then
						continue
					end
				end
			end
			Position.MakeMovePacked(pos, mv, undoStack, ply)
			local kSq = if moverIsWhite then pos.whiteKingSq else pos.blackKingSq
			if not MoveGen.IsAttackedByWhite(boardBuf, kSq, oppIsWhite) then
				evaluator:onMakeMove(pos, mv, undoStack, ply)
				local score = -qSearch(-beta, -alpha, ply + 1, qPly + 1)
				evaluator:onUnmakeMove(pos, mv)
				Position.UnmakeMovePacked(pos, undoStack, ply)

				if timeMgr.stopped then
					return 0
				end
				if score >= beta then
					return beta
				end
				if score > alpha then
					alpha = score
				end
			else
				Position.UnmakeMovePacked(pos, undoStack, ply)
			end
		end

		return alpha
	end

	local function alphaBeta(
		depth: number,
		alpha: number,
		beta: number,
		ply: number,
		excludedMove: number,
		allowNull: boolean,
		extCount: number
	): number
		nodes += 1
		if timeMgr:checkNodes(nodes) then
			return 0
		end

		local isRoot = (ply == 1)
		local isPV = (beta - alpha) > 1
		local inCheck = MoveGen.InCheck(pos)

		if not isRoot then
			-- 50-move rule (Checkmate takes priority!)
			if pos.halfmove >= 100 then
				if not MoveGen.HasAnyLegalMove(pos, pseudoBuf, (ply - 1) * 256 + 1, undoStack, ply) then
					return if inCheck then (-MATE_SCORE + ply) else 0
				end
				return 0
			end

			-- Repetition check inside search tree
			if isRepetitionInSearch(pos, ply, pathHashHi, pathHashLo) then
				return 0
			end

			-- Insufficient material
			if GameRules.IsInsufficientMaterial(pos) then
				return 0
			end
		end

		if ply >= MAX_PLY - 2 then
			return evaluator:evaluate(pos)
		end

		-- Check Extension (capped to prevent search explosion; skipped on verification search)
		if inCheck and not isRoot and excludedMove == 0 and extCount < 6 and ply < MAX_PLY - 16 then
			depth += 1
			extCount += 1
		end

		if depth <= 0 then
			return qSearch(alpha, beta, ply, 0)
		end

		pathHashHi[ply] = pos.hashHi
		pathHashLo[ply] = pos.hashLo

		local origAlpha = alpha
		local ttMove = 0
		local ttStaticEval = EVAL_NONE
		local ttHit = false
		local ttDepth = 0
		local ttBound = 0
		local ttScore = 0

		if excludedMove == 0 then
			local hit, pDepth, pBound, pScore, storedStaticEval, storedMove = tt:probe(pos.hashLo, pos.hashHi, ply)
			if hit then
				ttHits += 1
				ttHit = true
				ttDepth = pDepth
				ttBound = pBound
				ttScore = pScore
				ttMove = storedMove
				ttStaticEval = storedStaticEval
				if not isRoot and ttDepth >= depth then
					if ttBound == BOUND_EXACT then
						return ttScore
					elseif ttBound == BOUND_LOWER then
						if ttScore > alpha then
							alpha = ttScore
						end
					elseif ttBound == BOUND_UPPER then
						if ttScore < beta then
							beta = ttScore
						end
					end
					if alpha >= beta then
						return ttScore
					end
				end
			end
		end

		-- Internal Iterative Reductions (IIR)
		if depth >= 4 and ttMove == 0 and excludedMove == 0 then
			depth -= 1
		end

		local moverIsWhite = (pos.turn == "White")
		local oppIsWhite = not moverIsWhite
		local sideIdx = if moverIsWhite then 0 else 1
		local corrSlot = (sideIdx * CORR_TABLE_SIZE + band(pos.pawnHashLo, CORR_TABLE_MASK)) * 2
		local rawStaticEval = EVAL_NONE
		local staticEval = EVAL_NONE
		local improving = false

		if inCheck then
			staticEvalStack[ply] = EVAL_NONE
		else
			rawStaticEval = if ttStaticEval ~= EVAL_NONE then ttStaticEval else evaluator:evaluate(pos)
			local corr = readi16(correctionTable, corrSlot)
			staticEval = clamp(rawStaticEval + floor(corr / 256), -28900, 28900)
			staticEvalStack[ply] = staticEval
			improving = (ply >= 3) and (staticEvalStack[ply - 2] ~= EVAL_NONE) and (staticEval > staticEvalStack[ply - 2])

			if not isRoot and excludedMove == 0 then
				-- Reverse Futility Pruning (RFP) - improving-scaled
				if not isPV and depth <= 6 and abs(beta) < MATE_THRESHOLD - 100 then
					local rfpMargin = (if improving then P_RFP_IMP else P_RFP_NONIMP) * depth
					if staticEval - rfpMargin >= beta then
						return staticEval - rfpMargin
					end
				end

				-- Razoring (non-PV, low depth, safe against mate)
				if not isPV and excludedMove == 0 and depth <= 2 and abs(alpha) < MATE_THRESHOLD - 100 then
					local razorMargin = 200 + P_RAZOR_MARGIN * depth
					if staticEval + razorMargin <= alpha then
						local rScore = qSearch(alpha, alpha + 1, ply, 0)
						if timeMgr.stopped then
							return 0
						end
						if rScore <= alpha then
							return rScore
						end
					end
				end

				-- Null Move Pruning (NMP) - guarded against Zugzwang
				if
					allowNull
					and not isPV
					and depth >= 3
					and staticEval >= beta
					and abs(beta) < MATE_THRESHOLD - 100
					and Position.HasNonPawnMaterial(pos, moverIsWhite)
				then
					local R = if depth >= 6 then 3 else 2
					moveStack[ply] = 0
					Position.MakeNullMove(pos, undoStack, ply)
					local nullScore = -alphaBeta(depth - 1 - R, -beta, -beta + 1, ply + 1, 0, false, extCount)
					Position.UnmakeNullMove(pos, undoStack, ply)
					if timeMgr.stopped then
						return 0
					end
					if nullScore >= beta then
						return if nullScore >= MATE_THRESHOLD - 100 then beta else nullScore
					end
				end

				-- ProbCut (non-PV, depth >= 5, two-stage QSearch + reduced alphaBeta verification)
				if not isPV and depth >= 5 and abs(beta) < MATE_THRESHOLD - 100 then
					local probCutBeta = min(beta + P_PROBCUT_MARGIN, MATE_THRESHOLD - 101)
					if not (ttHit and ttDepth >= depth - 3 and ttScore < probCutBeta) then
						local probCutDepth = depth - 4
						local seeThreshold = probCutBeta - staticEval
						local pcStart = (ply - 1) * 256 + 1
						local pcEnd = MoveGen.GenerateCapturesPacked(pos, pseudoBuf, pcStart)
						for pci = pcStart, pcEnd do
							local pmv = pseudoBuf[pci]
							if SEE.EvaluatePacked(pos, pmv) < seeThreshold then
								continue
							end
							Position.MakeMovePacked(pos, pmv, undoStack, ply)
							local kSq = if moverIsWhite then pos.whiteKingSq else pos.blackKingSq
							if not MoveGen.IsAttackedByWhite(boardBuf, kSq, oppIsWhite) then
								moveStack[ply] = pmv
								evaluator:onMakeMove(pos, pmv, undoStack, ply)
								local pcScore = -qSearch(-probCutBeta, -probCutBeta + 1, ply + 1, 0)
								if not timeMgr.stopped and pcScore >= probCutBeta then
									pcScore = -alphaBeta(probCutDepth, -probCutBeta, -probCutBeta + 1, ply + 1, 0, true, extCount)
								end
								evaluator:onUnmakeMove(pos, pmv)
								Position.UnmakeMovePacked(pos, undoStack, ply)
								if timeMgr.stopped then
									return 0
								end
								if pcScore >= probCutBeta then
									tt:store(pos.hashLo, pos.hashHi, probCutDepth + 1, BOUND_LOWER, pcScore, pmv, rawStaticEval, ply)
									return pcScore
								end
							else
								Position.UnmakeMovePacked(pos, undoStack, ply)
							end
						end
					end
				end
			end
		end

		local cmMove = 0
		local cmSlot = -1
		if ply > 1 then
			local prevMove = moveStack[ply - 1]
			if prevMove ~= 0 then
				local prevFrom = band(prevMove, 63)
				local prevTo = band(rshift(prevMove, 6), 63)
				cmSlot = (sideIdx * 4096 + prevFrom * 64 + prevTo) * 4
				cmMove = readu32(counterMoves, cmSlot)
			end
		end

		local startIdx = (ply - 1) * 256 + 1
		local sliceEnd = ply * 256
		local k1 = killers1[ply]
		local k2 = killers2[ply]

		local pEnd = 0
		local rootIdx = startIdx
		local stage = 0
		local curIdx = startIdx
		local goodEnd = startIdx - 1
		local quietEnd = startIdx - 1
		local badStart = sliceEnd + 1
		local capsGenerated = false
		local quietsGenerated = false
		local killerIdx = 1

		if isRoot then
			pEnd = MoveGen.GeneratePseudoPacked(pos, pseudoBuf, startIdx)
			for i = startIdx, pEnd do
				scoreBuf[i] = scoreMoveOrdering(pos, pseudoBuf[i], ttMove, k1, k2, cmMove, history)
			end
		end

		local canLMP = (not isPV and not inCheck and depth >= 1 and depth <= 3)
		local lmpLimit = if improving then (3 + depth * depth) else floor((3 + depth * depth) / 2)
		local canSeePrune = (not isPV and not inCheck)
		local badCapSeeThreshold = P_SEE_CAP * depth
		local quietSeeThreshold = P_SEE_QUIET * depth * depth
		local canFutilityPrune = (not isPV and not inCheck and depth <= 4 and abs(alpha) < MATE_THRESHOLD - 100 and (staticEval + P_FUTILITY_BASE + P_FUTILITY_STEP * depth) <= alpha)
		local canHLP = (not isPV and not inCheck and depth <= 3)
		local hlpThreshold = -P_HIST_LEAF_MULT * depth
		local quietBase = (ply - 1) * 64
		local quietTriedCount = 0
		local quietSearched = 0

		local legalCount = 0
		local bestScore = -INF
		local bestMove = 0

		while true do
			local mv = 0
			if isRoot then
				if rootIdx > pEnd then
					break
				end
				mv = pickBestMove(pseudoBuf, scoreBuf, startIdx, pEnd, rootIdx)
				rootIdx += 1
				if mv == excludedMove then
					continue
				end
			else
				while mv == 0 do
					if stage == 0 then
						stage = 1
						if ttMove ~= 0 and ttMove ~= excludedMove and MoveGen.IsPseudoLegal(pos, ttMove) then
							mv = ttMove
						end
					elseif stage == 1 then
						if not capsGenerated then
							capsGenerated = true
							local capEnd = MoveGen.GenerateCapturesPacked(pos, pseudoBuf, startIdx)
							for ci = startIdx, capEnd do
								local cmv = pseudoBuf[ci]
								if cmv ~= ttMove and cmv ~= excludedMove then
									local cflags = rshift(cmv, 15)
									local cIsPromo = band(cflags, FLAG_PROMOTION) ~= 0
									local cPromo = if cIsPromo then band(rshift(cmv, 12), 7) else 0
									local mvvLva = 0
									if band(cflags, FLAG_CAPTURE) ~= 0 then
										local cTo = band(rshift(cmv, 6), 63)
										local vic = readi8(boardBuf, cTo)
										local vicType = if vic < 0 then -vic else vic
										if band(cflags, FLAG_EN_PASSANT) ~= 0 then
											vicType = PAWN
										end
										local cFrom = band(cmv, 63)
										local atk = readi8(boardBuf, cFrom)
										local atkType = if atk < 0 then -atk else atk
										mvvLva = (PIECE_CP[vicType] or 100) * 16 - (PIECE_CP[atkType] or 100)
									end
									local seeVal = if (cIsPromo and cPromo == Types.QUEEN) then 900 else SEE.EvaluatePacked(pos, cmv)
									if seeVal >= 0 then
										goodEnd += 1
										pseudoBuf[goodEnd] = cmv
										scoreBuf[goodEnd] = if cIsPromo
											then (300000 + mvvLva + (PIECE_CP[cPromo] or 900))
											else (200000 + mvvLva)
									else
										badStart -= 1
										pseudoBuf[badStart] = cmv
										scoreBuf[badStart] = seeVal
									end
								end
							end
							curIdx = startIdx
						end
						if curIdx <= goodEnd then
							mv = pickBestMove(pseudoBuf, scoreBuf, startIdx, goodEnd, curIdx)
							curIdx += 1
						else
							stage = 2
							killerIdx = 1
						end
					elseif stage == 2 then
						local cand = 0
						if killerIdx == 1 then
							killerIdx = 2
							cand = k1
						elseif killerIdx == 2 then
							killerIdx = 3
							if k2 ~= k1 then
								cand = k2
							end
						elseif killerIdx == 3 then
							killerIdx = 4
							if cmMove ~= k1 and cmMove ~= k2 then
								cand = cmMove
							end
						else
							stage = 3
						end
						if cand ~= 0 and cand ~= ttMove and cand ~= excludedMove then
							local cflags = rshift(cand, 15)
							if band(cflags, FLAG_CAPTURE) == 0 and band(cflags, FLAG_PROMOTION) == 0 and MoveGen.IsPseudoLegal(pos, cand) then
								if
									not (
										canSeePrune
										and depth <= 5
										and legalCount > 0
										and bestScore > -(MATE_THRESHOLD - 100)
										and not SEE.GEPacked(pos, cand, quietSeeThreshold)
									)
								then
									mv = cand
								end
							end
						end
					elseif stage == 3 then
						if canLMP and quietSearched >= lmpLimit then
							stage = 4
							curIdx = badStart
						else
							if not quietsGenerated then
								quietsGenerated = true
								local qRawEnd = MoveGen.GenerateQuietsPacked(pos, pseudoBuf, startIdx)
								quietEnd = startIdx - 1
								for qi = startIdx, qRawEnd do
									local qmv = pseudoBuf[qi]
									if qmv ~= ttMove and qmv ~= excludedMove and qmv ~= k1 and qmv ~= k2 and qmv ~= cmMove then
										quietEnd += 1
										pseudoBuf[quietEnd] = qmv
										local qFrom = band(qmv, 63)
										local qTo = band(rshift(qmv, 6), 63)
										local qPiece = readi8(boardBuf, qFrom)
										if qPiece ~= 0 then
											local qIdx12 = if qPiece > 0 then qPiece else (6 - qPiece)
											scoreBuf[quietEnd] = history[(qIdx12 - 1) * 64 + qTo + 1] or 0
										else
											scoreBuf[quietEnd] = 0
										end
									end
								end
								curIdx = startIdx
							end
							if curIdx <= quietEnd then
								mv = pickBestMove(pseudoBuf, scoreBuf, startIdx, quietEnd, curIdx)
								local qHistScore = scoreBuf[curIdx]
								curIdx += 1
								if canHLP and legalCount > 0 and bestScore > -(MATE_THRESHOLD - 100) and qHistScore < hlpThreshold then
									mv = 0
									stage = 4
									curIdx = badStart
								elseif
									canSeePrune
									and depth <= 5
									and legalCount > 0
									and bestScore > -(MATE_THRESHOLD - 100)
									and not SEE.GEPacked(pos, mv, quietSeeThreshold)
								then
									mv = 0
								end
							else
								stage = 4
								curIdx = badStart
							end
						end
					else
						if curIdx <= sliceEnd then
							mv = pickBestMove(pseudoBuf, scoreBuf, badStart, sliceEnd, curIdx)
							local badSee = scoreBuf[curIdx]
							curIdx += 1
							if
								canSeePrune
								and depth <= 7
								and legalCount > 0
								and bestScore > -(MATE_THRESHOLD - 100)
								and band(rshift(mv, 15), FLAG_PROMOTION) == 0
								and badSee < badCapSeeThreshold
							then
								mv = 0
							end
						else
							break
						end
					end
				end
				if mv == 0 then
					break
				end
			end

			local extension = 0
			if
				not isRoot
				and depth >= 7
				and mv == ttMove
				and excludedMove == 0
				and ttHit
				and ttDepth >= depth - 3
				and (ttBound == BOUND_EXACT or ttBound == BOUND_LOWER)
				and abs(ttScore) < MATE_THRESHOLD - 100
				and ply < rootDepth * 2
				and ply < MAX_PLY - 4
			then
				local singularBeta = max(ttScore - floor(P_SINGULAR_X10 * depth / 10), -(MATE_THRESHOLD - 100) + 1)
				local singularDepth = floor((depth - 1) / 2)
				local savedStaticEval = staticEvalStack[ply]
				local seScore = alphaBeta(singularDepth, singularBeta - 1, singularBeta, ply, ttMove, true, extCount)
				staticEvalStack[ply] = savedStaticEval
				if timeMgr.stopped then
					return 0
				end
				if seScore < singularBeta then
					extension = 1
				elseif singularBeta >= beta then
					return singularBeta
				end
			end

			Position.MakeMovePacked(pos, mv, undoStack, ply)
			local kSq = if moverIsWhite then pos.whiteKingSq else pos.blackKingSq
			if not MoveGen.IsAttackedByWhite(boardBuf, kSq, oppIsWhite) then
				local flags = rshift(mv, 15)
				local isQuiet = (band(flags, FLAG_CAPTURE) == 0 and band(flags, FLAG_PROMOTION) == 0)
				local givesCheck = MoveGen.InCheck(pos)

				-- Late Move Pruning (LMP) & Futility Pruning (FP) - preserve quiet checks
				if
					isQuiet
					and not givesCheck
					and mv ~= ttMove
					and mv ~= k1
					and mv ~= k2
					and mv ~= cmMove
					and legalCount > 0
					and bestScore > -(MATE_THRESHOLD - 100)
					and ((canLMP and quietSearched >= lmpLimit) or canFutilityPrune)
				then
					Position.UnmakeMovePacked(pos, undoStack, ply)
					continue
				end

				legalCount += 1
				if isQuiet then
					quietSearched += 1
				end
				moveStack[ply] = mv
				evaluator:onMakeMove(pos, mv, undoStack, ply)

				local nodesBefore = nodes
				local newDepth = depth - 1 + extension
				local score: number
				if legalCount == 1 then
					score = -alphaBeta(newDepth, -beta, -alpha, ply + 1, 0, true, extCount)
				else
					-- Late Move Reductions (LMR) + History Modulation
					local doLMR = (
						depth >= 3
						and legalCount >= 4
						and not inCheck
						and isQuiet
						and not givesCheck
						and mv ~= k1
						and mv ~= k2
					)

					if doLMR then
						local r = LMR_TABLE[min(depth, 64)][min(legalCount, 64)]
						if isPV then
							r = max(0, r - 1)
						end
						if not improving then
							r += 1
						end
						local mvPiece = undoStack.movedPiece[ply]
						if mvPiece ~= 0 then
							local toSq = band(rshift(mv, 6), 63)
							local idx12 = if mvPiece > 0 then mvPiece else (6 - mvPiece)
							local histScore = history[(idx12 - 1) * 64 + toSq + 1] or 0
							local histAdj = clamp(floor(histScore / HIST_LMR_DIV), -1, 1)
							r -= histAdj
						end
						r = clamp(r, 0, depth - 2)
						if r > 0 then
							score = -alphaBeta(depth - 1 - r, -alpha - 1, -alpha, ply + 1, 0, true, extCount)
							if not timeMgr.stopped and score > alpha then
								score = -alphaBeta(newDepth, -alpha - 1, -alpha, ply + 1, 0, true, extCount)
								if not timeMgr.stopped and score > alpha and score < beta then
									score = -alphaBeta(newDepth, -beta, -alpha, ply + 1, 0, true, extCount)
								end
							end
						else
							score = -alphaBeta(newDepth, -alpha - 1, -alpha, ply + 1, 0, true, extCount)
							if not timeMgr.stopped and score > alpha and score < beta then
								score = -alphaBeta(newDepth, -beta, -alpha, ply + 1, 0, true, extCount)
							end
						end
					else
						-- Standard PVS zero-window search
						score = -alphaBeta(newDepth, -alpha - 1, -alpha, ply + 1, 0, true, extCount)
						if not timeMgr.stopped and score > alpha and score < beta then
							score = -alphaBeta(newDepth, -beta, -alpha, ply + 1, 0, true, extCount)
						end
					end
				end

				evaluator:onUnmakeMove(pos, mv)
				Position.UnmakeMovePacked(pos, undoStack, ply)

				if isRoot and excludedMove == 0 then
					local delta = nodes - nodesBefore
					local rmIdx = (band(mv, 63) * 64 + band(rshift(mv, 6), 63)) * 4
					writeu32(rootMoveNodes, rmIdx, readu32(rootMoveNodes, rmIdx) + delta)
				end

				if timeMgr.stopped then
					return 0
				end

				if score > bestScore then
					bestScore = score
					bestMove = mv
					if score > alpha then
						alpha = score
						if alpha >= beta then
							-- Update Killers, Countermove, History Gravity & Malus on quiet beta cutoff
							if isQuiet then
								if killers1[ply] ~= mv then
									killers2[ply] = killers1[ply]
									killers1[ply] = mv
								end
								if cmSlot >= 0 then
									writeu32(counterMoves, cmSlot, mv)
								end
								local bonus = min(300 * depth - 250, 1500)
								if bonus < 16 then
									bonus = 16
								end
								local fromSq = band(mv, 63)
								local toSq = band(rshift(mv, 6), 63)
								local piece = readi8(boardBuf, fromSq)
								if piece ~= 0 then
									local idx12 = if piece > 0 then piece else (6 - piece)
									local hIdx = (idx12 - 1) * 64 + toSq + 1
									local h = history[hIdx]
									history[hIdx] = clamp(h + bonus - floor(h * bonus / MAX_HISTORY), -MAX_HISTORY, MAX_HISTORY)
								end
								for qi = 1, quietTriedCount do
									local qmv = quietTriedStack[quietBase + qi]
									local qFrom = band(qmv, 63)
									local qTo = band(rshift(qmv, 6), 63)
									local qPiece = readi8(boardBuf, qFrom)
									if qPiece ~= 0 then
										local qIdx12 = if qPiece > 0 then qPiece else (6 - qPiece)
										local qhIdx = (qIdx12 - 1) * 64 + qTo + 1
										local qh = history[qhIdx]
										history[qhIdx] = clamp(qh - bonus - floor(qh * bonus / MAX_HISTORY), -MAX_HISTORY, MAX_HISTORY)
									end
								end
							end
							break
						end
					end
				end
				if isQuiet and quietTriedCount < 64 then
					quietTriedCount += 1
					quietTriedStack[quietBase + quietTriedCount] = mv
				end
			else
				Position.UnmakeMovePacked(pos, undoStack, ply)
			end
		end

		if legalCount == 0 then
			if excludedMove ~= 0 then
				return -INF
			end
			return if inCheck then (-MATE_SCORE + ply) else 0
		end

		if excludedMove == 0 then
			local bound = BOUND_EXACT
			if bestScore <= origAlpha then
				bound = BOUND_UPPER
			elseif bestScore >= beta then
				bound = BOUND_LOWER
			end
			tt:store(pos.hashLo, pos.hashHi, depth, bound, bestScore, bestMove, rawStaticEval, ply)

			-- Update Correction History
			if not inCheck and abs(bestScore) < 28000 then
				local bestIsQuiet = (bestMove == 0)
					or (band(rshift(bestMove, 15), FLAG_CAPTURE) == 0 and band(rshift(bestMove, 15), FLAG_PROMOTION) == 0)
				if bestIsQuiet then
					local shouldUpdate = (bound == BOUND_EXACT)
						or (bound == BOUND_LOWER and bestScore > staticEval)
						or (bound == BOUND_UPPER and bestScore < staticEval)
					if shouldUpdate then
						local err = clamp(bestScore - rawStaticEval, -500, 500)
						local weight = min(depth * depth + 2 * depth + 1, 128)
						local scaled = err * 256
						local curCorr = readi16(correctionTable, corrSlot)
						local newCorr = floor((curCorr * (256 - weight) + scaled * weight) / 256)
						writei16(correctionTable, corrSlot, clamp(newCorr, -16384, 16384))
					end
				end
			end
		end

		if isRoot and excludedMove ~= 0 then
			rootExcludedBestMove = bestMove
		end

		return bestScore
	end

	-- Collect root legal moves count & fallback move
	local rootLegal = MoveGen.LegalMoves(pos)
	local legalMoveCount = #rootLegal
	local fallbackMove = if legalMoveCount > 0 then Types.PackMove(rootLegal[1].from, rootLegal[1].to, rootLegal[1].promo or 0, rootLegal[1].flags) else 0

	local bestMove = fallbackMove
	local bestScore = 0
	local secondBestMove = 0
	local secondBestScore = -INF
	local completedDepth = 0
	local bestPV: { number } = {}

	local function matchRootLegal(packedMv: number): number
		if packedMv == 0 or legalMoveCount == 0 then
			return 0
		end
		local mFrom = band(packedMv, 63)
		local mTo = band(rshift(packedMv, 6), 63)
		local mPromo = if band(rshift(packedMv, 15), FLAG_PROMOTION) ~= 0 then band(rshift(packedMv, 12), 7) else 0
		for i = 1, legalMoveCount do
			local m = rootLegal[i]
			if m.from == mFrom and m.to == mTo and (m.promo or 0) == mPromo then
				return Types.PackMove(m.from, m.to, m.promo or 0, m.flags)
			end
		end
		return 0
	end

	if legalMoveCount > 0 then
		local prevBestMove = 0
		local stabilityStreak = 0
		local prevScore = 0
		local hasPrevScore = false

		for depth = 1, maxDepth do
			rootDepth = depth
			local score: number
			if depth < 5 or multiPV > 1 or abs(bestScore) >= MATE_THRESHOLD - 100 then
				score = alphaBeta(depth, -INF, INF, 1, 0, true, 0)
			else
				-- Gradual Aspiration Windows
				local delta = 18
				local a = max(-INF, bestScore - delta)
				local b = min(INF, bestScore + delta)
				while true do
					score = alphaBeta(depth, a, b, 1, 0, true, 0)
					if timeMgr.stopped then
						break
					end
					if score <= a then
						b = floor((a + b) / 2)
						a = if delta >= 500 then -INF else max(-INF, score - delta)
					elseif score >= b then
						b = if delta >= 500 then INF else min(INF, score + delta)
					else
						break
					end
					delta = delta + floor(delta / 2) + 10
				end
			end

			if timeMgr.stopped and completedDepth > 0 then
				break
			end

			local hit, _d, _b, _s, _se, ttBest = tt:probe(pos.hashLo, pos.hashHi, 1)
			if hit and ttBest ~= 0 then
				local legalTTBest = matchRootLegal(ttBest)
				if legalTTBest ~= 0 then
					bestMove = legalTTBest
				end
			end
			bestScore = score
			completedDepth = depth
			bestPV = extractPV(pos, scratch, bestMove, depth)

			if multiPV >= 2 and legalMoveCount >= 2 and not timeMgr.stopped then
				rootExcludedBestMove = 0
				local secScore = alphaBeta(depth, -INF, INF, 1, bestMove, true, 0)
				if not timeMgr.stopped then
					secondBestScore = secScore
					secondBestMove = rootExcludedBestMove
				end
			end

			if hooks and hooks.onProgress then
				local elapsed = math.max(0.001, timeMgr:elapsedMs() / 1000)
				hooks.onProgress({
					depth = completedDepth,
					score = bestScore,
					nodes = nodes,
					timeMs = math.floor(timeMgr:elapsedMs()),
					nps = math.floor(nodes / elapsed),
					pv = bestPV,
					bestMove = bestMove,
				})
			end

			if math.abs(bestScore) >= MATE_THRESHOLD then
				-- Stop early once forced mate is found at sufficient depth
				local matePly = MATE_SCORE - math.abs(bestScore)
				if depth >= matePly then
					break
				end
			end

			if bestMove == prevBestMove and bestMove ~= 0 then
				stabilityStreak += 1
			else
				stabilityStreak = 0
			end
			prevBestMove = bestMove

			local scoreDrop = 0
			if hasPrevScore and abs(prevScore) < MATE_THRESHOLD - 100 and abs(bestScore) < MATE_THRESHOLD - 100 then
				scoreDrop = prevScore - bestScore
			end
			prevScore = bestScore
			hasPrevScore = true

			local bestMoveNodeFrac = 0
			if bestMove ~= 0 then
				local bmIdx = (band(bestMove, 63) * 64 + band(rshift(bestMove, 6), 63)) * 4
				bestMoveNodeFrac = clamp(readu32(rootMoveNodes, bmIdx) / max(nodes, 1), 0, 1)
			end

			if multiPV <= 1 then
				if timeMgr:shouldStopSoftDynamic(depth, stabilityStreak, scoreDrop, bestMoveNodeFrac, legalMoveCount) then
					break
				end
			else
				if timeMgr:shouldStopIteration() then
					break
				end
			end
		end
	end

	-- Optional Bot personality temperature / blunder sampling (preserving BotProfiles behavior)
	local temperature = options.temperature or 0
	local blunderRate = options.blunderRate or options.blunderChance or 0
	if legalMoveCount > 1 and (temperature > 0 or blunderRate > 0) and not timeMgr.stopped then
		local rngState = options.seed or math.floor(os.clock() * 1000000)
		if rngState == 0 then
			rngState = 0x9E3779B9
		end
		local function nextFloat(): number
			local x = rngState
			x = bit32.bxor(x, bit32.lshift(x, 13))
			x = bit32.bxor(x, bit32.rshift(x, 17))
			x = bit32.bxor(x, bit32.lshift(x, 5))
			rngState = x
			return x / 4294967296
		end
		if blunderRate > 0 and nextFloat() < blunderRate then
			local candidates = {}
			for _, m in ipairs(rootLegal) do
				local pm = Types.PackMove(m.from, m.to, m.promo or 0, m.flags)
				if pm ~= bestMove then
					table.insert(candidates, pm)
				end
			end
			if #candidates > 0 then
				local idx = math.floor(nextFloat() * #candidates) + 1
				bestMove = candidates[math.clamp(idx, 1, #candidates)]
			end
		end
	end

	-- Final Root bestmove & secondBestMove legality guard (zero-IllErr guarantee)
	if legalMoveCount > 0 then
		local validBest = matchRootLegal(bestMove)
		bestMove = if validBest ~= 0 then validBest else fallbackMove
		if multiPV >= 2 then
			local validSecond = matchRootLegal(secondBestMove)
			if validSecond ~= 0 and validSecond ~= bestMove then
				secondBestMove = validSecond
			elseif legalMoveCount >= 2 then
				secondBestMove = 0
				for i = 1, legalMoveCount do
					local m = rootLegal[i]
					local pm = Types.PackMove(m.from, m.to, m.promo or 0, m.flags)
					if pm ~= bestMove then
						secondBestMove = pm
						break
					end
				end
			else
				secondBestMove = 0
			end
		end
	else
		bestMove = 0
		secondBestMove = 0
	end

	local whiteScoreCp = if pos.turn == "White" then bestScore else -bestScore

	return {
		packedMove = bestMove,
		bestMove = bestMove,
		score = bestScore,
		whiteScoreCp = whiteScoreCp,
		secondBestMove = secondBestMove,
		secondBestScore = secondBestScore,
		legalMoveCount = legalMoveCount,
		depth = completedDepth,
		nodes = nodes,
		qNodes = qNodes,
		ttHits = ttHits,
		yields = timeMgr.yieldCount,
		aborted = timeMgr.stopped,
		cpuTimeMs = timeMgr:elapsedMs(),
		pv = bestPV,
	}
end

export type ParamSpec = {
	name: string,
	default: number,
	min: number,
	max: number,
}

local PARAM_SPECS: { ParamSpec } = {
	{ name = "RfpImpMargin", default = 65, min = 35, max = 120 },
	{ name = "RfpNonImpMargin", default = 85, min = 50, max = 150 },
	{ name = "RazorMargin", default = 250, min = 150, max = 550 },
	{ name = "ProbCutMargin", default = 180, min = 100, max = 320 },
	{ name = "FutilityBase", default = 100, min = 30, max = 220 },
	{ name = "FutilityStep", default = 95, min = 45, max = 170 },
	{ name = "HistLeafMult", default = 2000, min = 600, max = 4500 },
	{ name = "SeeQuietMult", default = -25, min = -80, max = -5 },
	{ name = "SeeCapMult", default = -90, min = -200, max = -30 },
	{ name = "LmrBaseX100", default = 75, min = 30, max = 130 },
	{ name = "LmrDivX100", default = 225, min = 150, max = 340 },
	{ name = "SingularX10", default = 20, min = 10, max = 45 },
}

function SearchEngine.GetParamSpecs(): { ParamSpec }
	return PARAM_SPECS
end

function SearchEngine.SetParam(name: string, value: number): boolean
	local key = string.lower(name)
	local v = math.floor(value + 0.5)
	if key == "rfpimpmargin" then
		P_RFP_IMP = math.clamp(v, 35, 120)
		return true
	elseif key == "rfpnonimpmargin" then
		P_RFP_NONIMP = math.clamp(v, 50, 150)
		return true
	elseif key == "razormargin" then
		P_RAZOR_MARGIN = math.clamp(v, 150, 550)
		return true
	elseif key == "probcutmargin" then
		P_PROBCUT_MARGIN = math.clamp(v, 100, 320)
		return true
	elseif key == "futilitybase" then
		P_FUTILITY_BASE = math.clamp(v, 30, 220)
		return true
	elseif key == "futilitystep" then
		P_FUTILITY_STEP = math.clamp(v, 45, 170)
		return true
	elseif key == "histleafmult" then
		P_HIST_LEAF_MULT = math.clamp(v, 600, 4500)
		return true
	elseif key == "seequietmult" then
		P_SEE_QUIET = math.clamp(v, -80, -5)
		return true
	elseif key == "seecapmult" then
		P_SEE_CAP = math.clamp(v, -200, -30)
		return true
	elseif key == "lmrbasex100" then
		P_LMR_BASE_X100 = math.clamp(v, 30, 130)
		rebuildLmrTable()
		return true
	elseif key == "lmrdivx100" then
		P_LMR_DIV_X100 = math.clamp(v, 150, 340)
		rebuildLmrTable()
		return true
	elseif key == "singularx10" then
		P_SINGULAR_X10 = math.clamp(v, 10, 45)
		return true
	end
	return false
end

return SearchEngine
