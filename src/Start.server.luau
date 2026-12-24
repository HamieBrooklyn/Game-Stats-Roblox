-- Game Stats: starts the stats with Config, the only file to change. Everything else is the package.
local package = script.Parent
require(package.Stats).start(require(package.Config))
