--!native
--!optimize 2
--!strict
-- Full FIDE Game Rules: Checkmate, Stalemate, Threefold Repetition, 50-Move Rule, Insufficient Material

local Types = require("./Types")
local Zobrist = require("./Zobrist")
local Position = require("./Position")
local MoveGen = require("./MoveGen")

local GameRules = {}

local readi8 = buffer.readi8
local band = bit32.band
local rshift = bit32.rshift

local PAWN = Types.PAWN
local KNIGHT = Types.KNIGHT
local BISHOP = Types.BISHOP
local ROOK = Types.ROOK
local QUEEN = Types.QUEEN

function GameRules.IsInsufficientMaterial(pos: Types.Position): boolean
	if pos.wCount + pos.bCount > 4 then
		return false
	end

	local boardBuf = pos.boardBuf
	local wN, bN = 0, 0
	local wB, bB = 0, 0
	local wBishopColor = -1
	local bBishopColor = -1

	local wPieces = pos.wPieces
	for i = 1, pos.wCount do
		local sq = wPieces[i]
		local pt = readi8(boardBuf, sq)
		if pt == PAWN or pt == ROOK or pt == QUEEN then
			return false
		elseif pt == KNIGHT then
			wN += 1
		elseif pt == BISHOP then
			wB += 1
			wBishopColor = band(band(sq, 7) + rshift(sq, 3), 1)
		end
	end

	local bPieces = pos.bPieces
	for i = 1, pos.bCount do
		local sq = bPieces[i]
		local pt = -readi8(boardBuf, sq)
		if pt == PAWN or pt == ROOK or pt == QUEEN then
			return false
		elseif pt == KNIGHT then
			bN += 1
		elseif pt == BISHOP then
			bB += 1
			bBishopColor = band(band(sq, 7) + rshift(sq, 3), 1)
		end
	end

	local totalMinor = wN + bN + wB + bB
	if totalMinor <= 1 then
		return true
	end
	if totalMinor == 2 and wB == 1 and bB == 1 and wBishopColor == bBishopColor then
		return true
	end
	return false
end

function GameRules.CountRepetitions(pos: Types.Position, repetitionMap: { [number]: number }?): number
	local curKey = Position.GetHashKey(pos)
	if repetitionMap then
		return repetitionMap[curKey] or 1
	end

	local count = 1
	local hist = pos.history
	for i = #hist, 1, -1 do
		local u = hist[i]
		if Zobrist.MakeKey(u.hashHi, u.hashLo) == curKey then
			count += 1
		end
		-- Stop scanning past an irreversible move (pawn push or capture)
		if u.capturedPiece ~= 0 or Types.PieceType(u.movedPiece) == Types.PAWN then
			break
		end
	end
	return count
end

function GameRules.Status(pos: Types.Position, repetitionMap: { [number]: number }?): Types.GameStatus
	local inCheck = MoveGen.InCheck(pos)
	local legal = MoveGen.LegalMoves(pos)

	if #legal == 0 then
		if inCheck then
			return {
				over = true,
				result = Types.OppositeColor(pos.turn),
				reason = "Checkmate",
				inCheck = true,
			}
		else
			return {
				over = true,
				result = "Draw",
				reason = "Stalemate",
				inCheck = false,
			}
		end
	end

	if GameRules.CountRepetitions(pos, repetitionMap) >= 3 then
		return {
			over = true,
			result = "Draw",
			reason = "ThreefoldRepetition",
			inCheck = inCheck,
		}
	end

	if pos.halfmove >= 100 then
		return {
			over = true,
			result = "Draw",
			reason = "FiftyMoveRule",
			inCheck = inCheck,
		}
	end

	if GameRules.IsInsufficientMaterial(pos) then
		return {
			over = true,
			result = "Draw",
			reason = "InsufficientMaterial",
			inCheck = inCheck,
		}
	end

	return {
		over = false,
		result = nil,
		reason = nil,
		inCheck = inCheck,
	}
end

return GameRules
