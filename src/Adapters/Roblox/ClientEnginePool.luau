--!strict
-- Unified Client Engine Pool (Parallel Luau Actors)
-- Architecture:
--   - 1 Dedicated Interactive Actor (16 MB private TT buffer) for Bot moves, Hints & AnalyzePosition
--   - N Review Actors (Mobile: 1x 16 MB, PC: 2x 32 MB private TT buffer) for parallel Game Review & BackgroundMatchAnalyzer
--   - NEVER uses SharedTable for Transposition Tables (only scalar jobId flags for instant cancellation).

local Players = game:GetService("Players")
local SharedTableRegistry = game:GetService("SharedTableRegistry")
local UserInputService = game:GetService("UserInputService")

local EngineRoot = script.Parent.Parent.Parent
local ChessCore = require(EngineRoot:WaitForChild("Core"))
local EngineModule = EngineRoot:WaitForChild("Engine")
local AnalysisModule = EngineRoot:WaitForChild("Analysis")
local MoveClassifier = require(AnalysisModule:WaitForChild("MoveClassifier"))
local OpeningBook = require(EngineModule:WaitForChild("OpeningBook"))

local Types = ChessCore.Types
local Position = ChessCore.Position
local MoveGen = ChessCore.MoveGen

export type PlyAnalysisResult = {
	ply: number,
	color: ("White" | "Black")?,
	from: number?,
	to: number?,
	san: string?,
	whiteCp: number,
	evalFraction: number,
	classification: MoveClassifier.ClassifiedMove?,
	missedBestFrom: number?,
	missedBestTo: number?,
	missedBestSan: string?,
	bestFrom: number?,
	bestTo: number?,
	bestSan: string?,
	yields: number,
	_nextBestMove: number?,
	_nextBestScore: number?,
	_nextSecondBest: number?,
	_nextLegalCount: number?,
}

export type PosAnalysisResult = {
	whiteCp: number,
	evalFraction: number,
	bestFrom: number?,
	bestTo: number?,
	bestSan: string?,
	depth: number,
	nodes: number,
	yields: number,
}

export type BotMoveResult = {
	from: number,
	to: number,
	promo: number?,
	whiteCp: number,
	depth: number?,
	nodes: number?,
	timeMs: number?,
	isBook: boolean?,
}

export type HintMoveResult = {
	from: number,
	to: number,
	promo: number?,
	scoreCp: number,
	depth: number,
}

export type AnalyzeOptions = {
	maxDepth: number?,
	timeLimitMs: number?,
}

local ClientEnginePool = {}

local isMobile = UserInputService.TouchEnabled
local REVIEW_ACTOR_COUNT = if isMobile then 1 else 2
local REVIEW_HASH_MB = if isMobile then 16 else 32
local INTERACTIVE_HASH_MB = 16

local initialized = false
local cancelTable: SharedTable = nil :: any
local poolFolder: Folder = nil :: any

local interactiveActor: Actor = nil :: any
local interactiveReady = false
local reviewActors: { Actor } = {}
local reviewReadyCount = 0
local pendingInteractiveSend: (() -> ())? = nil
local pendingReviewSend: (() -> ())? = nil

local nextJobId = 0
local activeInteractiveJobId: number? = nil
local activeReviewJobId: number? = nil

local posCallbacks: { [number]: (res: PosAnalysisResult?) -> () } = {}
local botCallbacks: { [number]: (res: BotMoveResult?) -> () } = {}
local hintCallbacks: { [number]: (res: HintMoveResult?) -> () } = {}
local plyCallbacks: { [number]: (res: PlyAnalysisResult?) -> () } = {}
local gameSessions: { [number]: any } = {}

local function allocJobId(): number
	nextJobId += 1
	return nextJobId
end

local function isMoveInBook(pos: Types.Position, fromSq: number, toSq: number, promo: number?): boolean
	local entries = OpeningBook.ProbeEntries(pos.hashLo, pos.hashHi)
	if not entries then
		return false
	end
	local pVal = if promo and promo ~= 0 then promo else 0
	for _, entry in ipairs(entries) do
		if Types.UnpackFrom(entry.move) == fromSq and Types.UnpackTo(entry.move) == toSq and Types.UnpackPromo(entry.move) == pVal then
			return true
		end
	end
	return false
end

local function spawnActor(name: string, cancelKey: string, hashMB: number): Actor
	local template = script.Parent:WaitForChild("WorkerTemplate")
	local clone = template:Clone()
	assert(clone:IsA("Actor"), "WorkerTemplate must be an Actor")
	clone.Name = name
	clone:SetAttribute("CancelKey", cancelKey)
	clone:SetAttribute("HashMB", hashMB)
	clone.Parent = poolFolder
	local workerScript = clone:WaitForChild("Worker") :: LocalScript
	workerScript.Enabled = true
	return clone
