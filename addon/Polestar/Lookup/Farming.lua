-- Curated Forever farming methods. Both Lookup entry points use these item IDs
-- and the same route records. Map points use the Era frame of each UI map.
local _, ns = ...
local L = ns.L
local Farming = {}
ns.Farming = Farming

-- Keep the routes usable with the optional guide pack disabled. These
-- frames are the corresponding rows of forever-db/data/ui_map.jsonl.
ns.RegisterMapFrames({ era = {
	[1417] = { c = 0, left = -866.667, right = -4466.667, top = -133.333, bottom = -2533.333 },
	[1432] = { c = 0, left = -1993.75, right = -4752.083, top = -4487.5, bottom = -6327.083 },
	[1437] = { c = 0, left = -389.583, right = -4525, top = -2147.917, bottom = -4904.167 },
	[1446] = { c = 1, left = -218.75, right = -7118.75, top = -5875, bottom = -10475 },
} })

local routes = {
	-- Dwarf 01-dun-morogh, "Linen for John Turner". Both points and drops
	-- are also backed by the Forever DB (Stonesplinter Troggs/Scouts).
	[2589] = {
		map = 1432, zone = "Loch Modan", camp = L["Stonesplinter Valley"],
		mobs = L["Stonesplinter Troggs and Scouts"], levels = "11–12",
		warning = L["Stay north of Headsplitter's patrol."],
		points = { {29.57, 72.89}, {32.37, 72.36} },
	},
	-- Alliance 06-wetlands, "Mosshide gnolls". Forever DB drops 1010/1011.
	[2592] = {
		map = 1437, zone = "Wetlands", camp = L["Mosshide camps"],
		mobs = L["Mosshide Fenrunners and Trappers"], levels = "22–24",
		points = { {45.34, 32.49}, {43.56, 34.58} },
	},
	-- Alliance 05-arathi-highlands, "Northfold Manor". Outdoor spawn
	-- coordinates for 2586/2589 projected with Forever DB ui_map 1417.
	[4306] = {
		map = 1417, zone = "Arathi Highlands", camp = L["Northfold Manor"],
		mobs = L["Syndicate Highwaymen and Mercenaries"], levels = "30–32",
		warning = L["Highwaymen can be stealthed."],
		points = { {31.77, 32.99}, {34.69, 29.88}, {32.47, 26.76}, {30.37, 28.86} },
	},
	-- Alliance 40-50/07-un-goro-crater, "Dunemaul Compound". Use the
	-- outdoor groups north of the cave, from Forever DB ui_map 1446.
	[4338] = {
		map = 1446, zone = "Tanaris", camp = L["Dunemaul Compound"],
		mobs = L["Dunemaul Enforcers and Brutes"], levels = "45–48",
		warning = L["Stay outside Gor'marok's cave."],
		points = { {37.94, 59.18}, {40.21, 58.02}, {42.55, 55.91}, {38.36, 54.49} },
	},
}

local cloth = {
	{2589, "Linen Cloth"}, {2592, "Wool Cloth"}, {4306, "Silk Cloth"},
	{4338, "Mageweave Cloth"}, {14047, "Runecloth"}, {14256, "Felcloth"},
}

local clothNames = {}
for _, entry in ipairs(cloth) do clothNames[entry[1]] = entry[2] end

local enchanting = {
	{ label = L["Dusts"], ids = {10940, 11083, 11137, 11176, 16204} },
	{ label = L["Essences"], ids = {10938, 10939, 10998, 11082, 11134, 11135, 11174, 11175, 16202, 16203} },
	{ label = L["Shards"], ids = {10978, 11084, 11138, 11139, 11177, 11178, 14343, 14344, 22448} },
}
local equipment = {}
for group, section in ipairs(enchanting) do
	for _, id in ipairs(section.ids) do equipment[id] = group end
end

-- Reagents from the profession guide and item levels from the Forever client
-- (tools/lib/professions/tailoring-item-levels.json). Convert bolts to cloth
-- so the Farm this action leads to the ingredient the player can gather.
local recipes = {
	{ item = 7058, name = "Crimson Silk Vest", level = 37, cloth = 4306,
		reagents = L["16 Silk Cloth, 2 Fine Thread, 2 Red Dye"] },
	{ item = 9999, name = "Black Mageweave Leggings", level = 41, cloth = 4338,
		reagents = L["10 Mageweave Cloth, 3 Silken Thread"] },
}

