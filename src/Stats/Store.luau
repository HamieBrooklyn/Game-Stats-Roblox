-- The game's stats DataStore. Merging adds a server's counters onto what's saved, so every server can write the same
-- bucket.
local DataStoreService = game:GetService("DataStoreService")

local Store = {}

local ATTEMPTS = 3
local BUDGET_WAIT = 20

local stores = {}

function Store.get(name)
	if not stores[name] then
		stores[name] = DataStoreService:GetDataStore(name)
	end
	return stores[name]
end

function Store.budget(requestType)
	return DataStoreService:GetRequestBudgetForRequestType(requestType)
end

-- Runs a DataStore call, waiting for the server's budget and trying again a couple of times; errors on the last failure
local function retry(requestType, callback)
	local lastError = nil
	for attempt = 1, ATTEMPTS do
		local waited = 0
		while Store.budget(requestType) < 1 and waited < BUDGET_WAIT do
			waited += task.wait(0.5)
		end
		local ok, result = pcall(callback)
		if ok then
			return result
		end
		lastError = result
		if attempt < ATTEMPTS then
			task.wait(attempt)
		end
	end
	error(lastError, 0)
end

function Store.read(name, key)
	return retry(Enum.DataStoreRequestType.GetAsync, function()
		return (Store.get(name):GetAsync(key))
	end)
end

-- Changes the value at `key` with `transform` (given what's saved or nil; returning nil changes nothing)
function Store.update(name, key, transform, userIds)
	return retry(Enum.DataStoreRequestType.UpdateAsync, function()
		return (Store.get(name):UpdateAsync(key, function(old)
			return transform(old), userIds
		end))
	end)
end

function Store.remove(name, key)
	retry(Enum.DataStoreRequestType.SetIncrementAsync, function()
		Store.get(name):RemoveAsync(key)
	end)
end

function Store.empty()
	return { c = {}, m = {} }
end

-- Adds a bucket's counters onto `into`, and keeps the higher peaks
function Store.addInto(into, bucket)
	into.c = into.c or {}
	into.m = into.m or {}
	for name, amount in bucket.c or {} do
		into.c[name] = (into.c[name] or 0) + amount
	end
	for name, value in bucket.m or {} do
		into.m[name] = math.max(into.m[name] or value, value)
	end
	return into
end

return Store