end

function ClientEnginePool.Init()
	if initialized then
		return
	end
	initialized = true
	-- Pre-warm OpeningBook Zobrist table so first move never stutters
	OpeningBook.GetStats()

	cancelTable = SharedTable.new({
		interactive = 0,
	})
	for i = 1, REVIEW_ACTOR_COUNT do
		cancelTable["review_" .. tostring(i)] = 0
	end
	SharedTableRegistry:SetSharedTable("ClientEngineCancel", cancelTable)

	local localPlayer = Players.LocalPlayer
	local playerScripts = localPlayer:WaitForChild("PlayerScripts")
	local existing = playerScripts:FindFirstChild("ClientEnginePoolFolder")
	if existing and existing:IsA("Folder") then
		existing:Destroy()
	end

	poolFolder = Instance.new("Folder")
	poolFolder.Name = "ClientEnginePoolFolder"
	poolFolder.Parent = playerScripts

	local function makeEvent(evName: string): BindableEvent
		local ev = Instance.new("BindableEvent")
		ev.Name = evName
		ev.Parent = poolFolder
		return ev
	end

	local engineRootVal = Instance.new("ObjectValue")
	engineRootVal.Name = "EngineRoot"
	engineRootVal.Value = EngineRoot
	engineRootVal.Parent = poolFolder

	local readyEvent = makeEvent("ReadyEvent")
	local posResultEvent = makeEvent("PosResultEvent")
	local plyProgressEvent = makeEvent("PlyProgressEvent")
	local gameDoneEvent = makeEvent("GameDoneEvent")
	local botMoveEvent = makeEvent("BotMoveEvent")
	local hintResultEvent = makeEvent("HintResultEvent")
	local evalBatchItemEvent = makeEvent("EvalBatchItemEvent")
	local evalBatchDoneEvent = makeEvent("EvalBatchDoneEvent")

	readyEvent.Event:Connect(function(readyKey: string?)
		if readyKey == "interactive" then
			interactiveReady = true
			if pendingInteractiveSend then
				local fn = pendingInteractiveSend
				pendingInteractiveSend = nil
				fn()
			end
		else
			reviewReadyCount += 1
			if reviewReadyCount >= REVIEW_ACTOR_COUNT and pendingReviewSend then
				local fn = pendingReviewSend
				pendingReviewSend = nil
				fn()
			end
		end
	end)

	posResultEvent.Event:Connect(function(jobId: number, ok: boolean, whiteCp: number, bestFrom: number?, bestTo: number?, bestSan: string?, depth: number, nodes: number, yields: number)
		local cb = posCallbacks[jobId]
		posCallbacks[jobId] = nil
		if activeInteractiveJobId == jobId then
			activeInteractiveJobId = nil
		end
		if cb then
			if ok then
				cb({
					whiteCp = whiteCp,
					evalFraction = MoveClassifier.EvalToBarFraction(whiteCp),
					bestFrom = bestFrom,
					bestTo = bestTo,
					bestSan = bestSan,
					depth = depth,
					nodes = nodes,
					yields = yields,
				})
			else
				cb(nil)
			end
		end
	end)

	botMoveEvent.Event:Connect(function(
		jobId: number,
		ok: boolean,
		fromSq: number,
		toSq: number,
		promo: number?,
		whiteCp: number,
		depth: number?,
		nodes: number?,
		timeMs: number?,
		isBook: boolean?
	)
		local cb = botCallbacks[jobId]
		botCallbacks[jobId] = nil
		if activeInteractiveJobId == jobId then
			activeInteractiveJobId = nil
		end
		if cb then
			if ok then
				local promoVal: number? = if promo and promo ~= 0 then promo else nil
				cb({
					from = fromSq,
					to = toSq,
					promo = promoVal,
					whiteCp = whiteCp,
					depth = depth,
					nodes = nodes,
					timeMs = timeMs,
					isBook = isBook,
				})
			else
				cb(nil)
			end
		end
	end)

	hintResultEvent.Event:Connect(function(jobId: number, ok: boolean, fromSq: number, toSq: number, promo: number?, scoreCp: number, depth: number)
		local cb = hintCallbacks[jobId]
		hintCallbacks[jobId] = nil
		if activeInteractiveJobId == jobId then
			activeInteractiveJobId = nil
		end
		if cb then
			if ok then
				cb({ from = fromSq, to = toSq, promo = promo, scoreCp = scoreCp, depth = depth })
			else
				cb(nil)
			end
		end
	end)

	plyProgressEvent.Event:Connect(function(jobId: number, _ply: number, _total: number, res: PlyAnalysisResult)
		local cb = plyCallbacks[jobId]
		if cb then
			cb(res)
		end
	end)

	gameDoneEvent.Event:Connect(function(jobId: number, _completed: boolean)
		plyCallbacks[jobId] = nil
		if activeReviewJobId == jobId then
			activeReviewJobId = nil
		end
	end)

	evalBatchItemEvent.Event:Connect(function(jobId: number, ply: number, ev: any)
		local sess = gameSessions[jobId]
		if not sess or sess.cancelled then
			return
		end
		sess.evals[ply] = ev
		if ply == 0 and not sess.emitted[0] then
			sess.emitted[0] = true
			sess.onPlyProgress(0, sess.totalPlies, {
				ply = 0,
				whiteCp = ev.whiteCp,
				evalFraction = MoveClassifier.EvalToBarFraction(ev.whiteCp),
				bestFrom = ev.bestFrom,
				bestTo = ev.bestTo,
				bestSan = ev.bestSan,
				yields = ev.yields,
				_nextBestMove = ev.bestMove,
				_nextBestScore = ev.score,
				_nextSecondBest = ev.secondBestScore,
				_nextLegalCount = ev.legalMoveCount,
			})
		end

		-- Classify any ply whose before/after evals are both ready
		local function tryEmitPly(p: number)
			if p < 1 or p > sess.totalPlies or sess.emitted[p] then
				return
			end
			local evBefore = sess.evals[p - 1]
			local evAfter = sess.evals[p]
			if not evBefore or not evAfter then
				return
			end
			sess.emitted[p] = true
			local mRec = sess.moveRecords[p]
			local playedCp = if mRec.moverColor == "White" then evAfter.whiteCp else -evAfter.whiteCp
			local classified = MoveClassifier.ClassifyMove({
				ply = p,
				posBefore = mRec.posBefore,
				posAfter = mRec.posAfter,
				fromSq = mRec.from,
				toSq = mRec.to,
				isBestMove = (mRec.packedMove == evBefore.bestMove),
				bestCp = evBefore.score,
				playedCp = playedCp,
				secondBestCp = evBefore.secondBestScore,
				legalMoveCount = evBefore.legalMoveCount,
				isBookMove = mRec.isBook,
				flags = mRec.flags,
				promo = mRec.promo,
			})
			local showMissed = classified.label ~= "Best"
				and classified.label ~= "Brilliant"
				and classified.label ~= "Great"
				and classified.label ~= "Book"

			sess.onPlyProgress(p, sess.totalPlies, {
				ply = p,
				color = mRec.moverColor,
				from = mRec.from,
				to = mRec.to,
				san = mRec.san,
				whiteCp = evAfter.whiteCp,
				evalFraction = MoveClassifier.EvalToBarFraction(evAfter.whiteCp),
				classification = classified,
				missedBestFrom = if showMissed then evBefore.bestFrom else nil,
				missedBestTo = if showMissed then evBefore.bestTo else nil,
				missedBestSan = if showMissed then evBefore.bestSan else nil,
				bestFrom = evAfter.bestFrom,
				bestTo = evAfter.bestTo,
				bestSan = evAfter.bestSan,
				yields = evAfter.yields,
				_nextBestMove = evAfter.bestMove,
				_nextBestScore = evAfter.score,
				_nextSecondBest = evAfter.secondBestScore,
				_nextLegalCount = evAfter.legalMoveCount,
			})
		end

		tryEmitPly(ply)
		tryEmitPly(ply + 1)
	end)

	evalBatchDoneEvent.Event:Connect(function(jobId: number, completed: boolean)
		local sess = gameSessions[jobId]
		if not sess then
			return
		end
		sess.batchesDone += 1
		if not completed then
			sess.allCompleted = false
		end
		if sess.batchesDone >= sess.expectedBatches then
			gameSessions[jobId] = nil
			if activeReviewJobId == jobId then
				activeReviewJobId = nil
			end
			if sess.onComplete then
				sess.onComplete(sess.allCompleted and not sess.cancelled)
			end
		end
	end)

	interactiveActor = spawnActor("ClientInteractiveActor", "interactive", INTERACTIVE_HASH_MB)
	for i = 1, REVIEW_ACTOR_COUNT do
		reviewActors[i] = spawnActor("ClientReviewActor_" .. tostring(i), "review_" .. tostring(i), REVIEW_HASH_MB)
	end
