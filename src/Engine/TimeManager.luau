--!native
--!optimize 2
--!strict
-- Pure Luau Time Manager using os.clock()
-- Checks clock/hooks only every 2048 nodes (bit32.band(nodes, 2047) == 0) to minimize syscall overhead.

export type TimeLimits = {
	movetime: number?,
	timeLimitMs: number?,
	softLimitMs: number?,
	hardLimitMs: number?,
	wtime: number?,
	btime: number?,
	winc: number?,
	binc: number?,
	maxDepth: number?,
	maxNodes: number?,
}

export type TimeManager = {
	startTime: number,
	softLimitMs: number,
	baseSoftLimitMs: number,
	hardLimitMs: number,
	softDeadline: number,
	hardDeadline: number,
	pausedTime: number,
	yieldCount: number,
	maxNodes: number,
	checkMask: number,
	isTimedGame: boolean,
	stopped: boolean,
	externalShouldStop: (() -> boolean)?,
	maybeYield: (() -> number?)?,
	addPausedTime: (self: TimeManager, sleptSec: number) -> (),
	elapsedMs: (self: TimeManager) -> number,
	checkNodes: (self: TimeManager, nodes: number) -> boolean,
	shouldStopIteration: (self: TimeManager) -> boolean,
	computeEffectiveSoftMs: (self: TimeManager, depth: number, stabilityStreak: number, scoreDrop: number, bestMoveNodeFrac: number) -> number,
	shouldStopSoftDynamic: (
		self: TimeManager,
		depth: number,
		stabilityStreak: number,
		scoreDrop: number,
		bestMoveNodeFrac: number,
		rootLegalCount: number
	) -> boolean,
}

local TimeManager = {}
TimeManager.__index = TimeManager

local band = bit32.band
local clock = os.clock
local MOVE_OVERHEAD_MS = 60

function TimeManager.new(
	limits: TimeLimits?,
	isWhite: boolean,
	externalShouldStop: (() -> boolean)?,
	maybeYield: (() -> number?)?
): TimeManager
	local lim = limits or ({} :: TimeLimits)
	local softMs = math.huge
	local hardMs = math.huge

	local checkMask = 1023
	local isTimedGame = false
	if lim.softLimitMs ~= nil or lim.hardLimitMs ~= nil then
		hardMs = lim.hardLimitMs or lim.softLimitMs or math.huge
		softMs = lim.softLimitMs or math.floor(hardMs * 0.85)
	elseif lim.movetime ~= nil or lim.timeLimitMs ~= nil then
		local mt = math.max(10, lim.movetime or lim.timeLimitMs or 300)
		hardMs = mt
		softMs = math.max(10, math.floor(mt * 0.85))
	else
		local rem = if isWhite then lim.wtime else lim.btime
		if rem ~= nil and rem > 0 then
			isTimedGame = true
			local usableRem = math.max(1, rem - MOVE_OVERHEAD_MS)
			local inc = (if isWhite then lim.winc else lim.binc) or 0
			local base = usableRem / 28 + inc * 0.75
			local maxHard = math.max(1, math.min(usableRem, math.floor(usableRem * 0.65)))
			local maxSoft = math.max(1, math.min(maxHard, math.floor(usableRem * 0.4)))
			softMs = math.clamp(math.floor(base * 0.7), math.min(10, maxSoft), maxSoft)
			hardMs = math.clamp(math.floor(base * 2.2), softMs, maxHard)
			if rem < 500 then
				hardMs = math.min(hardMs, math.max(5, rem - MOVE_OVERHEAD_MS))
				softMs = math.min(softMs, hardMs)
			end
		end
	end

	if hardMs < 250 then
		checkMask = 63
	elseif hardMs < 1000 then
		checkMask = 255
	end

	local now = clock()
	local softDeadline = if softMs < math.huge then (now + softMs / 1000) else math.huge
	local hardDeadline = if hardMs < math.huge then (now + hardMs / 1000) else math.huge

	local self: TimeManager = setmetatable({
		startTime = now,
		softLimitMs = softMs,
		baseSoftLimitMs = softMs,
		hardLimitMs = hardMs,
		softDeadline = softDeadline,
		hardDeadline = hardDeadline,
		pausedTime = 0,
		yieldCount = 0,
		maxNodes = lim.maxNodes or math.huge,
		checkMask = checkMask,
		isTimedGame = isTimedGame,
		stopped = false,
		externalShouldStop = externalShouldStop,
		maybeYield = maybeYield,
	}, TimeManager) :: any
	return self
