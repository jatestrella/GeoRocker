-- rockmech/survey.lua
-- 隧道定線（單機版）：測量樁、雷射導線儀、工程設計圖。幾何在 surveygeom.lua。
--   測量樁：放在地上（人、車可以穿過）。右鍵選單：改名、座標、鎖定開關（每根各自切換）。
--     鎖定（預設）：徒手、爆破、坍方的碎石都弄不掉；誤敲提示。不鎖定：徒手敲得掉、炸得掉、碎石流進來壓掉，樁（和導線儀）回到背包。
--   雷射導線儀：拿著對測量樁按右鍵裝到樁頂（不能單獨放）。選單設方位角、坡度，或從清單選一根樁自動瞄準（隔著山也行，用座標算）。
--     雷射從樁頂沿設定的方向射到第一個擋住的方塊（岩面、碎石），岩面上一個紅點。只在玩家附近顯示（每秒更新）。
--     鑽堡在雷射線附近：孔網對齊雷射線（左右、設計底板），HUD 顯示偏差（vehicle_jumbo.lua 呼叫 rockmech.survey.guide）。
--   工程設計圖（rockmech_tunnel_design 的地圖開局放在背包）：平面圖（開工前的地形，即時標出測量樁、雷射線、玩家）、縱斷面（地表線、隧道）、參數表。
--     地圖開局在兩端各放一根鎖定的測量樁（翻山道路蓋好之後）。
-- 測量樁的清單存在 mod storage（區塊沒載入也列得出來、畫得到平面圖上）。

local S = rockmech.S
local E = core.formspec_escape
local cfg = rockmech.cfg
local storage = rockmech.collapse.storage
local G = dofile(core.get_modpath("rockmech") .. "/surveygeom.lua")

local STAKE, LASER = "rockmech:survey_stake", "rockmech:tunnel_laser"
local DESIGN = "rockmech:tunnel_design"
local FORM, FORM_D = "rockmech:survey_stake", "rockmech:tunnel_design"
local KEY = "survey_stakes"
local MAX_LEN = 1500        -- 雷射最遠 (m)
local SHOW_R = 64           -- 玩家這個距離內的那段雷射才顯示 (m)
local SEG = 16              -- 雷射一段幾 m（一段一個物件）
local GUIDE_LAT, GUIDE_Y = 12, 10   -- 鑽堡離雷射線橫向、高程差在這以內才對齊

rockmech.survey = {geom = G}

---------------------------------------------------------------- 清單
local list = core.deserialize(storage:get_string(KEY)) or {}   -- 位置字串 → {n = 名稱, lock = bool, laser = bool, az, gr, hit = 雷射長度}
local function save() storage:set_string(KEY, core.serialize(list)) end
local function key_of(pos) return core.pos_to_string(vector.round(pos)) end

-- 四種方塊：有沒有導線儀 × 鎖不鎖定（狀態都換方塊，不會觸發 on_destruct）
local function node_name(laser, lock)
	return STAKE .. (laser and "_laser" or "") .. (lock and "" or "_open")
end
local VARIANT = {}
for _, l in ipairs({false, true}) do for _, k in ipairs({false, true}) do VARIANT[node_name(l, k)] = {laser = l, lock = k} end end

local function set_infotext(pos, st)
	core.get_meta(pos):set_string("infotext", st.n .. (st.laser and ("\n" .. S("Tunnel laser") .. " " ..
		S("@1°  @2%", ("%.1f"):format(st.az or 0), ("%.1f"):format(st.gr or 0))) or ""))
end
local function refresh(pos, st)
	local n = core.get_node(pos)
	local want = node_name(st.laser, st.lock)
	if n.name ~= want and VARIANT[n.name] then core.swap_node(pos, {name = want, param2 = n.param2}) end
	set_infotext(pos, st)
	save()
end

-- 拿回來的東西：給附近的玩家（單機只有一位），背包滿或沒人就掉在原地
local function give_back(pos, items)
	local best, bd
	for _, p in ipairs(core.get_connected_players()) do
		local d = vector.distance(p:get_pos(), pos)
		if not bd or d < bd then best, bd = p, d end
	end
	for _, it in ipairs(items) do
		local left = ItemStack(it)
		if best then left = best:get_inventory():add_item("main", left) end
		if not left:is_empty() then core.add_item(vector.add(pos, {x = 0, y = 0.5, z = 0}), left) end
	end
