-- Make room in the quest log: a small window listing the quests in the log
-- suggested for cleanup (RoutePlan.Cleanup protects quests in open guides),
-- each with its reason (what it is
-- worth, RoutePlan.Worth, where known) and its own Abandon button. A press asks
-- through the game's own confirmation (Compat.AskAbandonQuest); nothing is
-- ever abandoned without it. Opened by the guide window's full-log notice
-- and menu ("Clean up quest log (N)"), the Options button and
-- /polestar questlog.
-- UI.ShowQuestRoom(), or SHOW_QUEST_ROOM from Core.
--
-- UI.ShowQuestRoom("carried"): "Finished quests you're still carrying"
-- (RoutePlan.Carried(true); the Make room list's own button switches to it
-- while it has any, and back): every finished quest in the log, each
-- with who takes it and where (RoutePlan.Ender) and what it gives now; a
-- grey one outside the open guides keeps its Abandon button. "Guide me" opens a hand-in
-- guide for all of them (Lookup/Handins.lua, planner kind "carried", id
-- "log": grouped enders in an estimated travel order, unknown locations
-- kept for manual hand-in).
-- A quest kept for a later guide says so; choosing Guide me still includes
-- it, because this is the player's explicit all-finished-quests route.
-- UI.ShowQuestRoom("elsewhere"): the same list for only the finished quests
-- no open route hands in (RoutePlan.Carried), matching the guide window's
-- "to hand in elsewhere" row. Guide me still opens the all-ready guide.
--
-- The end of a leveling guide opens two more lists (the guide window's end
-- card, the guide-end window): UI.ShowQuestRoom("later", guideId), "Carried
-- to later guides" (Engine.CarriedQuests: each with the guide that hands it
-- in, no Abandon, kept), and UI.ShowQuestRoom("offroute", guideId), "Not
-- part of your route" (RoutePlan.OffRoute: quests no guide of the route
-- takes, works or hands in, each with its Abandon button, for the player to
-- keep or abandon).
--
-- The quests scroll in a list of at most MAX_ROWS rows, and never so tall
-- that the window passes the screen's edge (MARGIN clear above and below: a
-- full log of 40 at UI scale 1 on a 768-high screen): the title, the ✕,
-- the switch and Guide me stay in reach under it. Every row shows the
-- quest's tooltip on hover (UI.QuestTip, its second line under it), so a
-- title or a second line cut short reads whole there.
--
-- UI.ShowQuestRoom("items"): review the carried quest items and choose which
-- ones to guide. Item review has no bag or merchant actions.
--
-- Built on first use; colours are Theme tokens only.

local ADDON, ns = ...
local UI, Theme, W, Anim = ns.UI, ns.Theme, ns.Widgets, ns.Anim
local L = ns.L

local WIDTH = 380
local PAD = 24
local HEAD_H = 56
local ROW_H = 36
local ROW_GAP = 6
local MAX_ROWS = 9 -- rows in view at most; more scroll
local MARGIN = 24 -- kept clear above and below the window on a short screen
local BUTTON_H = 28

local F
local ITEM_STATUS = {
	ready = L["Hand in"], finish = L["Finish quest"], start = L["Start quest"],
	leftover = L["Likely leftover"], keep = L["Keep"], unknown = L["Check manually"],
}

-- What a quest's hand-in status means for the player.
local WHY = {
	missed = L["The route passed its hand-in"],
	skipped = L["You skipped its hand-in"],
	unplanned = L["Not handed in on this route"],
	grey = L["Grey: no XP any more"],
}

