-- Purchases. Game passes and purchase prompts are noticed by themselves. Developer products come through
-- GameStats.receipt, which the game calls where it grants them: Roblox gives receipts to the game's own ProcessReceipt.
local MarketplaceService = game:GetService("MarketplaceService")

local Keys = require(script.Parent.Keys)

local Money = {}

local SOURCE_FOR = 180 -- seconds a source given with promptFrom counts for
local OWNS_AFTER = { 0, 5, 20 } -- seconds between asking whether a pass was bought: Roblox can answer from before

local infos = {} -- "<type>:<id>" -> { Name, Price }
local receipts = {} -- purchase ids counted by this server
local hooks = nil -- { record, session, reach, now }

local function infoOf(id, infoType)
	local key = `{infoType.Name}:{id}`
	if not infos[key] then
		local ok, info = pcall(MarketplaceService.GetProductInfo, MarketplaceService, id, infoType)
		if not ok or type(info) ~= "table" then
			return { Name = `{infoType.Name} {id}`, Price = 0 } -- asked again next time
		end
		infos[key] = { Name = Keys.cleanLabel(info.Name or id), Price = tonumber(info.PriceInRobux) or 0 }
	end
	return infos[key]
end

local function sourceOf(session)
	local source = session.PromptSource
	return if source and hooks.now() - source.At <= SOURCE_FOR then source.Name else nil
end

-- The player saw a purchase prompt (told when it closes, bought or not)
local function onPrompt(player, item)
	local session = hooks.session(player)
	if not session then
		return
	end
	hooks.record(player, `prompt#{item}`)
	local source = sourceOf(session)
	if source then
		hooks.record(player, `prompt_src#{source}`)
	end
	hooks.reach(player, "Spending", "PurchasePrompted")
end

local function onPurchase(player, item, robux, gifted)
	local session = hooks.session(player)
	if not session then
		return
	end
	local block, now = session.Block, hooks.now()
	hooks.record(player, "purchases")
	hooks.record(player, `purchases#{item}`)
	hooks.record(player, "robux", robux)
	hooks.record(player, `robux#{item}`, robux)
	local source = sourceOf(session)
	if source then
		hooks.record(player, `purchase_src#{source}`)
	end
	if gifted then
		hooks.record(player, `gift#{item}`)
	end
	local today = Keys.dayOf(now)
	if block.LastPayDay ~= today then
		block.LastPayDay = today
		hooks.record(player, "payers")
	end
	block.Purchases += 1
	block.Spent += robux
	session.Robux += robux
	hooks.reach(player, "Spending", `Purchased{block.Purchases}`)
	if block.Purchases == 1 then
		block.FirstPurchaseAt = now
		local minutes = (block.Playtime + now - session.LastTick) / 60
		hooks.record(player, "first_purchase")
		hooks.record(player, `first_purchase_min#{Keys.bucketLabel(minutes, Keys.FIRST_PURCHASE_MINUTES, "m")}`)
	end
end

-- What a prompt that's about to open belongs to ("Shop", "Rebirth offer"), for "where purchases come from"
function Money.promptFrom(player, source)
	local session = hooks.session(player)
	if session then
		session.PromptSource = { Name = Keys.cleanLabel(source), At = hooks.now() }
	end
end

-- A developer product was granted. Yields while its name is looked up.
function Money.receipt(player, info, gifted)
	local id = tostring(info.PurchaseId)
	if receipts[id] then
		return -- Roblox asks again until the game says it's granted
	end
	receipts[id] = true
	onPurchase(player, infoOf(info.ProductId, Enum.InfoType.Product).Name, tonumber(info.CurrencySpent) or 0, gifted)
end

function Money.start(given)
	hooks = given
	local counted = {} -- player -> { [game pass id] = true }
	MarketplaceService.PromptGamePassPurchaseFinished:Connect(function(player, gamePassId, bought)
		if not hooks.session(player) then
			return
		end
		local info = infoOf(gamePassId, Enum.InfoType.GamePass)
		onPrompt(player, info.Name)
		if not bought or (counted[player] and counted[player][gamePassId]) then
			return
		end
		-- A client can pretend it bought a pass, so Roblox is asked
		local owned = false
		for _, delay in OWNS_AFTER do
			task.wait(delay)
			local ok, owns = pcall(MarketplaceService.UserOwnsGamePassAsync, MarketplaceService, player.UserId, gamePassId)
			owned = ok and owns
			if owned or not hooks.session(player) then
				break
			end
		end
		if not owned then
			return
		end
		counted[player] = counted[player] or {}
		if not counted[player][gamePassId] then
			counted[player][gamePassId] = true
			onPurchase(player, info.Name, info.Price, false)
		end
	end)
	MarketplaceService.PromptProductPurchaseFinished:Connect(function(userId, productId)
		local player = game:GetService("Players"):GetPlayerByUserId(userId)
		if player and hooks.session(player) then
			onPrompt(player, infoOf(productId, Enum.InfoType.Product).Name)
		end
	end)
	game:GetService("Players").PlayerRemoving:Connect(function(player)
		counted[player] = nil
	end)
end

return Money
