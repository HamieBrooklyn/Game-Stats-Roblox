-- lune run tests/run
local process = require("@lune/process")
local serde = require("@lune/serde")

local Roblox = require("./roblox")

local START = 1_790_000_000 -- 13:33 UTC
local DAY = START // 86400
local FUNNELS = {
	{ Id = "Start", Title = "First minutes", Kind = "Once", Steps = { "Joined", "FirstClick", "Rebirth" } },
	{ Id = "Shop", Title = "Shop", Kind = "Repeat", Steps = { "Opened", "Bought" } },
}
local CONFIG = { url = "https://stats.test/v1/ingest", code = "gsc_test", funnels = FUNNELS, feedbackButton = "Left", ignore = { 99 } }

local failed, passed = 0, 0
local function test(name, run)
	local ok, err = pcall(run)
	if ok then
		passed += 1
	else
		failed += 1
		print(`FAILED {name}\n  {err}`)
	end
end
local function same(actual, expected, what)
	if actual ~= expected then
		error(`{what or "value"}: expected {expected}, got {actual}`, 2)
	end
end

-- A dashboard that takes everything and asks for `want`
local function dashboard(world)
	local seen = { posts = {}, want = {}, feedback = nil, answer = nil }
	world.http = function(request)
		local body = serde.decode("json", request.Body)
		table.insert(seen.posts, body)
		seen.last = request
		if seen.answer then
			return seen.answer
		end
		local want, feedback = seen.want, seen.feedback
		seen.want, seen.feedback = {}, nil
		return {
			Success = true,
			StatusCode = 200,
			Body = serde.encode("json", { ok = true, game = "Tower", every = 30, want = want, feedback = feedback }),
		}
	end
	return seen
end

-- All shards of a day's (or hour's) counters together
local function counters(world, prefix)
	local sum = {}
	for shard = 0, 2 do
		local bucket = world.saved("GameStats_v1", `{prefix}_{shard}`)
		for name, amount in if bucket then bucket.c else {} do
			sum[name] = (sum[name] or 0) + amount
		end
	end
	return sum
end

local function setup(options)
	local world = Roblox.world(START)
	local seen = dashboard(world)
	local given = options or {}
	local server = Roblox.server(world, { job = given.job or "job-a", studio = given.studio, version = given.version })
	return world, server, seen
end

