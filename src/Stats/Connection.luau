-- Sends the stats to the dashboard. Only the leading server does (Live.lead), every LIVE_INTERVAL: it posts the running
-- servers, and the dashboard answers with what it's missing, which goes in the next post. So the dashboard catches up by
-- itself after it was off, and nothing is lost: the stats stay in the game's DataStore.
local HttpService = game:GetService("HttpService")

local Feedback = require(script.Parent.Feedback)
local Keys = require(script.Parent.Keys)
local Store = require(script.Parent.Store)

local Connection = {}

local MAX_BYTES = 700000 -- of entries in one post (Roblox lets 1 MB through)
local ROUNDS = 3 -- posts in one go while it's catching up
local RESERVE = 25 -- DataStore reads always left for the game itself
local ALL_PAGES = 20

local config = nil
local quietUntil = -math.huge
local warned = {}
local failures = 0

local function warnOnce(text)
	if not warned[text] then
		warned[text] = true
		warn(`[GameStats] {text}`)
	end
end

-- Posts `body`. Returns the dashboard's answer, or nil and why not.
local function post(body)
	body.universe = tostring(game.GameId)
	body.version = game.PlaceVersion
	body.shards = config.shards
	local ok, response = pcall(function()
		return HttpService:RequestAsync({
			Url = config.url,
			Method = "POST",
			Headers = { ["Content-Type"] = "application/json", Authorization = `Bearer {config.code}` },
			Body = HttpService:JSONEncode(body),
			Compress = Enum.HttpCompression.Gzip,
		})
	end)
	if not ok then
		if string.find(string.lower(tostring(response)), "http requests are not enabled") then
			quietUntil = os.clock() + 300
			return nil, "HTTP requests are off in this game. Turn on Allow HTTP Requests (Game Settings, Security) and publish."
		end
		return nil, `the dashboard can't be reached: {response}`
	end
	local read, answer = pcall(HttpService.JSONDecode, HttpService, response.Body)
	if response.Success and read and type(answer) == "table" then
		return answer
	end
	local said = if read and type(answer) == "table" and answer.error then answer.error else `it answered {response.StatusCode}`
	if response.StatusCode == 401 or response.StatusCode == 403 or response.StatusCode == 409 then
		quietUntil = os.clock() + 600 -- it won't get better by asking again
	end
	return nil, said
end

-- Reads the wanted entries, up to what fits in a post and what the game's DataStore budget has to spare
local function gather(want)
	local entries, missing, bytes = {}, {}, 0
	for index, key in want do
		-- (The first ones are this hour's and day's, which the live numbers need)
		if index > config.shards * 2 and Store.budget(Enum.DataStoreRequestType.GetAsync) < RESERVE then
			break
		end
		local ok, value = pcall(Store.read, Keys.STORE, key)
		if ok and value == nil then
			table.insert(missing, key)
		elseif ok then
			local encoded, text = pcall(HttpService.JSONEncode, HttpService, value)
			bytes += if encoded then #text else 0
			if bytes > MAX_BYTES and next(entries) then
				break
			end
			entries[key] = if encoded then value else nil
		end
	end
	return entries, missing
end

function Connection.set(given)
	config = given
end

function Connection.isSet()
	return config ~= nil and config.code ~= ""
end

-- The leader's turn: `servers` as Live.servers gives them
function Connection.push(servers)
	if not Connection.isSet() or os.clock() < quietUntil then
		return
	end
	local answer, why = post({ live = servers })
	if not answer then
		failures += 1
		-- The dashboard is a computer at someone's home: being off for a while is normal
		if os.clock() < quietUntil or failures == 10 then
			warnOnce(why)
		end
		return
	end
	failures = 0
	for _ = 1, ROUNDS do
		local want = if type(answer.want) == "table" then answer.want else {}
		if #want == 0 and not answer.feedback then
			return
		end
		local body = {}
		body.entries, body.missing = gather(want)
		if answer.feedback then
			local ok, pages = pcall(Feedback.pages, if answer.feedback == "all" then ALL_PAGES else 2)
			body.feedback = if ok then pages else nil
		end
		if not next(body.entries) and #body.missing == 0 and not body.feedback then
			return
		end
		answer = post(body)
		if not answer then
			return
		end
	end
end

-- The game's last server is closing: its last numbers, which nobody would send until someone plays again
function Connection.last(servers, now)
	if not Connection.isSet() or os.clock() < quietUntil then
		return
	end
	local keys = {}
	for shard = 0, config.shards - 1 do
		table.insert(keys, Keys.hourKey(Keys.hourOf(now), shard))
		table.insert(keys, Keys.dayKey(Keys.dayOf(now), shard))
	end
	local entries = gather(keys)
	post({ live = servers, entries = entries })
end

-- Studio: whether the dashboard takes this game's code. Returns true and the game's name there, or false and why not.
function Connection.test()
	if not Connection.isSet() then
		return false, "there's no connection code in Config yet"
	elseif game.GameId == 0 then
		return false, "this place isn't published to Roblox, so it can't be told apart. Publish it first."
	end
	local answer, why = post({ test = true })
	if answer then
		return true, answer.game
	end
	return false, why
end

return Connection
