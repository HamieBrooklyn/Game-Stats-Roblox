-- Game Stats: records the game's stats and sends them to the dashboard. Start.server.luau starts it.
--
--	local GameStats = require(game:GetService("ServerScriptService").GameStats.Stats)
--	GameStats.step(player, "Tutorial", "Finished")    a step of a funnel in Config
--	GameStats.receipt(receiptInfo)                     in ProcessReceipt, once the product is granted
--	GameStats.promptFrom(player, "Shop")               just before prompting a purchase: where it came from
--	GameStats.feedback(player, text, options)          from the game's own feedback window
--	GameStats.forget(userId)                           removes everything about a player
--
-- By itself it records players, new players, sessions, playtime, retention, how players found the game, game pass
-- purchases, purchase prompts, and who's online. Nothing is recorded in Studio. Calls are safe at any time, also
-- before the stats have started or a player's have loaded.
local AnalyticsService = game:GetService("AnalyticsService")
local LocalizationService = game:GetService("LocalizationService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local Blocks = require(script.Blocks)
local Connection = require(script.Connection)
local Feedback = require(script.Feedback)
local Funnels = require(script.Funnels)
local Keys = require(script.Keys)
local Live = require(script.Live)
local Money = require(script.Money)
local Store = require(script.Store)

local GameStats = {}

local SHARDS = 3 -- how many ways a bucket is split, so many servers never wait for the same key
local PLATFORM_WAIT = 10 -- seconds a joining player's session waits for their device's report
local SAVE_INTERVAL = 300
local MAX_EARLY = 30 -- steps kept for a player whose stats are still loading
local MAX_WAITING = 1000

local state = "new" -- then "off" (Studio) or "recording"
local config = {}
local ignored = {}
local waiting = {} -- calls made before the start
local shard = 0
local pending = {} -- bucket key -> { c, m }, waiting to be merged
local cohortPending = {} -- cohort key -> counters
local journeyPending = {}
local flushing = false
local sessions = {} -- player -> { Block, JoinedAt, LastTick, Events, Robux, PromptSource }
local early = {} -- player -> { { funnel, step } }
local platforms = {}
local sources = {} -- player -> how they first found the game (Enum.UserAcquisitionSource name)
local presence = {} -- player -> { Kind, Since }: tabbed out or AFK
local presenceTimes = {}
local startedAt = os.time()
local closing = false

local function isCounted(player)
	return state == "recording" and player.Parent == Players and not ignored[player.UserId]
end

local function bucketFor(key)
	pending[key] = pending[key] or Store.empty()
	return pending[key]
end

local function currentBuckets()
	local now = os.time()
	return { bucketFor(Keys.hourKey(Keys.hourOf(now), shard)), bucketFor(Keys.dayKey(Keys.dayOf(now), shard)) }
end

-- Adds to a counter of this hour and day, for a player whose stats have loaded
local function record(player, name, amount)
	local value = amount or 1
	if not sessions[player] or value == 0 or value ~= value then
		return
	end
	for _, bucket in currentBuckets() do
		bucket.c[name] = (bucket.c[name] or 0) + value
	end
end

local function recordPeak(name, value)
	for _, bucket in currentBuckets() do
		bucket.m[name] = math.max(bucket.m[name] or value, value)
	end
end

local function addCohort(block, name, amount)
	local key = Keys.cohortKey(block.FirstDay)
	cohortPending[key] = cohortPending[key] or {}
	cohortPending[key][name] = (cohortPending[key][name] or 0) + (amount or 1)
end

local function apply(player, ops)
	for _, op in ops do
		if op.Cohort then
			addCohort(sessions[player].Block, op.Name, op.Amount)
		else
			record(player, op.Name, op.Amount)
		end
	end
end

-- The player reached a step of a funnel
local function reach(player, funnel, step)
	local session = sessions[player]
	if not session then
		return
	end
	local now = os.time()
	local ops, counted = Funnels.reach(session.Block, funnel, step, now, session.Block.Playtime + now - session.LastTick)
	apply(player, ops)
	if counted then
		table.insert(session.Events, `{funnel}:{step}`)
		if #session.Events > Keys.MAX_JOURNEY_STEPS then
			table.remove(session.Events, 1)
		end
	end
end

local function gapLabel(last, current, window)
	if last == 0 then
		return "new"
	end
	return if current - last > window then "old" else tostring(current - last)
end

-- Counts the player for this day and this hour, the first time they're here in each
local function markActive(player, session, now)
	local block = session.Block
	local today, hour = Keys.dayOf(now), Keys.hourOf(now)
	if block.LastDay ~= today then
		record(player, "dau")
		record(player, `dau_gap#{gapLabel(block.LastDay, today, Keys.GAP_DAYS)}`)
		if block.LastDay == 0 then
			record(player, "new_users")
		end
		block.Days += 1
		reach(player, "Comeback", `Day{block.Days}`)
		local offset = today - block.FirstDay
		if offset == 0 then
			addCohort(block, "size")
		elseif offset <= Keys.MAX_COHORT_DAY then
			addCohort(block, `d{offset}`)
		end
		block.LastDay = today
	end
	if block.LastHour ~= hour then
		record(player, "hau")
		record(player, `hau_gap#{gapLabel(block.LastHour, hour, Keys.GAP_HOURS)}`)
		block.LastHour = hour
	end
end

-- Keeps how the player FIRST found the game, once Roblox knows
local function keepSource(player)
	local session, source = sessions[player], sources[player]
	if session and source and source ~= "PendingAttribution" and session.Block.Source == "" then
		session.Block.Source = source
	end
end

local function readSource(player)
	for attempt = 1, 3 do
		local ok, segments = pcall(AnalyticsService.GetPlayerSegmentsAsync, AnalyticsService, player)
		if player.Parent ~= Players then
			return
		end
		if ok then
			local value = if type(segments) == "table" then segments.UserAcquisitionSource else nil
			if typeof(value) == "EnumItem" and value.Name ~= "Unknown" then
				sources[player] = value.Name
				keepSource(player)
			end
			return
		end
		task.wait(5 * attempt)
	end
end

local function onPlayerAdded(player)
	if not isCounted(player) or sessions[player] then
		return
	end
	task.spawn(readSource, player)
	local block = Blocks.load(player)
	if not block then
		return
	end
	local ok, country = pcall(LocalizationService.GetCountryRegionForPlayerAsync, LocalizationService, player)
	if ok and type(country) == "string" and country ~= "" then
		block.Country = country
	end
	local deadline = os.clock() + PLATFORM_WAIT
	while not platforms[player] and os.clock() < deadline and player.Parent == Players do
		task.wait(0.5)
	end
	if player.Parent ~= Players or sessions[player] or Blocks.isForgotten(player.UserId) then
		return
	end
	local now = os.time()
	if block.FirstJoinAt == 0 then
		block.FirstJoinAt = now
		block.FirstDay = Keys.dayOf(now)
	end
	block.Platform = platforms[player] or block.Platform
	block.Sessions += 1
	block.LastJoinAt = now
	local session = { Block = block, JoinedAt = now, LastTick = now, Events = {}, Robux = 0 }
	sessions[player] = session
	keepSource(player)
	markActive(player, session, now)
	record(player, "sessions")
	reach(player, "Comeback", `Session{block.Sessions}`)
	for _, step in early[player] or {} do
		reach(player, step[1], step[2])
	end
	early[player] = nil
end

local function onPlayerRemoving(player)
	local session = sessions[player]
	if session then
		local now = os.time()
		local block = session.Block
		local length = now - session.JoinedAt
		record(player, "playtime", now - session.LastTick)
		block.Playtime += now - session.LastTick
		session.LastTick = now
		record(player, "sessions_ended")
		record(player, "session_sum", length)
		record(player, `session_len#{Keys.bucketLabel(length / 60, Keys.SESSION_MINUTES, "m")}`)
		apply(player, Funnels.onSessionEnd(block, block.Sessions == 1))
		if not Blocks.isForgotten(player.UserId) then
			local furthest, finished = Funnels.furthest(block, Funnels.main())
			table.insert(journeyPending, {
				U = player.UserId,
				N = player.Name,
				T = session.JoinedAt,
				L = length,
				P = if block.Platform ~= "" then block.Platform else "Unknown",
				C = if block.Country ~= "" then block.Country else "Unknown",
				S = block.Sessions,
				F = furthest,
				D = finished,
				E = session.Events,
				R = session.Robux,
			})
		end
		sessions[player] = nil
		task.spawn(Blocks.save, player, block)
	end
	for _, kept in { early, platforms, sources, presence, presenceTimes } do
		kept[player] = nil
	end
end

-- Merges what was counted since the last flush into the DataStore. What can't be saved is kept for the next one.
local function flush()
	if flushing then
		return
	end
	flushing = true
	local buckets, cohorts, journeys = pending, cohortPending, journeyPending
	pending, cohortPending, journeyPending = {}, {}, {}
	for key, bucket in buckets do
		local ok, err = pcall(Store.update, Keys.STORE, key, function(old)
			return Store.addInto(if type(old) == "table" then old else {}, bucket)
		end)
		if not ok then
			warn(`[GameStats] saving {key} failed, trying again next time: {err}`)
			Store.addInto(bucketFor(key), bucket)
		end
	end
	for key, counts in cohorts do
		local function add(old)
			local saved = if type(old) == "table" then old else {}
			for name, amount in counts do
				saved[name] = (saved[name] or 0) + amount
			end
			return saved
		end
		local ok, err = pcall(Store.update, Keys.STORE, key, add)
		if not ok then
			warn(`[GameStats] saving {key} failed, trying again next time: {err}`)
			cohortPending[key] = add(cohortPending[key])
		end
	end
	if #journeys > 0 then
		local ok, err = pcall(Store.update, Keys.STORE, "Journeys", function(old)
			local log = if type(old) == "table" then old else {}
			for _, journey in journeys do
				if not Blocks.isForgotten(journey.U) then
					table.insert(log, 1, journey) -- newest first
				end
			end
			while #log > Keys.MAX_JOURNEYS do
				table.remove(log)
			end
			return log
		end)
		if not ok then
			warn(`[GameStats] saving the session log failed, trying again next time: {err}`)
			for _, journey in journeyPending do
				table.insert(journeys, journey)
			end
			while #journeys > Keys.MAX_JOURNEYS do
				table.remove(journeys, 1)
			end
			journeyPending = journeys
		end
	end
	flushing = false
end

-- The first server of a new version: a marker for the charts, and the funnels as this version has them
local function saveVersion()
	local version, now = game.PlaceVersion, os.time()
	pcall(Store.update, Keys.STORE, "Markers", function(old)
		local markers = if type(old) == "table" then old else { Version = 0, List = {} }
		if version <= markers.Version then
			return nil
		end
		markers.Version = version
		table.insert(markers.List, 1, { T = now, Kind = "Update", Text = `Version {version}` })
		while #markers.List > Keys.MAX_MARKERS do
			table.remove(markers.List)
		end
		return markers
	end)
	local ok, err = pcall(Store.update, Keys.STORE, "FunnelDefs", function(old)
		return Funnels.updateDefs(old, now, version)
	end)
	if not ok then
		warn(`[GameStats] saving the funnels failed: {err}`)
	end
end

-- This server, for the dashboard's Live page. People: what the stats know about each player here (short names: a
-- MemoryStore value is small).
local function serverInfo()
	local now = os.time()
	local info = {
		Id = Live.serverId,
		Players = 0,
		Names = {},
		Sources = {},
		Away = {},
		People = {},
		Place = game.PlaceId,
		Version = game.PlaceVersion,
		Uptime = now - startedAt,
		Fps = math.floor(workspace:GetRealPhysicsFPS()),
		Private = game.PrivateServerId ~= "",
		At = now,
	}
	for _, player in Players:GetPlayers() do
		info.Players += 1
		table.insert(info.Names, player.Name)
		info.Away[player.Name] = presence[player]
		local session = sessions[player]
		local block = if session then session.Block else nil
		info.Sources[player.Name] = if block and block.Source ~= "" then block.Source else sources[player]
		if block then
			info.People[player.Name] = {
				U = player.UserId,
				F = block.FirstJoinAt,
				J = block.LastJoinAt,
				S = block.Sessions,
				D = block.Days,
				T = block.Playtime + now - session.LastTick,
				R = block.Spent,
				B = block.Purchases,
				P = block.Platform,
				C = block.Country,
			}
		end
	end
	return info
