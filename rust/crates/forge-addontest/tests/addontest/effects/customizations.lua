-- env: world
-- codex: lookup.json
-- The fork's shortcuts open the quest item review, the local hand-in guide, the Current tab list,
-- and the world map on the active step.
local P, E, UI, openedMap
return {
	setup = function()
		P, E, UI = Polestar, Polestar.Engine, Polestar.UI
		local w = stub.world
		w.addMap(9001, { name = "Amber Vale", c = 0, left = 1000, right = -1000, top = 1000, bottom = -1000 })
		w.moveTo(9001, 50, 50)
		P.RegisterPack({ addon = "Polestar_Test", id = "test", format = 1, title = "Test",
			author = "Test", version = "1", license = "MIT" })
		P.RegisterGuide({ id = "test/located", pack = "test", title = "Located step", steps = {
			{ goals = { { t = "goto", map = 9001, x = 70, y = 60 } } },
		} })
	end,
	probes = {
		["Customizations:Quest items"] = {
			press = true,
			probe = function()
				local room = PolestarQuestRoom
				return room and room:IsShown() and room.psMode or false
			end,
			cleanup = function() PolestarQuestRoom:Hide() end,
		},
		["Customizations:Hand in quests in this zone"] = {
			press = true,
			probe = function()
				local guide = E.GetGuide()
				return guide and guide.id == "lookup/zonehandins/9001" or false
			end,
			cleanup = function()
				for i, tab in ipairs(E.GetTabs()) do
					if tab.guideId == "lookup/zonehandins/9001" then E.CloseTab(i, true); break end
				end
			end,
		},
		["Customizations:More guide tabs"] = {
			press = true,
			probe = function()
				return PolestarPicker and PolestarPicker:IsShown() and UI.Picker.View() or false
			end,
			cleanup = function() PolestarPicker:Hide() end,
		},
		["Customizations:Show on map"] = {
			press = true,
			prepare = function()
				assert(E.OpenTab("test/located", true))
				-- The world fixture has no map frame. Capture the map request the client would receive.
				P.Compat.CanOpenWorldMap = function() return true end
				P.Compat.OpenWorldMap = function(id) openedMap = id; return true end
			end,
			probe = function() return openedMap == 9001 end,
		},
	},
}
