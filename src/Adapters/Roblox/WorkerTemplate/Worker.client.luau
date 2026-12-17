--!native
--!optimize 2
--!strict
-- Parallel Luau Client Analysis Worker (runs inside cloned Actor under LocalPlayer.PlayerScripts).
-- Uses Shared SearchEngine (NNUE Gen 3) with 3.5ms Interactive / 3ms Review Time-Slicing & 0% Server CPU.

local SharedTableRegistry = game:GetService("SharedTableRegistry")

local actor = script:GetActor()
if not actor then
	return
end

local poolFolder = actor.Parent
if not poolFolder then
	return
end

local readyEvent = poolFolder:WaitForChild("ReadyEvent") :: BindableEvent
local posResultEvent = poolFolder:WaitForChild("PosResultEvent") :: BindableEvent
local plyProgressEvent = poolFolder:WaitForChild("PlyProgressEvent") :: BindableEvent
local gameDoneEvent = poolFolder:WaitForChild("GameDoneEvent") :: BindableEvent
local botMoveEvent = poolFolder:WaitForChild("BotMoveEvent") :: BindableEvent
local hintResultEvent = poolFolder:WaitForChild("HintResultEvent") :: BindableEvent
local evalBatchItemEvent = poolFolder:WaitForChild("EvalBatchItemEvent") :: BindableEvent
local evalBatchDoneEvent = poolFolder:WaitForChild("EvalBatchDoneEvent") :: BindableEvent

local cancelKey = tostring(actor:GetAttribute("CancelKey") or "client_analysis")
local hashMB = tonumber(actor:GetAttribute("HashMB")) or 16
local cancelTable = SharedTableRegistry:GetSharedTable("ClientEngineCancel")

local engineRootVal = poolFolder:WaitForChild("EngineRoot") :: ObjectValue
local EngineRoot = engineRootVal.Value :: Instance
local ChessCore = require(EngineRoot:WaitForChild("Core"))
local ChessEngine = EngineRoot:WaitForChild("Engine")
local AnalysisModule = EngineRoot:WaitForChild("Analysis")
local SearchEngine = require(ChessEngine:WaitForChild("SearchEngine"))
local OpeningBook = require(ChessEngine:WaitForChild("OpeningBook"))
local BotProfiles = require(ChessEngine:WaitForChild("BotProfiles"))
local MoveClassifier = require(AnalysisModule:WaitForChild("MoveClassifier"))

local Types = ChessCore.Types
local Position = ChessCore.Position
local MoveGen = ChessCore.MoveGen
local SAN = ChessCore.SAN

-- Each Actor owns its own private Buffer TT (NEVER SharedTable for TT)
local scratch = SearchEngine.CreateScratch(hashMB)
-- Pre-warm OpeningBook Zobrist table at Actor startup
OpeningBook.GetStats()

local function isCancelled(jobId: number): boolean
	return cancelTable ~= nil and cancelTable[cancelKey] == jobId
end

local function makeSearchHooks(jobId: number, sliceBudgetSec: number?)
	local budget = sliceBudgetSec or 0.003
	local lastYieldClock = os.clock()
	return {
		shouldStop = function(): boolean
			return isCancelled(jobId)
		end,
		maybeYield = function(): number
			local now = os.clock()
			if (now - lastYieldClock) >= budget then
				task.wait()
				task.desynchronize()
				local after = os.clock()
				lastYieldClock = after
				return after - now
			end
			return 0
		end,
	}
end

local function isMoveInBook(pos: Types.Position, fromSq: number, toSq: number, promo: number?): boolean
	local entries = OpeningBook.ProbeEntries(pos.hashLo, pos.hashHi)
	if not entries then
		return false
	end
	for _, entry in ipairs(entries) do
		local eFrom = Types.UnpackFrom(entry.move)
		local eTo = Types.UnpackTo(entry.move)
		local ePromo = Types.UnpackPromo(entry.move)
		local pVal = if promo and promo ~= 0 then promo else 0
		if eFrom == fromSq and eTo == toSq and ePromo == pVal then
			return true
		end
	end
	return false
end

local function unpackBestInfo(pos: Types.Position, packedMove: number): (number?, number?, string?)
	if packedMove == 0 then
		return nil, nil, nil
	end
	local mv = Types.UnpackToMoveTable(packedMove)
	local san = SAN.ToSAN(pos, mv)
	return mv.from, mv.to, san
end