end

local function runLive()
	while not closing do
		Live.beat(serverInfo())
		if Live.lead() then
			local servers = Live.servers()
			if servers then
				local online = 0
				for _, server in servers do
					online += server.Players or 0
				end
				recordPeak("ccu", online)
				local ok, err = pcall(Connection.push, servers)
				if not ok then
					warn(`[GameStats] sending the stats failed: {err}`)
				end
			end
		end
		task.wait(Keys.LIVE_INTERVAL)
	end
end

local function runFlush()
	local lastSave = os.clock()
	while true do
		task.wait(Keys.FLUSH_INTERVAL)
		local now = os.time()
		for player, session in sessions do
			local elapsed = now - session.LastTick
			session.LastTick = now
			markActive(player, session, now)
			record(player, "playtime", elapsed)
			session.Block.Playtime += elapsed
		end
		task.spawn(flush)
		if os.clock() - lastSave >= SAVE_INTERVAL then
			lastSave = os.clock()
			for player, session in sessions do
				task.spawn(Blocks.save, player, session.Block)
			end
		end
	end
end

local function onClose()
	closing = true -- no more heartbeats: this server is about to be gone from the list
	for _, player in Players:GetPlayers() do
		onPlayerRemoving(player)
	end
	-- A flush under way finishes first
	local deadline = os.clock() + 5
	while flushing and os.clock() < deadline do
		task.wait(0.1)
	end
	flushing = false
	flush()
	if Live.isLeading() then
		local others = {}
		for _, server in Live.servers() or {} do
			if server.Id ~= Live.serverId then
				table.insert(others, server)
			end
		end
		pcall(Connection.last, others, os.time())
	end
	Live.leave()
	Blocks.finish(10)
