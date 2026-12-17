--!strict
-- Standard Algebraic Notation (SAN) generator (e4, Nf3, O-O, exd5, e8=Q+, Qh7#, Nbd7, R1a3, Qh4e1)

local Types = require("./Types")
local Position = require("./Position")
local MoveGen = require("./MoveGen")

local SAN = {}

-- Generates standard SAN for a legal move BEFORE applying it to `pos`
function SAN.ToSAN(pos: Types.Position, move: Types.Move): string
	local flags = move.flags
	local text = ""

	if bit32.band(flags, Types.FLAG_CASTLE_K) ~= 0 then
		text = "O-O"
	elseif bit32.band(flags, Types.FLAG_CASTLE_Q) ~= 0 then
		text = "O-O-O"
	else
		local piece = pos.board[move.from + 1]
		local pType = Types.PieceType(piece)
		local isCapture = bit32.band(flags, Types.FLAG_CAPTURE) ~= 0
		local toAlg = Types.SquareToAlgebraic(move.to)

		if pType == Types.PAWN then
			if isCapture then
				text = string.char(97 + (move.from % 8)) .. "x" .. toAlg
			else
				text = toAlg
			end
			if bit32.band(flags, Types.FLAG_PROMOTION) ~= 0 and move.promo then
				text ..= "=" .. Types.TYPE_TO_SAN_CHAR[move.promo]
			end
		else
			local prefix = Types.TYPE_TO_SAN_CHAR[pType]
			-- Check disambiguation against all other legal moves of the same piece type to the same target
			local legal = MoveGen.LegalMoves(pos)
			local ambigCount = 0
			local sameFile = false
			local sameRank = false
			local fromFile = move.from % 8
			local fromRank = math.floor(move.from / 8)

			for _, other in ipairs(legal) do
				if other.to == move.to and other.from ~= move.from then
					local otherPiece = pos.board[other.from + 1]
					if otherPiece == piece then
						ambigCount += 1
						if (other.from % 8) == fromFile then
							sameFile = true
						end
						if math.floor(other.from / 8) == fromRank then
							sameRank = true
						end
					end
				end
			end

			local disambig = ""
			if ambigCount > 0 then
				if not sameFile then
					disambig = string.char(97 + fromFile)
				elseif not sameRank then
					disambig = tostring(fromRank + 1)
				else
					disambig = string.char(97 + fromFile) .. tostring(fromRank + 1)
				end
			end

			text = prefix .. disambig .. (if isCapture then "x" else "") .. toAlg
		end
	end

	-- Determine check (+) or checkmate (#) suffix
	Position.MakeMove(pos, move)
	local oppInCheck = MoveGen.InCheck(pos)
	if oppInCheck then
		local replies = MoveGen.LegalMoves(pos)
		if #replies == 0 then
			text ..= "#"
		else
			text ..= "+"
		end
	end
	Position.UnmakeMove(pos)

	return text
end

return SAN