local function packMoveInt(fromSq: number, toSq: number, promo: number?, flags: number): number
	local p = promo or 0
	return bit32.bor(fromSq, bit32.lshift(toSq, 6), bit32.lshift(p, 12), bit32.lshift(flags, 15))
end

local function evalPositionGM(
	pos: Types.Position,
	maxDepth: number,
	timeLimitMs: number,
	jobId: number,
	withSecondBest: boolean,
	sliceBudgetSec: number?
)
	local legal = MoveGen.LegalMoves(pos)
	if #legal == 0 then
		if MoveGen.InCheck(pos) then
			local whiteCp = if pos.turn == "White" then -29000 else 29000
			return {
				whiteCp = whiteCp,
				score = -29000,
				bestMove = 0,
				secondBestMove = 0,
				secondBestScore = nil :: number?,
				legalMoveCount = 0,
				bestFrom = nil :: number?,
				bestTo = nil :: number?,
				bestSan = nil :: string?,
				yields = 0,
				depth = 1,
				nodes = 1,
				aborted = false,
			}
		else
			return {
				whiteCp = 0,
				score = 0,
				bestMove = 0,
				secondBestMove = 0,
				secondBestScore = nil :: number?,
				legalMoveCount = 0,
				bestFrom = nil :: number?,
				bestTo = nil :: number?,
				bestSan = nil :: string?,
				yields = 0,
				depth = 1,
				nodes = 1,
				aborted = false,
			}
		end
	end

	local res = SearchEngine.Search(pos, {
		maxDepth = maxDepth,
		minDepth = math.min(6, maxDepth),
		timeLimitMs = timeLimitMs,
		qMaxPly = 24,
		temperature = 0,
		blunderRate = 0,
		computeSecondBest = withSecondBest,
	}, scratch, makeSearchHooks(jobId, sliceBudgetSec or 0.003))

	local bf, bt, bSan = unpackBestInfo(pos, res.packedMove)
	return {
		whiteCp = res.whiteScoreCp,
		score = res.score,
		bestMove = res.packedMove,
		secondBestMove = res.secondBestMove,
		secondBestScore = res.secondBestScore,
		legalMoveCount = res.legalMoveCount,
		bestFrom = bf,
		bestTo = bt,
		bestSan = bSan,
		yields = res.yields,
		depth = res.depth,
		nodes = res.nodes,
		aborted = res.aborted,
	}
end

actor:BindToMessageParallel(
	"AnalyzePosition",
	function(jobId: number, fen: string, maxDepth: number, timeLimitMs: number)
		local pos = Position.FromFEN(fen)
		if not pos or isCancelled(jobId) then
			task.synchronize()
			posResultEvent:Fire(jobId, false, 0, nil, nil, nil, 0, 0, 0)
			return
		end

		local ev = evalPositionGM(pos, maxDepth, timeLimitMs, jobId, false, 0.0035)

		if isCancelled(jobId) then
			task.synchronize()
			posResultEvent:Fire(jobId, false, 0, nil, nil, nil, 0, ev.nodes, ev.yields)
			return
		end

		task.synchronize()
		posResultEvent:Fire(
			jobId,
			true,
			ev.whiteCp,
			ev.bestFrom,
			ev.bestTo,
			ev.bestSan,
			ev.depth,
			ev.nodes,
			ev.yields
		)
	end
)