end

-- What clients say. Anything may come from a client, so only what's expected is taken.
local function onReport(player, shared, kind, value, length)
	if kind == "Device" and table.find(shared.PLATFORMS, value) then
		platforms[player] = value
		if sessions[player] then
			sessions[player].Block.Platform = value
		end
	elseif kind == "Presence" then
		local now = os.clock()
		if now - (presenceTimes[player] or -math.huge) < shared.PRESENCE_GAP / 2 then
			return
		end
		presenceTimes[player] = now
		if value == "Active" then
			presence[player] = nil
		elseif (value == "Tabbed" or value == "Idle") and type(length) == "number" and length >= 0 and length < 7 * 86400 then
			presence[player] = { Kind = value, Since = os.time() - math.floor(length) }
		end
	end
end

-- The clients' part goes to ReplicatedStorage, where its script runs on every client
local function shareClient()
	local client = script.Parent.Client:Clone()
	client.Name = "GameStatsClient"
	local shared = require(script.Parent.Client.Shared)
	client:SetAttribute("Button", if config.feedbackButton == "Left" or config.feedbackButton == "Right" then config.feedbackButton else "")
	local report = Instance.new("RemoteEvent")
	report.Name = "Report"
	report.OnServerEvent:Connect(function(player, ...)
		onReport(player, shared, ...)
	end)
	report.Parent = client
	local feedback = Instance.new("RemoteFunction")
	feedback.Name = "Feedback"
	feedback.OnServerInvoke = function(player, text, sentiment)
		return GameStats.feedback(player, text, { sentiment = sentiment })
	end
	feedback.Parent = client
	Feedback.set(shared)
	client.Parent = ReplicatedStorage
