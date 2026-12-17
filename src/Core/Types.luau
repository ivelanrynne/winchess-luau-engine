--!native
--!optimize 2
--!strict
-- Pure Luau ChessCore Types & Constants (zero Roblox Instance dependencies)

export type Color = "White" | "Black"
export type PieceTypeName = "Pawn" | "Knight" | "Bishop" | "Rook" | "Queen" | "King"

export type Move = {
	from: number, -- 0..63 (a1 = 0, h8 = 63)
	to: number, -- 0..63
	promo: number?, -- piece type 2=N, 3=B, 4=R, 5=Q (without color bit)
	flags: number, -- bit32 flags
}

export type Undo = {
	move: Move,
	movedPiece: number,
	capturedPiece: number,
	capturedSq: number,
	castling: number,
	epSquare: number?,
	halfmove: number,
	fullmove: number,
	hashHi: number,
	hashLo: number,
	pawnHashLo: number,
	whiteKingSq: number,
	blackKingSq: number,
}

-- Zero-allocation flat parallel arrays for search/perft MakeMovePacked/UnmakeMovePacked
export type FastUndoStack = {
	packedMove: { number },
	movedPiece: { number },
	capturedPiece: { number },
	capturedSq: { number },
	castling: { number },
	epSquare: { number }, -- -1 when nil
	halfmove: { number },
	fullmove: { number },
	hashHi: { number },
	hashLo: { number },
	pawnHashLo: { number },
	whiteKingSq: { number },
	blackKingSq: { number },
}

export type Position = {
	board: { number }, -- 1-based length 64: board[sq + 1] (UI/Server compat mirror)
	boardBuf: buffer, -- 64-byte flat i8 buffer (0..63), canonical hot-path board
	wPieces: { number }, -- static 16-slot list of living White squares (0..63)
	wCount: number,
	bPieces: { number }, -- static 16-slot list of living Black squares (0..63)
	bCount: number,
	sqSlot: buffer, -- 64-byte i8 buffer: 1-based index in wPieces/bPieces (0 if empty)
	turn: Color,
	castling: number, -- bit: 1=K, 2=Q, 4=k, 8=q
	epSquare: number?, -- 0..63 or nil
	halfmove: number,
	fullmove: number,
	hashHi: number,
	hashLo: number,
	pawnHashLo: number,
	whiteKingSq: number,
	blackKingSq: number,
	history: { Undo },
}

export type GameStatus = {
	over: boolean,
	result: ("White" | "Black" | "Draw")?,
	reason: (
		"Checkmate"
		| "Stalemate"
		| "ThreefoldRepetition"
		| "FiftyMoveRule"
		| "InsufficientMaterial"
		| "Resignation"
		| "Timeout"
		| "DrawAgreement"
		| "Abandonment"
	)?,
	inCheck: boolean,
}

local Types = {}

-- Piece codes (i8: 0 = empty, +1..+6 = White, -1..-6 = Black)
Types.EMPTY = 0
Types.PAWN = 1
Types.KNIGHT = 2
Types.BISHOP = 3
Types.ROOK = 4
Types.QUEEN = 5
Types.KING = 6

Types.WP = 1
Types.WN = 2
Types.WB = 3
Types.WR = 4
Types.WQ = 5
Types.WK = 6

Types.BP = -1
Types.BN = -2
Types.BB = -3
Types.BR = -4
Types.BQ = -5
Types.BK = -6

-- Move flags
Types.FLAG_NONE = 0
Types.FLAG_CAPTURE = 1
Types.FLAG_DOUBLE_PUSH = 2
Types.FLAG_EN_PASSANT = 4
Types.FLAG_CASTLE_K = 8
Types.FLAG_CASTLE_Q = 16
Types.FLAG_PROMOTION = 32

-- Castling rights bits
Types.CASTLE_WK = 1
Types.CASTLE_WQ = 2
Types.CASTLE_BK = 4
Types.CASTLE_BQ = 8

Types.START_FEN = "rnbqkbnr/pppppppp/8/8/8/8/PPPPPPPP/RNBQKBNR w KQkq - 0 1"

Types.TYPE_TO_NAME = {
	[1] = "Pawn",
	[2] = "Knight",
	[3] = "Bishop",
	[4] = "Rook",
	[5] = "Queen",
	[6] = "King",
} :: { [number]: PieceTypeName }

Types.NAME_TO_TYPE = {
	Pawn = 1,
	Knight = 2,
	Bishop = 3,
	Rook = 4,
	Queen = 5,
	King = 6,
} :: { [string]: number }