end

local function new_name()
	local n = (tonumber(storage:get_string("survey_stake_n")) or 0) + 1
	storage:set_string("survey_stake_n", tostring(n))
	return S("Stake @1", n)
end

local function register_stake(pos, name, lock)
	local st = {n = name or new_name(), lock = lock ~= false, laser = false}
	list[key_of(pos)] = st
	return st
end

---------------------------------------------------------------- 雷射（顯示）
local beams = {}     -- 樁的位置字串 → {segs = {[k] = obj}, dot = obj}
local function clear_beam(k)
	local b = beams[k]
	if not b then return end
	for _, o in pairs(b.segs) do o:remove() end
	if b.dot then b.dot:remove() end
	beams[k] = nil
end

core.register_entity("rockmech:laser_beam", {
	initial_properties = {
		visual = "cube", physical = false, pointable = false, static_save = false,
		collisionbox = {0, 0, 0, 0, 0, 0}, glow = 14, shaded = false,
		textures = {"[fill:1x1:#ff2a1a", "[fill:1x1:#ff2a1a", "[fill:1x1:#ff2a1a", "[fill:1x1:#ff2a1a", "[fill:1x1:#ff2a1a", "[fill:1x1:#ff2a1a"},
		visual_size = {x = 0.035, y = 0.035, z = 1},
	},
	on_activate = function(self, sd) if sd ~= "ok" then self.object:remove() end end,
})

-- 雷射打到哪裡：沿光束每 0.5 m 看一格，碰到擋住的方塊（不能穿過的）就停；沒載入的區塊先從存檔載入，還是沒有（沒生成）也停
local function trace(O, D)
	local last
	for t = 0.6, MAX_LEN, 0.5 do
		local p = {x = math.floor(O.x + D.x * t + 0.5), y = math.floor(O.y + D.y * t + 0.5), z = math.floor(O.z + D.z * t + 0.5)}
		local k = p.x .. ":" .. p.y .. ":" .. p.z
		if k ~= last then
			last = k
			local n = core.get_node(p).name
			if n == "ignore" then
				core.load_area(p)
				n = core.get_node(p).name
				if n == "ignore" then return t, false end
			end
			if not rockmech.vehicles.passable(n) then return t, true end
		end
	end
	return MAX_LEN, false
end

local function show_beam(k, st, players)
	local pos = core.string_to_pos(k)
	local O, D = G.origin(pos), G.dir(st.az or 0, st.gr or 0)
	-- 先看有沒有玩家可能在雷射附近（用上次的長度），沒有就不追
	local near = false
	for _, pl in ipairs(players) do
		local along, right, y = G.offset(O, D, pl:get_pos())
		if along and along > -SHOW_R and along < (st.hit or MAX_LEN) + SHOW_R and math.abs(right) < SHOW_R and math.abs(pl:get_pos().y - y) < SHOW_R then
			near = true
		end
	end
	if not near then clear_beam(k); return end
	local L, hit = trace(O, D)
	if math.abs((st.hit or -1) - L) > 0.4 then st.hit = math.floor(L * 2 + 0.5) / 2; save() end
	-- 要顯示的段：每位玩家最近點前後 SHOW_R
	local want = {}
	for _, pl in ipairs(players) do
		local pp = pl:get_pos()
		local h = math.sqrt(D.x * D.x + D.z * D.z)
		local along = G.offset(O, D, pp)
		local t = along / h      -- 沿光束（含坡度）
		local q = vector.add(O, vector.multiply(D, math.max(0, math.min(L, t))))
		if vector.distance(q, pp) < SHOW_R then
			for s = math.max(0, math.floor((t - SHOW_R) / SEG)), math.floor(math.min(L, t + SHOW_R) / SEG) do want[s] = true end
		end
	end
	local b = beams[k] or {segs = {}}
	beams[k] = b
	local rot = vector.dir_to_rotation(D)
	for s, o in pairs(b.segs) do
		if not want[s] or not o:get_pos() then o:remove(); b.segs[s] = nil end
	end
	for s in pairs(want) do
		local t0, t1 = s * SEG, math.min(L, (s + 1) * SEG)
		if t1 > t0 + 0.05 then
			local o = b.segs[s]
			local mid = vector.add(O, vector.multiply(D, (t0 + t1) / 2))
			if not o then
				o = core.add_entity(mid, "rockmech:laser_beam", "ok")
				b.segs[s] = o
			end
			if o then
				o:set_pos(mid)
				o:set_rotation(rot)
				o:set_properties({visual_size = {x = 0.035, y = 0.035, z = t1 - t0}})
			end
		end
	end
	-- 岩面上的紅點
	local seen = false
	local H = vector.add(O, vector.multiply(D, L - 0.08))
	for _, pl in ipairs(players) do if vector.distance(pl:get_pos(), H) < SHOW_R then seen = true end end
	if hit and seen then
		if not b.dot or not b.dot:get_pos() then b.dot = core.add_entity(H, "rockmech:laser_beam", "ok") end
		if b.dot then
			b.dot:set_pos(H)
			b.dot:set_rotation(rot)
			b.dot:set_properties({visual_size = {x = 0.18, y = 0.18, z = 0.02}})
		end
	elseif b.dot then
		b.dot:remove(); b.dot = nil
	end