end

function GameStats.start(given)
	if state ~= "new" then
		return
	end
	config = given or {}
	Funnels.set(config.funnels)
	for _, userId in config.ignore or {} do
		ignored[userId] = true
	end
	Connection.set({ url = config.url or "", code = config.code or "", shards = SHARDS })
	shareClient()
	if RunService:IsStudio() then
		state = "off"
		table.clear(waiting)
		local ok, said = Connection.test()
		if ok then
			print(`[GameStats] Connected: {said}. Nothing is recorded in Studio; the stats start when the published game runs.`)
		else
			warn(`[GameStats] Not connected: {said}`)
		end
		return
	end
	state = "recording"
	local hash = 0
	for index = 1, #Live.serverId do
		hash = (hash * 31 + string.byte(Live.serverId, index)) % 1000003
	end
	shard = hash % SHARDS
	Money.start({
		record = record,
		reach = reach,
		now = os.time,
		session = function(player)
			return sessions[player]
		end,
	})
	Players.PlayerAdded:Connect(onPlayerAdded)
	Players.PlayerRemoving:Connect(onPlayerRemoving)
	for _, player in Players:GetPlayers() do
		task.spawn(onPlayerAdded, player)
	end
	for _, call in waiting do
		task.spawn(call)
	end
	table.clear(waiting)
	task.spawn(saveVersion)
	task.spawn(runLive)
	task.spawn(runFlush)
	game:BindToClose(onClose)
