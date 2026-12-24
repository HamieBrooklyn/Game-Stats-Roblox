-- The game's funnels (Config.funnels) and the two every game has. Recording only changes the player's block and
-- returns the counters to add ("ops"), so it can be tested on its own.
--
-- Counters, "<funnel>:<step>" after the "#":
-- - per first-join day, for Once funnels: f# players who reached the step, fpt# their playtime when they did, ffar#
--   players whose furthest step it is now, fq1# players whose first session ended there.
-- - per hour and day: fday# Once steps reached, fleft# sessions that ended there, fu# Repeat steps reached (each player
--   once a day).
local Keys = require(script.Parent.Keys)

local Funnels = {}

local BUILT_IN = {
	{
		Id = "Comeback",
		Title = "Coming back",
		Kind = "Once",
		Description = "How far new players come back: their 2nd, 3rd and 5th sessions, and their 2nd, 3rd and 7th day played.",
		Steps = { "Session2", "Session3", "Day2", "Session5", "Day3", "Day7" },
	},
	{
		Id = "Spending",
		Title = "First Robux",
		Kind = "Once",
		Description = "From the first purchase prompt to the first, second and fifth purchases.",
		Steps = { "PurchasePrompted", "Purchased1", "Purchased2", "Purchased5" },
	},
}

local list = {}
local byId = {}

-- Reads Config.funnels. A mistake in one is said and that funnel left out: the rest still works.
function Funnels.set(given)
	list = {}
	byId = {}
	local function add(funnel, where)
		local id = funnel.Id
		if type(id) ~= "string" or id == "" or string.find(id, "[|=#:]") then
			warn(`[GameStats] {where} needs an Id without any of | = # :`)
			return
		end
		if byId[id] then
			warn(`[GameStats] there are two funnels called {id}: only the first counts`)
			return
		end
		if funnel.Kind ~= "Once" and funnel.Kind ~= "Repeat" then
			warn(`[GameStats] funnel {id}: Kind must be "Once" or "Repeat"`)
			return
		end
		local steps, index = {}, {}
		for _, step in funnel.Steps or {} do
			if type(step) ~= "string" or step == "" or #step > Keys.MAX_LABEL or string.find(step, "[|=#]") or index[step] then
				warn(`[GameStats] funnel {id}: step {step} is left out (steps are different, short names without | = #)`)
				continue
			end
			table.insert(steps, { Id = step, Label = Keys.labelOf(step) })
			index[step] = #steps
		end
		if #steps == 0 then
			warn(`[GameStats] funnel {id} has no steps`)
			return
		end
		local made = {
			Id = id,
			Title = funnel.Title or Keys.labelOf(id),
			Kind = funnel.Kind,
			Description = funnel.Description or "",
			Steps = steps,
			Index = index,
		}
		byId[id] = made
		table.insert(list, made)
	end
	for position, funnel in given or {} do
		add(funnel, `funnel {position} in Config`)
	end
	for _, funnel in BUILT_IN do
		if not byId[funnel.Id] then
			add(funnel, funnel.Id)
		end
	end
end

function Funnels.get(id)
	return byId[id]
end

-- The first Once funnel: the session log follows it
function Funnels.main()
	for _, funnel in list do
		if funnel.Kind == "Once" then
			return funnel
		end
	end
	return nil
end

local function furthestIndex(funnel, reached)
	local furthest = 0
	for index, step in funnel.Steps do
		if reached and reached[step.Id] then
			furthest = index
		end
	end
	return furthest
end

-- A step of a Once funnel. Returns the ops, and whether it was reached for the first time.
local function once(block, funnel, step, now, playtime)
	local reached = block.Funnels[funnel.Id]
	if not reached then
		reached = {}
		block.Funnels[funnel.Id] = reached
	end
	if reached[step] then
		return {}, false
	end
	local before = furthestIndex(funnel, reached)
	reached[step] = now
	local key = `{funnel.Id}:{step}`
	local ops = {
		{ Cohort = true, Name = `f#{key}`, Amount = 1 },
		{ Cohort = true, Name = `fpt#{key}`, Amount = math.max(math.floor(playtime), 0) },
		{ Name = `fday#{key}`, Amount = 1 },
	}
	if funnel.Index[step] > before then
		if before > 0 then
			table.insert(ops, { Cohort = true, Name = `ffar#{funnel.Id}:{funnel.Steps[before].Id}`, Amount = -1 })
		end
		table.insert(ops, { Cohort = true, Name = `ffar#{key}`, Amount = 1 })
	end
	return ops, true
end

-- A step of a Repeat funnel: once per player a day
local function again(block, funnel, step, now)
	local today = Keys.dayOf(now)
	if block.FunnelDay ~= today then
		block.FunnelDay = today
		block.FunnelSeen = {}
	end
	local key = `{funnel.Id}:{step}`
	if block.FunnelSeen[key] then
		return {}, false
	end
	block.FunnelSeen[key] = true
	return { { Name = `fu#{key}`, Amount = 1 } }, true
end

-- The player reached a step. `playtime`: seconds they've played in all.
function Funnels.reach(block, funnelId, step, now, playtime)
	local funnel = byId[funnelId]
	if not funnel or not funnel.Index[step] then
		return {}, false
	end
	if funnel.Kind == "Once" then
		return once(block, funnel, step, now, playtime)
	end
	return again(block, funnel, step, now)
end

-- The furthest step of a funnel ("" for none), and whether it's finished
function Funnels.furthest(block, funnel)
	local index = if funnel then furthestIndex(funnel, block.Funnels[funnel.Id]) else 0
	if index == 0 then
		return "", false
	end
	return funnel.Steps[index].Id, index == #funnel.Steps
end

-- A session ended: where, in every Once funnel that isn't finished
function Funnels.onSessionEnd(block, firstSession)
	local ops = {}
	for _, funnel in list do
		if funnel.Kind == "Once" then
			local step, finished = Funnels.furthest(block, funnel)
			if step ~= "" and not finished then
				table.insert(ops, { Name = `fleft#{funnel.Id}:{step}`, Amount = 1 })
				if firstSession then
					table.insert(ops, { Cohort = true, Name = `fq1#{funnel.Id}:{step}`, Amount = 1 })
				end
			end
		end
	end
	return ops
end

-- The saved funnel list brought up to this version of the game, with when each step first appeared. nil: nothing to
-- change, or a newer version already wrote it.
function Funnels.updateDefs(old, now, version)
	local saved = if type(old) == "table" then old else { Version = 0, Since = {} }
	if version < (saved.Version or 0) then
		return nil
	end
	local since = if type(saved.Since) == "table" then saved.Since else {}
	local changed = version ~= saved.Version
	local funnels = {}
	-- Once funnels first, as the dashboard shows them
	for _, kind in { "Once", "Repeat" } do
		for _, funnel in list do
			if funnel.Kind == kind then
				for _, step in funnel.Steps do
					local key = `{funnel.Id}:{step.Id}`
					if not since[key] then
						since[key] = now
						changed = true
					end
				end
				table.insert(funnels, {
					Id = funnel.Id,
					Title = funnel.Title,
					Kind = funnel.Kind,
					Description = funnel.Description,
					Steps = funnel.Steps,
				})
			end
		end
	end
	if not changed then
		return nil
	end
	return { Version = version, At = now, Since = since, Funnels = funnels }
end

return Funnels
