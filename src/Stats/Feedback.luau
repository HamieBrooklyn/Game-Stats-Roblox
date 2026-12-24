-- Player feedback: filtered by Roblox, then kept in pages of 50 ("Page_1", ...; Meta has the count). The dashboard
-- shows it on its Feedback page.
local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local TextService = game:GetService("TextService")

local Keys = require(script.Parent.Keys)
local Store = require(script.Parent.Store)

local Feedback = {}

local GAP = 30 -- seconds between a player's messages
local MOST = 10 -- messages per player per visit

local sent = {} -- player -> { count, at }
local limits = { min = 3, max = 500 }
local sentiments = {}

function Feedback.set(shared)
	limits = { min = shared.MIN_FEEDBACK, max = shared.MAX_FEEDBACK }
	sentiments = shared.SENTIMENTS
end

-- Roblox's text filter, for text shown to anyone. nil: it couldn't be checked, so it isn't kept.
local function filter(player, text)
	local ok, result = pcall(function()
		return TextService:FilterStringAsync(text, player.UserId):GetNonChatStringForBroadcastAsync()
	end)
	return if ok and type(result) == "string" then result else nil
end

local function cleanTags(tags)
	local kept = {}
	for _, tag in if type(tags) == "table" then tags else {} do
		if type(tag) == "string" and tag ~= "" and #kept < 8 then
			table.insert(kept, string.sub(tag, 1, 30))
		end
	end
	return kept
end

-- Keeps one message. `options`: { sentiment = "Positive" | "Neutral" | "Negative", tags = { ... } }, both optional.
-- Returns true, or false and what to tell the player.
function Feedback.send(player, text, options, platform)
	if type(text) ~= "string" or #text > limits.max * 4 then
		return false, "That's too long."
	end
	local words = string.match(text, "^%s*(.-)%s*$")
	local length = utf8.len(words)
	if not length or length < limits.min then
		return false, "Write a few words first."
	elseif length > limits.max then
		return false, "That's too long."
	end
	local mine = sent[player] or { count = 0, at = -math.huge }
	if os.clock() - mine.at < GAP then
		return false, "Wait a moment before sending another one."
	elseif mine.count >= MOST then
		return false, "That's enough feedback for one visit. Thank you!"
	end
	sent[player] = { count = mine.count + 1, at = os.clock() }
	local filtered = filter(player, words)
	if not filtered then
		sent[player] = mine
		return false, "It couldn't be sent. Try again."
	elseif not string.find(filtered, "[^#%s]") then
		return false, "Roblox's filter removed all of it. Try other words."
	end
	if RunService:IsStudio() then
		print(`[GameStats] feedback (not kept in Studio): {filtered}`)
		return true
	end
	local given = if type(options) == "table" then options else {}
	local ok, err = pcall(function()
		local id = Store.update(Keys.FEEDBACK_STORE, "Meta", function(meta)
			return { Count = (if type(meta) == "table" then meta.Count or 0 else 0) + 1 }
		end).Count
		local entry = {
			Id = id,
			At = os.time(),
			UserId = player.UserId,
			Name = player.Name,
			DisplayName = player.DisplayName,
			Text = filtered,
			Sentiment = if table.find(sentiments, given.sentiment) then given.sentiment else nil,
			Tags = cleanTags(given.tags),
			Status = "Open",
			Platform = platform,
		}
		Store.update(Keys.FEEDBACK_STORE, `Page_{(id - 1) // Keys.FEEDBACK_PAGE + 1}`, function(page)
			local entries = if type(page) == "table" then page else {}
			table.insert(entries, entry)
			return entries
		end)
	end)
	if not ok then
		warn(`[GameStats] saving feedback failed: {err}`)
		sent[player] = mine
		return false, "It couldn't be sent. Try again."
	end
	return true
end

-- How many messages there are, and the newest pages of them: { count, pages = { p3 = { ... } } }
function Feedback.pages(most)
	local meta = Store.read(Keys.FEEDBACK_STORE, "Meta")
	local count = if type(meta) == "table" then meta.Count or 0 else 0
	local last = math.ceil(count / Keys.FEEDBACK_PAGE)
	local pages = {}
	for page = last, math.max(last - most + 1, 1), -1 do
		local entries = {}
		for _, entry in Store.read(Keys.FEEDBACK_STORE, `Page_{page}`) or {} do
			local shown = table.clone(entry)
			shown.UserId = nil -- the dashboard has no use for it
			table.insert(entries, shown)
		end
		pages[`p{page}`] = entries
	end
	return { count = count, pages = pages }
end

-- Removes a player's messages; returns how many
function Feedback.forget(userId)
	local removed = 0
	local meta = Store.read(Keys.FEEDBACK_STORE, "Meta")
	for page = 1, math.ceil((if type(meta) == "table" then meta.Count or 0 else 0) / Keys.FEEDBACK_PAGE) do
		local entries = Store.read(Keys.FEEDBACK_STORE, `Page_{page}`) or {}
		local has = false
		for _, entry in entries do
			has = has or entry.UserId == userId
		end
		if has then
			Store.update(Keys.FEEDBACK_STORE, `Page_{page}`, function(old)
				local kept = {}
				for _, entry in old or {} do
					if entry.UserId == userId then
						removed += 1
					else
						table.insert(kept, entry)
					end
				end
				return kept
			end)
		end
	end
	return removed
end

Players.PlayerRemoving:Connect(function(player)
	sent[player] = nil
end)

return Feedback
