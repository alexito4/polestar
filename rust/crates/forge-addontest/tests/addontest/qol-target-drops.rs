use super::run;
use serde_json::json;

const LOOT: &str = r#"
local entries, rights, grouped = {}, {}, false
local function mob(id, spawn) return ('Creature-0-0-0-0-%d-%08X'):format(id, spawn) end
local function item(id, guid, quantity)
	return { id = id, sources = { guid, quantity or 1 } }
end
IsInGroup = function() return grouped end
Enum.LootSlotType = { None = 0, Item = 1, Money = 2, Currency = 3 }
GetNumLootItems = function() return #entries end
GetLootSlotType = function(i)
	if entries[i].cleared then return Enum.LootSlotType.None end
	return entries[i].id and Enum.LootSlotType.Item or Enum.LootSlotType.Money
end
GetLootSlotLink = function(i)
	local e = entries[i]
	return not e.cleared and not e.linkUnavailable and e.id and ('|Hitem:%d:0|h[item]|h'):format(e.id) or nil
end
GetLootSlotInfo = function(i) return 1, 'Loot', 1, nil, 1, entries[i].locked == true end
GetLootSourceInfo = function(i) return unpack(entries[i].sources) end
CanLootUnit = function(guid)
	if rights[guid] then return true, rights[guid] == 'mine' end
end
LootSlot = function(i)
	entries[i].cleared = true
	stub.fire('LOOT_SLOT_CLEARED', i)
end
IsFishingLoot = function() return false end
C_QuestLog.GetQuestObjectives = function(id)
	if id == 7 and q.log[7] then return { { type = 'item', numRequired = 12, numFulfilled = 5 } } end
end
local function list(on)
	q.log[7] = true
	set('targetDropStats', on)
	q.step({ { t = 'collect', quest = 7, oi = 1, item = 950, itemName = 'Candle',
		progress = { kind = 'count', cur = 5, max = 12 },
		fromNpcs = { { npc = 257, npcName = 'Kobold Worker' }, { npc = 80, npcName = 'Kobold Laborer' } } } })
end
local function sample(slots, auto)
	entries = slots
	stub.fire('LOOT_READY', auto == true)
	stub.fire('LOOT_OPENED', auto == true, false)
	stub.fire('LOOT_CLOSED')
	stub.advance(2)
end
local function rate(row)
	return rawget(row, 'Drop') and row.Drop:IsShown() and row.Drop:GetText() or ''
end
"#;

#[test]
fn solo_loot_records_each_corpse_once_and_keeps_item_quantities_separate() {
	let out = run(&format!(
		r#"{LOOT}
		list(true)
		set('fastLoot', true)
		local a, b, c = mob(257, 1), mob(257, 2), mob(80, 3)
		for _, guid in ipairs({{ a, b, c }}) do stub.fire('UNIT_DIED', guid) end
		sample({{ item(950, a, 3), item(951, a), item(951, b), item(950, c) }}, true)
		sample({{ item(950, a, 3), item(951, a) }}, false)
		local row = B.rows[1]
		emit({{ rate(row), rate(B.rows[2]), row.Count:GetText() }})
		local chart
		GameTooltip_InsertFrame = function(_, frame) chart = frame end
		row:GetScript('OnEnter')(row)
		emit({{ table.concat(GameTooltip.lines, '\n'), chart ~= nil }})
	"#
	));
	assert_eq!(out[0], json!(["50% (1/2)", "100% (1/1)", "5/12"]));
	assert!(out[1][0].as_str().unwrap().contains("4 items over 3 observed loot opportunities"));
	assert_eq!(out[1][1], true);
}

#[test]
fn a_party_corpse_without_confirmed_personal_loot_and_partial_windows_are_unknown() {
	let out = run(&format!(
		r#"{LOOT}
		list(true)
		grouped = true
		local a, b, c, d, e = mob(257, 1), mob(257, 2), mob(257, 3), mob(257, 4), mob(257, 5)
		for _, guid in ipairs({{ a, b, c, d }}) do stub.fire('PARTY_KILL', 'Player-0-2', guid) end
		rights[a], rights[b], rights[d], rights[e] = 'other', 'mine', 'mine', 'mine'
		sample({{ item(951, a), item(951, b), item(951, c) }}, false)
		entries = {{ item(951, d) }}
		stub.fire('LOOT_SLOT_CLEARED', 2)
		stub.fire('LOOT_READY', true)
		stub.fire('LOOT_OPENED', true, false)
		stub.fire('LOOT_CLOSED')
		stub.fire('PARTY_KILL', 'Player-0-2', e)
		sample({{ item(950, e) }}, false)
		emit(rate(B.rows[1]))
	"#
	));
	assert_eq!(out[0], "50% (1/2)");
}

#[test]
fn reopening_a_partial_window_cannot_turn_missing_loot_into_a_miss() {
	let out = run(&format!(
		r#"{LOOT}
		list(true)
		grouped = true
		local a, b = mob(257, 1), mob(257, 2)
		rights[a], rights[b] = 'mine', 'mine'
		stub.fire('UNIT_DIED', a)
		entries = {{ item(950, a), item(951, a) }}
		LootSlot(1)
		stub.fire('LOOT_READY', true)
		stub.fire('LOOT_CLOSED')
		sample({{ item(951, a) }}, false)
		emit(rate(B.rows[1]))
		stub.fire('UNIT_DIED', b)
		sample({{ item(951, b) }}, false)
		emit(rate(B.rows[1]))
	"#
	));
	assert_eq!(out, json!(["", "0% (0/1)"]).as_array().unwrap().to_vec());
}

