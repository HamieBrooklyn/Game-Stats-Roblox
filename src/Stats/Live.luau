-- The running servers, in MemoryStore: each one's heartbeat ("s:<job id>", gone LIVE_EXPIRY after its last), and which
-- of them is the leader ("l:leader"): the one that counts how many play at once and talks to the dashboard.
local HttpService = game:GetService("HttpService")
local MemoryStoreService = game:GetService("MemoryStoreService")

local Keys = require(script.Parent.Keys)

local Live = {}

Live.serverId = if game.JobId ~= "" then game.JobId else `studio-{HttpService:GenerateGUID(false)}`

local LEADER = "l:leader"
local MAX_VALUE = 28000 -- bytes; a MemoryStore value can be 32 KB

local map = nil
local leading = false

local function getMap()
	if not map then
		map = MemoryStoreService:GetSortedMap(Keys.LIVE_MAP)
	end
	return map
end

function Live.beat(info)
	-- A very full server: its players' numbers go first
	if #HttpService:JSONEncode(info) > MAX_VALUE then
		info.People = {}
	end
	local ok, err = pcall(function()
		getMap():SetAsync(`s:{Live.serverId}`, info, Keys.LIVE_EXPIRY)
	end)
	if not ok then
		warn(`[GameStats] heartbeat failed: {err}`)
	end
end

-- This server closes: out of the list, and another one can lead at once
function Live.leave()
	pcall(function()
		getMap():RemoveAsync(`s:{Live.serverId}`)
	end)
	if leading then
		pcall(function()
			getMap():RemoveAsync(LEADER)
		end)
	end
end

-- Every server with a recent heartbeat; nil if they couldn't be read
function Live.servers()
	local ok, entries = pcall(function()
		return getMap():GetRangeAsync(Enum.SortDirection.Ascending, 200, "s:", "s;")
	end)
	if not ok then
		warn(`[GameStats] reading servers failed: {entries}`)
		return nil
	end
	local servers = {}
	for _, entry in entries do
		if type(entry.value) == "table" then
			table.insert(servers, entry.value)
		end
	end
	return servers
end

-- Takes or keeps the lead; true while this server has it
function Live.lead()
	local ok, holder = pcall(function()
		return getMap():UpdateAsync(LEADER, function(old)
			if old == nil or old == Live.serverId then
				return Live.serverId
			end
			return nil
		end, Keys.LIVE_INTERVAL * 3)
	end)
	leading = ok and holder == Live.serverId
	return leading
end

function Live.isLeading()
	return leading
end

return Live
