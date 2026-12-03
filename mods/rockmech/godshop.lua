-- rockmech/godshop.lua
-- /god（創造模式）的物品頁照商店排：「商店」頁上面一排選哪一攤、下面一排選分類頁籤（config.shop_tabs，跟 career.lua 的商店一樣），
-- 拿到的跟買到的一樣（設施是施工單）。商店沒賣的東西（岩石、礦、內部方塊…）放「其他」頁，可以搜尋。
-- 原本的「方塊／工具／物品」三頁拿掉，「全部」留著（搜尋用）。
if not (rawget(_G, "sfinv") and rawget(_G, "creative") and rockmech.shop_tabs) then return end

local S = rockmech.S
local E = core.formspec_escape
local VENDOR_LABEL = {vehicle = S("Vehicles"), blast = S("Blasting"), tools = S("Hardware"), civil = S("Mining"),
	geo = S("Geology"), geotech = S("Geotech")}
local COLS, ROWS = 8, 2
local PER = COLS * ROWS

-- 拿到的東西：跟商店一樣，設施給施工單
local function give_name(it)
	return rockmech.order_of_item and rockmech.order_of_item(it.item) or it.item
end

local state = {}        -- 玩家 → {vendor, tab, start}
local function st(name)
	state[name] = state[name] or {vendor = 1, tab = 1, start = 0}
	return state[name]
end

local function vendors()
	local v = {}
	for _, k in ipairs(rockmech.shop_booths) do
		local tabs = rockmech.shop_tabs(k)
		if #tabs > 0 and #tabs[1].items > 0 then v[#v + 1] = {key = k, tabs = tabs} end
	end
	return v
end

local function inv_name(name) return "rockmech_god_" .. name end
local function fill(player)
	local name = player:get_player_name()
	local s = st(name)
	local vs = vendors()
	s.vendor = math.max(1, math.min(#vs, s.vendor))
	local v = vs[s.vendor]
	s.tab = math.max(1, math.min(#v.tabs, s.tab))
	local items = v.tabs[s.tab].items
	local inv = core.get_inventory({type = "detached", name = inv_name(name)})
	if not inv then
		inv = core.create_detached_inventory(inv_name(name), {
			allow_move = function() return 0 end,
			allow_put = function() return 0 end,
			allow_take = function(_, _, _, _, p2) return p2 and core.is_creative_enabled(p2:get_player_name()) and -1 or 0 end,
		}, name)
	end
	local list = {}
	for n, i in ipairs(items) do
		local stack = ItemStack(give_name(rockmech.cfg.shop[i]))
		stack:set_count(stack:get_stack_max())
		list[n] = stack
	end
	inv:set_size("main", math.max(1, #list))
	inv:set_list("main", list)
	if s.start >= #list then s.start = 0 end
	return vs, v, #list
end

sfinv.register_page("creative:shop", {
	title = S("Shop"),
	is_in_nav = function(_, player) return core.is_creative_enabled(player:get_player_name()) end,
	get = function(_, player, context)
		local name = player:get_player_name()
		local vs, v, count = fill(player)
		local s = st(name)
		local out = {}
		local vw = 8 / #vs
		for k, vv in ipairs(vs) do
			out[#out + 1] = ("style[gs_v_%d;bgcolor=%s]button[%g,0;%g,0.8;gs_v_%d;%s]"):format(k, k == s.vendor and "#c08020" or "#3a3e44",
				(k - 1) * vw, vw + 0.05, k, E(VENDOR_LABEL[vv.key] or vv.key))
		end
		if #v.tabs > 1 then
			local tw = 8 / #v.tabs
			for k, t in ipairs(v.tabs) do
				out[#out + 1] = ("style[gs_t_%d;bgcolor=%s]button[%g,0.8;%g,0.8;gs_t_%d;%s]"):format(k, k == s.tab and "#c08020" or "#3a3e44",
					(k - 1) * tw, tw + 0.05, k, E(t.label))
			end
		end
		out[#out + 1] = ("list[detached:%s;main;0,1.75;%d,%d;%d]"):format(inv_name(name), COLS, ROWS, s.start)
		if count > PER then
			out[#out + 1] = ("image_button[4.5,4.05;0.8,0.8;creative_prev_icon.png;gs_prev;]label[5.3,4.2;%d / %d]image_button[6.2,4.05;0.8,0.8;creative_next_icon.png;gs_next;]"):format(
				math.floor(s.start / PER) + 1, math.ceil(count / PER))
		end
		out[#out + 1] = "image[7.06,4.15;0.8,0.8;creative_trash_icon.png]list[detached:trash;main;7,4.05;1,1;]"
		out[#out + 1] = ("listring[detached:%s;main]listring[current_player;main]"):format(inv_name(name))
		return sfinv.make_formspec(player, context, table.concat(out), true)
	end,
	on_player_receive_fields = function(_, player, context, fields)
		local s = st(player:get_player_name())
		local changed
		for key in pairs(fields) do
			local k = tonumber(key:match("^gs_v_(%d+)$"))
			if k then s.vendor, s.tab, s.start, changed = k, 1, 0, true end
			k = tonumber(key:match("^gs_t_(%d+)$"))
			if k then s.tab, s.start, changed = k, 0, true end
		end
		if fields.gs_prev then s.start = math.max(0, s.start - PER); changed = true end
		if fields.gs_next then s.start = s.start + PER; changed = true end
		if changed then sfinv.set_player_inventory_formspec(player, context) end
	end,
})

-- 「其他」：商店沒賣的東西（creative 的格子、搜尋照舊）
local other = {}
creative.register_tab("other", S("Other"), other)
core.register_on_mods_loaded(function()
	local sold = {}
	for _, v in ipairs(vendors()) do
		for _, t in ipairs(v.tabs) do
			for _, i in ipairs(t.items) do local it = rockmech.cfg.shop[i]; sold[it.item] = true; sold[give_name(it)] = true end
		end
	end
	for name, def in pairs(core.registered_items) do
		if not sold[name] and name ~= "" and name ~= "unknown" and name ~= "ignore" and name ~= "air" then other[name] = def end
	end
	-- 拿掉原本的「方塊／工具／物品」
	local drop = {["creative:nodes"] = true, ["creative:tools"] = true, ["creative:craftitems"] = true}
	for n in pairs(drop) do sfinv.pages[n] = nil end
	for i = #sfinv.pages_unordered, 1, -1 do
		if drop[sfinv.pages_unordered[i].name] then table.remove(sfinv.pages_unordered, i) end
	end
end)
core.register_on_leaveplayer(function(player)
	local name = player:get_player_name()
	state[name] = nil
	core.remove_detached_inventory(inv_name(name))
end)