end

-- Runs `call` now, or once the stats have started
local function whenStarted(call)
	if state ~= "new" then
		call()
	elseif #waiting < MAX_WAITING then
		table.insert(waiting, call)
	end
end

-- Waits a while for a player's stats to load
local function sessionOf(player)
	local deadline = os.clock() + 60
	while not sessions[player] and isCounted(player) and os.clock() < deadline do
		task.wait(0.5)
	end
	return sessions[player]
end

local toldAbout = {}

-- The player reached `step` of the funnel `funnel` (both as in Config). Send it whenever it happens: a Once funnel
-- counts each player once, a Repeat one once a day.
function GameStats.step(player, funnel, step)
	whenStarted(function()
		local known = Funnels.get(funnel)
		if not known or not known.Index[step] then
			local name = `{funnel}:{step}`
			if not toldAbout[name] then
				toldAbout[name] = true
				warn(`[GameStats] step "{step}" of funnel "{funnel}" isn't in Config, so it isn't counted`)
			end
			return
		end
		if sessions[player] then
			reach(player, funnel, step)
		elseif isCounted(player) then
			early[player] = early[player] or {}
			if #early[player] < MAX_EARLY then
				table.insert(early[player], { funnel, step })
			end
		end
	end)
end

-- Where the purchase prompt that's about to open comes from ("Shop", "Rebirth offer")
function GameStats.promptFrom(player, source)
	whenStarted(function()
		if state == "recording" then
			Money.promptFrom(player, source)
		end
	end)
end

-- A developer product was granted: call it in ProcessReceipt with its receiptInfo, right before returning
-- PurchaseGranted. It never yields or errors there. `gifted`: bought for somebody else.
function GameStats.receipt(receiptInfo, gifted)
	whenStarted(function()
		task.spawn(function()
			local player = Players:GetPlayerByUserId(receiptInfo.PlayerId)
			if player and sessionOf(player) then
				Money.receipt(player, receiptInfo, gifted == true)
			end
		end)
	end)
end

-- Keeps a player's feedback (Roblox's text filter goes over it first). `options`: { sentiment = "Positive" | "Neutral" |
-- "Negative", tags = { "Bug" } }, both optional. Returns true, or false and what to tell the player. Yields.
function GameStats.feedback(player, text, options)
	return Feedback.send(player, text, options, platforms[player])
end

-- Removes everything the stats have about a player: their own block, the session log and their feedback. For a "right to
-- be forgotten" request, or the game's own data wipe. Yields; returns how many log entries and messages went.
function GameStats.forget(userId)
	Blocks.forget(userId)
	local player = Players:GetPlayerByUserId(userId)
	if player then
		sessions[player] = nil
	end
	for index = #journeyPending, 1, -1 do
		if journeyPending[index].U == userId then
			table.remove(journeyPending, index)
		end
	end
	local removed = 0
	Store.update(Keys.STORE, "Journeys", function(old)
		if type(old) ~= "table" then
			return nil
		end
		removed = 0
		local kept = {}
		for _, journey in old do
			if journey.U == userId then
				removed += 1
			else
				table.insert(kept, journey)
			end
		end
		return kept
	end)
	return removed + Feedback.forget(userId)
end

return GameStats
