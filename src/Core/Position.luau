--!native
--!optimize 2
--!strict
-- Chess Position representation: Flat 64-byte i8 buffer + Static Piece Lists + 2x32-bit Zobrist + Zero-Alloc Make/Unmake

local Types = require("./Types")
local Zobrist = require("./Zobrist")

local Position = {}

local band = bit32.band
local bxor = bit32.bxor
local rshift = bit32.rshift
local readi8 = buffer.readi8
local writei8 = buffer.writei8

local PIECE_HI_FLAT = Zobrist.PIECE_HI_FLAT
local PIECE_LO_FLAT = Zobrist.PIECE_LO_FLAT
local CASTLE_HI = Zobrist.CASTLE_HI
local CASTLE_LO = Zobrist.CASTLE_LO
local EP_HI = Zobrist.EP_HI
local EP_LO = Zobrist.EP_LO
local SIDE_HI = Zobrist.SIDE_HI
local SIDE_LO = Zobrist.SIDE_LO

local FLAG_DOUBLE_PUSH = Types.FLAG_DOUBLE_PUSH
local FLAG_EN_PASSANT = Types.FLAG_EN_PASSANT
local FLAG_CASTLE_K = Types.FLAG_CASTLE_K
local FLAG_CASTLE_Q = Types.FLAG_CASTLE_Q
local FLAG_PROMOTION = Types.FLAG_PROMOTION
local PAWN = Types.PAWN
local KNIGHT = Types.KNIGHT
local BISHOP = Types.BISHOP
local ROOK = Types.ROOK
local QUEEN = Types.QUEEN
local KING = Types.KING
local WP = Types.WP
local BP = Types.BP
local WK = Types.WK
local BK = Types.BK

local function addPiece(pos: Types.Position, sq: number, piece: number)
	local sqSlot = pos.sqSlot
	if piece > 0 then
		local cnt = pos.wCount + 1
		pos.wCount = cnt
		pos.wPieces[cnt] = sq
		writei8(sqSlot, sq, cnt)
	else
		local cnt = pos.bCount + 1
		pos.bCount = cnt
		pos.bPieces[cnt] = sq
		writei8(sqSlot, sq, cnt)
	end
end

local function removePiece(pos: Types.Position, sq: number, piece: number)
	local sqSlot = pos.sqSlot
	local slot = readi8(sqSlot, sq)
	if piece > 0 then
		local wPieces = pos.wPieces
		local lastIdx = pos.wCount
		if slot ~= lastIdx then
			local lastSq = wPieces[lastIdx]
			wPieces[slot] = lastSq
			writei8(sqSlot, lastSq, slot)
		end
		wPieces[lastIdx] = 0
		pos.wCount = lastIdx - 1
		writei8(sqSlot, sq, 0)
	else
		local bPieces = pos.bPieces
		local lastIdx = pos.bCount
		if slot ~= lastIdx then
			local lastSq = bPieces[lastIdx]
			bPieces[slot] = lastSq
			writei8(sqSlot, lastSq, slot)
		end
		bPieces[lastIdx] = 0
		pos.bCount = lastIdx - 1
		writei8(sqSlot, sq, 0)
	end
end

local function movePieceSlot(pos: Types.Position, fromSq: number, toSq: number, piece: number)
	local sqSlot = pos.sqSlot
	local slot = readi8(sqSlot, fromSq)
	if piece > 0 then
		pos.wPieces[slot] = toSq
	else
		pos.bPieces[slot] = toSq
	end
	writei8(sqSlot, toSq, slot)
	writei8(sqSlot, fromSq, 0)
end

function Position.RebuildPieceLists(pos: Types.Position)
	local board = pos.board
	local boardBuf = pos.boardBuf
	local sqSlot = pos.sqSlot
	local wPieces = pos.wPieces
	local bPieces = pos.bPieces
	local wCount = 0
	local bCount = 0

	for i = 1, 16 do
		wPieces[i] = 0
		bPieces[i] = 0
	end

	for sq = 0, 63 do
		local p = board[sq + 1]
		writei8(boardBuf, sq, p)
		if p > 0 then
			wCount += 1
			wPieces[wCount] = sq
			writei8(sqSlot, sq, wCount)
			if p == WK then
				pos.whiteKingSq = sq
			end
		elseif p < 0 then
			bCount += 1
			bPieces[bCount] = sq
			writei8(sqSlot, sq, bCount)
			if p == BK then
				pos.blackKingSq = sq
			end
		else
			writei8(sqSlot, sq, 0)
		end
	end

	pos.wCount = wCount
	pos.bCount = bCount
