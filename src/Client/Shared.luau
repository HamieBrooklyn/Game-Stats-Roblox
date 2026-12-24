-- What the server and the clients agree on
return {
	AFK_AFTER = 120, -- seconds without input, like Roblox's own Player.Idled
	PRESENCE_GAP = 2, -- seconds between a client's presence reports
	PLATFORMS = { "PC", "Mobile", "Tablet", "Console", "VR" },
	SENTIMENTS = { "Positive", "Neutral", "Negative" },
	MIN_FEEDBACK = 3,
	MAX_FEEDBACK = 500,
}
