--!strict
-- Pure Math Chess Move Classifier (Chess.com Win%, Accuracy%, Book, Brilliant !!, Great !, Best ★, Excellent, Good, Inaccuracy ?!, Mistake ?, Blunder ??).
-- Zero UI dependencies; reusable across ClientAnalysisWorker, AnalysisViewController, and tests.

local ChessCore = require("../Core")

local Types = ChessCore.Types
local MoveGen = ChessCore.MoveGen
local Eval = ChessCore.Eval
local SEE = require("../Engine/SEE")

local function rgb(r: number, g: number, b: number): any
	if Color3 ~= nil then
		return Color3.fromRGB(r, g, b)
	end
	return { R = r / 255, G = g / 255, B = b / 255 }
end

export type MoveLabel =
	"Book"
	| "Brilliant"
	| "Great"
	| "Best"
	| "Excellent"
	| "Good"
	| "Inaccuracy"
	| "Mistake"
	| "Miss"
	| "Blunder"

export type PhaseStatus = "None" | "Best" | "Good" | "Inaccuracy" | "Mistake" | "Blunder"

export type ClassificationMeta = {
	label: MoveLabel,
	symbol: string,
	color: Color3,
	nameKey: string,
}

export type ClassifyInput = {
	ply: number,
	posBefore: Types.Position,
	posAfter: Types.Position,
	fromSq: number,
	toSq: number,
	isBestMove: boolean,
	bestCp: number, -- side-to-move centipawns BEFORE move
	playedCp: number, -- mover's perspective centipawns AFTER move
	secondBestCp: number?, -- side-to-move centipawns of 2nd best move BEFORE move
	legalMoveCount: number?, -- number of legal moves before this move
	isBookMove: boolean?,
	flags: number?,
	promo: number?,
}

export type ClassifiedMove = {
	label: MoveLabel,
	symbol: string,
	color: Color3,
	nameKey: string,
	winDrop: number,
	accuracy: number,
	preWinPct: number,
	postWinPct: number,
}

export type GameSummary = {
	whiteAccuracy: number,
	blackAccuracy: number,
	whiteCounts: { [MoveLabel]: number },
	blackCounts: { [MoveLabel]: number },
	whiteRating: number,
	blackRating: number,
	phases: {
		Opening: { White: PhaseStatus, Black: PhaseStatus },
		Middlegame: { White: PhaseStatus, Black: PhaseStatus },
		Endgame: { White: PhaseStatus, Black: PhaseStatus },
	},
}

local MoveClassifier = {}

local MATE_THRESHOLD = 28000

MoveClassifier.ORDER = {
	"Brilliant",
	"Great",
	"Best",
	"Excellent",
	"Good",
	"Book",
	"Inaccuracy",
	"Miss",
	"Mistake",
	"Blunder",
} :: { MoveLabel }

MoveClassifier.LABEL_TO_INDEX = {
	Brilliant = 0,
	Great = 1,
	Best = 2,
	Excellent = 3,
	Good = 4,
	Book = 5,
	Inaccuracy = 6,
	Miss = 7,
	Mistake = 8,
	Blunder = 9,
} :: { [MoveLabel]: number }

MoveClassifier.INDEX_TO_LABEL = {
	[0] = "Brilliant",
	[1] = "Great",
	[2] = "Best",
	[3] = "Excellent",
	[4] = "Good",
	[5] = "Book",
	[6] = "Inaccuracy",
	[7] = "Miss",
	[8] = "Mistake",
	[9] = "Blunder",
} :: { [number]: MoveLabel }