end

-- Compatibility alias for BoardEditorController
Position.RebuildBitboards = Position.RebuildPieceLists

local function hasEnPassantPawnFast(boardBuf: buffer, isWhite: boolean, epSq: number): boolean
	local f = band(epSq, 7)
	local r = rshift(epSq, 3)
	local pawnRank = if isWhite then r - 1 else r + 1
	if pawnRank < 0 or pawnRank > 7 then
		return false
	end
	local enemyPawn = if isWhite then WP else BP
	local rowBase = pawnRank * 8
	if f > 0 and readi8(boardBuf, rowBase + (f - 1)) == enemyPawn then
		return true
	end
	if f < 7 and readi8(boardBuf, rowBase + (f + 1)) == enemyPawn then
		return true
	end
	return false
end

-- Castling right mask per square (1-based: sq + 1)
local CASTLE_MASK: { number } = table.create(64, 15)
CASTLE_MASK[0 + 1] = band(15, bit32.bnot(Types.CASTLE_WQ)) -- a1
CASTLE_MASK[4 + 1] = band(15, bit32.bnot(Types.CASTLE_WK + Types.CASTLE_WQ)) -- e1
CASTLE_MASK[7 + 1] = band(15, bit32.bnot(Types.CASTLE_WK)) -- h1
CASTLE_MASK[56 + 1] = band(15, bit32.bnot(Types.CASTLE_BQ)) -- a8
CASTLE_MASK[60 + 1] = band(15, bit32.bnot(Types.CASTLE_BK + Types.CASTLE_BQ)) -- e8
CASTLE_MASK[63 + 1] = band(15, bit32.bnot(Types.CASTLE_BK)) -- h8

function Position.FromFEN(fen: string): (Types.Position?, string?)
	local parts: { string } = {}
	for tok in string.gmatch(fen, "%S+") do
		table.insert(parts, tok)
	end
	if #parts < 4 then
		return nil, "FEN requires at least 4 fields"
	end

	local placement = parts[1]
	local sideTok = parts[2]
	local castleTok = parts[3]
	local epTok = parts[4]
	local halfTok = parts[5] or "0"
	local fullTok = parts[6] or "1"

	local board: { number } = table.create(64, 0)
	local boardBuf = buffer.create(64)
	local rank = 7
	local file = 0
	local whiteKingSq = -1
	local blackKingSq = -1

	for i = 1, #placement do
		local ch = string.sub(placement, i, i)
		if ch == "/" then
			if file ~= 8 then
				return nil, "Invalid FEN rank width at rank " .. tostring(rank + 1)
			end
			rank -= 1
			file = 0
			if rank < 0 then
				return nil, "Too many ranks in FEN"
			end
		else
			local digit = tonumber(ch)
			if digit then
				if digit < 1 or digit > 8 then
					return nil, "Invalid empty-square digit in FEN"
				end
				file += digit
				if file > 8 then
					return nil, "Rank overflow in FEN"
				end
			else
				local piece = Types.FEN_CHAR_TO_PIECE[ch]
				if not piece then
					return nil, "Unknown FEN piece character: " .. ch
				end
				if file >= 8 then
					return nil, "Rank overflow in FEN"
				end
				local sq = rank * 8 + file
				board[sq + 1] = piece
				writei8(boardBuf, sq, piece)
				if piece == WK then
					whiteKingSq = sq
				elseif piece == BK then
					blackKingSq = sq
				end
				file += 1
			end
		end
	end

	if rank ~= 0 or file ~= 8 then
		return nil, "Incomplete FEN board placement"
	end
	if whiteKingSq < 0 or blackKingSq < 0 then
		return nil, "FEN must contain both White and Black kings"
	end

	local turn: Types.Color
	if sideTok == "w" then
		turn = "White"
	elseif sideTok == "b" then
		turn = "Black"
	else
		return nil, "Invalid active color in FEN: " .. sideTok
	end

	local castling = 0
	if castleTok ~= "-" then
		for i = 1, #castleTok do
			local c = string.sub(castleTok, i, i)
			if c == "K" then
				castling = bit32.bor(castling, Types.CASTLE_WK)
			elseif c == "Q" then
				castling = bit32.bor(castling, Types.CASTLE_WQ)
			elseif c == "k" then
				castling = bit32.bor(castling, Types.CASTLE_BK)
			elseif c == "q" then
				castling = bit32.bor(castling, Types.CASTLE_BQ)
			else
				return nil, "Invalid castling char in FEN: " .. c
			end
		end
	end

	local epSquare: number? = nil
	if epTok ~= "-" then
		local sq = Types.AlgebraicToSquare(epTok)
		if not sq then
			return nil, "Invalid en passant square in FEN: " .. epTok
		end
		epSquare = sq
	end

	local halfmove = tonumber(halfTok)
	local fullmove = tonumber(fullTok)
	if not halfmove or halfmove < 0 or not fullmove or fullmove < 1 then
		return nil, "Invalid move counters in FEN"
	end

	local pos: Types.Position = {
		board = board,
		boardBuf = boardBuf,
		wPieces = table.create(16, 0),
		wCount = 0,
		bPieces = table.create(16, 0),
		bCount = 0,
		sqSlot = buffer.create(64),
		turn = turn,
		castling = castling,
		epSquare = epSquare,
		halfmove = math.floor(halfmove),
		fullmove = math.floor(fullmove),
		hashHi = 0,
		hashLo = 0,
		pawnHashLo = 0,
		whiteKingSq = whiteKingSq,
		blackKingSq = blackKingSq,
		history = {},
	}
	Position.RebuildPieceLists(pos)
	local hi, lo = Zobrist.ComputeHash(pos)
	pos.hashHi = hi
	pos.hashLo = lo
	pos.pawnHashLo = Zobrist.ComputePawnHash(pos)
	return pos, nil