end

local tick = 0
core.register_globalstep(function(dtime)
	tick = tick + dtime
	if tick < 1 then return end
	tick = 0
	local players = core.get_connected_players()
	for k, st in pairs(list) do
		if st.laser and #players > 0 then show_beam(k, st, players) else clear_beam(k) end
	end
	for k in pairs(beams) do if not (list[k] and list[k].laser) then clear_beam(k) end end
end)

---------------------------------------------------------------- 給鑽堡用：附近的雷射線
-- P：車身中心；回傳 {O, D, name, k}（離得最近的那條），沒有就 nil
function rockmech.survey.lines_near(P)
	local best, bd
	for k, st in pairs(list) do
		if st.laser then
			local O, D = G.origin(core.string_to_pos(k)), G.dir(st.az or 0, st.gr or 0)
			local along, right, y = G.offset(O, D, P)
			if along and along > -30 and along < (st.hit or MAX_LEN) + 30 and math.abs(right) <= GUIDE_LAT and math.abs(P.y - y) <= GUIDE_Y then
				if not bd or math.abs(right) < bd then best, bd = {O = O, D = D, name = st.n, k = k}, math.abs(right) end
			end
		end
	end
	return best
end

---------------------------------------------------------------- 測量樁
local BAND = "[fill:16x16:#f2f2f2^[fill:16x3:0,6:#d02020^[fill:16x3:0,12:#d02020"
local HEAD_TEX = "^[fill:16x5:0,0:#e0a818^[fill:16x1:0,4:#303030"
local POST = {-0.06, -0.5, -0.06, 0.06, 0.3, 0.06}

local function can_dig(pos, digger)
	local st = list[key_of(pos)]
	if st and st.lock then
		if digger and digger:is_player() then rockmech.notify(digger:get_player_name(), S("This survey stake is locked (right-click to unlock)")) end
		return false
	end
	return true
end

