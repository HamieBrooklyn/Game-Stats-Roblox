# Adding Game Stats to a Roblox game

You're an AI that was sent here to add this package to someone's Roblox game. Do the whole setup below, in order. Only stop for what you can't do yourself, and then say exactly what to click. The person may not be a programmer: keep your questions few and plain.

The package records the game's stats (players, sessions, retention, funnels, purchases) and player feedback, and sends them to a dashboard. It is **only** that. Don't add an admin panel, don't change how the game plays, and don't refactor their code along the way.

What you need from the message that sent you here:
- the dashboard's address, for example `https://stats.pokepon.org` (called `$DASHBOARD` below)
- a **setup code** starting with `gss_`. It works for two days. Never write it into a file or a commit.

If there is no setup code, ask for it: they get it on the dashboard, under "Add a game", "Get the message".

## 1. Ask which game

Get the games they've added on the dashboard:

```sh
curl -s "$DASHBOARD/v1/ai/games" -H "Authorization: Bearer gss_THEIR_CODE"
```

Ask which of them to add this to, also if there's only one, and where that game's code is if you can't tell (a folder on this computer, or a place open in Roblox Studio). If the game they want isn't in the list, they add it on the dashboard first. For several games, do steps 2 to 8 for one game at a time.

An answer of 401 means the setup code is over: they copy a new message from the dashboard.

## 2. Get the game's connection code

```sh
curl -s -X POST "$DASHBOARD/v1/ai/connect" -H "Authorization: Bearer gss_THEIR_CODE" \
  -H "Content-Type: application/json" -d '{"game":"ID_FROM_STEP_1"}'
```

It answers `{ game, name, universeId, url, code }`. `url` and `code` go into the game's Config in step 4. The connection code (`gsc_`) only lets this one game send its own stats. Do this once per setup: only a game's newest three codes work.

## 3. Put the package in the game

It has to end up as one folder called `GameStats` in `ServerScriptService`, with everything from this repo's `src` in it:

```
ServerScriptService
  GameStats            (Folder)
    Config             (ModuleScript)  the only file to change
    Start              (Script)
    Stats              (ModuleScript, with its own modules inside)
    Client             (Folder)
```

- **The game is a Rojo project** (it has a `default.project.json`): copy this repo's `src` folder into their project as `GameStats`, where their server scripts are. If that place isn't already part of what's mapped to `ServerScriptService`, add it to the project file: `"GameStats": { "$path": "path/to/GameStats" }` under `ServerScriptService`. Keep the `init.luau` and `.meta.json` files as they are. Check it with `rojo build` if they have Rojo.
- **The game only lives in Roblox Studio**: have them right-click `ServerScriptService`, choose "Insert from File" (or "Insert", then "Import Roblox Model"), and pick `GameStats.rbxm` from this repo. Give them the file's full path. If you're connected to Studio (an MCP server), check that it arrived and edit the scripts there; otherwise give them the full new text of `Config` to paste.

If there's a `GameStats` already, this is an update: replace everything except `Config`.

## 4. Fill in Config

- `url` and `code`: from step 2.
- `funnels`: read the game's code first, then write 1 to 4 funnels that fit it. This is what makes the stats useful, so do it properly:
  - The first one is `Kind = "Once"` and follows a new player's first minutes: 4 to 8 steps in the order they happen, from having joined to the first moment the game has hooked them (first click, first upgrade, first zone, first rebirth).
  - Then, if the game has them: a longer `Once` funnel for progress (zones, levels, rebirths), and a `Repeat` one for things done every day (opened the shop, started a round).
  - Ids are short, without spaces or `| = # :`, and stay the same later: a renamed step starts from zero.
  - Don't make funnels for coming back or for first purchases. Those are built in.
- `feedbackButton`: see step 6.
- `ignore`: the user ids of the developers, if you know them.

## 5. Say when things happen

From server scripts:

```lua
local GameStats = require(game:GetService("ServerScriptService").GameStats.Stats)

GameStats.step(player, "Tutorial", "FirstClick")
```

