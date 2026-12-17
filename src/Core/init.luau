--!strict
-- Pure Luau ChessCore Public Facade

local Types = require("@self/Types")
local Zobrist = require("@self/Zobrist")
local Position = require("@self/Position")
local MoveGen = require("@self/MoveGen")
local GameRules = require("@self/GameRules")
local SAN = require("@self/SAN")
local Eval = require("@self/Eval")

return {
	Types = Types,
	Zobrist = Zobrist,
	Position = Position,
	MoveGen = MoveGen,
	GameRules = GameRules,
	SAN = SAN,
	Eval = Eval,
	packMove = Types.PackMove,
	unpackMove = Types.UnpackToMoveTable,
}