local function on_destruct(pos)
	local k = key_of(pos)
	local st = list[k]
	local v = VARIANT[core.get_node(pos).name]
	local items = {STAKE}
	if (st and st.laser) or (v and v.laser) then items[#items + 1] = LASER end
	list[k] = nil
	clear_beam(k)
	save()
	core.after(0, give_back, pos, items)
end

local show_stake   -- 選單（下面）

for name, v in pairs(VARIANT) do
	local boxes = {POST}
	boxes[#boxes + 1] = v.laser and {-0.13, 0.3, -0.17, 0.13, 0.5, 0.17} or {-0.09, 0.3, -0.09, 0.09, 0.36, 0.09}
	local g = v.lock and {rockmech_by_hand = 1, blocks_rubble = 1} or {rockmech_by_hand = 1, rubble_breaks = 1}
	if name ~= STAKE then g.not_in_creative_inventory = 1 end
	core.register_node(name, {
		description = S("Survey stake"),
		_tt_help = S("Marks a point for the tunnel line; mount a tunnel laser on it"),
		drawtype = "nodebox", paramtype = "light", sunlight_propagates = true,
		walkable = false, is_ground_content = false, floodable = false,
		node_box = {type = "fixed", fixed = boxes},
		selection_box = {type = "fixed", fixed = {{-0.18, -0.5, -0.18, 0.18, 0.5, 0.18}}},
		tiles = {v.laser and (BAND .. HEAD_TEX) or BAND},
		inventory_image = "[fill:16x16:#00000000^[fill:2x13:7,3:#f2f2f2^[fill:2x2:7,5:#d02020^[fill:2x2:7,9:#d02020^[fill:4x2:6,2:#d02020",
		wield_image = "[fill:16x16:#00000000^[fill:2x13:7,3:#f2f2f2^[fill:2x2:7,5:#d02020^[fill:2x2:7,9:#d02020^[fill:4x2:6,2:#d02020",
		groups = g,
		drop = "",
		after_place_node = function(pos, placer)
			local st = register_stake(pos)
			refresh(pos, st)
		end,
		can_dig = can_dig,
		on_destruct = on_destruct,
		on_blast = function(pos)
			local st = list[key_of(pos)]
			if st and st.lock then return end
			core.remove_node(pos)
		end,
		on_rightclick = function(pos, node, clicker, itemstack)
			if not clicker or not clicker:is_player() then return itemstack end
			local st = list[key_of(pos)]
			if not st then st = register_stake(pos); refresh(pos, st) end
			if itemstack:get_name() == LASER and not st.laser then
				st.laser = true
				local yaw = clicker:get_look_horizontal()
				st.az, st.gr = math.floor(math.deg(-yaw) % 360 + 0.5) % 360, 0
				st.hit = nil
				refresh(pos, st)
				itemstack:take_item()
				rockmech.notify(clicker:get_player_name(), S("Tunnel laser mounted on @1", st.n))
				show_stake(clicker:get_player_name(), pos)
				return itemstack
			end
			show_stake(clicker:get_player_name(), pos)
			return itemstack
		end,
	})
end

core.register_craftitem(LASER, {
	description = S("Tunnel laser") .. "\n" .. S("Right-click a survey stake to mount it; set azimuth and grade, or aim at another stake"),
	inventory_image = "[fill:16x16:#00000000^[fill:10x6:3,6:#e0a818^[fill:10x1:3,11:#303030^[fill:2x2:13,8:#ff2a1a",
	stack_max = 10,
	on_place = function(itemstack, placer, pt)
		if pt and pt.under then
			local n = core.get_node(pt.under)
			local def = core.registered_nodes[n.name]
			if VARIANT[n.name] and def and def.on_rightclick then return def.on_rightclick(pt.under, n, placer, itemstack) end
		end
		if placer and placer:is_player() then rockmech.notify(placer:get_player_name(), S("Mount the tunnel laser on a survey stake")) end
		return itemstack
	end,
})

---------------------------------------------------------------- 樁的選單
local open_at = {}    -- 玩家名 → {pos, targets = {k...}}
local function fmt(v) return ("%.1f"):format(v) end

show_stake = function(pname, pos)
	local k = key_of(pos)
	local st = list[k]
	if not st then return end
	local W = 10.5
	local fs = {}
	local function add(s) fs[#fs + 1] = s end
	local y = 0.6
	add(("label[0.5,%.2f;%s]"):format(y, E(S("Survey stake"))))
	add(("label[5.5,%.2f;%s]"):format(y, E(S("Position @1", ("(%d, %d, %d)"):format(pos.x, pos.y, pos.z)))))
	y = y + 0.6
	add(("field[0.5,%.2f;6,0.8;name;;%s]button[6.7,%.2f;3.3,0.8;rename;%s]"):format(y, E(st.n), y, E(S("Rename"))))
	y = y + 1.1
	add(("button[0.5,%.2f;4.5,0.8;lock;%s]"):format(y, E(st.lock and S("Locked: on") or S("Locked: off"))))
	add(("label[5.3,%.2f;%s]"):format(y + 0.4, E(st.lock and S("Cannot be dug, blasted or buried") or S("Can be dug; blasts and rubble remove it"))))
	y = y + 1.2
	local targets = {}
	if st.laser then
		add(("box[0.5,%.2f;%.2f,0.04;#888888]"):format(y - 0.2, W - 1))
		add(("label[0.5,%.2f;%s]"):format(y + 0.2, E(S("Tunnel laser"))))
		y = y + 0.7
		add(("field[0.5,%.2f;3,0.8;az;%s;%s]field[3.8,%.2f;3,0.8;gr;%s;%s]button[7.1,%.2f;2.9,0.8;set;%s]"):format(
			y + 0.3, E(S("Azimuth (°)")), fmt(st.az or 0), y + 0.3, E(S("Grade (%)")), fmt(st.gr or 0), y + 0.3, E(S("Apply"))))
		y = y + 1.4
		local names = {}
		for k2, s2 in pairs(list) do
			if k2 ~= k then targets[#targets + 1] = {k = k2, d = vector.distance(pos, core.string_to_pos(k2)), n = s2.n} end
		end
		table.sort(targets, function(a, b) return a.d < b.d end)
		for _, t in ipairs(targets) do names[#names + 1] = E(S("@1 (@2 m)", t.n, ("%d"):format(math.floor(t.d + 0.5)))) end
		add(("label[0.5,%.2f;%s]"):format(y, E(S("Aim at a stake"))))
		y = y + 0.4
		if #targets > 0 then
			add(("dropdown[0.5,%.2f;6,0.8;target;%s;1;true]button[6.7,%.2f;3.3,0.8;aim;%s]"):format(y, table.concat(names, ","), y, E(S("Aim"))))
		else
			add(("label[0.5,%.2f;%s]"):format(y + 0.4, E(S("No other survey stakes"))))
		end
		y = y + 1.1
		add(("button[0.5,%.2f;4.5,0.8;unmount;%s]"):format(y, E(S("Take off the laser"))))
		local hit = st.hit and S("Beam @1 m", ("%d"):format(math.floor(st.hit + 0.5))) or ""
		add(("label[5.3,%.2f;%s]"):format(y + 0.4, E(hit)))
		y = y + 1.1
	end
	add(("button_exit[%.2f,%.2f;2.5,0.8;close;%s]"):format(W - 3, y, E(S("Close"))))
	open_at[pname] = {pos = pos, targets = targets}
	core.show_formspec(pname, FORM, ("formspec_version[6]size[%.2f,%.2f]"):format(W, y + 1.2) .. table.concat(fs))
end

core.register_on_player_receive_fields(function(player, formname, fields)
	if formname ~= FORM then return end
	local pname = player:get_player_name()
	local o = open_at[pname]
	if not o then return true end
	if fields.quit or fields.close then open_at[pname] = nil; return true end
	local pos = o.pos
	local st = list[key_of(pos)]
	if not st or vector.distance(player:get_pos(), pos) > 12 then open_at[pname] = nil; return true end
	if fields.rename or fields.key_enter_field == "name" then
		local n = (fields.name or ""):gsub("[%c]", ""):sub(1, 40)
		if n ~= "" then st.n = n end
	end
	if fields.lock then st.lock = not st.lock end
	if st.laser then
		if fields.set or fields.key_enter_field == "az" or fields.key_enter_field == "gr" then
			local az, gr = tonumber(fields.az or ""), tonumber(fields.gr or "")
			if az then st.az = math.floor((az % 360) * 10 + 0.5) / 10 end
			if gr then st.gr = math.floor(math.max(-30, math.min(30, gr)) * 10 + 0.5) / 10 end
			st.hit = nil
		end
		if fields.aim then
			local t = o.targets[tonumber(fields.target or "") or 0]
			local tp = t and list[t.k] and core.string_to_pos(t.k)
			if tp then
				st.az, st.gr = G.aim(pos, tp)
				st.hit = nil
				rockmech.notify(pname, S("Aimed at @1: azimuth @2°, grade @3%", t.n, fmt(st.az), fmt(st.gr)))
			end
		end
		if fields.unmount then
			st.laser, st.hit = false, nil
			clear_beam(key_of(pos))
			give_back(pos, {LASER})
		end
	end
	refresh(pos, st)
	show_stake(pname, pos)
	return true
end)

---------------------------------------------------------------- 設計：兩端的樁、工程設計圖
local D = cfg.tunnel_design
local ends      -- {{p, name}, {p, name}}
if D then
	local a, b = D.a, D.b
	local ns = math.abs(b.z - a.z) >= math.abs(b.x - a.x)
	local function nm(p, q)
		if ns then return p.z > q.z and S("North portal") or S("South portal") end
		return p.x > q.x and S("East portal") or S("West portal")
	end
	ends = {{p = a, n = nm(a, b)}, {p = b, n = nm(b, a)}}
end

if D and cfg.solo then
	-- 兩端各一根鎖定的測量樁：翻山道路（有的話）蓋好之後放
	local PLACED = "design_stakes"
	local placing = false
	local function place_ends()
		placing = true
		local left = #ends
		for _, e in ipairs(ends) do
			core.emerge_area(e.p, e.p, function(_, _, remaining)
				if remaining > 0 then return end
				-- 不蓋掉路面：設計那一格不是空的就往上找（最多 3 格）
				local p = vector.copy(e.p)
				for _ = 1, 3 do
					if rockmech.air_like(core.get_node(p).name) then break end
					p.y = p.y + 1
				end
				core.set_node(p, {name = node_name(false, true)})
				local st = register_stake(p, e.n, true)
				set_infotext(p, st)
				save()
				left = left - 1
				if left == 0 then storage:set_string(PLACED, "1"); placing = false end
			end)
		end
	end
	local pt = 0
	core.register_globalstep(function(dtime)
		pt = pt + dtime
		if pt < 5 then return end
		pt = 0
		if placing or storage:get_string(PLACED) == "1" then return end
		if cfg.pass_road and storage:get_string("pass_road") ~= "1" then return end
		place_ends()
	end)
	-- 開局：工程設計圖
	core.register_on_newplayer(function(player)
		local left = player:get_inventory():add_item("main", ItemStack(DESIGN))
		if not left:is_empty() then core.add_item(player:get_pos(), left) end
	end)
end

-- 工程設計圖的畫面
local function design_formspec(player)
	local a, b = D.a, D.b
	local fs = {"formspec_version[6]size[21,12.6]"}
	local function add(s) fs[#fs + 1] = s end
	add("label[0.4,0.5;" .. E(S("Tunnel design drawing")) .. "]")
	-- 平面圖
	local PX, PY, PW = 0.4, 1.0, 11
	local half = D.map and D.map.half or 960
	local function mp(x, z) return PX + (x + half) / (2 * half) * PW, PY + (half - z) / (2 * half) * PW end
	local function inside(x, z) return math.abs(x) < half and math.abs(z) < half end
	local function dot(x, z, sz, col)
		if not inside(x, z) then return end
		local u, v = mp(x, z)
		add(("box[%.3f,%.3f;%.3f,%.3f;%s]"):format(u - sz / 2, v - sz / 2, sz, sz, col))
	end
	local function dotted(p, q, step, sz, col)
		local L = math.sqrt((q.x - p.x) ^ 2 + (q.z - p.z) ^ 2)
		local n = math.max(1, math.floor(L / step))
		for i = 0, n do dot(p.x + (q.x - p.x) * i / n, p.z + (q.z - p.z) * i / n, sz, col) end
	end
	if D.map then
		add(("image[%.2f,%.2f;%.2f,%.2f;%s]"):format(PX, PY, PW, PW, D.map.tex))
	else
		add(("box[%.2f,%.2f;%.2f,%.2f;#d8e4d0]"):format(PX, PY, PW, PW))
	end
	dotted(a, b, 2 * half / PW * 0.07, 0.07, "#1e50c8")
	if cfg.village_site then
		local u, v = mp(cfg.village_site.x, cfg.village_site.z)
		add(("label[%.2f,%.2f;%s]"):format(u + 0.3, v, E(S("Town"))))
	end
	-- 地磅站（外運，haulroad.lua）和接過去的路
	if rockmech.haul_gates then
		for _, g in ipairs(rockmech.haul_gates()) do
			if g.line then
				for i = 1, #g.line, 4 do dot(g.line[i][1], g.line[i][2], 0.06, "#5a5a5a") end
			end
			dot(g.x, g.z, 0.24, "#2a6a9a")
			if inside(g.x, g.z) then
				local u, v = mp(g.x, g.z)
				add(("label[%.2f,%.2f;%s]"):format(u + 0.2, v, E(cfg.spoil and S("Weighbridge (haul spoil)") or S("Weighbridge"))))
			end
		end
	end
	-- 相連地圖的出入口（link.lua）：路、路底，字寫在點的下面（旁邊常有地磅站）
	if rockmech.link_points then
		for _, g in ipairs(rockmech.link_points()) do
			if g.line then
				for i = 1, #g.line, 4 do dot(g.line[i][1], g.line[i][2], 0.06, "#5a5a5a") end
			end
			dot(g.x, g.z, 0.24, "#2a5a9a")
			if inside(g.x, g.z) then
				local u, v = mp(g.x, g.z)
				add(("label[%.2f,%.2f;%s]"):format(u - 0.6, v + 0.45, E(S("To @1", g.name))))
			end
		end
	end
	-- 測量樁、雷射線
	for k, st in pairs(list) do
		local p = core.string_to_pos(k)
		if st.laser then
			local dir = G.dir(st.az or 0, st.gr or 0)
			local L = st.hit or 60
			dotted(p, {x = p.x + dir.x * L, z = p.z + dir.z * L}, 2 * half / PW * 0.05, 0.05, "#ff2a1a")
		end
		dot(p.x, p.z, 0.16, st.laser and "#e0a818" or "#ffffff")
		if inside(p.x, p.z) then
			local u, v = mp(p.x, p.z)
			add(("label[%.2f,%.2f;%s]"):format(u + 0.15, v - 0.2, E(st.n)))
		end
	end
	-- 玩家
	local pp = player:get_pos()
	local yaw = player:get_look_horizontal()
	for i = 1, 3 do dot(pp.x - math.sin(yaw) * i * 12, pp.z + math.cos(yaw) * i * 12, 0.07, "#ff8c00") end
	dot(pp.x, pp.z, 0.2, "#ff8c00")
	-- 比例尺、指北
	add(("box[%.2f,%.2f;%.3f,0.06;#202020]label[%.2f,%.2f;200 m]"):format(PX + 0.3, PY + PW - 0.4, 200 / (2 * half) * PW, PX + 0.3, PY + PW - 0.65))
	add(("label[%.2f,%.2f;%s]"):format(PX + PW - 0.7, PY + 0.35, E(S("N ↑"))))

	-- 縱斷面：a（左）→ b（右）
	local QX, QY, QW, QH = 12, 1.0, 8.6, 4.4
	local L = math.sqrt((b.x - a.x) ^ 2 + (b.z - a.z) ^ 2)
	local M = math.max(40, L * 0.06)
	local ux, uz = (b.x - a.x) / L, (b.z - a.z) / L
	local N = 86
	local gys, ymax, ymin = {}, -math.huge, math.min(a.y, b.y) - 20
	local st_ = rockmech.stress
	for i = 0, N do
		local s = -M + (L + 2 * M) * i / N
		local x, z = a.x + ux * s, a.z + uz * s
		local gy = (cfg.surface_y or 0) + st_.terrain_rise(cfg, math.floor(x + 0.5), math.floor(z + 0.5))
		gys[i] = gy
		ymax = math.max(ymax, gy)
	end
	ymax = ymax + 15
	local function qp(s, y) return QX + (s + M) / (L + 2 * M) * QW, QY + (ymax - y) / (ymax - ymin) * QH end
	add(("box[%.2f,%.2f;%.2f,%.2f;#eef3f8]"):format(QX, QY, QW, QH))
	local cw = QW / N
	for i = 0, N do
		local u, v = qp(-M + (L + 2 * M) * i / N, gys[i])
		if v < QY + QH then add(("box[%.3f,%.3f;%.3f,%.3f;#c8b48c]"):format(u - cw / 2, v, cw + 0.01, QY + QH - v)) end
	end
	for i = 0, 60 do
		local s = L * i / 60
		local y = a.y + (b.y - a.y) * s / L
		local u, v0 = qp(s, y)
		local _, v1 = qp(s, y + D.h)
		add(("box[%.3f,%.3f;%.3f,%.3f;#1e50c8]"):format(u - QW / 120, v1, QW / 60 + 0.005, v0 - v1))
	end
	do
		local u, v = qp(0, a.y + D.h)
		add(("label[%.2f,%.2f;%s]"):format(math.max(QX, u - 0.5), v - 0.35, E(ends[1].n)))
		u, v = qp(L, b.y + D.h)
		add(("label[%.2f,%.2f;%s]"):format(math.min(QX + QW - 1.3, u - 0.5), v - 0.35, E(ends[2].n)))
	end
	-- 玩家在隧道線附近：縱斷面上標出來
	local O = {x = a.x, y = a.y, z = a.z}
	local along, right = G.offset(O, {x = ux, y = 0, z = uz}, pp)
	if along and along > -M and along < L + M and math.abs(right) < 40 and pp.y > ymin and pp.y < ymax then
		local u, v = qp(along, pp.y)
		add(("box[%.3f,%.3f;0.16,0.16;#ff8c00]"):format(u - 0.08, v - 0.08))
	end
	add(("label[%.2f,%.2f;%s]"):format(QX, QY + QH + 0.35, E(S("Longitudinal section (vertical × @1)",
		("%.1f"):format(((ymax - ymin) / QH) > 0 and ((L + 2 * M) / QW) / ((ymax - ymin) / QH) or 1)))))

	-- 參數表
	local az, gr = G.aim(a, b)
	local y = QY + QH + 1.1
	local rows = {
		ends[1].n .. "  " .. ("(%d, %d, %d)"):format(a.x, a.y, a.z),
		ends[2].n .. "  " .. ("(%d, %d, %d)"):format(b.x, b.y, b.z),
		S("Length @1 m", ("%d"):format(math.floor(L + 0.5))),
		S("Azimuth @1° (@2 → @3)", fmt(az), ends[1].n, ends[2].n),
		S("Grade @1%", ("%.2f"):format(gr)),
		S("Section @1 m wide × @2 m high", ("%g"):format(D.w), ("%g"):format(D.h)),
		S("Floor = the first cell above the road (where the stake stands)"),
	}
	for _, r in ipairs(rows) do
		add(("label[%.2f,%.2f;%s]"):format(QX, y, E(r)))
		y = y + 0.5
	end
	add("button_exit[18.2,11.6;2.4,0.8;close;" .. E(S("Close")) .. "]")
	return table.concat(fs)
end

local function open_design(itemstack, user)
	if not D then
		if user and user:is_player() then rockmech.notify(user:get_player_name(), S("This map has no tunnel design")) end
		return itemstack
	end
	if user and user:is_player() then core.show_formspec(user:get_player_name(), FORM_D, design_formspec(user)) end
	return itemstack
end

core.register_craftitem(DESIGN, {
	description = S("Tunnel design drawing") .. "\n" .. S("Plan, longitudinal section and design parameters"),
	inventory_image = "[fill:16x16:#00000000^[fill:14x11:1,3:#2a5aa0^[fill:12x1:2,6:#d8e4ff^[fill:1x7:8,4:#d8e4ff^[fill:5x1:3,10:#d8e4ff",
	stack_max = 1,
	groups = {not_in_creative_inventory = 1},
	on_use = open_design,
	on_secondary_use = open_design,
	on_place = function(itemstack, placer, pt)
		local n = pt and pt.under and core.get_node(pt.under)
		local def = n and core.registered_nodes[n.name]
		if def and def.on_rightclick and not (placer and placer:get_player_control().sneak) then
			return def.on_rightclick(pt.under, n, placer, itemstack, pt)
		end
		return open_design(itemstack, placer)
	end,
})

rockmech.survey.list = function() return list end
rockmech.survey.ends = ends
-- 測試用
rockmech.survey.debug = {trace = trace, show_beam = show_beam, beams = beams, design_formspec = D and design_formspec,
	refresh = refresh, node_name = node_name, save = save}
