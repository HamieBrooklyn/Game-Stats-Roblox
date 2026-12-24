-- Three days of a made-up game, sending its stats to the dashboard at BASE with CODE (dashboard.mjs starts this).
-- Prints what the game itself has, as JSON, to compare.
local net = require("@lune/net")
local process = require("@lune/process")
local serde = require("@lune/serde")

local Roblox = require("./roblox")

local START = tonumber(process.env.START)
local world = Roblox.world(START)
local down = false
local refused = {}
world.http = function(request)
	if down then
		return { fails = "ConnectFail" }
	end
	request.Headers["X-Test-Now"] = tostring(math.floor(world.now))
	request.Headers["Content-Encoding"] = "gzip"
	local answer = net.request({
		url = request.Url,
		method = request.Method,
		headers = request.Headers,
		body = serde.compress("gzip", request.Body),
	})
	if not answer.ok then
		table.insert(refused, `{answer.statusCode} {answer.body}`)
	end
	return { Success = answer.ok, StatusCode = answer.statusCode, Body = answer.body }
end
world.products[10] = { Name = "100 Gems", PriceInRobux = 50 }
world.passes[20] = { Name = "VIP", PriceInRobux = 200 }

local config = {
	url = `{process.env.BASE}/v1/ingest`,
	code = process.env.CODE,
	funnels = {
		{ Id = "Start", Title = "First minutes", Kind = "Once", Steps = { "Joined", "FirstClick", "Rebirth" } },
		{ Id = "Shop", Title = "Shop", Kind = "Repeat", Steps = { "Opened" } },
	},
}
local servers, everyone = {}, {}
local function open(block)
	for index = 1, 3 do
		servers[index] = Roblox.server(world, { job = `job-{block}-{index}`, version = 7 })
		servers[index].start(config)
		table.insert(everyone, servers[index])
	end
end

-- Every six hours some people play for a while, and the servers close after them. The dashboard is off once.
local receipt = 0
for block = 0, 11 do
	down = block == 5
	open(block)
	local here = {}
	for person = 1, 12 do
		if (person + block) % 3 ~= 0 then
			local server = servers[person % 3 + 1]
			local player = server.join(100 + person, `player{person}`, {
				platform = if person % 2 == 0 then "Mobile" else "PC",
				source = if person % 4 == 0 then "Friends" else "HomeRecommendation",
			})
			table.insert(here, { server = server, player = player })
			server.stats.step(player, "Start", "Joined")
			world.run(20)
			if person > 4 then
				server.stats.step(player, "Start", "FirstClick")
			end
			server.stats.step(player, "Shop", "Opened")
			if person == 7 then
				receipt += 1
				server.stats.promptFrom(player, "Shop")
				server.productPrompt(player, 10, true)
				server.stats.receipt({ PlayerId = player.UserId, PurchaseId = `p{receipt}`, ProductId = 10, CurrencySpent = 50 })
			elseif person == 8 and block == 0 then
				world.owned["108:20"] = true
				server.passPrompt(player, 20, true)
			end
			if person == 5 then
				world.spawn(server.stats.feedback, player, `Visit {block}: more towers please`, { sentiment = "Positive" })
			end
		end
	end
	world.run(300)
	for _, one in here do
		one.server.leave(one.player)
		world.run(25)
	end
	for _, server in servers do
		server.close()
		world.run(15)
	end
	world.run(6 * 3600 - (world.now - START) % (6 * 3600))
end
-- Someone's still here at the end
open(12)
servers[1].join(107, "player7")
servers[2].join(102, "player2", { platform = "Mobile" })
world.run(400)

local totals = {}
for key, bucket in world.stores.GameStats_v1 do
	if string.sub(key, 1, 1) == "D" then
		for name, amount in bucket.c do
			totals[name] = (totals[name] or 0) + amount
		end
	end
end
local warnings = {}
for _, server in everyone do
	for _, text in server.warnings do
		table.insert(warnings, text)
	end
end
print(serde.encode("json", {
	totals = totals,
	feedback = world.stores.GameStatsFeedback_v1.Meta.Count,
	journeys = #world.stores.GameStats_v1.Journeys,
	refused = refused,
	warnings = warnings,
}))
