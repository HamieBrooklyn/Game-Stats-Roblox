-- What the stats keep about each player, in a DataStore of their own ("u<user id>"), so they work whatever the game
-- saves its data with. Days and hours are UTC ones since 1970.
local Keys = require(script.Parent.Keys)
local Store = require(script.Parent.Store)

local Blocks = {}

local NUMBERS = {
	"FirstJoinAt", "FirstDay", "LastDay", "LastHour", "LastJoinAt", "Days", "Sessions", "Playtime", "Spent", "Purchases",
	"FirstPurchaseAt", "LastPayDay", "FunnelDay",
}
local TEXTS = { "Platform", "Country", "Source" }
local FIRSTS = { FirstJoinAt = true, FirstDay = true, FirstPurchaseAt = true }

local forgotten = {} -- user ids wiped while this server runs: never written back
local saving = 0

function Blocks.fill(saved)
	local block = if type(saved) == "table" then saved else {}
	for _, name in NUMBERS do
		block[name] = tonumber(block[name]) or 0
	end
	for _, name in TEXTS do
		block[name] = if type(block[name]) == "string" then block[name] else ""
	end
	block.Funnels = if type(block.Funnels) == "table" then block.Funnels else {}
	block.FunnelSeen = if type(block.FunnelSeen) == "table" then block.FunnelSeen else {}
	return block
end

-- The player's block, or nil if it couldn't be read (they're not counted then: they'd look new)
function Blocks.load(player)
	local ok, saved = pcall(Store.read, Keys.PLAYER_STORE, `u{player.UserId}`)
	if not ok then
		warn(`[GameStats] reading {player.Name}'s stats failed: {saved}`)
		return nil
	end
	return Blocks.fill(saved)
end

-- This server's copy joined with the saved one. A server that read it before another server's last save (a quick
-- server hop) never takes progress back: totals keep the higher value, first times the lower, funnel steps are joined.
function Blocks.merge(saved, mine)
	if type(saved) ~= "table" then
		return mine
	end
	local theirs = Blocks.fill(saved)
	local merged = table.clone(mine)
	for _, name in NUMBERS do
		if not FIRSTS[name] then
			merged[name] = math.max(mine[name], theirs[name])
		elseif theirs[name] > 0 and (mine[name] == 0 or theirs[name] < mine[name]) then
			merged[name] = theirs[name]
		end
	end
	if merged.Source == "" then
		merged.Source = theirs.Source
	end
	merged.Funnels = table.clone(mine.Funnels)
	for funnelId, steps in theirs.Funnels do
		local joined = table.clone(merged.Funnels[funnelId] or {})
		for step, at in steps do
			joined[step] = math.min(joined[step] or at, at)
		end
		merged.Funnels[funnelId] = joined
	end
	if theirs.FunnelDay > mine.FunnelDay then
		merged.FunnelSeen = theirs.FunnelSeen
	elseif theirs.FunnelDay == mine.FunnelDay then
		merged.FunnelSeen = table.clone(mine.FunnelSeen)
		for key in theirs.FunnelSeen do
			merged.FunnelSeen[key] = true
		end
	end
	return merged
end

function Blocks.save(player, block)
	local userId = player.UserId
	if forgotten[userId] then
		return
	end
	saving += 1
	local ok, err = pcall(Store.update, Keys.PLAYER_STORE, `u{userId}`, function(saved)
		return if forgotten[userId] then nil else Blocks.merge(saved, block)
	end, { userId })
	saving -= 1
	if not ok then
		warn(`[GameStats] saving {player.Name}'s stats failed: {err}`)
	end
end

function Blocks.isForgotten(userId)
	return forgotten[userId] == true
end

function Blocks.forget(userId)
	forgotten[userId] = true
	Store.remove(Keys.PLAYER_STORE, `u{userId}`)
end

-- Waits for the saves under way (the server is closing)
function Blocks.finish(seconds)
	local deadline = os.clock() + seconds
	while saving > 0 and os.clock() < deadline do
		task.wait(0.2)
	end
end

return Blocks