actor:BindToMessageParallel(
	"AnalyzeBotMove",
	function(jobId: number, fen: string, elo: number, plyCount: number, seed: number)
		local t0 = os.clock()
		local pos = Position.FromFEN(fen)
		if not pos or isCancelled(jobId) then
			task.synchronize()
			botMoveEvent:Fire(jobId, false, -1, -1, nil, 0, 0, 0, 0, false)
			return
		end

		local prof = BotProfiles.GetConfigForElo(elo)
		if prof.useBook and plyCount < prof.bookMaxPlies then
			local bMove = OpeningBook.Probe(pos.hashLo, pos.hashHi, seed)
			if bMove then
				local bFrom = Types.UnpackFrom(bMove)
				local bTo = Types.UnpackTo(bMove)
				local bPromo = Types.UnpackPromo(bMove)
				local bPromoVal: number? = if bPromo ~= 0 then bPromo else nil
				if MoveGen.FindLegalMove(pos, bFrom, bTo, bPromoVal) then
					task.synchronize()
					botMoveEvent:Fire(jobId, true, bFrom, bTo, bPromoVal, 0, 0, 1, 0, true)
					return
				end
			end
		end

		local res = SearchEngine.Search(pos, {
			maxDepth = prof.maxDepth,
			timeLimitMs = prof.timeLimitMs,
			qMaxPly = prof.qMaxPly,
			temperature = prof.temperature,
			maxCpDrop = prof.maxCpDrop,
			blunderRate = prof.blunderRate,
			allowMateBlunder = prof.allowMateBlunder,
			seed = seed,
			allowYield = true,
			isParallel = true,
		}, scratch, makeSearchHooks(jobId, 0.0035))

		local elapsedMs = math.floor((os.clock() - t0) * 1000)
		if isCancelled(jobId) or res.packedMove == 0 then
			task.synchronize()
			botMoveEvent:Fire(jobId, false, -1, -1, nil, res.whiteScoreCp, res.depth or 0, res.nodes or 0, elapsedMs, false)
			return
		end

		local rawPromo = Types.UnpackPromo(res.packedMove)
		local promoVal: number? = if rawPromo ~= 0 then rawPromo else nil

		task.synchronize()
		botMoveEvent:Fire(
			jobId,
			true,
			Types.UnpackFrom(res.packedMove),
			Types.UnpackTo(res.packedMove),
			promoVal,
			res.whiteScoreCp,
			res.depth or 0,
			res.nodes or 0,
			elapsedMs,
			false
		)
	end
)

-- Single-step incremental analyzer for BackgroundMatchAnalyzer (1 search per move!)
actor:BindToMessageParallel(
	"AnalyzePlyStep",
	function(
		jobId: number,
		ply: number,
		fenBefore: string,
		fromSq: number,
		toSq: number,
		promo: number?,
		sanStr: string?,
		prevBestMove: number,
		prevBestScore: number,
		prevSecondBest: number?,
		prevBestFrom: number?,
		prevBestTo: number?,
		prevBestSan: string?,
		prevLegalCount: number?,
		maxDepth: number,
		timeLimitMs: number
	)
		local posBefore = Position.FromFEN(fenBefore)
		if not posBefore or isCancelled(jobId) then
			task.synchronize()
			gameDoneEvent:Fire(jobId, false)
			return
		end

		-- If ply == 0: evaluate initial position cleanly
		if ply == 0 then
			SearchEngine.ClearTT(scratch)
			local ev0 = evalPositionGM(posBefore, maxDepth, timeLimitMs, jobId, true)
			if isCancelled(jobId) then
				task.synchronize()
				gameDoneEvent:Fire(jobId, false)
				return
			end
			task.synchronize()
			plyProgressEvent:Fire(jobId, 0, 0, {
				ply = 0,
				whiteCp = ev0.whiteCp,
				evalFraction = MoveClassifier.EvalToBarFraction(ev0.whiteCp),
				bestFrom = ev0.bestFrom,
				bestTo = ev0.bestTo,
				bestSan = ev0.bestSan,
				yields = ev0.yields,
				_nextBestMove = ev0.bestMove,
				_nextBestScore = ev0.score,
				_nextSecondBest = ev0.secondBestScore,
				_nextLegalCount = ev0.legalMoveCount,
			})
			gameDoneEvent:Fire(jobId, true)
			return
		end

		local legal = MoveGen.FindLegalMove(posBefore, fromSq, toSq, promo)
		if not legal then
			task.synchronize()
			gameDoneEvent:Fire(jobId, false)
			return
		end

		local moverColor = posBefore.turn
		local isBook = (ply <= 16) and isMoveInBook(posBefore, legal.from, legal.to, legal.promo)
		local packedPlayed = packMoveInt(legal.from, legal.to, legal.promo, legal.flags)

		local posAfter = Position.FromFEN(fenBefore) :: Types.Position
		Position.MakeMove(posAfter, legal)

		local evAfter = evalPositionGM(posAfter, maxDepth, timeLimitMs, jobId, true)
		if isCancelled(jobId) then
			task.synchronize()
			gameDoneEvent:Fire(jobId, false)
			return
		end

		local playedCp = if moverColor == "White" then evAfter.whiteCp else -evAfter.whiteCp
		local classified = MoveClassifier.ClassifyMove({
			ply = ply,
			posBefore = posBefore,
			posAfter = posAfter,
			fromSq = legal.from,
			toSq = legal.to,
			isBestMove = (packedPlayed == prevBestMove),
			bestCp = prevBestScore,
			playedCp = playedCp,
			secondBestCp = prevSecondBest,
			legalMoveCount = prevLegalCount,
			isBookMove = isBook,
			flags = legal.flags,
			promo = legal.promo,
		})

		local showMissed = classified.label ~= "Best"
			and classified.label ~= "Brilliant"
			and classified.label ~= "Great"
			and classified.label ~= "Book"

		task.synchronize()
		plyProgressEvent:Fire(jobId, ply, ply, {
			ply = ply,
			color = moverColor,
			from = legal.from,
			to = legal.to,
			san = sanStr or "",
			whiteCp = evAfter.whiteCp,
			evalFraction = MoveClassifier.EvalToBarFraction(evAfter.whiteCp),
			classification = classified,
			missedBestFrom = if showMissed then prevBestFrom else nil,
			missedBestTo = if showMissed then prevBestTo else nil,
			missedBestSan = if showMissed then prevBestSan else nil,
			bestFrom = evAfter.bestFrom,
			bestTo = evAfter.bestTo,
			bestSan = evAfter.bestSan,
			yields = evAfter.yields,
			_nextBestMove = evAfter.bestMove,
			_nextBestScore = evAfter.score,
			_nextSecondBest = evAfter.secondBestScore,
			_nextLegalCount = evAfter.legalMoveCount,
		})
		gameDoneEvent:Fire(jobId, true)
	end
)