Types.TYPE_TO_SAN_CHAR = {
	[1] = "",
	[2] = "N",
	[3] = "B",
	[4] = "R",
	[5] = "Q",
	[6] = "K",
} :: { [number]: string }

Types.PIECE_TO_FEN_CHAR = {
	[1] = "P",
	[2] = "N",
	[3] = "B",
	[4] = "R",
	[5] = "Q",
	[6] = "K",
	[-1] = "p",
	[-2] = "n",
	[-3] = "b",
	[-4] = "r",
	[-5] = "q",
	[-6] = "k",
} :: { [number]: string }

Types.FEN_CHAR_TO_PIECE = {
	P = 1,
	N = 2,
	B = 3,
	R = 4,
	Q = 5,
	K = 6,
	p = -1,
	n = -2,
	b = -3,
	r = -4,
	q = -5,
	k = -6,
} :: { [string]: number }

function Types.OppositeColor(c: Color): Color
	return if c == "White" then "Black" else "White"
end

function Types.IsWhite(p: number): boolean
	return p > 0
end

function Types.IsBlack(p: number): boolean
	return p < 0
end

function Types.PieceColor(p: number): Color?
	if p > 0 then
		return "White"
	elseif p < 0 then
		return "Black"
	end
	return nil
end

function Types.PieceType(p: number): number
	return if p < 0 then -p else p
end

function Types.MakePiece(c: Color, pType: number): number
	return if c == "White" then pType else -pType
end

function Types.FileOf(sq: number): number
	return sq % 8
end

function Types.RankOf(sq: number): number
	return math.floor(sq / 8)
end

function Types.SquareOf(file: number, rank: number): number
	return rank * 8 + file
end

function Types.SquareToAlgebraic(sq: number): string
	local f = sq % 8
	local r = math.floor(sq / 8)
	return string.char(97 + f) .. tostring(r + 1)
end

function Types.AlgebraicToSquare(alg: string): number?
	if #alg ~= 2 then
		return nil
	end
	local f = string.byte(alg, 1) - 97
	local r = string.byte(alg, 2) - 49
	if f < 0 or f > 7 or r < 0 or r > 7 then
		return nil
	end
	return r * 8 + f
end

function Types.PieceIndex12(p: number): number
	-- Maps +1..+6 -> 1..6, -1..-6 -> 7..12
	if p > 0 then
		return p
	end
	return 6 - p
end

-- Packed 21-bit integer Move encoding (zero heap allocation):
-- bits 0..5:   from (0..63)
-- bits 6..11:  to (0..63)
-- bits 12..14: promo (0 = none, 2=N, 3=B, 4=R, 5=Q)
-- bits 15..20: flags (FLAG_CAPTURE..FLAG_PROMOTION)
function Types.PackMove(from: number, to: number, promo: number, flags: number): number
	return bit32.bor(from, bit32.lshift(to, 6), bit32.lshift(promo, 12), bit32.lshift(flags, 15))
end

function Types.UnpackFrom(m: number): number
	return bit32.band(m, 63)
end

function Types.UnpackTo(m: number): number
	return bit32.band(bit32.rshift(m, 6), 63)
end

function Types.UnpackPromo(m: number): number
	return bit32.band(bit32.rshift(m, 12), 7)
end

function Types.UnpackFlags(m: number): number
	return bit32.rshift(m, 15)
end

function Types.UnpackToMoveTable(m: number): Move
	local promo = bit32.band(bit32.rshift(m, 12), 7)
	return {
		from = bit32.band(m, 63),
		to = bit32.band(bit32.rshift(m, 6), 63),
		promo = if promo ~= 0 then promo else nil,
		flags = bit32.rshift(m, 15),
	}
end

function Types.CreateFastUndoStack(maxPly: number?): FastUndoStack
	local cap = maxPly or 128
	return {
		packedMove = table.create(cap, 0),
		movedPiece = table.create(cap, 0),
		capturedPiece = table.create(cap, 0),
		capturedSq = table.create(cap, 0),
		castling = table.create(cap, 0),
		epSquare = table.create(cap, -1),
		halfmove = table.create(cap, 0),
		fullmove = table.create(cap, 0),
		hashHi = table.create(cap, 0),
		hashLo = table.create(cap, 0),
		pawnHashLo = table.create(cap, 0),
		whiteKingSq = table.create(cap, 0),
		blackKingSq = table.create(cap, 0),
	}
end

return Types