end

function Position.Start(): Types.Position
	local pos = Position.FromFEN(Types.START_FEN)
	assert(pos ~= nil, "START_FEN failed to parse")
	return pos
end

function Position.ToFEN(pos: Types.Position): string
	local rows: { string } = table.create(8)
	local boardBuf = pos.boardBuf
	for rank = 7, 0, -1 do
		local empty = 0
		local chunks: { string } = {}
		for file = 0, 7 do
			local p = readi8(boardBuf, rank * 8 + file)
			if p == 0 then
				empty += 1
			else
				if empty > 0 then
					table.insert(chunks, tostring(empty))
					empty = 0
				end
				table.insert(chunks, Types.PIECE_TO_FEN_CHAR[p])
			end
		end
		if empty > 0 then
			table.insert(chunks, tostring(empty))
		end
		rows[8 - rank] = table.concat(chunks)
	end

	local sideStr = if pos.turn == "White" then "w" else "b"
	local castleStr = ""
	if band(pos.castling, Types.CASTLE_WK) ~= 0 then
		castleStr ..= "K"
	end
	if band(pos.castling, Types.CASTLE_WQ) ~= 0 then
		castleStr ..= "Q"
	end
	if band(pos.castling, Types.CASTLE_BK) ~= 0 then
		castleStr ..= "k"
	end
	if band(pos.castling, Types.CASTLE_BQ) ~= 0 then
		castleStr ..= "q"
	end
	if castleStr == "" then
		castleStr = "-"
	end

	local epStr = if pos.epSquare then Types.SquareToAlgebraic(pos.epSquare) else "-"
	return string.format("%s %s %s %s %d %d", table.concat(rows, "/"), sideStr, castleStr, epStr, pos.halfmove, pos.fullmove)
end