actor:BindToMessageParallel(
	"AnalyzeGame",
	function(
		jobId: number,
		initialFen: string,
		movesList: { { from: number, to: number, promo: number?, san: string? } },
		maxDepth: number,
		timeLimitMs: number
	)
		SearchEngine.ClearTT(scratch)
		local totalPlies = #movesList
		local pos = Position.FromFEN(initialFen) or Position.Start()

		if isCancelled(jobId) then
			task.synchronize()
			gameDoneEvent:Fire(jobId, false)
			return
		end

		-- Evaluate initial position (ply 0) with GM exactEval
		local ev0 = evalPositionGM(pos, maxDepth, timeLimitMs, jobId, totalPlies > 0)
		if isCancelled(jobId) then
			task.synchronize()
			gameDoneEvent:Fire(jobId, false)
			return
		end

		task.synchronize()
		plyProgressEvent:Fire(jobId, 0, totalPlies, {
			ply = 0,
			whiteCp = ev0.whiteCp,
			evalFraction = MoveClassifier.EvalToBarFraction(ev0.whiteCp),
			bestFrom = ev0.bestFrom,
			bestTo = ev0.bestTo,
			bestSan = ev0.bestSan,
			yields = ev0.yields,
			_nextBestMove = ev0.bestMove,
			_nextBestScore = ev0.score,
			_nextSecondBest = ev0.secondBestScore,
		})
		if isCancelled(jobId) then
			gameDoneEvent:Fire(jobId, false)
			return
		end
		task.desynchronize()

		local posBefore = pos
		local bestMoveBefore = ev0.bestMove
		local bestScoreBefore = ev0.score
		local secondBestBefore = ev0.secondBestScore
		local legalCountBefore = ev0.legalMoveCount
		local bestFromBefore = ev0.bestFrom
		local bestToBefore = ev0.bestTo
		local bestSanBefore = ev0.bestSan

		for ply = 1, totalPlies do
			if isCancelled(jobId) then
				task.synchronize()
				gameDoneEvent:Fire(jobId, false)
				return
			end

			local mv = movesList[ply]
			local legal = MoveGen.FindLegalMove(posBefore, mv.from, mv.to, mv.promo)
			if not legal then
				break
			end

			local moverColor = posBefore.turn
			local isBook = (ply <= 16) and isMoveInBook(posBefore, mv.from, mv.to, mv.promo)
			local packedPlayed = packMoveInt(legal.from, legal.to, legal.promo, legal.flags)

			local posAfter = Position.FromFEN(Position.ToFEN(posBefore)) :: Types.Position
			Position.MakeMove(posAfter, legal)

			local evAfter = evalPositionGM(posAfter, maxDepth, timeLimitMs, jobId, ply < totalPlies)
			if isCancelled(jobId) then
				task.synchronize()
				gameDoneEvent:Fire(jobId, false)
				return
			end

			local playedCp = if moverColor == "White" then evAfter.whiteCp else -evAfter.whiteCp
			local classified = MoveClassifier.ClassifyMove({
				ply = ply,
				posBefore = posBefore,
				posAfter = posAfter,
				fromSq = legal.from,
				toSq = legal.to,
				isBestMove = (packedPlayed == bestMoveBefore),
				bestCp = bestScoreBefore,
				playedCp = playedCp,
				secondBestCp = secondBestBefore,
				legalMoveCount = legalCountBefore,
				isBookMove = isBook,
				flags = legal.flags,
				promo = legal.promo,
			})

			local showMissed = classified.label ~= "Best"
				and classified.label ~= "Brilliant"
				and classified.label ~= "Great"
				and classified.label ~= "Book"

			task.synchronize()
			plyProgressEvent:Fire(jobId, ply, totalPlies, {
				ply = ply,
				color = moverColor,
				from = legal.from,
				to = legal.to,
				san = mv.san or "",
				whiteCp = evAfter.whiteCp,
				evalFraction = MoveClassifier.EvalToBarFraction(evAfter.whiteCp),
				classification = classified,
				missedBestFrom = if showMissed then bestFromBefore else nil,
				missedBestTo = if showMissed then bestToBefore else nil,
				missedBestSan = if showMissed then bestSanBefore else nil,
				bestFrom = evAfter.bestFrom,
				bestTo = evAfter.bestTo,
				bestSan = evAfter.bestSan,
				yields = evAfter.yields,
				_nextBestMove = evAfter.bestMove,
				_nextBestScore = evAfter.score,
				_nextSecondBest = evAfter.secondBestScore,
				_nextLegalCount = evAfter.legalMoveCount,
			})

			if isCancelled(jobId) then
				gameDoneEvent:Fire(jobId, false)
				return
			end
			task.wait()
			task.desynchronize()

			posBefore = posAfter
			bestMoveBefore = evAfter.bestMove
			bestScoreBefore = evAfter.score
			secondBestBefore = evAfter.secondBestScore
			legalCountBefore = evAfter.legalMoveCount
			bestFromBefore = evAfter.bestFrom
			bestToBefore = evAfter.bestTo
			bestSanBefore = evAfter.bestSan
		end

		task.synchronize()
		gameDoneEvent:Fire(jobId, true)
	end
)