test("a first visit: sessions, playtime, funnels, retention and the session log", function()
	local world, server = setup()
	server.start(CONFIG)
	local ann = server.join(1, "ann", { platform = "Mobile" })
	server.stats.step(ann, "Start", "Joined") -- before their stats have loaded
	world.run(400)
	server.stats.step(ann, "Start", "FirstClick")
	server.stats.step(ann, "Start", "FirstClick")
	server.stats.step(ann, "Shop", "Opened")
	server.stats.step(ann, "Shop", "Opened")
	world.run(190)
	server.leave(ann)
	world.run(70)
	local day = counters(world, `D{DAY}`)
	for name, expected in {
		dau = 1,
		new_users = 1,
		["dau_gap#new"] = 1,
		hau = 1,
		sessions = 1,
		sessions_ended = 1,
		["session_len#5-10m"] = 1,
		["fday#Start:Joined"] = 1,
		["fday#Start:FirstClick"] = 1,
		["fu#Shop:Opened"] = 1,
		["fleft#Start:FirstClick"] = 1,
	} do
		same(day[name], expected, name)
	end
	assert(math.abs(day.playtime - 590) <= 2, `playtime {day.playtime}`)
	same(day.playtime, day.session_sum, "playtime and session length")
	local cohort = world.saved("GameStats_v1", `C{DAY}`)
	same(cohort.size, 1, "cohort size")
	same(cohort["f#Start:FirstClick"], 1)
	same(cohort["ffar#Start:Joined"], 0)
	same(cohort["ffar#Start:FirstClick"], 1)
	same(cohort["fq1#Start:FirstClick"], 1)
	local journey = world.saved("GameStats_v1", "Journeys")[1]
	same(journey.N, "ann")
	same(journey.F, "FirstClick")
	same(journey.P, "Mobile")
	same(#journey.E, 3)
	local block = world.saved("GameStatsPlayers_v1", "u1")
	same(block.Sessions, 1)
	same(block.Source, "HomeRecommendation")
	same(#server.warnings, 0, table.concat(server.warnings, "; "))
end)

test("coming back: another server and days later, each player counted once a day", function()
	local world, server = setup()
	server.start(CONFIG)
	local ann = server.join(1, "ann")
	world.run(120)
	server.leave(ann)
	world.run(5)
	local other = Roblox.server(world, { job = "job-b" })
	other.start(CONFIG)
	ann = other.join(1, "ann")
	world.run(120)
	same(counters(world, `D{DAY}`).dau, 1, "still one player today")
	other.leave(ann)
	world.run(2 * 86400)
	ann = other.join(1, "ann")
	world.run(120)
	local today = counters(world, `D{DAY + 2}`)
	same(today.dau, 1)
	same(today["dau_gap#2"], 1)
	same(today.new_users, nil)
	local cohort = world.saved("GameStats_v1", `C{DAY}`)
	same(cohort.d2, 1)
	same(cohort["f#Comeback:Session2"], 1)
	same(cohort["f#Comeback:Day2"], 1)
end)

test("money: products once per receipt, passes checked with Roblox, prompts and where they came from", function()
	local world, server = setup()
	world.products[10] = { Name = "100 | Gems", PriceInRobux = 50 }
	world.passes[20] = { Name = "VIP", PriceInRobux = 200 }
	server.start(CONFIG)
	local ann = server.join(1, "ann")
	local receipt = { PlayerId = 1, PurchaseId = "p1", ProductId = 10, CurrencySpent = 45 }
	server.stats.receipt(receipt) -- right as they join
	server.stats.receipt(receipt)
	world.run(90)
	server.stats.promptFrom(ann, "Shop")
	server.passPrompt(ann, 20, true) -- a client saying it bought one
	world.run(90)
	same(counters(world, `D{DAY}`)["purchases#VIP"], nil, "a made-up purchase")
	world.owned["1:20"] = true
	server.passPrompt(ann, 20, true)
	server.passPrompt(ann, 20, true)
	server.productPrompt(ann, 10, false)
	server.stats.receipt({ PlayerId = 1, PurchaseId = "p2", ProductId = 10, CurrencySpent = 50 }, true)
	world.run(90)
	local day = counters(world, `D{DAY}`)
	same(day.purchases, 3)
	same(day.robux, 295)
	same(day["robux#100   Gems"], 95)
	same(day["robux#VIP"], 200)
	same(day.payers, 1)
	same(day.first_purchase, 1)
	same(day["first_purchase_min#<5m"], 1)
	same(day["gift#100   Gems"], 1)
	same(day["prompt#VIP"], 3)
	same(day["prompt_src#Shop"], 4)
	same(day["purchase_src#Shop"], 2)
	same(world.saved("GameStats_v1", `C{DAY}`)["f#Spending:Purchased2"], 1)
end)

test("feedback: filtered, limited, kept in pages, sent when asked for", function()
	local world, server, seen = setup()
	server.start(CONFIG)
	local ann = server.join(1, "ann", { display = "Ann", platform = "Tablet" })
	world.run(20)
	local answers = {}
	local function send(...)
		local given = { ... }
		world.spawn(function()
			table.insert(answers, { server.stats.feedback(ann, table.unpack(given)) })
		end)
		world.run(1)
		return answers[#answers]
	end
	same(send("  hi ")[1], false, "too short")
	same(send(string.rep("é", 501))[1], false, "too long")
	same(send("badword")[1], false, "all filtered")
	world.run(31)
	same(send("  I love badword and the tower ", { sentiment = "Positive", tags = { "Idea" } })[1], true)
	same(send("again")[1], false, "too soon")
	world.run(31)
	same(send("Second one", { sentiment = "Angry" })[1], true)
	local page = world.saved("GameStatsFeedback_v1", "Page_1")
	same(#page, 2)
	same(page[1].Text, "I love ####### and the tower")
	same(page[1].Platform, "Tablet")
	same(page[2].Sentiment, nil)
	seen.feedback = "all"
	world.run(60)
	local sent = nil
	for _, post in seen.posts do
		sent = post.feedback or sent
	end
	same(sent.count, 2)
	same(#sent.pages.p1, 2)
	same(sent.pages.p1[1].UserId, nil, "no user ids sent")
	-- The window's own way in
	local remote = server.storage.GameStatsClient.Feedback
	world.run(31)
	local through = nil
	world.spawn(function()
		through = { remote.OnServerInvoke(ann, { "not text" }) }
	end)
	world.run(1)
	same(through[1], false)
end)

test("one server talks to the dashboard, sends what it asks for, and another takes over", function()
	local world, server, seen = setup()
	local other = Roblox.server(world, { job = "job-b" })
	server.start(CONFIG)
	other.start(CONFIG)
	local ann = server.join(1, "ann", { source = "Friends" })
	other.join(2, "bob")
	other.join(3, "cat")
	world.run(65)
	server.report(ann, "Presence", "Tabbed", 40)
	seen.want = { `D{DAY}_0`, `D{DAY}_1`, `D{DAY}_2`, "Journeys" }
	world.run(65)
	local live, entries, missing = nil, nil, nil
	for _, post in seen.posts do
		live = post.live or live
		entries = post.entries or entries
		missing = post.missing or missing
	end
	same(#seen.posts, 6, "five turns of 30 seconds and one answer")
	same(#live, 2, "servers")
	same(seen.last.Headers.Authorization, "Bearer gsc_test")
	local first = if live[1].Id == "job-a" then live[1] else live[2]
	same(first.Names[1], "ann")
	same(first.Sources.ann, "Friends")
	same(first.Away.ann.Kind, "Tabbed")
	same(first.People.ann.U, 1)
	assert(entries and next(entries), "entries were sent")
	assert(table.find(missing, "Journeys"), "says what doesn't exist")
	local peak = 0
	for shard = 0, 2 do
		local bucket = world.saved("GameStats_v1", `D{DAY}_{shard}`)
		peak = math.max(peak, if bucket then bucket.m.ccu or 0 else 0)
	end
	same(peak, 3, "peak of both servers together")
	server.close()
	world.run(3)
	local before = #seen.posts
	world.run(60)
	assert(#seen.posts > before, "the other server took over")
	same(#seen.posts[#seen.posts].live, 1)
end)

test("the last server's numbers go out when it closes", function()
	local world, server, seen = setup()
	server.start(CONFIG)
	server.join(1, "ann")
	world.run(100)
	server.close()
	world.run(5)
	local last = seen.posts[#seen.posts]
	same(#last.live, 0, "nobody left")
	local ended = 0
	for _, entry in last.entries do
		ended += entry.c.sessions_ended or 0
	end
	same(ended, 2, "in the hour and the day")
	same(world.saved("GameStatsPlayers_v1", "u1").Sessions, 1)
end)

test("trouble: DataStore down, dashboard off, a dead code, HTTP off", function()
	local world, server, seen = setup()
	server.start(CONFIG)
	local ann = server.join(1, "ann")
	world.run(30)
	server.storeFails = true
	world.run(200)
	server.storeFails = false
	world.run(70)
	local day = counters(world, `D{DAY}`)
	same(day.sessions, 1, "kept until it could be saved")
	assert(math.abs(day.playtime - 300) <= 61, `playtime {day.playtime}`)
	seen.answer = { fails = "ConnectFail" }
	world.run(120)
	seen.answer = { Success = false, StatusCode = 401, Body = '{"error":"This connection code doesn\'t work."}' }
	world.run(30)
	local before = #seen.posts
	world.run(300)
	same(#seen.posts, before, "it doesn't keep asking")
	assert(string.find(table.concat(server.warnings, "\n"), "connection code doesn't work", 1, true), "says why")
	seen.answer = { fails = "Http requests are not enabled. Enable via game settings" }
	world.run(400)
	assert(string.find(table.concat(server.warnings, "\n"), "Allow HTTP Requests", 1, true), "says what to turn on")
	server.leave(ann)
	-- A player whose stats can't be read isn't counted as new
	server.storeFails = true
	server.join(2, "bob")
	world.run(30)
	server.storeFails = false
	world.run(100)
	same(counters(world, `D{DAY}`).new_users, 1)
end)

test("a tight DataStore budget is left to the game", function()
	local world, server, seen = setup()
	server.start(CONFIG)
	server.join(1, "ann")
	world.run(65)
	server.budget = 20
	local want = {}
	for hour = 0, 30 do
		table.insert(want, `H{hour}_0`)
	end
	seen.want = want
	local before = server.reads
	world.run(35)
	assert(server.reads - before <= 6, `read {server.reads - before}`)
end)

test("Studio only tests the connection", function()
	local world, server, seen = setup({ studio = true })
	local ann = server.join(1, "ann", { platform = false })
	server.stats.step(ann, "Start", "Joined")
	server.start(CONFIG)
	world.run(300)
	same(#seen.posts, 1)
	same(seen.posts[1].test, true)
	same(world.stores.GameStats_v1, nil, "nothing saved")
	assert(string.find(world.said[1], "Connected: Tower", 1, true), world.said[1])
	local empty = Roblox.server(world, { job = "", studio = true })
	empty.start({ url = "", code = "" })
	world.run(1)
	assert(string.find(empty.warnings[1], "no connection code", 1, true))
end)

test("left out: ignored players, unknown steps, funnels with mistakes, clients making things up", function()
	local world, server = setup()
	local funnels = table.clone(FUNNELS)
	table.insert(funnels, { Id = "Bad:Id", Kind = "Once", Steps = { "A" } })
	table.insert(funnels, { Id = "Kindless", Steps = { "A" } })
	server.start({ url = "", code = "", funnels = funnels, ignore = { 99 } })
	server.join(99, "dev")
	local ann = server.join(1, "ann")
	server.report(ann, "Device", "Toaster")
	server.report(ann, "Presence", "Idle", "long")
	server.stats.step(ann, "Start", "Nope")
	server.stats.step(ann, "Start", "Nope")
	world.run(90)
	same(counters(world, `D{DAY}`).dau, 1)
	same(#server.warnings, 3, table.concat(server.warnings, "; "))
	local defs = world.saved("GameStats_v1", "FunnelDefs")
	same(#defs.Funnels, 4, "two of its own and the two every game has")
	same(defs.Funnels[1].Steps[2].Label, "First click")
	same(world.saved("GameStats_v1", "Markers").List[1].Text, "Version 1")
end)

test("forgetting a player removes them everywhere, also while they play", function()
	local world, server = setup()
	server.start(CONFIG)
	local ann = server.join(1, "ann")
	local bob = server.join(2, "bob")
	world.run(60)
	world.spawn(function()
		server.stats.feedback(ann, "Hello there")
		server.stats.feedback(bob, "Hello too")
	end)
	server.leave(ann)
	world.run(400)
	ann = server.join(1, "ann")
	world.run(30)
	local removed = nil
	world.spawn(function()
		removed = server.stats.forget(1)
	end)
	world.run(5)
	same(removed, 2)
	server.leave(ann)
	server.leave(bob)
	world.run(400)
	same(world.saved("GameStatsPlayers_v1", "u1"), nil)
	assert(world.saved("GameStatsPlayers_v1", "u2"))
	same(#world.saved("GameStats_v1", "Journeys"), 1)
	same(#world.saved("GameStatsFeedback_v1", "Page_1"), 1)
end)

print(`{passed} passed, {failed} failed`)
process.exit(if failed > 0 then 1 else 0)