end

local function dispatchInteractive(fn: () -> ())
	if interactiveReady then
		fn()
	else
		pendingInteractiveSend = fn
	end
end

local function dispatchReview(fn: () -> ())
	if reviewReadyCount >= REVIEW_ACTOR_COUNT then
		fn()
	else
		pendingReviewSend = fn
	end
end

function ClientEnginePool.CancelInteractive()
	if not initialized then
		return
	end
	pendingInteractiveSend = nil
	if activeInteractiveJobId ~= nil then
		cancelTable.interactive = activeInteractiveJobId
		posCallbacks[activeInteractiveJobId] = nil
		botCallbacks[activeInteractiveJobId] = nil
		hintCallbacks[activeInteractiveJobId] = nil
		activeInteractiveJobId = nil
	end
end

function ClientEnginePool.CancelReview()
	if not initialized then
		return
	end
	pendingReviewSend = nil
	if activeReviewJobId ~= nil then
		local jid = activeReviewJobId
		for i = 1, REVIEW_ACTOR_COUNT do
			cancelTable["review_" .. tostring(i)] = jid
		end
		plyCallbacks[jid] = nil
		local sess = gameSessions[jid]
		if sess then
			sess.cancelled = true
			gameSessions[jid] = nil
		end
		activeReviewJobId = nil
	end