local function build()
	F = CreateFrame("Frame", "PolestarQuestRoom", ns.UIParent)
	F:SetFrameStrata("DIALOG")
	F:SetToplevel(true)
	F:SetClampedToScreen(true)
	F:EnableMouse(true)
	F:SetMovable(true)
	F:SetWidth(WIDTH)
	F:SetPoint("CENTER", UIParent, "CENTER", 0, 120)
	F:Hide()
	Theme.Skin(F, "window")

	local head = CreateFrame("Frame", nil, F)
	head:SetPoint("TOPLEFT", F, "TOPLEFT", 1, -1)
	head:SetPoint("TOPRIGHT", F, "TOPRIGHT", -1, -1)
	head:SetHeight(HEAD_H)
	ns.DragWindow(head, F)
	F.Band = Theme.Band(head, "BACKGROUND", -5)
	F.Band:SetAllPoints(head)
	F.Band:SetTexCoord(Theme.BandCoords(WIDTH - 2, HEAD_H))
	F.Close = W.IconButton(head, "close", 28, L["Close"], function() F:Hide() end, 14)
	F.Close:SetPoint("TOPRIGHT", head, "TOPRIGHT", -12, -14)
	W.FrameClose(F, F.Close)
	F.Title = W.Text(head, "title", "text")
	F.Title:SetPoint("LEFT", head, "LEFT", PAD, 0)
	F.Title:SetPoint("RIGHT", F.Close, "LEFT", -8, 0)
	F.Title:SetJustifyH("LEFT")
	-- A long translation ("Finished quests you're still carrying" in Russian) takes a second line in the band.
	F.Title:SetWordWrap(true)
	F.Title:SetMaxLines(2)
	F.Title:SetText(L["Make room in your quest log"])

	F.Hint = W.Text(F, "note", "textDim")
	F.Hint:SetPoint("TOPLEFT", F, "TOPLEFT", PAD, -(HEAD_H + 12))
	F.Hint:SetWidth(WIDTH - PAD * 2)
	F.Hint:SetJustifyH("LEFT")
	F.Hint:SetWordWrap(true)

	-- The quests, in a list that scrolls when they don't fit (What's new's
	-- way): it spans to the window's right edge, so its bar sits in the margin
	-- beside the rows' Abandon buttons.
	F.List = W.Scroll(F)
	F.List.Child:SetWidth(WIDTH - PAD * 2)

	F.GuideMe = W.Button(F, L["Guide me"], function()
		if F.psMode == "items" then
			local gid, why = ns.QuestBag.Start(F.psItems)
			if gid then F:Hide()
			elseif why == "nothing" then UI.LayoutQuestRoom()
			elseif why == "combat" then ns.Print(L["Wait until combat ends to load the quest data."])
			else ns.Print(L["Could not open a guide for these quest items."]) end
		elseif UI.GuideCarried() then F:Hide() end
	end, { height = 28 })
	F.GuideMe.psTip = L["Hand in your finished quests"]
	F.GuideMe.psTipLines = { L["Guide me opens a travel order for all finished quests in your log, including those kept for a later guide."] }
	F.GuideMe:Hide()
	-- Between the two lists: the finished quests while Make room is shown, and back.
	F.Switch = W.Button(F, "", function()
		if F.psMode == "items" then UI.ShowQuestRoom(F.psReturnMode, F.psReturnGuide)
		else UI.ShowQuestRoom(F.psMode ~= "carried" and F.psMode ~= "elsewhere" and "carried" or nil) end
	end, { ghost = true, height = 28 })
	F.Switch:Hide()
	F.Bag = W.Button(F, L["Quest items"], function() UI.ShowQuestRoom("items") end, { ghost = true, height = 28 })

	F.rows = {}
	F:SetScript("OnShow", function(self) Anim.To(self, "alpha", 0, 1, Anim.FAST, "out") end)
	ns.CloseOnEscape("PolestarQuestRoom")
	if ns.Gamepad and ns.Gamepad.Register then ns.Gamepad.Register(F, {}) end
end

