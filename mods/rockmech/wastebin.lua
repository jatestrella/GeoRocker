-- rockmech/wastebin.lua
-- 廢棄物桶（單機版）：用不到的東西丟進去，桶子有容量（SLOTS 格），滿了要按「清運」請人載走，每次付清運費（FEE）。
-- 清運前放錯的東西還拿得回來。跟置物箱一樣買施工單（delivery.lua），拿著對地面右鍵放；拆掉（要先清空）變回施工單。

local BIN = "rockmech:waste_bin"
local SLOTS = 16
local FEE = 100          -- 清運費（$／次，不管裝多少）
local F = core.formspec_escape
local S = rockmech.S

local GREEN, DARK, LINE = "#3f7a3a", "#2f5c2b", "#1c3a1a"
local SIDE = "[fill:16x16:" .. GREEN .. "^[fill:16x1:0,0:" .. LINE .. "^[fill:16x1:0,15:" .. LINE
	.. "^[fill:1x14:4,1:" .. DARK .. "^[fill:1x14:8,1:" .. DARK .. "^[fill:1x14:12,1:" .. DARK
local FRONT = SIDE .. "^[fill:12x2:2,4:#e0e0d8"
local TOP = "[fill:16x16:" .. DARK .. "^[fill:16x1:0,8:" .. LINE

local function may(pos, name)
	local owner = core.get_meta(pos):get_string("owner")
	return rockmech.owner_ok and rockmech.owner_ok(owner, name) or owner == "" or owner == name
end

local open = {}        -- 玩家 → 打開的桶子位置
local function formspec(pos)
	local p = ("nodemeta:%d,%d,%d"):format(pos.x, pos.y, pos.z)
	return table.concat({
		"size[8,8]",
		("label[0,0;%s]"):format(F(S("Waste bin (@1 slots)", tostring(SLOTS)))),
		("list[%s;main;0,0.5;8,2;]"):format(p),
		("button[5,2.6;3,0.8;haul;%s]"):format(F(S("Haul away $@1", tostring(FEE)))),
		"list[current_player;main;0,3.85;8,1;]",
		"list[current_player;main;0,5.08;8,3;8]",
		("listring[%s;main]"):format(p),
		"listring[current_player;main]",
	})
end

core.register_node(BIN, {
	description = S("Waste bin"),
	short_description = S("Waste bin"),
	tiles = {TOP, SIDE, SIDE, SIDE, SIDE, FRONT},
	inventory_image = "rockmech_icon_waste_bin.png",      -- devtools/make_icons.py
	paramtype2 = "facedir",
	groups = {cracky = 2, not_in_creative_inventory = 1},
	is_ground_content = false,
	drop = "rockmech:order_waste_bin",
	on_construct = function(pos)
		core.get_meta(pos):get_inventory():set_size("main", SLOTS)
	end,
	after_place_node = function(pos, placer)
		local meta = core.get_meta(pos)
		meta:set_string("owner", placer and rockmech.account_of and rockmech.account_of(placer:get_player_name()) or "")
		meta:set_string("infotext", S("Waste bin"))
	end,
	on_rightclick = function(pos, node, clicker)
		if not (clicker and clicker:is_player()) then return end
		local name = clicker:get_player_name()
		if not may(pos, name) then return end
		open[name] = vector.copy(pos)
		core.show_formspec(name, "rockmech:waste_bin", formspec(pos))
	end,
	can_dig = function(pos, player)
		if not (player and may(pos, player:get_player_name())) then return false end
		if not core.get_meta(pos):get_inventory():is_empty("main") then
			rockmech.notify(player:get_player_name(), S("[Waste bin] There are still items inside: haul them away or take them out first"))
			return false
		end
		return true
	end,
	allow_metadata_inventory_put = function(pos, _, _, stack, player) return may(pos, player:get_player_name()) and stack:get_count() or 0 end,
	allow_metadata_inventory_take = function(pos, _, _, stack, player) return may(pos, player:get_player_name()) and stack:get_count() or 0 end,
	allow_metadata_inventory_move = function(pos, _, _, _, _, count, player) return may(pos, player:get_player_name()) and count or 0 end,
})

-- 清運：付錢、清空。回傳 true 或 nil, 原因（測試也用）
function rockmech.waste_bin_haul(pos, name)
	if core.get_node(pos).name ~= BIN or not may(pos, name) then return nil end
	local inv = core.get_meta(pos):get_inventory()
	if inv:is_empty("main") then return nil, S("[Waste bin] The bin is empty") end
	if not rockmech.can_pay(name, FEE) then return nil, S("[Waste bin] Not enough money: hauling costs $@1", tostring(FEE)) end
	rockmech.add_money(name, -FEE)
	inv:set_list("main", {})
	inv:set_size("main", SLOTS)
	core.log("action", ("[rockmech] %s hauled away a waste bin at %s for $%d"):format(name, core.pos_to_string(pos), FEE))
	return true
end

core.register_on_player_receive_fields(function(player, formname, fields)
	if formname ~= "rockmech:waste_bin" then return end
	local name = player:get_player_name()
	local pos = open[name]
	if fields.quit then open[name] = nil end
	if not (pos and fields.haul) then return true end
	local ok, why = rockmech.waste_bin_haul(pos, name)
	if ok then
		rockmech.notify(name, S("[Waste bin] Hauled away, paid $@1", tostring(FEE)))
		core.show_formspec(name, "rockmech:waste_bin", formspec(pos))
	elseif why then
		rockmech.notify(name, why)
	end
	return true
end)
core.register_on_leaveplayer(function(player) open[player:get_player_name()] = nil end)