function Position.Clone(pos: Types.Position): Types.Position
	local newBoard = table.create(64, 0)
	for i = 1, 64 do
		newBoard[i] = pos.board[i]
	end
	local newBuf = buffer.create(64)
	buffer.copy(newBuf, 0, pos.boardBuf, 0, 64)
	local newSqSlot = buffer.create(64)
	buffer.copy(newSqSlot, 0, pos.sqSlot, 0, 64)

	local newW = table.create(16, 0)
	local newB = table.create(16, 0)
	for i = 1, 16 do
		newW[i] = pos.wPieces[i]
		newB[i] = pos.bPieces[i]
	end

	local newHist: { Types.Undo } = table.create(#pos.history)
	for i = 1, #pos.history do
		newHist[i] = pos.history[i]
	end
	return {
		board = newBoard,
		boardBuf = newBuf,
		wPieces = newW,
		wCount = pos.wCount,
		bPieces = newB,
		bCount = pos.bCount,
		sqSlot = newSqSlot,
		turn = pos.turn,
		castling = pos.castling,
		epSquare = pos.epSquare,
		halfmove = pos.halfmove,
		fullmove = pos.fullmove,
		hashHi = pos.hashHi,
		hashLo = pos.hashLo,
		pawnHashLo = pos.pawnHashLo,
		whiteKingSq = pos.whiteKingSq,
		blackKingSq = pos.blackKingSq,
		history = newHist,
	}
end

function Position.GetHashKey(pos: Types.Position): number
	return Zobrist.MakeKey(pos.hashHi, pos.hashLo)
end

function Position.MakeMove(pos: Types.Position, move: Types.Move)
	local board = pos.board
	local boardBuf = pos.boardBuf
	local from = move.from
	local to = move.to
	local flags = move.flags
	local moved = readi8(boardBuf, from)
	local color = pos.turn
	local isWhite = (color == "White")
	local pType = if moved < 0 then -moved else moved

	local capturedSq = to
	local captured = readi8(boardBuf, to)
	if band(flags, FLAG_EN_PASSANT) ~= 0 then
		capturedSq = if isWhite then to - 8 else to + 8
		captured = readi8(boardBuf, capturedSq)
	end

	local undo: Types.Undo = {
		move = move,
		movedPiece = moved,
		capturedPiece = captured,
		capturedSq = capturedSq,
		castling = pos.castling,
		epSquare = pos.epSquare,
		halfmove = pos.halfmove,
		fullmove = pos.fullmove,
		hashHi = pos.hashHi,
		hashLo = pos.hashLo,
		pawnHashLo = pos.pawnHashLo,
		whiteKingSq = pos.whiteKingSq,
		blackKingSq = pos.blackKingSq,
	}
	table.insert(pos.history, undo)

	local hi = pos.hashHi
	local lo = pos.hashLo
	local pawnLo = pos.pawnHashLo

	if pos.epSquare and hasEnPassantPawnFast(boardBuf, isWhite, pos.epSquare) then
		local ef = (pos.epSquare % 8) + 1
		hi = bxor(hi, EP_HI[ef])
		lo = bxor(lo, EP_LO[ef])
	end

	hi = bxor(hi, CASTLE_HI[pos.castling + 1])
	lo = bxor(lo, CASTLE_LO[pos.castling + 1])

	-- Remove moving piece from `from` hash
	local movedIdx = if moved > 0 then moved else (6 - moved)
	local movedFlat = (movedIdx - 1) * 64 + from + 1
	hi = bxor(hi, PIECE_HI_FLAT[movedFlat])
	lo = bxor(lo, PIECE_LO_FLAT[movedFlat])
	if pType == PAWN then
		pawnLo = bxor(pawnLo, PIECE_LO_FLAT[movedFlat])
	end

	-- Remove captured piece if any
	if captured ~= 0 then
		local capIdx = if captured > 0 then captured else (6 - captured)
		local capFlat = (capIdx - 1) * 64 + capturedSq + 1
		hi = bxor(hi, PIECE_HI_FLAT[capFlat])
		lo = bxor(lo, PIECE_LO_FLAT[capFlat])
		if captured == WP or captured == BP then
			pawnLo = bxor(pawnLo, PIECE_LO_FLAT[capFlat])
		end
		writei8(boardBuf, capturedSq, 0)
		board[capturedSq + 1] = 0
		removePiece(pos, capturedSq, captured)
	end

	-- Move piece in boardBuf, board mirror, and piece list
	local placed = moved
	if band(flags, FLAG_PROMOTION) ~= 0 and move.promo then
		placed = if isWhite then move.promo else -move.promo
	end
	local placedIdx = if placed > 0 then placed else (6 - placed)
	local placedFlat = (placedIdx - 1) * 64 + to + 1
	hi = bxor(hi, PIECE_HI_FLAT[placedFlat])
	lo = bxor(lo, PIECE_LO_FLAT[placedFlat])
	if placed == WP or placed == BP then
		pawnLo = bxor(pawnLo, PIECE_LO_FLAT[placedFlat])
	end

	writei8(boardBuf, from, 0)
	writei8(boardBuf, to, placed)
	board[from + 1] = 0
	board[to + 1] = placed
	movePieceSlot(pos, from, to, moved)

	-- Handle castling rook movement
	if band(flags, FLAG_CASTLE_K) ~= 0 then
		local rFrom = if isWhite then 7 else 63
		local rTo = if isWhite then 5 else 61
		local rook = readi8(boardBuf, rFrom)
		local rIdx = if rook > 0 then rook else (6 - rook)
		local rBase = (rIdx - 1) * 64
		writei8(boardBuf, rFrom, 0)
		writei8(boardBuf, rTo, rook)
		board[rFrom + 1] = 0
		board[rTo + 1] = rook
		movePieceSlot(pos, rFrom, rTo, rook)
		hi = bxor(hi, PIECE_HI_FLAT[rBase + rFrom + 1], PIECE_HI_FLAT[rBase + rTo + 1])
		lo = bxor(lo, PIECE_LO_FLAT[rBase + rFrom + 1], PIECE_LO_FLAT[rBase + rTo + 1])
	elseif band(flags, FLAG_CASTLE_Q) ~= 0 then
		local rFrom = if isWhite then 0 else 56
		local rTo = if isWhite then 3 else 59
		local rook = readi8(boardBuf, rFrom)
		local rIdx = if rook > 0 then rook else (6 - rook)
		local rBase = (rIdx - 1) * 64
		writei8(boardBuf, rFrom, 0)
		writei8(boardBuf, rTo, rook)
		board[rFrom + 1] = 0
		board[rTo + 1] = rook
		movePieceSlot(pos, rFrom, rTo, rook)
		hi = bxor(hi, PIECE_HI_FLAT[rBase + rFrom + 1], PIECE_HI_FLAT[rBase + rTo + 1])
		lo = bxor(lo, PIECE_LO_FLAT[rBase + rFrom + 1], PIECE_LO_FLAT[rBase + rTo + 1])
	end

	if pType == KING then
		if isWhite then
			pos.whiteKingSq = to
		else
			pos.blackKingSq = to
		end
	end

	pos.castling = band(pos.castling, CASTLE_MASK[from + 1], CASTLE_MASK[to + 1])
	hi = bxor(hi, CASTLE_HI[pos.castling + 1])
	lo = bxor(lo, CASTLE_LO[pos.castling + 1])

	if pType == PAWN or captured ~= 0 then
		pos.halfmove = 0
	else
		pos.halfmove += 1
	end
	if not isWhite then
		pos.fullmove += 1
	end

	local nextIsWhite = not isWhite
	pos.turn = if nextIsWhite then "White" else "Black"
	hi = bxor(hi, SIDE_HI)
	lo = bxor(lo, SIDE_LO)

	if band(flags, FLAG_DOUBLE_PUSH) ~= 0 then
		local newEp = if isWhite then from + 8 else from - 8
		pos.epSquare = newEp
		if hasEnPassantPawnFast(boardBuf, nextIsWhite, newEp) then
			local ef = (newEp % 8) + 1
			hi = bxor(hi, EP_HI[ef])
			lo = bxor(lo, EP_LO[ef])
		end
	else
		pos.epSquare = nil
	end

	pos.hashHi = hi
	pos.hashLo = lo
	pos.pawnHashLo = pawnLo
end

function Position.UnmakeMove(pos: Types.Position)
	local n = #pos.history
	if n == 0 then
		return
	end
	local undo = pos.history[n]
	pos.history[n] = nil

	local board = pos.board
	local boardBuf = pos.boardBuf
	local move = undo.move
	local from = move.from
	local to = move.to
	local flags = move.flags
	local prevIsWhite = (pos.turn == "Black")

	pos.turn = if prevIsWhite then "White" else "Black"
	pos.castling = undo.castling
	pos.epSquare = undo.epSquare
	pos.halfmove = undo.halfmove
	pos.fullmove = undo.fullmove
	pos.hashHi = undo.hashHi
	pos.hashLo = undo.hashLo
	pos.pawnHashLo = undo.pawnHashLo
	pos.whiteKingSq = undo.whiteKingSq
	pos.blackKingSq = undo.blackKingSq

	if band(flags, FLAG_CASTLE_K) ~= 0 then
		local rFrom = if prevIsWhite then 7 else 63
		local rTo = if prevIsWhite then 5 else 61
		local rook = readi8(boardBuf, rTo)
		writei8(boardBuf, rFrom, rook)
		writei8(boardBuf, rTo, 0)
		board[rFrom + 1] = rook
		board[rTo + 1] = 0
		movePieceSlot(pos, rTo, rFrom, rook)
	elseif band(flags, FLAG_CASTLE_Q) ~= 0 then
		local rFrom = if prevIsWhite then 0 else 56
		local rTo = if prevIsWhite then 3 else 59
		local rook = readi8(boardBuf, rTo)
		writei8(boardBuf, rFrom, rook)
		writei8(boardBuf, rTo, 0)
		board[rFrom + 1] = rook
		board[rTo + 1] = 0
		movePieceSlot(pos, rTo, rFrom, rook)
	end

	local movedPiece = undo.movedPiece
	writei8(boardBuf, from, movedPiece)
	writei8(boardBuf, to, 0)
	board[from + 1] = movedPiece
	board[to + 1] = 0
	movePieceSlot(pos, to, from, movedPiece)

	if undo.capturedPiece ~= 0 then
		local capSq = undo.capturedSq
		local capPiece = undo.capturedPiece
		writei8(boardBuf, capSq, capPiece)
		board[capSq + 1] = capPiece
		addPiece(pos, capSq, capPiece)
	end
end

-- Zero-Allocation MakeMove using packed 21-bit integer move and pre-allocated FastUndoStack
function Position.MakeMovePacked(pos: Types.Position, packedMove: number, undoStack: Types.FastUndoStack, ply: number)
	local boardBuf = pos.boardBuf
	local from = band(packedMove, 63)
	local to = band(rshift(packedMove, 6), 63)
	local promo = band(rshift(packedMove, 12), 7)
	local flags = rshift(packedMove, 15)

	local moved = readi8(boardBuf, from)
	local isWhite = (pos.turn == "White")
	local pType = if moved < 0 then -moved else moved

	local capturedSq = to
	local captured = readi8(boardBuf, to)
	if band(flags, FLAG_EN_PASSANT) ~= 0 then
		capturedSq = if isWhite then to - 8 else to + 8
		captured = readi8(boardBuf, capturedSq)
	end

	local oldCastling = pos.castling
	local oldEp = pos.epSquare
	local hi = pos.hashHi
	local lo = pos.hashLo
	local pawnLo = pos.pawnHashLo

	undoStack.packedMove[ply] = packedMove
	undoStack.movedPiece[ply] = moved
	undoStack.capturedPiece[ply] = captured
	undoStack.capturedSq[ply] = capturedSq
	undoStack.castling[ply] = oldCastling
	undoStack.epSquare[ply] = if oldEp ~= nil then oldEp else -1
	undoStack.halfmove[ply] = pos.halfmove
	undoStack.fullmove[ply] = pos.fullmove
	undoStack.hashHi[ply] = hi
	undoStack.hashLo[ply] = lo
	undoStack.pawnHashLo[ply] = pawnLo
	undoStack.whiteKingSq[ply] = pos.whiteKingSq
	undoStack.blackKingSq[ply] = pos.blackKingSq

	if oldEp ~= nil and hasEnPassantPawnFast(boardBuf, isWhite, oldEp) then
		local ef = band(oldEp, 7) + 1
		hi = bxor(hi, EP_HI[ef])
		lo = bxor(lo, EP_LO[ef])
	end

	hi = bxor(hi, CASTLE_HI[oldCastling + 1])
	lo = bxor(lo, CASTLE_LO[oldCastling + 1])

	local movedIdx = if moved > 0 then moved else (6 - moved)
	local movedFlat = (movedIdx - 1) * 64 + from + 1
	hi = bxor(hi, PIECE_HI_FLAT[movedFlat])
	lo = bxor(lo, PIECE_LO_FLAT[movedFlat])
	if pType == PAWN then
		pawnLo = bxor(pawnLo, PIECE_LO_FLAT[movedFlat])
	end

	if captured ~= 0 then
		local capIdx = if captured > 0 then captured else (6 - captured)
		local capFlat = (capIdx - 1) * 64 + capturedSq + 1
		hi = bxor(hi, PIECE_HI_FLAT[capFlat])
		lo = bxor(lo, PIECE_LO_FLAT[capFlat])
		if captured == WP or captured == BP then
			pawnLo = bxor(pawnLo, PIECE_LO_FLAT[capFlat])
		end
		writei8(boardBuf, capturedSq, 0)
		removePiece(pos, capturedSq, captured)
	end

	local placed = moved
	if band(flags, FLAG_PROMOTION) ~= 0 and promo ~= 0 then
		placed = if isWhite then promo else -promo
	end
	local placedIdx = if placed > 0 then placed else (6 - placed)
	local placedFlat = (placedIdx - 1) * 64 + to + 1
	hi = bxor(hi, PIECE_HI_FLAT[placedFlat])
	lo = bxor(lo, PIECE_LO_FLAT[placedFlat])
	if placed == WP or placed == BP then
		pawnLo = bxor(pawnLo, PIECE_LO_FLAT[placedFlat])
	end

	writei8(boardBuf, from, 0)
	writei8(boardBuf, to, placed)
	movePieceSlot(pos, from, to, moved)

	if band(flags, FLAG_CASTLE_K) ~= 0 then
		local rFrom = if isWhite then 7 else 63
		local rTo = if isWhite then 5 else 61
		local rook = readi8(boardBuf, rFrom)
		local rIdx = if rook > 0 then rook else (6 - rook)
		local rBase = (rIdx - 1) * 64
		writei8(boardBuf, rFrom, 0)
		writei8(boardBuf, rTo, rook)
		movePieceSlot(pos, rFrom, rTo, rook)
		hi = bxor(hi, PIECE_HI_FLAT[rBase + rFrom + 1], PIECE_HI_FLAT[rBase + rTo + 1])
		lo = bxor(lo, PIECE_LO_FLAT[rBase + rFrom + 1], PIECE_LO_FLAT[rBase + rTo + 1])
	elseif band(flags, FLAG_CASTLE_Q) ~= 0 then
		local rFrom = if isWhite then 0 else 56
		local rTo = if isWhite then 3 else 59
		local rook = readi8(boardBuf, rFrom)
		local rIdx = if rook > 0 then rook else (6 - rook)
		local rBase = (rIdx - 1) * 64
		writei8(boardBuf, rFrom, 0)
		writei8(boardBuf, rTo, rook)
		movePieceSlot(pos, rFrom, rTo, rook)
		hi = bxor(hi, PIECE_HI_FLAT[rBase + rFrom + 1], PIECE_HI_FLAT[rBase + rTo + 1])
		lo = bxor(lo, PIECE_LO_FLAT[rBase + rFrom + 1], PIECE_LO_FLAT[rBase + rTo + 1])
	end

	if pType == KING then
		if isWhite then
			pos.whiteKingSq = to
		else
			pos.blackKingSq = to
		end
	end

	local newCastling = band(oldCastling, CASTLE_MASK[from + 1], CASTLE_MASK[to + 1])
	pos.castling = newCastling
	hi = bxor(hi, CASTLE_HI[newCastling + 1])
	lo = bxor(lo, CASTLE_LO[newCastling + 1])

	if pType == PAWN or captured ~= 0 then
		pos.halfmove = 0
	else
		pos.halfmove += 1
	end
	if not isWhite then
		pos.fullmove += 1
	end

	local nextIsWhite = not isWhite
	pos.turn = if nextIsWhite then "White" else "Black"
	hi = bxor(hi, SIDE_HI)
	lo = bxor(lo, SIDE_LO)

	if band(flags, FLAG_DOUBLE_PUSH) ~= 0 then
		local newEp = if isWhite then from + 8 else from - 8
		pos.epSquare = newEp
		if hasEnPassantPawnFast(boardBuf, nextIsWhite, newEp) then
			local ef = band(newEp, 7) + 1
			hi = bxor(hi, EP_HI[ef])
			lo = bxor(lo, EP_LO[ef])
		end
	else
		pos.epSquare = nil
	end

	pos.hashHi = hi
	pos.hashLo = lo
	pos.pawnHashLo = pawnLo
end

-- Zero-Allocation UnmakeMove corresponding to MakeMovePacked
function Position.UnmakeMovePacked(pos: Types.Position, undoStack: Types.FastUndoStack, ply: number)
	local boardBuf = pos.boardBuf
	local packedMove = undoStack.packedMove[ply]
	local from = band(packedMove, 63)
	local to = band(rshift(packedMove, 6), 63)
	local flags = rshift(packedMove, 15)
	local prevIsWhite = (pos.turn == "Black")

	pos.turn = if prevIsWhite then "White" else "Black"
	pos.castling = undoStack.castling[ply]
	local savedEp = undoStack.epSquare[ply]
	pos.epSquare = if savedEp >= 0 then savedEp else nil
	pos.halfmove = undoStack.halfmove[ply]
	pos.fullmove = undoStack.fullmove[ply]
	pos.hashHi = undoStack.hashHi[ply]
	pos.hashLo = undoStack.hashLo[ply]
	pos.pawnHashLo = undoStack.pawnHashLo[ply]
	pos.whiteKingSq = undoStack.whiteKingSq[ply]
	pos.blackKingSq = undoStack.blackKingSq[ply]

	if band(flags, FLAG_CASTLE_K) ~= 0 then
		local rFrom = if prevIsWhite then 7 else 63
		local rTo = if prevIsWhite then 5 else 61
		local rook = readi8(boardBuf, rTo)
		writei8(boardBuf, rFrom, rook)
		writei8(boardBuf, rTo, 0)
		movePieceSlot(pos, rTo, rFrom, rook)
	elseif band(flags, FLAG_CASTLE_Q) ~= 0 then
		local rFrom = if prevIsWhite then 0 else 56
		local rTo = if prevIsWhite then 3 else 59
		local rook = readi8(boardBuf, rTo)
		writei8(boardBuf, rFrom, rook)
		writei8(boardBuf, rTo, 0)
		movePieceSlot(pos, rTo, rFrom, rook)
	end

	local movedPiece = undoStack.movedPiece[ply]
	writei8(boardBuf, from, movedPiece)
	writei8(boardBuf, to, 0)
	movePieceSlot(pos, to, from, movedPiece)

	local captured = undoStack.capturedPiece[ply]
	if captured ~= 0 then
		local capSq = undoStack.capturedSq[ply]
		writei8(boardBuf, capSq, captured)
		addPiece(pos, capSq, captured)
	end
end

-- Zero-Allocation Null Move for Null Move Pruning (exact incremental Zobrist Hash)
function Position.MakeNullMove(pos: Types.Position, undoStack: Types.FastUndoStack, ply: number)
	local isWhite = (pos.turn == "White")
	local oldEp = pos.epSquare
	local hi = pos.hashHi
	local lo = pos.hashLo

	undoStack.epSquare[ply] = if oldEp ~= nil then oldEp else -1
	undoStack.halfmove[ply] = pos.halfmove
	undoStack.fullmove[ply] = pos.fullmove
	undoStack.hashHi[ply] = hi
	undoStack.hashLo[ply] = lo

	if oldEp ~= nil and hasEnPassantPawnFast(pos.boardBuf, isWhite, oldEp) then
		local ef = band(oldEp, 7) + 1
		hi = bxor(hi, EP_HI[ef])
		lo = bxor(lo, EP_LO[ef])
	end

	pos.epSquare = nil
	pos.turn = if isWhite then "Black" else "White"
	hi = bxor(hi, SIDE_HI)
	lo = bxor(lo, SIDE_LO)

	pos.halfmove += 1
	if not isWhite then
		pos.fullmove += 1
	end

	pos.hashHi = hi
	pos.hashLo = lo
end

-- Zero-Allocation Unmake Null Move (O(1) exact state & hash restoration)
function Position.UnmakeNullMove(pos: Types.Position, undoStack: Types.FastUndoStack, ply: number)
	local prevIsWhite = (pos.turn == "Black")
	pos.turn = if prevIsWhite then "White" else "Black"
	local savedEp = undoStack.epSquare[ply]
	pos.epSquare = if savedEp >= 0 then savedEp else nil
	pos.halfmove = undoStack.halfmove[ply]
	pos.fullmove = undoStack.fullmove[ply]
	pos.hashHi = undoStack.hashHi[ply]
	pos.hashLo = undoStack.hashLo[ply]
	pos.pawnHashLo = undoStack.pawnHashLo[ply]
end

-- Returns true if the given side has at least one Knight, Bishop, Rook, or Queen
function Position.HasNonPawnMaterial(pos: Types.Position, isWhite: boolean): boolean
	local boardBuf = pos.boardBuf
	if isWhite then
		local wPieces = pos.wPieces
		for i = 1, pos.wCount do
			local pt = readi8(boardBuf, wPieces[i])
			if pt == KNIGHT or pt == BISHOP or pt == ROOK or pt == QUEEN then
				return true
			end
		end
	else
		local bPieces = pos.bPieces
		for i = 1, pos.bCount do
			local pt = -readi8(boardBuf, bPieces[i])
			if pt == KNIGHT or pt == BISHOP or pt == ROOK or pt == QUEEN then
				return true
			end
		end
	end
	return false
end

return Position