-- A row: the quest's tooltip (UI.QuestTip), its lines under it (psTip, else
-- its second line; whole where the row cuts it short).
local function rowEnter(self)
	if self.psItem then
		W.ItemTip(self, self.psItem, function(tip) W.TooltipLines(tip, self.psTip) end, "ANCHOR_RIGHT")
		return
	end
	if not self.psQuest then return end
	local lines = self.psTip or { self.Why:GetText() }
	-- A dungeon's quest, or one of the nearest prerequisites before one (Dungeons/Mark.lua).
	local D = ns.Dungeons
	local dungeon = D and D.MarkTooltip and D.MarkTooltip(self.psQuest)
	if dungeon then
		local all = {}
		for i, l in ipairs(lines) do all[i] = l end
		all[#all + 1] = { dungeon, Theme.Accent() }
		lines = all
	end
	UI.QuestTip(self, self.psQuest, "ANCHOR_RIGHT", lines, self.Title:GetText())
end

-- The row's dungeon button: shown for a dungeon's quest or one needed before
-- one (Dungeons.QuestMark), it opens that dungeon's page. -> its width and gap, or 0
local function dungeonButton(r, quest, right)
	local D = ns.Dungeons
	local m = D and D.QuestMark and D.QuestMark(quest)
	local b = r.Dungeon
	b:ClearAllPoints()
	if not m then b:Hide(); return 0 end
	b.psKey = m.key
	b.psTip, b.psTipLines = D.MarkTooltip(quest), { L["Click to open its dungeon page."] }
	if right then b:SetPoint("RIGHT", right, "LEFT", -6, 0) else b:SetPoint("RIGHT", r, "RIGHT", 0, 0) end
	b:Show()
	return b:GetWidth() + 6
end

-- A Make room or Not part of your route row: its plain-word worth
-- (RoutePlan.Worth) on the row, else why the route leaves it; the tooltip
-- has both and what it gives now. -> row line, tooltip lines
local function worthWhy(quest, status)
	local P, _, worth, xp = ns.RoutePlan
	if P.Worth then _, worth, xp = P.Worth(quest) end
	local tip = { status }
	if worth and worth ~= status then tip[2] = worth end
	if xp and xp > 0 then tip[#tip + 1] = L["%s XP"]:format(ns.Thousands(xp)) end
	return worth or status, tip
end

local function row(i)
	local r = F.rows[i]
	if r then return r end
	r = CreateFrame("Frame", nil, F.List.Child)
	r:SetHeight(ROW_H)
	r:EnableMouse(true)
	r:SetScript("OnEnter", rowEnter)
	r:SetScript("OnLeave", function(self) W.HideTooltip(self) end)
	r.Title = W.Text(r, "label", "text")
	r.Title:SetPoint("TOPLEFT", r, "TOPLEFT", 0, -2)
	r.Title:SetJustifyH("LEFT")
	r.Title:SetWordWrap(false)
	r.Why = W.Text(r, "note", "textDim")
	r.Why:SetPoint("TOPLEFT", r.Title, "BOTTOMLEFT", 0, -2)
	r.Why:SetJustifyH("LEFT")
	r.Why:SetWordWrap(false)
	r.Abandon = W.Button(r, L["Abandon"], function(self)
		local Plan = ns.RoutePlan
		if Plan.DungeonGuideForQuest(self.psQuest) or Plan.ProtectedQuestGuides()[self.psQuest] then
			UI.LayoutQuestRoom()
			return
		end
		if not ns.Compat.AskAbandonQuest(self.psQuest) then ns.Print(L["Abandon it from your quest log."]) end
	end, { ghost = true, danger = true, height = 24 })
	r.Abandon:SetPoint("RIGHT", r, "RIGHT", 0, 0)
	r.Dungeon = W.IconButton(r, "icon-dungeon", 24, nil, function(self)
		if self.psKey and ns.Dungeons and ns.Dungeons.Open then ns.Dungeons.Open(self.psKey) end
	end, 16)
	-- In the dungeon colour (the mark's), back to it after a hover.
	W.Color(r.Dungeon.Icon, "dungeon")
	r.Dungeon.psOnLeave = function(self) W.Color(self.Icon, "dungeon") end
	r.Dungeon:Hide()
	r.Select = W.Checkbox(r, function(self)
		F.psItems[r.psItem] = self:GetChecked() and true or nil
		F.GuideMe:SetEnabled(next(F.psItems) ~= nil)
	end)
	r.Select:SetPoint("RIGHT", r, "RIGHT", -2, 0)
	r.Select:Hide()
	F.rows[i] = r
	return r
end

-- One row's second line in the "carried" list: who takes it in and where,
-- and what it gives now (or that it is grey).
local function carriedWhy(c)
	local e = ns.RoutePlan.Ender(c.quest)
	local where = e and (e.zone and L["%s, %s"]:format(e.name or "", e.zone) or e.name) or L["Where it is turned in is not known"]
	if c.grey then return L["Grey: no XP any more"] .. "  \194\183  " .. where end
	if c.xp and c.xp > 0 then return where .. "  \194\183  " .. L["%s XP"]:format(ns.Thousands(c.xp)) end
	return where
end

-- One row's second line in the "later" list: the guide that hands it in.
local function laterWhy(c)
	local later = c.guideId and ns.Guides.Get(c.guideId)
	return later and L["Handed in in %s"]:format(UI.GuideLabel(later)) or L["A later guide hands it in"]
end

-- The lists the guide's end opens (UI/GuideFrame.lua's end card, UI/GuideEnd.lua):
-- the quests a later guide hands in (Engine.CarriedQuests of the guide that
-- ended: keep them), and those no guide of the route uses (RoutePlan.OffRoute:
-- keep or abandon them). -> title, list, hint
local function endList(mode, id)
	local E = ns.Engine
	id = id or (E.GetGuide and E.GetGuide() or {}).id
	if mode == "later" then
		local list = id and E.CarriedQuests and E.CarriedQuests(id) or {}
		return L["Carried to later guides"], list,
			#list == 0 and L["No quest in your log waits for a later guide."] or L["A later guide of your route hands these in: keep them."]
	end
	local list = ns.RoutePlan.OffRoute(id)
	local hint
	if list == nil then
		hint = L["The route ahead isn't settled yet (a guide to choose or load), so it can't say which quests it leaves behind."]
	elseif #list == 0 then
		hint = L["Every quest in your log is part of your route."]
	else
		hint = L["No guide of your route takes, works or hands these in. Keep the ones you want; Abandon asks in the game's own window first."]
	end
	return L["Not part of your route"], list, hint
end

local function itemRow(r, item)
	local label = ITEM_STATUS[item.status]
	local where = item.recipient
	local top = item.quests[1]
	local detail
	if where then detail = (where.name or top.title) .. (where.zone and (", " .. where.zone) or "")
	elseif item.status == "leftover" then
		if item.vendor and item.vendor > 0 then detail = L["Vendor value %s"]:format(ns.MoneyText(item.vendor))
		elseif item.vendor == 0 then detail = L["No vendor value"] end
	elseif top then detail = top.title end
	r.Why:SetText(detail and (label .. "  \194\183  " .. detail) or label)
	r.Title:SetText(item.count > 1 and L["%s ×%d"]:format(item.name, item.count) or item.name)
	r.psItem, r.psQuest = item.id, nil
	r.psTip = { r.Why:GetText() }
	for _, q in ipairs(item.quests) do
		local status = q.reason or ITEM_STATUS[q.status]
		r.psTip[#r.psTip + 1] = status and (q.title .. "  \194\183  " .. status) or q.title
	end
	r.Dungeon:Hide()
	r.Abandon:Hide()
	r.Select:SetShown(#item.actions > 0)
	if r.Select:IsShown() then r.Select:SetChecked(F.psItems[item.id] == true) end
	local width = r:GetWidth() - (r.Select:IsShown() and r.Select:GetWidth() + 8 or 0)
	r.Title:SetWidth(width)
	r.Why:SetWidth(width)
end

-- Fill the list from the quest log as it is now.
function UI.LayoutQuestRoom()
	if not (F and F:IsShown()) then return end
	local mode = F.psMode
	local items = mode == "items"
	local elsewhere = mode == "elsewhere"
	local carried = mode == "carried" or elsewhere
	local ending = mode == "later" or mode == "offroute"
	local list
	if items then
		F.Title:SetText(L["Quest items"])
		local loading
		list, loading = ns.QuestBag.Rows()
		if loading then F.Hint:SetText(L["Checking which quests use your items…"])
		elseif #list == 0 then F.Hint:SetText(L["No quest items in your bags."])
		else
			local canGuide = false
			for _, entry in ipairs(list) do if #entry.actions > 0 then canGuide = true; break end end
			F.Hint:SetText(canGuide and L["Select items to guide their quests."] or "")
		end
	elseif ending then
		local title, hint
		title, list, hint = endList(mode, F.psGuide)
		F.Title:SetText(title)
		F.Hint:SetText(hint)
	elseif carried then
		F.Title:SetText(L["Finished quests you're still carrying"])
		local waiting
		list, waiting = ns.RoutePlan.Carried(not elsewhere)
		if list == nil or (#list == 0 and (waiting or 0) > 0) then
			F.Hint:SetText(L["The route ahead isn't settled yet (a guide to choose or load), so it can't say which quests it leaves behind."])
		elseif elsewhere then
			F.Hint:SetText(#list == 0 and L["The route hands in every finished quest in your log."]
				or (ns.RoutePlan.ProtectionOn() and L["Guide me routes your finished quests, nearest first. Quests in open guides are kept."]
					or L["Finished, and the route ahead never hands these in: here is who takes each. Guide me leads you to them, nearest first. A grey one gives almost no XP any more: abandon it if you won't pass by."]))
		elseif #list == 0 then
			F.Hint:SetText(L["No quests in your log are ready to hand in."])
		else
			F.Hint:SetText(L["Every finished quest in your log, including those on your route. Guide me estimates a travel order; quests with unknown locations stay listed for manual hand-in. A grey one gives almost no XP any more."])
		end
	else
		F.Title:SetText(L["Make room in your quest log"])
		list = ns.RoutePlan.Cleanup()
		if list == nil then
			F.Hint:SetText(L["The route ahead isn't settled yet (a guide to choose or load), so it can't say which quests it leaves behind."])
		elseif #list == 0 then
			F.Hint:SetText(L["No quests suggested for cleanup."])
		elseif ns.RoutePlan.ProtectionOn() then
			F.Hint:SetText(L["Quests in open guides are kept. Abandon asks in the game's own window first."])
		else
			F.Hint:SetText(L["The route doesn't need these: it never hands them in, or they give no XP any more. Abandon asks in the game's own window first."])
		end
	end
	local top = HEAD_H + 12 + F.Hint:GetStringHeight() + 12
	local rowW = WIDTH - PAD * 2
	local y, guided = 0, carried and list ~= nil and #list > 0
	local itemActions, selected = false, {}
	local open = (carried or mode == "offroute") and ns.RoutePlan.ProtectedQuestGuides() or nil
	for i, u in ipairs(list or {}) do
		local r = row(i)
		r:ClearAllPoints()
		r:SetPoint("TOPLEFT", F.List.Child, "TOPLEFT", 0, -y)
		r:SetWidth(rowW)
		if items then
			itemRow(r, u)
			if #u.actions > 0 then
				itemActions = true
				if F.psItems[u.id] then selected[u.id] = true end
			end
		else
			r.psItem = nil
			r.Select:Hide()
			r.Title:SetText(u.title or ("#" .. u.quest))
			r.psTip = nil
			if mode == "later" then
				-- A later guide hands it in: kept, no Abandon.
				r.Why:SetText(laterWhy(u))
				r.Abandon:Hide()
			elseif mode == "offroute" then
				local why
				why, r.psTip = worthWhy(u.quest, u.ready and L["Finished: no guide of your route hands it in"] or L["Not in any guide of your route"])
				r.Why:SetText(why)
				r.Abandon:Show()
			elseif carried then
				local where = carriedWhy(u)
				if u.keptFor then
					local why = L["Kept for %s: the route hands it in there."]:format(u.keptFor)
					r.Why:SetText(why)
					r.psTip = { why, where }
				else
					r.Why:SetText(where)
				end
				r.Abandon:SetShown(u.grey)
			else
				local why
				if u.status == "grey" then why = WHY.grey else why, r.psTip = worthWhy(u.quest, WHY[u.status]) end
				r.Why:SetText(why)
				r.Abandon:Show()
			end
			local owner = ns.RoutePlan.DungeonGuideForQuest(u.quest) or (open and open[u.quest])
			if owner then
				local why = L["In your open guide · %s"]:format(owner.title or owner.id)
				local details = r.psTip or { r.Why:GetText() }
				table.insert(details, 1, why)
				r.Why:SetText(why)
				r.psTip = details
				r.Abandon:Hide()
			end
			-- Both lines to the Abandon button, or the row's end without it: cut short past it (the tooltip has them whole).
			local textW = rowW - (r.Abandon:IsShown() and (r.Abandon:GetWidth() + 8) or 0)
			textW = textW - dungeonButton(r, u.quest, r.Abandon:IsShown() and r.Abandon or nil)
			r.Title:SetWidth(textW)
			r.Why:SetWidth(textW)
			r.Abandon.psQuest, r.psQuest = u.quest, u.quest
		end
		r:Show()
		y = y + ROW_H + ROW_GAP
	end
	for i = #(list or {}) + 1, #F.rows do F.rows[i]:Hide() end
	-- Make room: every finished quest in the log, when there are any.
	local finished = not (items or carried or ending) and ns.RoutePlan.Carried(true) or nil
	local switch = items or carried or (finished ~= nil and #finished > 0)
	local foot = switch and (BUTTON_H + ROW_GAP) or 0
	if not items then foot = foot + BUTTON_H + ROW_GAP end
	-- The list: every row, at most MAX_ROWS of them in view, and no taller
	-- than the screen leaves room for (MARGIN above and below the window).
	local screen = UIParent:GetHeight() or 0
	local view = math.min(y, MAX_ROWS * (ROW_H + ROW_GAP))
	if screen > 0 then view = math.min(view, math.max(ROW_H + ROW_GAP, screen - MARGIN * 2 - top - foot - (PAD - 6))) end
	F.List:ClearAllPoints()
	F.List:SetPoint("TOPLEFT", F, "TOPLEFT", PAD, -top)
	F.List:SetPoint("TOPRIGHT", F, "TOPRIGHT", -1, -top)
	F.List:SetHeight(math.max(1, view))
	F.List.Child:SetWidth(rowW)
	W.SetScrollContent(F.List, y, view)
	local under = top + view
	F.GuideMe:ClearAllPoints()
	F.GuideMe:SetPoint("TOPRIGHT", F, "TOPRIGHT", -PAD, -under)
	F.GuideMe:SetShown((carried and guided) or itemActions)
	F.GuideMe:SetEnabled(not items or next(selected) ~= nil)
	if items then
		F.psItems = selected
		F.GuideMe.psTip, F.GuideMe.psTipLines = nil, nil
	else
		F.GuideMe.psTip = L["Hand in your finished quests"]
		F.GuideMe.psTipLines = { L["Guide me opens a travel order for all finished quests in your log, including those kept for a later guide."] }
	end
	if switch then
		W.SetButtonText(F.Switch, items and L["Quest log"] or carried and L["Make room in your quest log"]
			or L["Finished quests you're still carrying (%d)"]:format(#finished))
		F.Switch:ClearAllPoints()
		F.Switch:SetPoint("TOPLEFT", F, "TOPLEFT", PAD - 8, -under)
	end
	F.Switch:SetShown(switch)
	F.Bag:ClearAllPoints()
	F.Bag:SetPoint("TOPLEFT", F, "TOPLEFT", PAD - 8, -(under + (switch and BUTTON_H + ROW_GAP or 0)))
	F.Bag:SetShown(not items)
	F:SetHeight(under + foot + PAD - 6)
end

-- mode: nil (make room in the quest log), "carried" (all ready), "elsewhere"
-- (the off-route finished subset), or the guide's end's
-- "later" and "offroute" (guideId: the guide that ended; nil: the active tab's).
function UI.ShowQuestRoom(mode, guideId)
	if not F then build() end
	if mode == "items" and (F.psMode ~= "items" or not F:IsShown()) then
		F.psReturnMode, F.psReturnGuide = nil, nil
		if F:IsShown() then F.psReturnMode, F.psReturnGuide = F.psMode, F.psGuide end
		F.psItems = {}
		if ns.Codex then ns.Codex.Load() end
	end
	F.psMode, F.psGuide = mode, guideId
	F:Show()
	F:Raise()
	UI.LayoutQuestRoom()
end

-- Guide me on the "carried" list, and the guide window's menu: the hand-in
-- guide for every finished quest in the log (Lookup planner kind
-- "carried", id "log"). -> its guide id, or nil with the reason in chat.
function UI.GuideCarried()
	return ns.Handins.Start()
end

ns.On("SHOW_QUEST_ROOM", function() UI.ShowQuestRoom() end)
ns.RegisterEvent("QUEST_LOG_UPDATE", function() UI.LayoutQuestRoom() end)
local function refreshQuests()
	if F and F:IsShown() and F.psMode ~= "items" then UI.LayoutQuestRoom() end
end
ns.On("TABS_CHANGED", refreshQuests)
ns.On("SETTING_CHANGED", function(path)
	if path == "behavior.protectOpenGuideQuests" or path == "behavior" or path == "" then refreshQuests() end
end)

local refreshQueued = false
local function refreshItems()
	if refreshQueued or not (F and F:IsShown() and F.psMode == "items") then return end
	refreshQueued = true
	ns.After(0, function()
		refreshQueued = false
		if F.psMode == "items" then UI.LayoutQuestRoom() end
	end)
end
ns.RegisterEvent("BAG_UPDATE_DELAYED", refreshItems)
ns.RegisterEvent("GET_ITEM_INFO_RECEIVED", refreshItems)
ns.On("QUESTDB_ITEM_QUESTS", refreshItems)
ns.On("QUESTDB_UPDATED", refreshItems)
ns.RegisterCommand("questitems", function() UI.ShowQuestRoom("items") end, L["Review quest items"])