end

function TimeManager:addPausedTime(sleptSec: number)
	if sleptSec > 0 then
		self.pausedTime += sleptSec
		if self.softDeadline < math.huge then
			self.softDeadline += sleptSec
		end
		if self.hardDeadline < math.huge then
			self.hardDeadline += sleptSec
		end
	end
end

function TimeManager:elapsedMs(): number
	return (clock() - self.startTime - self.pausedTime) * 1000
end

function TimeManager:checkNodes(nodes: number): boolean
	if self.stopped then
		return true
	end
	if self.hardLimitMs <= 0 or nodes >= self.maxNodes then
		self.stopped = true
		return true
	end
	if band(nodes, self.checkMask) == 0 then
		if self.externalShouldStop and self.externalShouldStop() then
			self.stopped = true
			return true
		end
		if self.maybeYield then
			local slept = self.maybeYield()
			if slept and slept > 0 then
				self:addPausedTime(slept)
				self.yieldCount += 1
				if self.externalShouldStop and self.externalShouldStop() then
					self.stopped = true
					return true
				end
			end
		end
		if self.hardDeadline < math.huge then
			local remMs = (self.hardDeadline - clock()) * 1000
			if remMs <= 0 then
				self.stopped = true
				return true
			elseif remMs < 250 then
				self.checkMask = 63
			elseif remMs < 1000 and self.checkMask > 255 then
				self.checkMask = 255
			end
		end
	end
	return false
end

function TimeManager:shouldStopIteration(): boolean
	if self.stopped then
		return true
	end
	if self.externalShouldStop and self.externalShouldStop() then
		self.stopped = true
		return true
	end
	if self.softDeadline < math.huge and clock() >= self.softDeadline then
		return true
	end
	return false
end

function TimeManager:computeEffectiveSoftMs(
	depth: number,
	stabilityStreak: number,
	scoreDrop: number,
	bestMoveNodeFrac: number
): number
	if depth < 5 then
		return self.baseSoftLimitMs
	end

	local scale = 1.0
	if stabilityStreak == 0 then
		scale *= 1.30
	elseif stabilityStreak == 1 then
		scale *= 1.10
	elseif stabilityStreak >= 4 then
		scale *= 0.85
	end

	if scoreDrop >= 80 then
		scale *= 1.35
	elseif scoreDrop >= 35 then
		scale *= 1.15
	end

	if depth >= 6 then
		local nodeFactor = math.clamp((1.5 - bestMoveNodeFrac) * 1.15, 0.65, 1.45)
		scale *= nodeFactor
	end

	scale = math.clamp(scale, 0.55, 1.85)
	return math.min(self.baseSoftLimitMs * scale, self.hardLimitMs * 0.85)
end

function TimeManager:shouldStopSoftDynamic(
	depth: number,
	stabilityStreak: number,
	scoreDrop: number,
	bestMoveNodeFrac: number,
	rootLegalCount: number
): boolean
	if self.stopped then
		return true
	end
	if self.externalShouldStop and self.externalShouldStop() then
		self.stopped = true
		return true
	end
	if not self.isTimedGame then
		return self:shouldStopIteration()
	end
	if rootLegalCount == 1 and depth >= 4 then
		return true
	end

	local effectiveSoft = self:computeEffectiveSoftMs(depth, stabilityStreak, scoreDrop, bestMoveNodeFrac)
	return self:elapsedMs() >= effectiveSoft
end

return TimeManager
