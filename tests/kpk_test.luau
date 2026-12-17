--!strict
-- KPK Bitbase Verification Suite (18 classic KPK positions + non-KPK check)
-- Usage: lune run tests/kpk_test.luau

local process = require("@lune/process")
local ChessCore = require("../src/Core")
local KPKBitbase = require("../src/Engine/Eval/KPKBitbase")

local Position = ChessCore.Position

local passed = 0
local failed = 0

local function checkKPK(name: string, fen: string, expectedSign: number?)
	local pos = Position.FromFEN(fen)
	assert(pos ~= nil, "Bad FEN: " .. fen)
	local got = KPKBitbase.probe(pos)

	local ok = false
	if expectedSign == nil then
		ok = (got == nil)
	elseif expectedSign == 0 then
		ok = (got == 0)
	elseif expectedSign > 0 then
		ok = (got ~= nil and got > 0)
	else
		ok = (got ~= nil and got < 0)
	end

	if ok then
		passed += 1
		print(string.format("[PASS] %-42s | got=%s", name, tostring(got)))
	else
		failed += 1
		print(string.format("[FAIL] %-42s | got=%s expectedSign=%s", name, tostring(got), tostring(expectedSign)))
	end
end

-- 1-3: Rook pawns (a & h files)
checkKPK("1. Rook pawn a-file corner blocked (Draw)", "k7/8/1K6/P7/8/8/8/8 w - - 0 1", 0)
checkKPK("2. Rook pawn h-file corner blocked (Draw)", "7k/8/6K1/7P/8/8/8/8 b - - 0 1", 0)
checkKPK("3. Rook pawn Black h-file blocked (Draw)", "8/8/8/8/7p/6k1/8/7K w - - 0 1", 0)

-- 4-7: Direct Opposition
checkKPK("4. Direct opposition Ke5 vs Ke7 wtm (Draw)", "8/4k3/8/4K3/4P3/8/8/8 w - - 0 1", 0)
checkKPK("5. Direct opposition Ke5 vs Ke7 btm (Win)", "8/4k3/8/4K3/4P3/8/8/8 b - - 0 1", -1)
checkKPK("6. White King ahead on 6th wtm (Win)", "4k3/8/4K3/3P4/8/8/8/8 w - - 0 1", 1)
checkKPK("7. White King ahead on 6th btm (Win)", "4k3/8/4K3/3P4/8/8/8/8 b - - 0 1", -1)

-- 8-9: 7th rank stalemate trap
checkKPK("8. 7th rank stalemate trap btm (Draw)", "4k3/4P3/4K3/8/8/8/8/8 b - - 0 1", 0)
checkKPK("9. 7th rank stalemate trap wtm (Win)", "4k3/4P3/4K3/8/8/8/8/8 w - - 0 1", 1)

-- 10-12: Black pawn (vertical flip) + e-h file (horizontal flip)
checkKPK("10. Black 7th rank stalemate wtm (Draw)", "8/8/8/8/8/4k3/4p3/4K3 w - - 0 1", 0)
checkKPK("11. Black 7th rank stalemate btm (Win)", "8/8/8/8/8/4k3/4p3/4K3 b - - 0 1", 1)
checkKPK("12. Black f-file opposition wtm (Win)", "8/8/8/8/5p2/5k2/8/5K2 w - - 0 1", -1)

-- 13-14: Key squares on 5th rank & Distant opposition
checkKPK("13. Key square b5 pawn on b4 wtm (Win)", "3k4/8/8/1K6/1P6/8/8/8 w - - 0 1", 1)
checkKPK("14. Distant opposition e3/e1 wtm (Draw)", "4k3/8/8/8/8/4P3/8/4K3 w - - 0 1", 0)

-- 15-16: Rank 2 pawn with double push
checkKPK("15. Rank-2 pawn wtm (Win via tempo)", "4k3/8/8/8/8/4K3/4P3/8 w - - 0 1", 1)
checkKPK("16. Rank-2 pawn btm opposition (Win)", "4k3/8/8/8/8/4K3/4P3/8 b - - 0 1", -1)

-- 17-18: Outflanking / Square rule & Non-KPK check
checkKPK("17. Rule of the Square (c4 vs Kh4 wtm)", "8/8/8/8/2P4k/8/8/K7 w - - 0 1", 1)
checkKPK("18. Non-KPK (K+R vs K returns nil)", "4k3/8/8/8/8/8/4R3/4K3 w - - 0 1", nil)

print(string.format("\nKPK Bitbase Summary: %d passed, %d failed", passed, failed))
if failed > 0 then
	process.exit(1)
end
process.exit(0)
