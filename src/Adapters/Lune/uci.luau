--!strict
-- Pure Lune UCI Protocol Wrapper for Win-Chess Engine
-- Supports: uci, isready, ucinewgame, setoption, position, go, bench, quit

local stdio = require("@lune/stdio")
local process = require("@lune/process")
local ChessCore = require("../../Core")
local ChessEngine = require("../../Engine")

local START_FEN = "rnbqkbnr/pppppppp/8/8/8/8/PPPPPPPP/RNBQKBNR w KQkq - 0 1"

local BENCH_FENS: { string } = {
	"rnbqkbnr/pppppppp/8/8/8/8/PPPPPPPP/RNBQKBNR w KQkq - 0 1",
	"r3k2r/p1ppqpb1/bn2pnp1/3PN3/1p2P3/2N2Q1p/PPPBBPPP/R3K2R w KQkq - 0 1",
	"r1bq1rk1/2ppbppp/p1n2n2/1p2p3/4P3/1B3N2/PPPP1PPP/RNBQR1K1 w - - 4 8",
	"r1bq1rk1/2p1bppp/p1np1n2/1p2p3/3PP3/1BP2N1P/PP3PP1/RNBQR1K1 b - - 0 10",
	"r2q1rk1/pp1nbppp/2p1pn2/3p4/2PP4/2N1PN2/PP2BPPP/R1BQ1RK1 w - - 4 9",
	"r1bq1rk1/pp2ppbp/2np1np1/2p5/2PPP3/2N2N2/PP2BPPP/R1BQ1RK1 w - - 2 8",
	"rnbq1k1r/pp1Pbppp/2p5/8/2B5/8/PPP1NnPP/RNBQK2R w KQ - 1 8",
	"r4rk1/1pp1qppp/p1np1n2/2b1p1B1/2B1P1b1/P1NP1N2/1PP1QPPP/R4RK1 w - - 0 10",
	"8/5pk1/6p1/3R4/4P2P/6P1/5PK1/3r4 w - - 0 40",
	"8/2p2pk1/p2p2p1/3P3p/1P2P2P/P1N2KP1/5P2/4b3 w - - 0 38",
}

local function splitTokens(line: string): { string }
	local out: { string } = {}
	for token in string.gmatch(line, "%S+") do
		table.insert(out, token)
	end
	return out
end

local function applyUciMove(pos: any, uciMove: string): boolean
	local legalMoves = ChessCore.MoveGen.LegalMoves(pos)
	for _, m in ipairs(legalMoves) do
		local packed = ChessCore.packMove(m.from, m.to, m.promo or 0, m.flags)
		if ChessEngine.packedToUci(packed) == uciMove then
			ChessCore.Position.MakeMove(pos, m)
			return true
		end
	end
	return false
end

local envEval = process.env.WINCHESS_EVAL
local defaultEval = if envEval and envEval ~= "" then string.lower(envEval) else "nnue"
local engine = ChessEngine.create({ hashMB = 16, useBook = true, evaluator = defaultEval })
local pos = ChessCore.Position.FromFEN(START_FEN) :: any

while true do
	local ok, line = pcall(stdio.readLine)
	if not ok or not line then
		break
	end
	local trimmed = string.match(line, "^%s*(.-)%s*$") or ""
	if trimmed == "" then
		continue
	end

	local tokens = splitTokens(trimmed)
	local cmd = tokens[1]

	if cmd == "uci" then
		print("id name WinChess-PureLuau")
		print("id author WinChess")
		print("option name Hash type spin default 16 min 1 max 64")
		print("option name OwnBook type check default true")
		print("option name Eval type combo default nnue var nnue var hce")
		for _, spec in ipairs(ChessEngine.SearchEngine.GetParamSpecs()) do
			print(string.format("option name %s type spin default %d min %d max %d", spec.name, spec.default, spec.min, spec.max))
		end
		print("uciok")
	elseif cmd == "isready" then
		print("readyok")
	elseif cmd == "ucinewgame" then
		engine:newGame()
		pos = ChessCore.Position.FromFEN(START_FEN) :: any
	elseif cmd == "setoption" then
		local nameIdx, valIdx = 0, 0
		for i = 2, #tokens do
			if tokens[i] == "name" then
				nameIdx = i + 1
			elseif tokens[i] == "value" then
				valIdx = i + 1
			end
		end
		if nameIdx > 0 and valIdx > 0 and valIdx > nameIdx then
			local nameParts: { string } = {}
			for i = nameIdx, valIdx - 2 do
				table.insert(nameParts, tokens[i])
			end
			local rawName = table.concat(nameParts, " ")
			local optName = string.lower(rawName)
			local optVal = tokens[valIdx] or ""
			if optName == "hash" then
				local mb = tonumber(optVal)
				if mb then
					engine:setHashMB(mb)
				end
			elseif optName == "ownbook" then
				engine:setUseBook(string.lower(optVal) == "true")
			elseif optName == "eval" then
				engine:setEvaluator(string.lower(optVal))
			else
				local numVal = tonumber(optVal)
				if numVal then
					ChessEngine.SearchEngine.SetParam(rawName, numVal)
				end
			end
		end
	elseif cmd == "position" then
		local idx = 2
		local movesIdx = 0
		if tokens[idx] == "startpos" then
			pos = ChessCore.Position.FromFEN(START_FEN) :: any
			idx += 1
		elseif tokens[idx] == "fen" then
			idx += 1
			local fenParts: { string } = {}
			while idx <= #tokens and tokens[idx] ~= "moves" do
				table.insert(fenParts, tokens[idx])
				idx += 1
			end
			pos = ChessCore.Position.FromFEN(table.concat(fenParts, " ")) :: any
		end
		if tokens[idx] == "moves" then
			movesIdx = idx + 1
		end
		if movesIdx > 0 then
			for i = movesIdx, #tokens do
				applyUciMove(pos, tokens[i])
			end
		end
	elseif cmd == "go" then
		local limits: { [string]: number } = {}
		local i = 2
		while i <= #tokens do
			local key = tokens[i]
			local val = tonumber(tokens[i + 1] or "")
			if val then
				if key == "wtime" or key == "btime" or key == "winc" or key == "binc" or key == "movetime" or key == "depth" then
					if key == "depth" then
						limits.maxDepth = val
					else
						limits[key] = val
					end
					i += 2
					continue
				end
			end
			i += 1
		end
		local bestMoveStr = engine:go(pos, limits)
		print("bestmove " .. (bestMoveStr or "0000"))
	elseif cmd == "bench" then
		local benchDepth = math.max(1, math.floor(tonumber(tokens[2] or "") or 7))
		local t0 = os.clock()
		local totalNodes = 0
		local silentHooks = { onProgress = function() end }
		for _, fen in ipairs(BENCH_FENS) do
			engine:newGame()
			local bPos = ChessCore.Position.FromFEN(fen)
			assert(bPos ~= nil, "Invalid bench FEN: " .. fen)
			local _, res = engine:go(bPos, { maxDepth = benchDepth, useBook = false }, silentHooks)
			if res then
				totalNodes += res.nodes
			end
		end
		local elapsedSec = os.clock() - t0
		local nps = math.floor(totalNodes / math.max(elapsedSec, 0.001))
		print(string.format("Bench: %d nodes %d nps (%.2fs)", totalNodes, nps, elapsedSec))
	elseif cmd == "quit" then
		process.exit(0)
	end
end
