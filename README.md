# Game Stats for Roblox

Records your game's stats and your players' feedback, and shows them on a Game Stats dashboard. Only the stats: there's no admin panel in here, and it doesn't change how your game plays.

## Add it to your game

1. Sign in with Roblox on the dashboard, choose "Add a game", and pick your game.
2. Press "Get the message" and send it to your AI (Claude Code, Codex, Cursor or another that can work on your game's files).
3. It asks which game to use and sets everything up. You publish.

The message has a setup code in it, so only send it to your own AI. The steps the AI follows are in [AGENTS.md](AGENTS.md). You can do them by hand too.

## What you get

- Players online, on every server, with who's tabbed out or AFK
- Players and new players, sessions, playtime, and how many come back after 1 to 30 days
- Funnels: how far new players get, and where they stop
- Robux: what sells, first purchases, and which prompts lead to a purchase
- Feedback: a small window in the game, on a button of its own or one of yours
- The last 300 sessions, step by step

## Good to know

- **What it saves.** The stats are kept in your game's own DataStores (`GameStats_v1`, `GameStatsPlayers_v1`, `GameStatsFeedback_v1`). Your players' saves aren't touched.
- **What it sends.** The numbers above, and for players in the game: username, user id, device, country, playtime and Robux spent in your game. Feedback is sent with the player's name, after Roblox's text filter. It goes to the dashboard in your Config and nowhere else.
- **If the dashboard is off,** the game isn't affected. It sends what's missing when the dashboard is back.
- **In Studio** nothing is recorded. It only tests the connection.
- **The connection code** in Config can only send stats for your game. It can't read anything or change your game. If it gets out, press "Disconnect" at the game on the dashboard, and set it up again.
- **Deleting a player's data** ("right to be forgotten"): `GameStats.forget(userId)`.