MoveClassifier.META = {
	Book = {
		label = "Book",
		symbol = "BK",
		color = rgb(190, 146, 92),
		nameKey = "chess.review.label_book",
	},
	Brilliant = {
		label = "Brilliant",
		symbol = "!!",
		color = rgb(27, 181, 173),
		nameKey = "chess.review.label_brilliant",
	},
	Great = {
		label = "Great",
		symbol = "!",
		color = rgb(91, 139, 245),
		nameKey = "chess.review.label_great",
	},
	Best = {
		label = "Best",
		symbol = "★",
		color = rgb(129, 182, 76),
		nameKey = "chess.review.label_best",
	},
	Excellent = {
		label = "Excellent",
		symbol = "✓+",
		color = rgb(150, 188, 75),
		nameKey = "chess.review.label_excellent",
	},
	Good = {
		label = "Good",
		symbol = "✓",
		color = rgb(127, 166, 123),
		nameKey = "chess.review.label_good",
	},
	Inaccuracy = {
		label = "Inaccuracy",
		symbol = "?!",
		color = rgb(247, 198, 49),
		nameKey = "chess.review.label_inaccuracy",
	},
	Mistake = {
		label = "Mistake",
		symbol = "?",
		color = rgb(229, 143, 42),
		nameKey = "chess.review.label_mistake",
	},
	Miss = {
		label = "Miss",
		symbol = "✕",
		color = rgb(232, 93, 74),
		nameKey = "chess.review.label_miss",
	},
	Blunder = {
		label = "Blunder",
		symbol = "??",
		color = rgb(202, 52, 49),
		nameKey = "chess.review.label_blunder",
	},
} :: { [MoveLabel]: ClassificationMeta }

function MoveClassifier.CpToWinPercent(cp: number): number
	if cp >= MATE_THRESHOLD then
		return 100
	elseif cp <= -MATE_THRESHOLD then
		return 0
	end
	local win = 50 + 50 * (2 / (1 + math.exp(-0.00368208 * cp)) - 1)
	return math.clamp(win, 0, 100)
end

function MoveClassifier.ComputeMoveAccuracy(winDrop: number): number
	local acc = 103.1668 * math.exp(-0.04354 * math.max(0, winDrop)) - 3.1669
	return math.clamp(acc, 0, 100)
end

function MoveClassifier.EvalToBarFraction(whiteCp: number): number
	return MoveClassifier.CpToWinPercent(whiteCp) / 100
end

function MoveClassifier.FormatEval(whiteCp: number): string
	if whiteCp >= MATE_THRESHOLD then
		if whiteCp >= 29000 then
			return "#"
		end
		local pliesToMate = math.max(1, (29000 - whiteCp) - 1)
		local fullMoves = math.max(1, math.ceil(pliesToMate / 2))
		return "+M" .. tostring(fullMoves)
	elseif whiteCp <= -MATE_THRESHOLD then
		if whiteCp <= -29000 then
			return "-#"
		end
		local pliesToMate = math.max(1, (29000 + whiteCp) - 1)
		local fullMoves = math.max(1, math.ceil(pliesToMate / 2))
		return "-M" .. tostring(fullMoves)
	end
	local pawns = whiteCp / 100
	if math.abs(pawns) < 0.05 then
		return "0.0"
	end
	return string.format("%+.2f", pawns)
end

