Here to add this to a Roblox game? Follow [AGENTS.md](AGENTS.md) from start to finish.

Working on the package itself:
- `src` becomes the `GameStats` folder in ServerScriptService. `src/Config.luau` is the only file a game changes, so everything a game may want to set belongs there.
- `src/Stats/Keys.luau` and `Connection.luau` are one side of an agreement. The other is the dashboard's `collector/src/pushed.js` and `stats.js`. Change both together, and keep older games working: they don't update by themselves.
- The package must never break a game: nothing it offers may error or yield where AGENTS.md says it doesn't, and it leaves the game room in its DataStore budget.
- Never put a real connection code (`gsc_`) or setup code (`gss_`) in this repo.

Before a commit (tools: `rokit install`):
```sh
selene src
lune run tests/run            # the package on a stand-in for Roblox (tests/roblox.luau)
node tests/dashboard.mjs      # three days of a made-up game against the dashboard's real code (its repo next to this one)
rojo build -o GameStats.rbxm  # the model people insert in Studio: commit it with the change
```
