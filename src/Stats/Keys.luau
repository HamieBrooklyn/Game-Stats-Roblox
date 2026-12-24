-- What the stats are kept under and how they're counted. The dashboard reads these names (both sides change together).
--
-- Every server adds up what happens and merges it every FLUSH_INTERVAL into one bucket per UTC hour and one per UTC
-- day: { c = counters, m = peaks }. A counter about a thing carries its name after "#" ("robux#VIP"). Players are
-- counted once: the first time they're seen in a day (or hour) says how long it was since they were last seen, which
-- lets any window count everyone once. Retention and Once funnels are counted per first-join day (cohorts).
local Keys = {}

Keys.STORE = "GameStats_v1"
Keys.LIVE_MAP = "GameStatsLive_v1"
Keys.PLAYER_STORE = "GameStatsPlayers_v1"
Keys.FEEDBACK_STORE = "GameStatsFeedback_v1"

Keys.FLUSH_INTERVAL = 60
Keys.LIVE_INTERVAL = 30
Keys.LIVE_EXPIRY = 90
Keys.GAP_DAYS = 30
Keys.GAP_HOURS = 24
Keys.MAX_COHORT_DAY = 30
Keys.MAX_LABEL = 60
Keys.MAX_MARKERS = 200
Keys.MAX_JOURNEYS = 300
Keys.MAX_JOURNEY_STEPS = 30
Keys.FEEDBACK_PAGE = 50

Keys.SESSION_MINUTES = { 1, 5, 10, 20, 30, 60, 120 }
Keys.FIRST_PURCHASE_MINUTES = { 5, 15, 30, 60, 180, 600 }

function Keys.hourOf(time)
	return time // 3600
end

function Keys.dayOf(time)
	return time // 86400
end

function Keys.hourKey(hour, shard)
	return `H{hour}_{shard}`
end

function Keys.dayKey(day, shard)
	return `D{day}_{shard}`
end

function Keys.cohortKey(day)
	return `C{day}`
end

-- The label of the bucket `value` falls in: "<5m", "5-10m", ..., "120+m"
function Keys.bucketLabel(value, edges, unit)
	for index, edge in edges do
		if value < edge then
			return if index == 1 then `<{edge}{unit}` else `{edges[index - 1]}-{edge}{unit}`
		end
	end
	return `{edges[#edges]}+{unit}`
end

-- A name that's safe in a counter's key, and not cut in the middle of a character
function Keys.cleanLabel(value)
	local cleaned = string.gsub(tostring(value), "[|=#%c]", " ")
	if #cleaned > Keys.MAX_LABEL then
		cleaned = string.sub(cleaned, 1, Keys.MAX_LABEL)
		while #cleaned > 0 and not utf8.len(cleaned) do
			cleaned = string.sub(cleaned, 1, -2)
		end
	end
	return cleaned
end

-- "FirstUpgrade" -> "First upgrade", "Level10" -> "Level 10"
function Keys.labelOf(id)
	local spaced = string.gsub(id, "(%l)(%u)", "%1 %2")
	spaced = string.gsub(spaced, "(%a)(%d)", "%1 %2")
	spaced = string.gsub(spaced, "(%d)(%a)", "%1 %2")
	spaced = string.gsub(spaced, "_", " ")
	return string.sub(spaced, 1, 1) .. string.lower(string.sub(spaced, 2))
end

return Keys
