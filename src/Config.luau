-- This game's settings: the only file of the package to change.
return {
	-- Where the stats go, and this game's connection code (from the dashboard; it only lets this game send its own
	-- stats). With no code the stats are still kept in the game, and sent once there is one.
	url = "https://stats.pokepon.org/v1/ingest",
	code = "",

	-- What players go through, step by step. Say when someone reaches a step with
	-- GameStats.step(player, "Tutorial", "Finished").
	-- Kind "Once": each player counts once per step, ever (a tutorial, first upgrade, first rebirth).
	-- Kind "Repeat": each player counts once a day per step (opening the shop, starting a round).
	-- The first Once funnel is the one the session log follows, so put the first minutes of the game there.
	-- Coming back and first purchases have their own funnels already.
	funnels = {
		-- {
		-- 	Id = "Tutorial",
		-- 	Title = "Tutorial",
		-- 	Kind = "Once",
		-- 	Description = "A new player's first minutes.",
		-- 	Steps = { "Joined", "FirstClick", "Finished" },
		-- },
	},

	-- The feedback button: "Left" or "Right" for the edge of the screen it sits on, or false for none (the game has its
	-- own button or window: see README, "Feedback").
	feedbackButton = "Left",

	-- User ids to leave out of the stats (the developers, testers)
	ignore = {},
}
