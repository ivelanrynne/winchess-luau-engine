--!strict
local Types = require("../../Core/Types")

export type Evaluator = {
	name: string,
	reset: (self: Evaluator, pos: Types.Position) -> (),
	onMakeMove: (self: Evaluator, pos: Types.Position, packedMove: number, undoStack: Types.FastUndoStack?, ply: number?) -> (),
	onUnmakeMove: (self: Evaluator, pos: Types.Position, packedMove: number) -> (),
	evaluate: (self: Evaluator, pos: Types.Position) -> number,
	evaluateRaw: ((self: Evaluator, pos: Types.Position) -> number)?,
}

return {}