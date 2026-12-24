-- A small stand-in for Roblox: enough of its services to run the package's real code under Lune, on a clock that jumps
-- ahead instead of waiting. Several servers can share one "cloud" (DataStores and MemoryStore), like a real game.
local fs = require("@lune/fs")
local luau = require("@lune/luau")
local serde = require("@lune/serde")
local task = require("@lune/task")

local Roblox = {}

local realTypeof = typeof

-- What a DataStore does to a value: a copy, and an error for what it can't keep
local function copy(value, where)
	local kind = type(value)
	if kind == "table" then
		local copied, numbers, texts = {}, 0, 0
		for key, item in value do
			if type(key) == "number" then
				numbers += 1
			else
				assert(type(key) == "string", `a {type(key)} as a key in {where}`)
				texts += 1
			end
			copied[key] = copy(item, `{where}.{key}`)
		end
		assert(numbers == 0 or texts == 0, `list and dictionary mixed in {where}`)
		assert(numbers == #value, `a list with holes in {where}`)
		return copied
	end
	assert(kind == "string" or kind == "number" or kind == "boolean" or kind == "nil", `a {kind} can't be saved in {where}`)
	assert(value == value, `not a number in {where}`)
	return value
end

local function newSignal(world)
	local handlers = {}
	return {
		Connect = function(_, handler)
			table.insert(handlers, handler)
		end,
		Fire = function(_, ...)
			for _, handler in handlers do
				world.spawn(handler, ...)
			end
		end,
	}
end

-- Instances: children by name, Clone, attributes
local Instances = {}
Instances.methods = {
	GetChildren = function(self)
		return table.clone(self._children)
	end,
	FindFirstChild = function(self, name)
		for _, child in self._children do
			if child.Name == name then
				return child
			end
		end
		return nil
	end,
	SetAttribute = function(self, name, value)
		self._attributes[name] = value
	end,
	GetAttribute = function(self, name)
		return self._attributes[name]
	end,
	Clone = function(self)
		local made = Instances.new(self._world, self.ClassName, self.Name)
		made._source = self._source
		made._attributes = table.clone(self._attributes)
		for _, child in self._children do
			child:Clone().Parent = made
		end
		return made
	end,
}
function Instances.new(world, className, name)
	local data = { ClassName = className, Name = name or className, _children = {}, _attributes = {}, _world = world }
	if className == "RemoteEvent" then
		data.OnServerEvent = newSignal(world)
	end
	local proxy = {}
	return setmetatable(proxy, {
		__index = function(_, key)
			if data[key] ~= nil then
				return data[key]
			end
			local method = Instances.methods[key]
			if method then
				return method
			end
			if key == "Parent" or key == "_source" or key == "OnServerInvoke" then
				return nil
			end
			local child = Instances.methods.FindFirstChild(proxy, key)
			return child or error(`{key} is not a member of {data.Name}`)
		end,
		__newindex = function(_, key, value)
			if key == "Parent" then
				if data.Parent then
					table.remove(data.Parent._children, table.find(data.Parent._children, proxy))
				end
				if value then
					table.insert(value._children, proxy)
				end
			end
			data[key] = value
		end,
	})
end

-- One script file or folder of the package, as Rojo would build it
local function buildFrom(world, path, name)
	local made
	if fs.isDir(path) then
		local isModule = fs.isFile(`{path}/init.luau`)
		made = Instances.new(world, if isModule then "ModuleScript" else "Folder", name)
		if isModule then
			made._source = `{path}/init.luau`
		end
		for _, entry in fs.readDir(path) do
			local child = string.match(entry, "^(.-)%.server%.luau$") or string.match(entry, "^(.-)%.luau$")
			if fs.isDir(`{path}/{entry}`) then
				child = entry
			end
			if child and child ~= "init" then
				buildFrom(world, `{path}/{entry}`, child).Parent = made
			end
		end
	else
		made = Instances.new(world, "ModuleScript", name)
		made._source = path
	end
	return made
end

local Enums = setmetatable({}, {
	__index = function(enums, enumName)
		local items = setmetatable({}, {
			__index = function(items, name)
				local item = setmetatable({ Name = name, _enum = true }, { __tostring = function() return `Enum.{enumName}.{name}` end })
				rawset(items, name, item)
				return item
			end,
		})
		rawset(enums, enumName, items)
		return items
	end,
})

-- A world: the clock, the threads waiting on it, and the cloud all its servers share
function Roblox.world(startAt)
	local world = { now = startAt, stores = {}, maps = {}, errors = {}, said = {}, http = nil, products = {}, passes = {}, owned = {} }
	local began = startAt
	local queue = {}
	local order = 0

	local function schedule(at, thread, ...)
		order += 1
		table.insert(queue, { at = at, order = order, thread = thread, values = table.pack(...) })
	end
	-- (Lune's own coroutine.resume waits for its scheduler; task.spawn runs the thread at once)
	local function resume(thread, ...)
		task.spawn(thread, ...)
	end
	function world.spawn(what, ...)
		local thread = coroutine.create(function(...)
			local ok, err = xpcall(what, function(err)
				return `{err}\n{debug.traceback()}`
			end, ...)
			if not ok then
				table.insert(world.errors, err)
			end
		end)
		resume(thread, ...)
		return thread
	end
	function world.wait(seconds)
		local from = world.now
		schedule(world.now + math.max(seconds or 0, 1 / 60), coroutine.running())
		coroutine.yield()
		return world.now - from
	end
	-- Requests are made by the main thread (Lune's own network needs it)
	local requests = {}
	function world.request(options)
		table.insert(requests, { options = options, thread = coroutine.running() })
		return coroutine.yield()
	end
	local function answerRequests()
		while #requests > 0 do
			local request = table.remove(requests, 1)
			resume(request.thread, world.http(request.options))
		end
	end
	-- Lets `seconds` go by
	function world.run(seconds)
		local untilTime = world.now + seconds
		answerRequests()
		while true do
			local first = nil
			for index, entry in queue do
				if entry.at <= untilTime and (not first or entry.at < queue[first].at or (entry.at == queue[first].at and entry.order < queue[first].order)) then
					first = index
				end
			end
			if not first then
				break
			end
			local entry = table.remove(queue, first)
			world.now = math.max(world.now, entry.at)
			resume(entry.thread, table.unpack(entry.values, 1, entry.values.n))
			answerRequests()
		end
		world.now = untilTime
		if #world.errors > 0 then
			error(table.concat(world.errors, "\n"), 0)
		end
	end
	function world.clock()
		return world.now - began + 1000
	end
	-- Saved values, for looking at from a test
	function world.saved(store, key)
		return world.stores[store] and world.stores[store][key]
	end
	return world
end

-- Starts one server of the game in `world`. options: job, universe, version, studio, config
function Roblox.server(world, options)
	local server = { job = options.job, budget = 100, storeFails = false, reads = 0, players = {}, closers = {}, purchases = {}, warnings = {} }
	local universe, placeVersion = options.universe or 500, options.version or 1

	local function storeCall()
		assert(not server.storeFails, "DataStore is down")
	end
	local dataStores = {
		GetDataStore = function(_, name)
			assert(#name <= 50)
			world.stores[name] = world.stores[name] or {}
			local values = world.stores[name]
			return {
				GetAsync = function(_, key)
					storeCall()
					server.reads += 1
					world.wait(0.05)
					return copy(values[key], key)
				end,
				UpdateAsync = function(_, key, transform)
					storeCall()
					world.wait(0.05)
					local new = transform(copy(values[key], key))
					if new == nil then
						return nil
					end
					values[key] = copy(new, key)
					return copy(new, key)
				end,
				RemoveAsync = function(_, key)
					storeCall()
					values[key] = nil
				end,
			}
		end,
		GetRequestBudgetForRequestType = function()
			return server.budget
		end,
	}
	local memory = {
		GetSortedMap = function(_, name)
			world.maps[name] = world.maps[name] or {}
			local values = world.maps[name]
			local function alive(key)
				local entry = values[key]
				if entry and entry.untilTime <= world.now then
					values[key] = nil
				end
				return values[key]
			end
			local function set(key, value, seconds)
				assert(#serde.encode("json", value) <= 32768, "too large for MemoryStore")
				values[key] = { value = copy(value, key), untilTime = world.now + seconds }
			end
			return {
				SetAsync = function(_, key, value, seconds)
					set(key, value, seconds)
				end,
				UpdateAsync = function(_, key, transform, seconds)
					local entry = alive(key)
					local new = transform(if entry then copy(entry.value, key) else nil)
					if new == nil then
						return nil
					end
					set(key, new, seconds)
					return new
				end,
				RemoveAsync = function(_, key)
					values[key] = nil
				end,
				GetRangeAsync = function(_, _, count, from, to)
					assert(count <= 200)
					local keys = {}
					for key in table.clone(values) do
						if alive(key) and key > from and key < to then
							table.insert(keys, key)
						end
					end
					table.sort(keys)
					local list = {}
					for _, key in keys do
						table.insert(list, { key = key, value = copy(values[key].value, key) })
					end
					return list
				end,
			}
		end,
	}
	local http = {
		JSONEncode = function(_, value)
			return (string.gsub(serde.encode("json", copy(value, "a request")), "([:%[,]){}", "%1[]")) -- (an empty table is a list to Roblox)
		end,
		JSONDecode = function(_, text)
			return serde.decode("json", text)
		end,
		GenerateGUID = function()
			return "GUID"
		end,
		RequestAsync = function(_, request)
			local answer = world.request(request)
			if answer.fails then
				error(answer.fails, 0)
			end
			return answer
		end,
	}
	local players = { PlayerAdded = newSignal(world), PlayerRemoving = newSignal(world) }
	function players.GetPlayers()
		return table.clone(server.players)
	end
	function players.GetPlayerByUserId(_, userId)
		for _, player in server.players do
			if player.UserId == userId then
				return player
			end
		end
		return nil
	end
	local market = { PromptGamePassPurchaseFinished = newSignal(world), PromptProductPurchaseFinished = newSignal(world) }
	function market.GetProductInfo(_, id, infoType)
		world.wait(0.1)
		return (if infoType.Name == "GamePass" then world.passes else world.products)[id] or error("no such product", 0)
	end
	function market.UserOwnsGamePassAsync(_, userId, id)
		world.wait(0.1)
		return world.owned[`{userId}:{id}`] == true
	end
	local services = {
		DataStoreService = dataStores,
		MemoryStoreService = memory,
		HttpService = http,
		Players = players,
		MarketplaceService = market,
		ReplicatedStorage = Instances.new(world, "ReplicatedStorage"),
		RunService = { IsStudio = function() return options.studio == true end },
		AnalyticsService = {
			GetPlayerSegmentsAsync = function(_, player)
				world.wait(0.2)
				return { UserAcquisitionSource = Enums.UserAcquisitionSource[player._source] }
			end,
		},
		LocalizationService = {
			GetCountryRegionForPlayerAsync = function(_, player)
				return player._country
			end,
		},
		TextService = {
			FilterStringAsync = function(_, text)
				world.wait(0.1)
				return {
					GetNonChatStringForBroadcastAsync = function()
						return (string.gsub(text, "badword", "#######"))
					end,
				}
			end,
		},
	}

	local loaded = {}
	local environment
	local function requireModule(module)
		local source = assert(module._source, `{module.Name} isn't a module`)
		if loaded[module] == nil then
			local values = {}
			for key, value in environment do
				values[key] = value
			end
			values.script = module
			local chunk = luau.load(fs.readFile(source), { debugName = source, environment = values, injectGlobals = true })
			loaded[module] = chunk()
		end
		return loaded[module]
	end
	local function say(...)
		local words = {}
		for _, word in { ... } do
			table.insert(words, tostring(word))
		end
		return table.concat(words, " ")
	end
	environment = {
		game = {
			JobId = options.job,
			GameId = universe,
			PlaceId = universe + 1,
			PlaceVersion = placeVersion,
			PrivateServerId = "",
			GetService = function(_, name)
				return services[name] or error(`no {name} here`)
			end,
			BindToClose = function(_, closer)
				table.insert(server.closers, closer)
			end,
		},
		workspace = { GetRealPhysicsFPS = function() return 59.8 end },
		Enum = Enums,
		Instance = { new = function(className) return Instances.new(world, className) end },
		require = requireModule,
		task = { spawn = world.spawn, wait = world.wait, delay = function(seconds, call) world.spawn(function() world.wait(seconds) call() end) end },
		os = { time = function() return math.floor(world.now) end, clock = world.clock },
		typeof = function(value)
			return if type(value) == "table" and rawget(value, "_enum") then "EnumItem" else realTypeof(value)
		end,
		warn = function(...)
			table.insert(server.warnings, say(...))
		end,
		print = function(...)
			table.insert(world.said, say(...))
		end,
	}

	local package = buildFrom(world, "src", "GameStats")
	server.stats = requireModule(package.Stats)
	requireModule(package.Client.Shared) -- (now: Lune can't load a file inside another thread)
	server.storage = services.ReplicatedStorage

	-- A player joins and their client says which device it is
	function server.join(userId, name, more)
		local given = more or {}
		local player = {
			UserId = userId,
			Name = name,
			DisplayName = given.display or name,
			Parent = players,
			_source = given.source or "HomeRecommendation",
			_country = given.country or "SE",
		}
		table.insert(server.players, player)
		players.PlayerAdded:Fire(player)
		local folder = services.ReplicatedStorage:FindFirstChild("GameStatsClient")
		if folder and given.platform ~= false then
			folder.Report.OnServerEvent:Fire(player, "Device", given.platform or "PC")
		end
		return player
	end
	function server.leave(player)
		table.remove(server.players, table.find(server.players, player))
		player.Parent = nil
		players.PlayerRemoving:Fire(player)
	end
	function server.report(player, ...)
		services.ReplicatedStorage.GameStatsClient.Report.OnServerEvent:Fire(player, ...)
	end
	function server.passPrompt(player, passId, bought)
		market.PromptGamePassPurchaseFinished:Fire(player, passId, bought)
	end
	function server.productPrompt(player, productId, bought)
		market.PromptProductPurchaseFinished:Fire(player.UserId, productId, bought)
	end
	function server.start(config)
		world.spawn(server.stats.start, config)
	end
	function server.close()
		for _, closer in server.closers do
			world.spawn(closer)
		end
	end
	return server
end

return Roblox
