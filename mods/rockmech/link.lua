-- rockmech/link.lua
-- 相連地圖（rockmech_link，單機）：像換維度一樣，開車或走到地圖邊緣的路底，就換到另一張地圖。
--   每張地圖還是自己一個世界（自己的地質、小鎮、錢）；主選單把相連的世界當成同一個存檔。
--   rockmech_link = 地圖id:名稱:x,z;…（x, z：路底，地圖邊緣山腳前；路從最近的小鎮路、翻山道路、地磅站道路接過去）
--   兩邊要互相寫：單面山煤礦寫 tunnel_ridge 的出入口、穿山隧道寫 coal_cuesta 的，到了就出現在對方寫「回來這張」的那個路底。
-- 換過去：
--   路底跳確認 → 背包的東西、開著的車（整份資料）寫進世界資料夾的 link_cargo.txt，要去哪寫 link_travel.txt
--   → 車子從這張地圖拿掉、背包清空 → 關伺服器回主選單 → 主選單（standalone/mainmenu.lua）看到 link_travel.txt，
--   把 link_cargo.txt 搬到另一個世界的 link_arrive.txt（第一次去就從範本建一個），直接開那個世界
--   → 進來時讀 link_arrive.txt：等路底蓋好，人（和車）放在路底往裡面一點，背包的東西加回去。
--   錢各算各的（每張地圖自己的帳）；業主出資的地圖（穿山隧道）裡買的車是業主的，不能開出去，自己開進來的才能開走。
local cfg = rockmech.cfg
if not (cfg.links and #cfg.links > 0) then return end
local S = rockmech.S
local V = rockmech.vehicles
local storage = rockmech.collapse.storage
local F = core.formspec_escape

local WP = core.get_worldpath()
local TRAVEL, CARGO, ARRIVE = WP .. "/link_travel.txt", WP .. "/link_cargo.txt", WP .. "/link_arrive.txt"
local ROAD_W = 8
local BAR, SIGN = "rockmech:link_bar", "rockmech:link_sign"
local FORM = "rockmech:link"
local PENDING = "link_pending"            -- mod storage：到了還沒放好的貨（link_arrive.txt 的內容）
local BROUGHT = "link_brought:"           -- mod storage：從別張地圖開進來的車（業主出資的地圖：這些才能開走）

-- 這個世界是哪張地圖（主選單建世界時寫的 georocker.conf；測試用 rockmech_link_self）
local function self_map()
	local c = Settings(WP .. "/georocker.conf")
	return c:get("map") or core.settings:get("rockmech_link_self") or ""
end
-- 換地圖只在單機：連線遊戲還有別人在，不能整個世界關掉
local function enabled() return core.is_singleplayer() or core.settings:get_bool("rockmech_link_test", false) end

local function read(path)
	local f = io.open(path, "rb")
	if not f then return nil end
	local s = f:read("*a")
	f:close()
	return s
end
local function write(path, s)
	local f = io.open(path, "wb")
	if not f then return false end
	f:write(s)
	f:close()
	return true
end

-- 每個出入口：路底 (x, z)、往地圖邊緣的方向 d（沿 x 或 z）、lat（路的左手邊）
local LINKS = {}
for i, l in ipairs(cfg.links) do
	local d = math.abs(l.x) >= math.abs(l.z) and {x = l.x >= 0 and 1 or -1, z = 0} or {x = 0, z = l.z >= 0 and 1 or -1}
	LINKS[i] = {i = i, map = l.map, name = l.name, x = l.x, z = l.z, d = d, lat = {x = -d.z, z = d.x}}
end
local function at(L, a, l) return {x = math.floor(L.x + L.d.x * a + L.lat.x * l + 0.5), z = math.floor(L.z + L.d.z * a + L.lat.z * l + 0.5)} end
local function local_of(L, p) local dx, dz = p.x - L.x, p.z - L.z; return dx * L.d.x + dz * L.d.z, dx * L.lat.x + dz * L.lat.z end
local function link_y(L) return storage:get_int("link_y_" .. L.i) end
local function built(L) return storage:get_string("link_built_" .. L.i) == "1" end

---------------------------------------------------------------------------
-- 方塊：柵欄、路牌（路牌的字在 infotext）
---------------------------------------------------------------------------
local function noop() end
core.register_node(BAR, {
	description = S("Barrier"),
	drawtype = "nodebox", paramtype = "light", sunlight_propagates = true,
	node_box = {type = "fixed", fixed = {-0.5, 0.35, -0.08, 0.5, 0.55, 0.08}},
	tiles = {"[fill:16x16:#f0f0f0^[fill:4x16:0,0:#d02020^[fill:4x16:8,0:#d02020"},
	is_ground_content = false, groups = {not_in_creative_inventory = 1}, on_blast = noop, drop = "",
})
core.register_node(SIGN, {
	description = S("Road sign"),
	drawtype = "nodebox", paramtype = "light", paramtype2 = "facedir", sunlight_propagates = true,
	node_box = {type = "fixed", fixed = {{-0.05, -0.5, -0.05, 0.05, 1.0, 0.05}, {-0.7, 0.9, -0.04, 0.7, 1.6, 0.04}}},
	tiles = {"[fill:16x16:#2a5a9a^[fill:10x2:2,7:#ffffff^[fill:2x6:11,5:#ffffff"},
	is_ground_content = false, groups = {not_in_creative_inventory = 1}, on_blast = noop, drop = "",
})

-- 路底一帶不能挖、不能蓋（碎石可以清）
local function link_protected(pos, name)
	for _, L in ipairs(LINKS) do
		if built(L) then
			local a, l = local_of(L, pos)
			local y = link_y(L)
			if a >= -10 and a <= 6 and math.abs(l) <= ROAD_W / 2 + 3 and pos.y >= y - 3 and pos.y <= y + 6 then
				if name and name ~= "" and core.check_player_privs(name, {rockmech = true}) then return false end
				if rockmech.rubble_level[core.get_node(pos).name] then return false end
				return true
			end
		end
	end
	return false
end
local old_protected = core.is_protected
function core.is_protected(pos, name)
	if link_protected(pos, name) then return true end
	return old_protected(pos, name)
end

---------------------------------------------------------------------------
-- 蓋：最近的路 → 路底，柵欄、路牌
---------------------------------------------------------------------------
local building = false
local function build_link(L)
	local RL = rockmech.roadlib
	if building or not RL or built(L) then return end
	building = true
	local gy = math.floor(cfg.surface_y + rockmech.stress.terrain_rise(cfg, L.x, L.z) + 0.5)
	-- 起點：最靠近路底的路點：小鎮的路、翻山道路、地磅站的路
	local from, best = {x = 0, z = 0}, math.huge
	local function try(q)
		local dd = (q[1] - L.x) ^ 2 + (q[2] - L.z) ^ 2
		if dd < best then best, from = dd, {x = q[1], z = q[2]} end
	end
	local P = rockmech.village and rockmech.village.get()
	if P then for _, r in ipairs(P.roads) do for _, q in ipairs(r.points) do try(q) end end end
	local pl = storage:get_string("pass_line")
	if pl ~= "" then for _, q in ipairs(core.deserialize(pl) or {}) do try(q) end end
	if rockmech.haul_gates then
		for _, g in ipairs(rockmech.haul_gates()) do
			-- 地磅站前後那段不接（會擋到地磅）
			for _, q in ipairs(g.line or {}) do
				if (q[1] - g.x) ^ 2 + (q[2] - g.z) ^ 2 > 30 * 30 then try(q) end
			end
		end
	end
	local entry = at(L, -14, 0)
	local box = {x1 = math.min(from.x, entry.x) - 120, z1 = math.min(from.z, entry.z) - 120,
		x2 = math.max(from.x, entry.x) + 120, z2 = math.max(from.z, entry.z) + 120}
	local path
	for _, mg in ipairs({0.08, 0.12, 0.18, 10}) do
		path = RL.route(from, entry, 6, function() return false end, {}, box, mg)
		if path then break end
	end
	if not path then
		core.log("warning", "[rockmech] 相連地圖的路：找不到路線")
		path = {from}
	end
	path[#path + 1] = entry
	path[#path + 1] = at(L, 0, 0)
	path[#path + 1] = at(L, 3, 0)
	local line = RL.smooth_line(path)
	local keep = {}
	for i = 1, #line, 2 do keep[#keep + 1] = {math.floor(line[i].x * 10 + 0.5) / 10, math.floor(line[i].z * 10 + 0.5) / 10} end
	storage:set_string("link_line_" .. L.i, core.serialize(keep))
	-- 縱斷面：坡度上限 8 %，路底前 12 m 固定在 gy + 1，起點接小鎮那條路的路面高程（往電廠的道路 haulroad.lua 一樣）
	local fixed = {}
	for i, p in ipairs(line) do
		if local_of(L, p) >= -12 then fixed[i] = gy + 1 end
	end
	local V2 = rockmech.village
	local start_y = V2 and V2.road_height and V2.road_height(from.x, from.z)
	local ys = RL.profile(line, nil, {grade = 0.08, fixed = fixed, start_y = start_y})
	local wl = (tonumber(core.settings:get("water_level")) or 1) + 1
	for i = 1, #ys do ys[i] = math.max(ys[i], wl) end
	local cells = {}
	RL.stamp(cells, line, ys, function(x, z) return V2 and V2.in_village and V2.in_village(x, z, 1) or false end, ROAD_W, 6)
	RL.pave_cells(cells, "相連地圖的路", function()
		local lo, hi = at(L, -12, -ROAD_W), at(L, 6, ROAD_W)
		core.emerge_area({x = math.min(lo.x, hi.x), y = gy - 4, z = math.min(lo.z, hi.z)}, {x = math.max(lo.x, hi.x), y = gy + 8, z = math.max(lo.z, hi.z)},
			function(_, _, rem)
				if rem > 0 then return end
				local d, lat = L.d, L.lat
				-- 柵欄：路底橫過整條路；路牌：路底前、路的左邊，面向來車
				for l = -ROAD_W / 2, ROAD_W / 2 do
					local b = at(L, 2, l)
					core.set_node({x = b.x, y = gy + 1, z = b.z}, {name = BAR})
				end
				local sg = at(L, -4, -(ROAD_W / 2 + 1))
				local sp = {x = sg.x, y = gy + 1, z = sg.z}
				core.set_node(sp, {name = SIGN, param2 = core.dir_to_facedir({x = -d.x, y = 0, z = -d.z})})
				core.get_meta(sp):set_string("infotext", S("To @1", L.name))
				storage:set_int("link_y_" .. L.i, gy)
				storage:set_string("link_built_" .. L.i, "1")
				building = false
				core.log("action", ("[rockmech] 往%s的路蓋好了（%d, %d, %d）"):format(L.name, L.x, gy, L.z))
			end)
	end, true)
end
-- 小鎮、翻山道路、地磅站都蓋好之後才蓋（才接得到）
local bt = 0
core.register_globalstep(function(dtime)
	bt = bt + dtime
	if bt < 5 then return end
	bt = 0
	if building then return end
	local ready = cfg.village and storage:get_string("village_ground") == "1" or (not cfg.village and storage:get_string("career_site") ~= "")
	if cfg.pass_road and storage:get_string("pass_road") ~= "1" then ready = false end
	if rockmech.haul_gates then
		for _, g in ipairs(rockmech.haul_gates()) do if not g.line then ready = false end end
	end
	if not ready then return end
	for _, L in ipairs(LINKS) do
		if not built(L) then build_link(L); return end
	end
end)

---------------------------------------------------------------------------
-- 離開：路底確認 → 打包 → 關伺服器
---------------------------------------------------------------------------
local function driving(player)
	local par = player:get_attach()
	local pe = par and par:get_luaentity()
	if pe and pe.vkind and pe.driver == player:get_player_name() then return pe end
end
local function cannot(e)
	if e.object:get_attach() then return S("Unload it from the trailer first") end
	for _, c in ipairs(e.object:get_children()) do
		local ce = c:get_luaentity()
		if ce and ce.vkind then return S("Unload the trailer first") end
	end
	if e.op and (e.op.on or e.op.standby) then return S("Send the operator off first") end
	if e.pass and next(e.pass) then return S("Passengers get out first") end
	if rockmech.owner_funded and storage:get_string(BROUGHT .. (e.uid or "")) ~= "1" then
		return S("The owner's equipment stays on site")
	end
end

local function leave(player, L)
	local name = player:get_player_name()
	if not enabled() then rockmech.notify(name, S("Only in single player")); return end
	local e = driving(player)
	if e then
		local why = cannot(e)
		if why then rockmech.notify(name, why); return end
	end
	local inv = player:get_inventory()
	local lists = {}
	for ln, list in pairs(inv:get_lists()) do
		local items = {}
		for _, st in ipairs(list) do
			if not st:is_empty() then items[#items + 1] = st:to_string() end
		end
		if #items > 0 then lists[ln] = items end
	end
	local cargo = {from = self_map(), to = L.map, inv = lists, hp = player:get_hp(), wall = os.time()}
	if e then cargo.veh = {kind = e.vkind, uid = e.uid, data = e:get_staticdata(), hp = e.hp} end
	if not (write(CARGO, core.serialize(cargo)) and write(TRAVEL, ("to = %s\nfrom = %s\n"):format(L.map, cargo.from))) then
		rockmech.notify(name, S("Could not save the trip"))
		write(TRAVEL, "")
		return
	end
	if e then
		local uid = e.uid
		V.registry_drop(uid)
		V.snapshot_clear(uid)
		storage:set_string("vhp:" .. uid, "")
		storage:set_string(BROUGHT .. uid, "")
		e.driver = nil
		player:set_detach()
		e.object:remove()
	end
	for ln in pairs(inv:get_lists()) do
		local sz = inv:get_size(ln)
		inv:set_list(ln, {})
		inv:set_size(ln, sz)
	end
	core.log("action", ("[rockmech] %s 往%s（%s）%s"):format(name, L.name, L.map, cargo.veh and ("，開 " .. cargo.veh.kind) or ""))
	core.request_shutdown(S("Going to @1…", L.name), false, 0)
end

-- 在哪個路底（車或人在路底前 10 m 內）
local function link_at(p)
	for _, L in ipairs(LINKS) do
		if built(L) then
			local a, l = local_of(L, p)
			if a >= -10 and a <= 4 and math.abs(l) <= ROAD_W / 2 + 2 and math.abs(p.y - link_y(L)) < 6 then return L end
		end
	end
end

local asked = {}     -- 玩家名稱 → 已經問過的出入口（走開才再問）
local function ask(player, L)
	local e = driving(player)
	local fs = {"formspec_version[6]size[9,4.2]",
		("label[0.5,0.7;%s]"):format(F(S("Go to @1?", L.name))),
		("textarea[0.5,1.2;8,1.6;;;%s]"):format(F(e and S("Your inventory and this vehicle go with you. Money is kept per map.")
			or S("Your inventory goes with you. Money is kept per map."))),
		("button_exit[0.5,3.0;3.8,0.9;go;%s]"):format(F(S("Go"))),
		("button_exit[4.7,3.0;3.8,0.9;stay;%s]"):format(F(S("Stay"))),
	}
	core.show_formspec(player:get_player_name(), FORM .. ":" .. L.i, table.concat(fs))
end
core.register_on_player_receive_fields(function(player, formname, fields)
	local i = formname:match("^" .. FORM .. ":(%d+)$")
	if not i then return end
	local L = LINKS[tonumber(i)]
	if L and fields.go then leave(player, L) end
	return true
end)

local ct = 0
core.register_globalstep(function(dtime)
	ct = ct + dtime
	if ct < 0.5 then return end
	ct = 0
	for _, player in ipairs(core.get_connected_players()) do
		local name = player:get_player_name()
		local L = link_at(player:get_pos())
		if L and asked[name] ~= L.i then
			asked[name] = L.i
			if enabled() then ask(player, L) else rockmech.notify(name, S("Only in single player")) end
		elseif not L then
			asked[name] = nil
		end
	end
end)
core.register_on_leaveplayer(function(player) asked[player:get_player_name()] = nil end)

---------------------------------------------------------------------------
-- 到了：等路底蓋好，放人、放車、背包加回去
---------------------------------------------------------------------------
local function arrive(player, cargo)
	local name = player:get_player_name()
	local L = LINKS[1]
	for _, x in ipairs(LINKS) do if x.map == cargo.from then L = x end end
	if not built(L) then return false end
	local gy = link_y(L)
	local spot = at(L, -16, -2)
	local yaw = math.atan2(L.d.x, -L.d.z)          -- 車頭朝 −d（往地圖裡面）
	asked[name] = L.i                              -- 剛到，別馬上問要不要回去
	player:set_pos({x = spot.x, y = gy + 1.5, z = spot.z})
	player:set_look_horizontal(yaw)
	player:set_physics_override({speed = rockmech.walk_speed or 1, jump = 1, gravity = 1})
	-- 背包：加回去（第一次來，這張地圖發的東西還在），放不下的掉在腳邊
	local inv = player:get_inventory()
	for ln, items in pairs(cargo.inv or {}) do
		local tl = inv:get_size(ln) > 0 and ln or "main"
		for _, s in ipairs(items) do
			local left = inv:add_item(tl, ItemStack(s))
			if not left:is_empty() then core.add_item({x = spot.x, y = gy + 1.5, z = spot.z}, left) end
		end
	end
	if cargo.hp and cargo.hp > 0 then player:set_hp(cargo.hp) end
	local v = cargo.veh
	if v and v.kind and core.registered_entities["rockmech:" .. v.kind] then
		local data = core.deserialize(v.data or "") or {}
		data.uid = v.uid or data.uid
		data.yaw = yaw
		data.wall = os.time()
		local a = data.ahs
		if type(a) == "table" then                  -- 自動駕駛的路線是那張地圖的，關掉、清掉
			a.on, a.rec, a.route, a.load, a.dump, a.bound, a.route_name, a.hopper, a.phase = false, false, nil, nil, nil, nil, nil, nil, nil
		end
		if data.uid then
			V.snapshot_clear(data.uid)
			storage:set_string(BROUGHT .. data.uid, "1")
			if v.hp and v.hp < 100 then
				storage:set_string("vhp:" .. data.uid, core.serialize({hp = v.hp, owner = data.owner, kind = v.kind}))
			end
		end
		-- 人先到，區塊跑起來了再放車、上車
		core.after(1, function()
			local p = core.get_player_by_name(name)
			local obj = core.add_entity({x = spot.x, y = gy + 2.6, z = spot.z}, "rockmech:" .. v.kind, core.serialize(data))
			local e = obj and obj:get_luaentity()
			if e and p and V.board_driver then V.board_driver(e, p) end
			core.log("action", ("[rockmech] %s 開 %s 到了（%d, %d）%s"):format(name, v.kind, spot.x, spot.z, obj and "" or "（車沒放成）"))
		end)
	end
	rockmech.notify(name, S("Arrived at @1", rockmech.link_here_name()))
	core.log("action", ("[rockmech] %s 從 %s 到了（%d, %d）"):format(name, cargo.from or "?", spot.x, spot.z))
	return true
end

-- 這張地圖的名稱（到達訊息用）：主選單的 georocker.conf title 是存檔名，地圖名稱另外寫在 kind
function rockmech.link_here_name()
	local c = Settings(WP .. "/georocker.conf")
	return c:get("kind") or c:get("title") or ""
end

core.register_on_joinplayer(function(player)
	local s = read(ARRIVE)
	if s and s ~= "" then
		storage:set_string(PENDING, s)
		write(ARRIVE, "")
	end
	if storage:get_string(PENDING) ~= "" then
		player:set_physics_override({speed = 0, jump = 0, gravity = 0})
	end
end)
local at_t = 0
core.register_globalstep(function(dtime)
	at_t = at_t + dtime
	if at_t < 1 then return end
	at_t = 0
	local s = storage:get_string(PENDING)
	if s == "" then return end
	local player = core.get_connected_players()[1]
	if not player then return end
	player:set_physics_override({speed = 0, jump = 0, gravity = 0})      -- 放好之前先別動（營地蓋好會放開）
	local cargo = core.deserialize(s)
	if not cargo then storage:set_string(PENDING, ""); return end
	-- 第一次來：小鎮蓋好、玩家被傳到小鎮之後（營地的載入畫面）才放
	if storage:get_string("village_ground") ~= "1" and cfg.village then return end
	if arrive(player, cargo) then storage:set_string(PENDING, "") end
end)

-- 測試用：rockmech_link_autotest = <地圖id> → 在那張地圖，路底蓋好就放一台卡車、玩家上車、直接出發（玩家不會設）
local auto = core.settings:get("rockmech_link_autotest")
if auto and auto ~= "" and auto == self_map() then
	local started = false
	core.register_globalstep(function()
		if started or storage:get_string(PENDING) ~= "" then return end
		local L = LINKS[1]
		local player = core.get_connected_players()[1]
		if not (player and built(L)) then return end
		started = true
		local name, y, sp = player:get_player_name(), link_y(L), at(L, -6, 0)
		player:set_pos({x = sp.x, y = y + 1.5, z = sp.z})
		core.after(2, function()
			local obj = core.add_entity({x = sp.x, y = y + 2.6, z = sp.z}, "rockmech:truck")
			core.after(1, function()
				local e, p = obj and obj:get_luaentity(), core.get_player_by_name(name)
				if not (e and p) then core.log("error", "[rockmech] link autotest: no truck"); return end
				V.set_owner(e, name)
				V.board_driver(e, p)
				p:get_inventory():add_item("main", "default:torch 7")
				core.after(3, function() leave(p, L) end)
			end)
		end)
	end)
end

---------------------------------------------------------------------------
-- 工程設計圖（survey.lua）標出來：{{x, z, name, line}, …}
function rockmech.link_points()
	local out = {}
	for _, L in ipairs(LINKS) do
		local s = storage:get_string("link_line_" .. L.i)
		out[#out + 1] = {x = L.x, z = L.z, name = L.name, line = built(L) and s ~= "" and core.deserialize(s) or nil}
	end
	return out
end
rockmech.link_debug = {links = LINKS, build = build_link, built = built, leave = leave, arrive = arrive, link_at = link_at,
	cannot = cannot, at = at, link_y = link_y, files = {travel = TRAVEL, cargo = CARGO, arrive = ARRIVE}}