end

function ClientEnginePool.CancelAll()
	ClientEnginePool.CancelInteractive()
	ClientEnginePool.CancelReview()
end

function ClientEnginePool.CancelJob(jobId: number?)
	if not jobId or not initialized then
		return
	end
	if activeInteractiveJobId == jobId then
		ClientEnginePool.CancelInteractive()
	elseif activeReviewJobId == jobId then
		ClientEnginePool.CancelReview()
	end
end

function ClientEnginePool.AnalyzePosition(fen: string, opts: AnalyzeOptions?, onComplete: (res: PosAnalysisResult?) -> ()): number
	ClientEnginePool.Init()
	ClientEnginePool.CancelInteractive()
	local jobId = allocJobId()
	activeInteractiveJobId = jobId
	posCallbacks[jobId] = onComplete
	cancelTable.interactive = 0

	local maxDepth = if opts and opts.maxDepth then opts.maxDepth else 10
	local timeLimitMs = if opts and opts.timeLimitMs then opts.timeLimitMs else 260
	dispatchInteractive(function()
		interactiveActor:SendMessage("AnalyzePosition", jobId, fen, maxDepth, timeLimitMs)
	end)
	return jobId
end

function ClientEnginePool.AnalyzeBotMove(fen: string, elo: number, plyCount: number, onComplete: (res: BotMoveResult?) -> ()): number
	ClientEnginePool.Init()
	ClientEnginePool.CancelInteractive()
	local jobId = allocJobId()
	activeInteractiveJobId = jobId
	botCallbacks[jobId] = onComplete
	cancelTable.interactive = 0

	local seed = math.floor(os.clock() * 1000000) + jobId * 7919
	dispatchInteractive(function()
		interactiveActor:SendMessage("AnalyzeBotMove", jobId, fen, elo, plyCount, seed)
	end)
	return jobId
end

function ClientEnginePool.AnalyzeHint(fen: string, timeLimitMs: number?, onComplete: (res: HintMoveResult?) -> ()): number
	ClientEnginePool.Init()
	ClientEnginePool.CancelInteractive()
	local jobId = allocJobId()
	activeInteractiveJobId = jobId
	hintCallbacks[jobId] = onComplete
	cancelTable.interactive = 0

	dispatchInteractive(function()
		interactiveActor:SendMessage("AnalyzeHint", jobId, fen, timeLimitMs or 300)
	end)
	return jobId
end

function ClientEnginePool.AnalyzePlyStep(
	params: {
		ply: number,
		fenBefore: string,
		fromSq: number,
		toSq: number,
		promo: number?,
		san: string?,
		prevBestMove: number,
		prevBestScore: number,
		prevSecondBest: number?,
		prevBestFrom: number?,
		prevBestTo: number?,
		prevBestSan: string?,
		prevLegalCount: number?,
		maxDepth: number?,
		timeLimitMs: number?,
	},
	onResult: (res: PlyAnalysisResult?) -> ()
): number
	ClientEnginePool.Init()
	ClientEnginePool.CancelReview()
	local jobId = allocJobId()
	activeReviewJobId = jobId
	plyCallbacks[jobId] = onResult
	cancelTable.review_1 = 0

	dispatchReview(function()
		reviewActors[1]:SendMessage(
			"AnalyzePlyStep",
			jobId,
			params.ply,
			params.fenBefore,
			params.fromSq,
			params.toSq,
			params.promo,
			params.san,
			params.prevBestMove,
			params.prevBestScore,
			params.prevSecondBest,
			params.prevBestFrom,
			params.prevBestTo,
			params.prevBestSan,
			params.prevLegalCount,
			params.maxDepth or 10,
			params.timeLimitMs or 300
		)
	end)
	return jobId