-- Detects whether a move genuinely sacrifices net material (active moved-piece sacrifice OR passive
-- en-prise sacrifice of another >= Knight piece), using exact legal opponent captures so ordinary
-- checks, equal trades, or defended equal-value exchanges NEVER false-trigger Brilliant.
function MoveClassifier.IsMaterialSacrifice(
	posBefore: Types.Position,
	fromSq: number,
	toSq: number,
	posAfter: Types.Position
): boolean
	local movedPiece = posBefore.board[fromSq + 1]
	if movedPiece == 0 then
		return false
	end
	local movedType = Types.PieceType(movedPiece)
	if movedType == Types.KING then
		return false
	end

	local moverIsWhite = (posBefore.turn == "White")
	local movedVal = Eval.PIECE_CP[movedType] or 0
	local targetBefore = posBefore.board[toSq + 1]
	local capturedVal = if targetBefore ~= 0 then (Eval.PIECE_CP[Types.PieceType(targetBefore)] or 0) else 0

	local oppMoves = MoveGen.LegalMoves(posAfter)
	local cheapestAttackerToDest = math.huge
	local maxPassiveNetLoss = 0

	for _, om in ipairs(oppMoves) do
		local atkPiece = posAfter.board[om.from + 1]
		local atkType = Types.PieceType(atkPiece)
		local atkVal = Eval.PIECE_CP[atkType] or 0
		if om.to == toSq then
			if atkVal < cheapestAttackerToDest then
				cheapestAttackerToDest = atkVal
			end
		else
			local vicPiece = posAfter.board[om.to + 1]
			if vicPiece ~= 0 and Types.PieceColor(vicPiece) == posBefore.turn then
				local vicType = Types.PieceType(vicPiece)
				local vicVal = Eval.PIECE_CP[vicType] or 0
				if vicVal >= 300 and (vicVal - capturedVal) >= 180 then
					local defended = MoveGen.IsAttackedByWhite(posAfter.board, om.to, moverIsWhite)
					local netLoss = if defended then (vicVal - atkVal - capturedVal) else (vicVal - capturedVal)
					if netLoss > maxPassiveNetLoss then
						maxPassiveNetLoss = netLoss
					end
				end
			end
		end
	end

	if maxPassiveNetLoss >= 180 then
		return true
	end

	if movedType == Types.PAWN or cheapestAttackerToDest == math.huge then
		return false
	end
	if capturedVal >= movedVal - 50 then
		return false
	end

	local defendedDest = MoveGen.IsAttackedByWhite(posAfter.board, toSq, moverIsWhite)
	if not defendedDest then
		return (movedVal - capturedVal) >= 180
	end

	if cheapestAttackerToDest <= movedVal - 150 and (movedVal - cheapestAttackerToDest - capturedVal) >= 150 then
		return true
	end

	return false
end

function MoveClassifier.ClassifyMove(input: ClassifyInput): ClassifiedMove
	local preWinPct = MoveClassifier.CpToWinPercent(input.bestCp)
	local postWinPct = MoveClassifier.CpToWinPercent(input.playedCp)
	local winDrop = math.max(0, preWinPct - postWinPct)
	local accuracy = MoveClassifier.ComputeMoveAccuracy(winDrop)

	local blunderedIntoMate = (not input.isBestMove) and (input.bestCp > -MATE_THRESHOLD and input.playedCp <= -MATE_THRESHOLD)
	local seeScore = SEE.Evaluate(input.posBefore, input.fromSq, input.toSq, input.flags, input.promo)

	local label: MoveLabel
	if input.isBookMove then
		label = "Book"
	elseif blunderedIntoMate then
		label = "Blunder"
	elseif input.isBestMove and input.secondBestCp ~= nil then
		local secWinPct = MoveClassifier.CpToWinPercent(input.secondBestCp :: number)
		local gap = preWinPct - secWinPct
		if gap >= 12.0 then
			if seeScore < 0 and postWinPct >= 45.0 then
				label = "Brilliant"
			else
				label = "Great"
			end
		else
			label = "Best"
		end
	elseif input.isBestMove or winDrop <= 1.0 then
		label = "Best"
	elseif winDrop <= 3.0 then
		label = "Excellent"
	elseif winDrop <= 6.0 then
		label = "Good"
	elseif winDrop <= 11.0 then
		label = "Inaccuracy"
	elseif winDrop <= 20.0 then
		label = "Mistake"
	else
		label = "Blunder"
	end

	local meta = MoveClassifier.META[label]
	return {
		label = label,
		symbol = meta.symbol,
		color = meta.color,
		nameKey = meta.nameKey,
		winDrop = winDrop,
		accuracy = accuracy,
		preWinPct = preWinPct,
		postWinPct = postWinPct,
	}
end

local function makeEmptyCounts(): { [MoveLabel]: number }
	return {
		Book = 0,
		Brilliant = 0,
		Great = 0,
		Best = 0,
		Excellent = 0,
		Good = 0,
		Inaccuracy = 0,
		Mistake = 0,
		Miss = 0,
		Blunder = 0,
	}
end