#[test]
fn a_manual_open_can_retry_a_snapshot_with_a_temporarily_unreadable_link() {
	let out = run(&format!(
		r#"{LOOT}
		list(true)
		local a, b, c = mob(257, 1), mob(257, 2), mob(257, 3)
		for _, guid in ipairs({{ a, b, c }}) do stub.fire('UNIT_DIED', guid) end
		entries = {{ item(950, a, 2) }}
		entries[1].linkUnavailable = true
		stub.fire('LOOT_READY', false)
		emit(rate(B.rows[1]))
		entries[1].linkUnavailable = false
		stub.fire('LOOT_OPENED', false, false)
		stub.fire('LOOT_READY', false)
		stub.fire('LOOT_CLOSED')
		emit(rate(B.rows[1]))
		entries = {{ item(950, b), item(951, b) }}
		entries[2].linkUnavailable = true
		stub.fire('LOOT_READY', false)
		LootSlot(1)
		entries = {{ item(951, b) }}
		stub.fire('LOOT_OPENED', false, false)
		stub.fire('LOOT_CLOSED')
		emit(rate(B.rows[1]))
		sample({{ item(951, b) }}, false)
		emit(rate(B.rows[1]))
		sample({{ item(951, c) }}, false)
		emit(rate(B.rows[1]))
	"#
	));
	assert_eq!(out, json!(["", "100% (1/1)", "100% (1/1)", "100% (1/1)", "50% (1/2)"]).as_array().unwrap().to_vec());
}

#[test]
fn zero_slot_kills_unidentified_sources_and_non_corpse_loot_do_not_count() {
	let out = run(&format!(
		r#"{LOOT}
		list(true)
		local a, b, c = mob(257, 1), mob(257, 2), mob(257, 3)
		for _, guid in ipairs({{ a, b, c }}) do stub.fire('UNIT_DIED', guid) end
		sample({{}}, false)
		sample({{ item(951, a), {{ id = 950, sources = {{}} }} }}, false)
		sample({{ item(951, mob(257, 4)) }}, false)
		stub.fire('UNIT_SPELLCAST_SUCCEEDED', 'player', 'cast', 8613)
		sample({{ item(951, b) }}, false)
		emit(rate(B.rows[1]))
		stub.advance(2)
		entries = {{ item(951, c) }}
		stub.fire('LOOT_OPENED', false, false)
		stub.fire('LOOT_CLOSED')
		emit(rate(B.rows[1]))
	"#
	));
	assert_eq!(out, json!(["", "0% (0/1)"]).as_array().unwrap().to_vec());
}

#[test]
fn compact_and_folded_rows_keep_progress_and_their_secure_actions() {
	let out = run(&format!(
		r#"{LOOT}
		list(true)
		grouped = true
		stub.fire('GROUP_ROSTER_UPDATE')
		stub.runTimers()
		local a, b = mob(257, 1), mob(80, 2)
		for _, guid in ipairs({{ a, b }}) do
			rights[guid] = 'mine'
			stub.fire('UNIT_DIED', guid)
		end
		local row = B.rows[1]
		local left, right = row:GetAttribute('macrotext'), row:GetAttribute('macrotext2')
		sample({{ item(951, a) }}, false)
		stub.advance(4)
		sample({{ item(950, b, 2) }}, false)
		stub.advance(6)
		local c = mob(80, 3)
		rights[c] = 'mine'
		stub.fire('UNIT_DIED', c)
		sample({{ item(951, c) }}, false)
		for _, style in ipairs({{ 'slim', 'names', 'column', 'strip', 'full' }}) do
			set('targetListStyle', style)
			emit({{ style, rate(row), row.Count:GetText(), left == row:GetAttribute('macrotext'), right == row:GetAttribute('macrotext2') }})
		end
		B.anchor:GetScript('OnClick')(B.anchor, 'LeftButton')
		local chart
		GameTooltip_InsertFrame = function(_, frame) chart = frame end
		row:GetScript('OnEnter')(row)
		local tip = table.concat(GameTooltip.lines, '\n')
		local flat
		for _, region in ipairs({{ chart:GetRegions() }}) do
			local _, _, _, _, y = region:GetPoint()
			if y > 3 and region:GetHeight() == 1 and region:GetWidth() > 50 then flat = true end
		end
		emit({{ rate(row), row.Count:GetText(), tip, flat == true }})
		set('targetDropStats', false)
		chart = nil
		row:GetScript('OnEnter')(row)
		emit({{ rate(row), chart == nil }})
	"#
	));
	assert_eq!(out[0], json!(["slim", "0% (0/1)", "5/12", true, true]));
	assert_eq!(out[1], json!(["names", "0% (0/1)", "5/12", true, true]));
	for i in 2..4 {
		assert_eq!(out[i][1], "");
		assert_eq!(out[i][2], "7");
		assert_eq!(out[i][3], true);
		assert_eq!(out[i][4], true);
	}
	assert_eq!(out[4], json!(["full", "0% (0/1)", "5/12", true, true]));
	assert_eq!(out[5][0], "");
	assert_eq!(out[5][1], "5/12");
	let tip = out[5][2].as_str().unwrap();
	assert!(tip.contains("Kobold Worker | 0% (0/1)") && tip.contains("Kobold Laborer | 50% (1/2)"));
	assert_eq!(out[5][3], true, "the chart contains a plateau between observations");
	assert_eq!(out[6], json!(["", true]));
}