end

function ClientEnginePool.AnalyzeGame(
	initialFen: string,
	moves: { { from: number, to: number, promo: number?, san: string? } },
	opts: AnalyzeOptions?,
	onPlyProgress: (ply: number, total: number, res: PlyAnalysisResult) -> (),
	onComplete: ((completed: boolean) -> ())?
): number
	ClientEnginePool.Init()
	ClientEnginePool.CancelReview()
	local jobId = allocJobId()
	activeReviewJobId = jobId

	local totalPlies = #moves
	local maxDepth = if opts and opts.maxDepth then opts.maxDepth else 10
	local timeLimitMs = if opts and opts.timeLimitMs then opts.timeLimitMs else 260

	local pos = Position.FromFEN(initialFen) or Position.Start()
	local allItems: { { ply: number, fen: string, needSecondBest: boolean } } = {
		{ ply = 0, fen = Position.ToFEN(pos), needSecondBest = totalPlies > 0 },
	}
	local moveRecords: { [number]: any } = {}

	for ply = 1, totalPlies do
		local mv = moves[ply]
		local legal = MoveGen.FindLegalMove(pos, mv.from, mv.to, mv.promo)
		if not legal then
			totalPlies = ply - 1
			break
		end
		local posBefore = Position.Clone(pos)
		local isBook = (ply <= 16) and isMoveInBook(posBefore, mv.from, mv.to, mv.promo)
		local packed = Types.PackMove(legal.from, legal.to, legal.promo or 0, legal.flags)
		Position.MakeMove(pos, legal)
		local posAfter = Position.Clone(pos)

		moveRecords[ply] = {
			posBefore = posBefore,
			posAfter = posAfter,
			moverColor = posBefore.turn,
			from = legal.from,
			to = legal.to,
			promo = legal.promo,
			flags = legal.flags,
			san = mv.san or "",
			packedMove = packed,
			isBook = isBook,
		}
		table.insert(allItems, {
			ply = ply,
			fen = Position.ToFEN(posAfter),
			needSecondBest = ply < #moves,
		})
	end

	-- Shard items round-robin across Review Actors
	local shards: { { { ply: number, fen: string, needSecondBest: boolean } } } = {}
	for i = 1, REVIEW_ACTOR_COUNT do
		shards[i] = {}
	end
	for idx, item in ipairs(allItems) do
		local bucket = ((idx - 1) % REVIEW_ACTOR_COUNT) + 1
		table.insert(shards[bucket], item)
	end

	local expectedBatches = 0
	for i = 1, REVIEW_ACTOR_COUNT do
		if #shards[i] > 0 then
			expectedBatches += 1
		end
		cancelTable["review_" .. tostring(i)] = 0
	end

	gameSessions[jobId] = {
		totalPlies = totalPlies,
		moveRecords = moveRecords,
		evals = {},
		emitted = {},
		onPlyProgress = onPlyProgress,
		onComplete = onComplete,
		expectedBatches = expectedBatches,
		batchesDone = 0,
		allCompleted = true,
		cancelled = false,
	}

	dispatchReview(function()
		for i = 1, REVIEW_ACTOR_COUNT do
			if #shards[i] > 0 then
				reviewActors[i]:SendMessage("AnalyzeEvalBatch", jobId, shards[i], maxDepth, timeLimitMs)
			end
		end
	end)

	return jobId
end

-- Facade-aligned async aliases
ClientEnginePool.search = ClientEnginePool.AnalyzePosition
ClientEnginePool.getHints = ClientEnginePool.AnalyzeHint
ClientEnginePool.reviewGame = ClientEnginePool.AnalyzeGame
ClientEnginePool.cancelAll = ClientEnginePool.CancelAll

function ClientEnginePool.evaluate(fen: string, onComplete: (whiteCp: number?, evalFraction: number?) -> ()): number
	return ClientEnginePool.AnalyzePosition(fen, { maxDepth = 6, timeLimitMs = 120 }, function(res)
		if res then
			onComplete(res.whiteCp, res.evalFraction)
		else
			onComplete(nil, nil)
		end
	end)
end

return ClientEnginePool