function MoveClassifier.EstimateGameRating(accuracy: number, refElo: number?): number
	local base = refElo or 1400
	local raw = base + (accuracy - 72) * 26
	local clamped = math.clamp(raw, 300, 2900)
	return math.floor(clamped / 50 + 0.5) * 50
end

local function computePhaseStatus(accSum: number, count: number, blunders: number): PhaseStatus
	if count <= 0 then
		return "None"
	end
	if blunders > 0 then
		return "Blunder"
	end
	local avg = accSum / count
	if avg >= 88 then
		return "Best"
	elseif avg >= 75 then
		return "Good"
	elseif avg >= 60 then
		return "Inaccuracy"
	else
		return "Mistake"
	end
end

function MoveClassifier.SummarizePhases(
	entries: { { ply: number?, color: Types.Color, classification: ClassifiedMove } }
): {
	Opening: { White: PhaseStatus, Black: PhaseStatus },
	Middlegame: { White: PhaseStatus, Black: PhaseStatus },
	Endgame: { White: PhaseStatus, Black: PhaseStatus },
}
	local acc = {
		Opening = { White = 0, Black = 0 },
		Middlegame = { White = 0, Black = 0 },
		Endgame = { White = 0, Black = 0 },
	}
	local cnt = {
		Opening = { White = 0, Black = 0 },
		Middlegame = { White = 0, Black = 0 },
		Endgame = { White = 0, Black = 0 },
	}
	local blun = {
		Opening = { White = 0, Black = 0 },
		Middlegame = { White = 0, Black = 0 },
		Endgame = { White = 0, Black = 0 },
	}

	for idx, e in ipairs(entries) do
		local ply = e.ply or idx
		local phase = if ply <= 12 then "Opening" elseif ply <= 34 then "Middlegame" else "Endgame"
		local side = e.color
		acc[phase][side] += e.classification.accuracy
		cnt[phase][side] += 1
		if e.classification.label == "Blunder" or e.classification.label == "Miss" then
			blun[phase][side] += 1
		end
	end

	return {
		Opening = {
			White = computePhaseStatus(acc.Opening.White, cnt.Opening.White, blun.Opening.White),
			Black = computePhaseStatus(acc.Opening.Black, cnt.Opening.Black, blun.Opening.Black),
		},
		Middlegame = {
			White = computePhaseStatus(acc.Middlegame.White, cnt.Middlegame.White, blun.Middlegame.White),
			Black = computePhaseStatus(acc.Middlegame.Black, cnt.Middlegame.Black, blun.Middlegame.Black),
		},
		Endgame = {
			White = computePhaseStatus(acc.Endgame.White, cnt.Endgame.White, blun.Endgame.White),
			Black = computePhaseStatus(acc.Endgame.Black, cnt.Endgame.Black, blun.Endgame.Black),
		},
	}
end

function MoveClassifier.SummarizeGame(
	entries: { { ply: number?, color: Types.Color, classification: ClassifiedMove } },
	refElo: number?
): GameSummary
	local wCounts = makeEmptyCounts()
	local bCounts = makeEmptyCounts()
	local wSum, wN = 0, 0
	local bSum, bN = 0, 0

	for _, e in ipairs(entries) do
		local c = e.classification
		if e.color == "White" then
			wCounts[c.label] = (wCounts[c.label] or 0) + 1
			wSum += c.accuracy
			wN += 1
		else
			bCounts[c.label] = (bCounts[c.label] or 0) + 1
			bSum += c.accuracy
			bN += 1
		end
	end

	local wAcc = if wN > 0 then (math.floor((wSum / wN) * 10 + 0.5) / 10) else 100
	local bAcc = if bN > 0 then (math.floor((bSum / bN) * 10 + 0.5) / 10) else 100

	return {
		whiteAccuracy = wAcc,
		blackAccuracy = bAcc,
		whiteCounts = wCounts,
		blackCounts = bCounts,
		whiteRating = MoveClassifier.EstimateGameRating(wAcc, refElo),
		blackRating = MoveClassifier.EstimateGameRating(bAcc, refElo),
		phases = MoveClassifier.SummarizePhases(entries),
	}
end

return MoveClassifier