function Farming.Enabled()
	return ns.Get("lookup.enabled") and ns.Get("lookup.farming") and true or false
end

ns.On("SETTING_CHANGED", function(path)
	if path == "" or path == "lookup" or path == "lookup.enabled" or path == "lookup.farming" then
		if not Farming.Enabled() then ns.Nav.StopFarm() end
	end
end)

local function itemName(id, fallback)
	return ns.Compat.GetItemName(id) or fallback
end

function Farming.Browse(kind)
	local groups = {}
	if kind == "tailoring" then
		local items = {}
		for _, mat in ipairs(cloth) do
			items[#items + 1] = { kind = "item", id = mat[1], title = itemName(mat[1], mat[2]) }
		end
		groups[1] = { label = L["Cloth"], items = items }
	elseif kind == "enchanting" then
		for i, section in ipairs(enchanting) do
			local items = {}
			for _, id in ipairs(section.ids) do
				items[#items + 1] = { kind = "item", id = id, title = itemName(id, ns.QoL.DISENCHANT_NAMES[id]) }
			end
			groups[i] = { label = section.label, items = items }
		end
	end
	return groups
end

function Farming.HasMethods(id)
	return Farming.Enabled() and (routes[id] ~= nil or equipment[id] ~= nil)
end

local function routeSource(item, route)
	local zone = ns.Compat.GetMapName(route.map) or route.zone
	return {
		type = "farm", farm = route, farmItem = item, map = route.map, zone = zone,
		label = route.camp .. " · " .. zone, detail = route.mobs,
		facts = string.format(L["Levels %s · Non-elite mobs"], route.levels), warning = route.warning,
	}
end

-- Display the best general equipment type from the existing Forever bands.
-- Inferred pre-21 shard bands are omitted. Recipes use the exact loot table.
function Farming.Sources(id)
	if not Farming.HasMethods(id) then return nil end
	local route = routes[id]
	if route then return { routeSource(id, route) } end
	local group = equipment[id]
	if not group then return nil end
	local out = {}
	for _, recipe in ipairs(recipes) do
		for _, loot in ipairs(ns.QoL.DisenchantLoot(4, 2, recipe.level) or {}) do
			if loot[1] == id then
				local route = routes[recipe.cloth]
				local row = routeSource(recipe.cloth, route)
				row.label = string.format(L["Craft and disenchant %s"], itemName(recipe.item, recipe.name))
				row.detail = recipe.reagents
				row.facts = string.format(L["%d%% chance · %s · Mob levels %s"], loot[2], row.zone, route.levels)
				row.tip = route.camp .. " · " .. route.mobs
				row.actionTip = string.format(L["Farm %s for this recipe."], itemName(recipe.cloth, clothNames[recipe.cloth]))
				out[#out + 1] = row
			end
		end
	end
	local class, quality = group == 2 and 2 or 4, group == 3 and 3 or 2
	local bands = {}
	for _, band in ipairs(ns.QoL.DISENCHANT_BANDS) do
		if band[1] == class and band[2] == quality and not (quality == 3 and band[4] < 21) then
			for _, loot in ipairs(band[5]) do
				if loot[1] == id then
					local last = bands[#bands]
					if last and last[2] + 1 == band[3] then last[2] = band[4]
					else bands[#bands + 1] = { band[3], band[4] } end
				end
			end
		end
	end
	local gear = quality == 3 and L["Rare armour or weapons"] or (class == 2 and L["Uncommon weapons"] or L["Uncommon armour"])
	for _, band in ipairs(bands) do
		out[#out + 1] = {
			type = "craft", label = L["Disenchant"],
			detail = string.format(L["%s · item level %d–%d"], gear, band[1], band[2]),
		}
	end
	return out
end

function Farming.Start(row)
	local route = row and row.farm
	if not (route and Farming.Enabled()) then return false end
	return ns.Nav.StartFarm(route, itemName(row.farmItem, clothNames[row.farmItem]), "e")
end
