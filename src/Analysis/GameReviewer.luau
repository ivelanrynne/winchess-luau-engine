--!strict
-- Pure Luau Game Reviewer (MultiPV=2 + OpeningBook + MoveClassifier)
-- Zero UI or Roblox globals; works on both Lune CLI and Roblox.

local ChessCore = require("../Core")
local SearchEngine = require("../Engine/SearchEngine")
local OpeningBook = require("../Engine/OpeningBook")
local MoveClassifier = require("./MoveClassifier")

local Types = ChessCore.Types
local Position = ChessCore.Position
local MoveGen = ChessCore.MoveGen
local SAN = ChessCore.SAN

local PROMO_CHAR_MAP: { [string]: number } = {
	n = Types.KNIGHT,
	b = Types.BISHOP,
	r = Types.ROOK,
	q = Types.QUEEN,
}

local PROMO_TO_CHAR: { [number]: string } = {
	[Types.KNIGHT] = "n",
	[Types.BISHOP] = "b",
	[Types.ROOK] = "r",
	[Types.QUEEN] = "q",
}

local function packedToUci(mv: number): string
	if mv == 0 then
		return "0000"
	end
	local s = Types.SquareToAlgebraic(Types.UnpackFrom(mv)) .. Types.SquareToAlgebraic(Types.UnpackTo(mv))
	local promo = Types.UnpackPromo(mv)
	if promo ~= 0 then
		s ..= PROMO_TO_CHAR[promo] or ""
	end
	return s
end

local function parseUciMove(pos: Types.Position, uci: string): Types.Move?
	if #uci < 4 then
		return nil
	end
	local fromSq = Types.AlgebraicToSquare(string.sub(uci, 1, 2))
	local toSq = Types.AlgebraicToSquare(string.sub(uci, 3, 4))
	if not fromSq or not toSq then
		return nil
	end
	local promo: number? = nil
	if #uci >= 5 then
		promo = PROMO_CHAR_MAP[string.lower(string.sub(uci, 5, 5))]
	end
	return MoveGen.FindLegalMove(pos, fromSq, toSq, promo)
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

export type PlyReport = {
	ply: number,
	uci: string,
	san: string,
	color: "White" | "Black",
	whiteCp: number,
	evalFraction: number,
	bestMove: string,
	secondBestMove: string?,
	classification: MoveClassifier.ClassifiedMove,
}

export type ReviewOptions = {
	initialFen: string?,
	depth: number?,
	movetimeMs: number?,
	hashMB: number?,
	onProgress: ((ply: number, report: PlyReport) -> ())?,
}

export type ReviewResult = {
	plies: { PlyReport },
	summary: MoveClassifier.GameSummary,
}

local GameReviewer = {}

function GameReviewer.ReviewGame(
	movesUci: { string },
	opts: ReviewOptions?,
	scratchArg: SearchEngine.SearchScratch?
): ReviewResult
	local o = opts or ({} :: ReviewOptions)
	local depth = o.depth or 8
	local movetimeMs = o.movetimeMs or 200
	local scratch = scratchArg or SearchEngine.CreateScratch(o.hashMB or 16)
	SearchEngine.ClearTT(scratch)

	local pos = if o.initialFen then (Position.FromFEN(o.initialFen) or Position.Start()) else Position.Start()
	local totalPlies = #movesUci
	local plies: { PlyReport } = {}
	local summaryInputs: { { ply: number?, color: "White" | "Black", classification: MoveClassifier.ClassifiedMove } } = {}

	local function evalPos(p: Types.Position, needSecond: boolean): SearchEngine.SearchResult
		return SearchEngine.Search(p, {
			maxDepth = depth,
			timeLimitMs = movetimeMs,
			multiPV = if needSecond then 2 else 1,
		}, scratch)
	end

	local evBefore = evalPos(pos, totalPlies > 0)

	for ply = 1, totalPlies do
		local uci = movesUci[ply]
		local legal = parseUciMove(pos, uci)
		if not legal then
			break
		end

		local moverColor = pos.turn
		local sanStr = SAN.ToSAN(pos, legal)
		local isBook = (ply <= 16) and isMoveInBook(pos, legal.from, legal.to, legal.promo)
		local packedPlayed = Types.PackMove(legal.from, legal.to, legal.promo or 0, legal.flags)

		local posBefore = Position.Clone(pos)
		Position.MakeMove(pos, legal)
		local posAfter = Position.Clone(pos)

		local evAfter = evalPos(pos, ply < totalPlies)
		local playedCp = if moverColor == "White" then evAfter.whiteScoreCp else -evAfter.whiteScoreCp

		local classified = MoveClassifier.ClassifyMove({
			ply = ply,
			posBefore = posBefore,
			posAfter = posAfter,
			fromSq = legal.from,
			toSq = legal.to,
			isBestMove = (packedPlayed == evBefore.bestMove),
			bestCp = evBefore.score,
			playedCp = playedCp,
			secondBestCp = if evBefore.secondBestMove ~= 0 then evBefore.secondBestScore else nil,
			legalMoveCount = evBefore.legalMoveCount,
			isBookMove = isBook,
			flags = legal.flags,
			promo = legal.promo,
		})

		local report: PlyReport = {
			ply = ply,
			uci = uci,
			san = sanStr,
			color = moverColor,
			whiteCp = evAfter.whiteScoreCp,
			evalFraction = MoveClassifier.EvalToBarFraction(evAfter.whiteScoreCp),
			bestMove = packedToUci(evBefore.bestMove),
			secondBestMove = if evBefore.secondBestMove ~= 0 then packedToUci(evBefore.secondBestMove) else nil,
			classification = classified,
		}
		table.insert(plies, report)
		table.insert(summaryInputs, {
			ply = ply,
			color = moverColor,
			classification = classified,
		})

		if o.onProgress then
			o.onProgress(ply, report)
		end

		evBefore = evAfter
	end

	return {
		plies = plies,
		summary = MoveClassifier.SummarizeGame(summaryInputs),
	}
end

return GameReviewer
