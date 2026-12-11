-- The finished-quest guide's door. Checking the menu costs only a log read;
-- routing, refresh handlers and guide construction load on first open.
local ADDON, ns = ...
local L, Lookup = ns.L, ns.Lookup
local Handins = {}
ns.Handins = Handins

function Handins.Ready(quest)
	local ids = ns.RoutePlan.Ready(quest)
	table.sort(ids)
	return ids
end

function Handins.NotReady(quest)
	return quest and L["This quest is not ready to hand in."] or L["No quests in your log are ready to hand in."]
end

local build, start
local function load()
	local ok, why = ns.Data.Pack("Polestar_FreeMode")
	if not ok then return nil, why end
	if Handins.BuildGuide == build or Handins.Start == start then return nil, "error" end
	return true
end

build = function(quest, zone, id)
	local ok, why = load()
	if not ok then return nil, why end
	return Handins.BuildGuide(quest, zone, id)
end
Handins.BuildGuide = build

start = function(quest, zone)
	if not zone and #Handins.Ready(quest) == 0 then
		ns.Print(Handins.NotReady(quest))
		return nil, "nothing"
	end
	local ok, why = load()
	if ok then return Handins.Start(quest, zone) end
	if why == "combat" then
		ns.Print(L["Wait until combat ends to load the quest data."])
	else
		ns.Print(L["The hand-in guide could not load. Check that the Polestar_FreeMode addon is installed and enabled."])
	end
	return nil, why
end
Handins.Start = start

function Handins.StartZone()
	local zone = ns.Compat.GetUnitZone("player", true)
	if not zone then
		ns.Print(L["Your current zone could not be determined."])
		return nil, "zone"
	end
	return Handins.Start(nil, zone)
end

-- Older upstream tabs used a numeric quest id. The fork uses numeric map ids
-- for zone routes and quest:<id> for new single-quest routes.
function Handins.Route(id)
	if type(id) == "number" and id > 0 and id % 1 == 0 then
		if ns.Compat.MapName(id) then return nil, id end
		return id
	end
	local quest = type(id) == "string" and tonumber(id:match("^quest:(%d+)$"))
	if quest and quest > 0 then return quest end
end

-- Lookup restores saved tabs before login, so this registration stays in core.
Lookup.RegisterPlanner("carried", function(id)
	local quest, zone = Handins.Route(id)
	if id == "log" or quest or zone then return Handins.BuildGuide(quest, zone, id) end
	return nil, "unknown"
end)
