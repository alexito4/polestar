-- env: world
-- codex: lookup.json
-- The Discovery page's Dungeons tab (Dungeons/Dungeons.lua; UI/Dungeons.lua, UI/DungeonToast.lua): the hub's
-- Dungeons section opened, and a level-up into a dungeon's range. The Dungeons pack's data (built from the
-- client and the Codex, not in this world) is one dungeon's summary and pick-up plan in its place.
local w, UI
local level = 13
return {
	setup = function()
		w, UI = stub.world, Polestar.UI
		w.addMap(1429, { name = "Elwynn Forest", c = 0, left = 1500, right = -1500, top = 500, bottom = -1500 })
		w.moveTo(1429, 45, 50)
		w.setLevel(level)
		local Dg = Polestar.Dungeons
		Dg.List = function()
			return { { key = "rfc", name = "Ragefire Chasm", zoneName = "Orgrimmar", kind = "dungeon", minLevel = 13, maxLevel = 22, quests = { A = 3, H = 3 } } }
		end
		-- Its three quests to take, each with the level the heads-up offers it from (Dungeons.OfferLevel).
		local take = {}
		for i = 1, 3 do take[i] = { quest = { id = 5720 + i, level = 15, minLevel = 13 }, pre = {} } end
		Dg.PickupPlan = function() return { take = take, later = 0, waiting = {} } end
	end,
	probes = {
		-- The hub's Dungeons section, as it opens.
		["dungeons.enabled"] = function()
			local DS = UI.DungeonsSection
			DS.Show(nil)
			DS.Render()
			local _, home = DS.Frames()
			local out = home and home:IsVisible() and home.EmptyTitle:GetText() or false
			if PolestarPicker then PolestarPicker:Hide() end
			return out
		end,
		-- The public dungeon data is not present in this fixture. Give the guide builder one pickup step
		-- and observe whether opening it adds a real tab and makes it visible as the active guide.
		["dungeons.guide"] = {
			probe = function()
				local D, E = Polestar.Dungeons, Polestar.Engine
				local load, get, pickup = D.Load, D.Get, D.PickupGuide
				D.Load = function() return true end
				D.Get = function(key) if key == "rfc" then return D.List()[1] end return get(key) end
				D.PickupGuide = function()
					return { steps = { { goals = { { t = "goto", map = 1429, x = 80, y = 80 } } } } }
				end
				local id = D.OpenDungeonGuide("rfc")
				local active = id and E.GetGuide() and E.GetGuide().id == id
				local tab = D.DungeonGuideTab("rfc")
				if tab then E.CloseTab(tab, true) end
				D.Load, D.Get, D.PickupGuide = load, get, pickup
				return active and tab and id or false
			end,
		},
		-- A level-up into the dungeon's range: its heads-up card ("Ragefire Chasm is open to you"). Each read levels the
		-- character up (once: no reads over a profile switch beside the runner's three).
		["dungeons.headsUp"] = { once = true, probe = function()
			local CT = UI.ClassToast
			Polestar.CharState().dungeonToastSeen = {}
			level = level + 1
			w.setLevel(level)
			stub.advance(2)
			local out = CT.current and CT.frame and CT.frame:IsShown() and CT.frame.Title:GetText() or false
			CT.Hide()
			stub.advance(0.1)
			return out
		end },
	},
}