- Call `step` for **every** step in Config, at the place on the server where it really happens. Calling it again is harmless: it only counts the first time (`Once`) or once a day (`Repeat`). It never yields or errors, also before the player's stats have loaded.
- If something only happens on the client (a tutorial, opening a window), use a remote the game already has. If there's none, add a small RemoteEvent that only accepts the step names you expect.
- For players who are already past a step when they join (saved progress), call it once their data has loaded.

**Developer products**: in the game's `MarketplaceService.ProcessReceipt`, right before it returns `Enum.ProductPurchaseDecision.PurchaseGranted`:

```lua
GameStats.receipt(receiptInfo)        -- GameStats.receipt(receiptInfo, true) if it was a gift for someone else
```

Never set `ProcessReceipt` yourself: a game can only have one. If the game sells no products, skip this. Game passes and purchase prompts are noticed by themselves.

**Where purchases come from** (optional): right before a prompt opens, on the server: `GameStats.promptFrom(player, "Shop")`.

**Deleting a player's data**: if the game has something for "right to be forgotten" requests, call `GameStats.forget(userId)` there as well.

## 6. Feedback

- **The game has no feedback window**: keep `feedbackButton` on `"Left"` or `"Right"`, whichever side of the screen has room (it's a small button at half height). Look at the game's own interface before you choose.
- **The game has its own button or menu**: set `feedbackButton = false`, and open the package's window from a client script:
  ```lua
  require(game:GetService("ReplicatedStorage"):WaitForChild("GameStatsClient"):WaitForChild("FeedbackWindow")).open()
  ```
- **The game already collects feedback itself**: set `feedbackButton = false`, and pass it on where the server receives it. The text is filtered by Roblox, so hand over what the player wrote:
  ```lua
  local ok, message = GameStats.feedback(player, text, { sentiment = "Positive", tags = { "Bug" } }) -- both optional
  ```
  It yields. When `ok` is false, `message` says what to tell the player.

## 7. Let the game make web requests

The game has to be allowed to: `HttpService.HttpEnabled = true`.
- Rojo: add `"HttpService": { "$properties": { "HttpEnabled": true } }` to the project's tree (or to the one that's there).
- Otherwise: Studio, Game Settings (or Experience Settings), Security, "Allow HTTP Requests", Save.

## 8. Test it

1. The place has to be the published one (the stats go by its universe id), so sync into that, not into a new empty place.
2. Press Play in Studio. The output says one of:
   - `[GameStats] Connected: <game>. Nothing is recorded in Studio...`: it works.
   - `[GameStats] Not connected: ...`: it says what's wrong. Fix that and play again.
   - Any other `[GameStats]` warning names a mistake in Config or a step that isn't in it. There should be none.
3. While playing, do the first steps of the funnel, open the feedback window and send something. (In Studio it's only printed.) Check that there are no new errors and that the game still works as before.
4. Ask the dashboard: the call from step 1 now says `"state": "tested"` for the game.

If you can't press Play yourself, ask them to, and to send you the lines with `[GameStats]`.

## 9. Finish

Tell them, in a few plain sentences:
- what you added: which funnels with which steps, and where feedback is
- that they now **publish** the game to Roblox, and restart the servers that are running ("Restart servers for updates" on the game's page), because stats only come from servers with the new version
- that the numbers show up on the dashboard about a minute after someone plays, and the game's state there changes to live

If they publish while you're still there, check once with the call from step 1 that it says `"state": "live"`.

## If something's wrong

| What you see | What it means |
|---|---|
| `HTTP requests are off in this game` | Step 7, then publish again. |
| `This connection code doesn't work` | The game was disconnected on the dashboard, or newer codes replaced it. Do step 2 again and put the new code in Config. |
| `This connection code is for ... not for universe ...` | The code belongs to another of their games, or this isn't the published place. |
| `this place isn't published to Roblox` | Open the published game in Studio instead of a local file. |
| `step "..." of funnel "..." isn't in Config` | A name in the code and in Config differ. |
| `the dashboard can't be reached` | It runs on somebody's own computer and may be off for a while. Nothing is lost: the game keeps its stats and sends what's missing later. |