actor:BindToMessageParallel("AnalyzeHint", function(jobId: number, fen: string, timeLimitMs: number)
	local pos = Position.FromFEN(fen)
	if not pos or isCancelled(jobId) then
		task.synchronize()
		hintResultEvent:Fire(jobId, false, 0, 0, nil, 0, 0)
		return
	end

	local res = SearchEngine.Search(pos, {
		maxDepth = 10,
		timeLimitMs = math.clamp(timeLimitMs or 300, 50, 1500),
		computeSecondBest = false,
	}, scratch, makeSearchHooks(jobId, 0.0035))

	if isCancelled(jobId) or res.packedMove == 0 then
		task.synchronize()
		hintResultEvent:Fire(jobId, false, 0, 0, nil, 0, 0)
		return
	end

	local fromSq = Types.UnpackFrom(res.packedMove)
	local toSq = Types.UnpackTo(res.packedMove)
	local rawPromo = Types.UnpackPromo(res.packedMove)
	local promo: number? = if rawPromo ~= 0 then rawPromo else nil

	task.synchronize()
	hintResultEvent:Fire(jobId, true, fromSq, toSq, promo, res.whiteScoreCp, res.depth)
end)

actor:BindToMessageParallel(
	"AnalyzeEvalBatch",
	function(jobId: number, items: { { ply: number, fen: string, needSecondBest: boolean } }, maxDepth: number, timeLimitMs: number)
		SearchEngine.ClearTT(scratch)
		for idx = 1, #items do
			if isCancelled(jobId) then
				task.synchronize()
				evalBatchDoneEvent:Fire(jobId, false)
				return
			end

			local item = items[idx]
			local pos = Position.FromFEN(item.fen)
			if pos then
				local ev = evalPositionGM(pos, maxDepth, timeLimitMs, jobId, item.needSecondBest)
				if isCancelled(jobId) then
					task.synchronize()
					evalBatchDoneEvent:Fire(jobId, false)
					return
				end
				task.synchronize()
				evalBatchItemEvent:Fire(jobId, item.ply, ev)
				task.wait()
				task.desynchronize()
			else
				task.wait()
				task.desynchronize()
			end
		end

		task.synchronize()
		evalBatchDoneEvent:Fire(jobId, true)
	end
)

readyEvent:Fire(cancelKey)
