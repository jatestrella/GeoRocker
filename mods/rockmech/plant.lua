-- rockmech/plant.lua
-- 排矸站（預選拋廢，pre-sorting plant；原本叫選礦場）：坑口先把矸石拋掉，少運廢石、省破碎站的處理費。放在平地上，朝玩家的方向挖一個和破碎站一樣的受料倉（crusher.lua 的
-- rockmech.hopper_lib），機身左右各一座 6 m 高的儲料塔：一座出精煤、一座出矸石。
-- 分選（重介質分選的分配曲線簡化成兩個數）：原料裡的煤有 rockmech_plant_recovery 進精煤，
-- 矸石有 rockmech_plant_misplaced 混進精煤，其餘進矸石。品位 30% 的原料 → 精煤約 80%、矸石約 2%。
-- 放料臂（裝車溜槽）：每座塔頂外側一支會轉的放料臂，有斗的車（卡車、礦卡）停在 rockmech_plant_reach m 內不動，
-- 放料臂就轉過去、伸到車斗上方放料；附近沒有車就放到搆得到的皮帶上（conveyor.lua）。不會倒在地上或旁邊的漏斗，
-- 所以就算蓋在破碎站、廢石場旁邊，還是要用卡車或皮帶搬。兩座塔任何一座滿了就停止吃料。
-- 選礦場本身不收錢也不付錢：精煤載去破碎站賣，矸石載去廢石場（破碎站切換成廢石場）丟。
-- 銅礦（浸染狀，挑不出純礦塊）：預選拋廢（copper.lua 的 sort）——低於玩家設的門檻品位的拋成廢石，
-- 一座塔出高品位銅礦石、一座出廢石（都是銅礦碎石，記含銅量）。舊存檔塔裡的精礦照精礦放完。

local cfg = rockmech.cfg
local S = rockmech.S
local V = rockmech.vehicles
local H = rockmech.hopper_lib
local NLEV = V.NLEV

local PLANT, CHUTE = "rockmech:plant", "rockmech:plant_chute"
local BIN = {p = "rockmech:plant_bin_p", r = "rockmech:plant_bin_r"}
local BIN_FULL = {p = "rockmech:plant_bin_p_full", r = "rockmech:plant_bin_r_full"}   -- 整層裝滿料
-- 存量顯示：每層再分 8 格（料位線），BIN_STAGE[side][e] 是裝了 e/8 的那一層（0 = 空、8 = 滿）
local FILL_STEPS = 8
local BIN_STAGE, IS_BIN = {}, {}
for _, k in ipairs({"p", "r"}) do
	BIN_STAGE[k], IS_BIN[k] = {[0] = BIN[k], [FILL_STEPS] = BIN_FULL[k]}, {}
	for e = 1, FILL_STEPS - 1 do BIN_STAGE[k][e] = BIN[k] .. "_" .. e end
	for e = 0, FILL_STEPS do IS_BIN[k][BIN_STAGE[k][e]] = true end
end
local TOWER_H = 6           -- 塔高 (m)，放料臂的轉軸在塔頂外側
local BOOM = "rockmech:plant_boom"
local BOOM_REST = 3         -- 沒車時放料臂朝外伸出多長 (m)
local STALL_T = 10          -- 連續停機多久才算停機 (s)
local TOWER_OFF = 4         -- 塔中心離機身中心（左右）
-- 塔的名稱（方塊說明用）：多種礦的地圖每座選的礦不一樣，產品塔就叫「產品」
local SIDES = {{key = "p", s = 1, label = rockmech.multi_ore() and S("Product") or S(cfg.main_ore.product or "Clean coal")},
	{key = "r", s = -1, label = S("Rejects")}}

-- 選礦場選的礦（meta 的 ore，沒選過是這張地圖的主要礦，見 economy.lua）；別種礦跟廢石一起進廢料塔
local function main_ore()
	return cfg.main_ore      -- 這張地圖的主要礦（config.lua 的 rockmech_ores）：塔的顏色
end
local function ore_of(meta) return rockmech.facility_ore(meta) end
-- 銅的門檻品位（玩家在右鍵選單選的，沒選過是 metal.cutoff）
function rockmech.plant_cutoff(meta, ore)
	local v = meta:get_float("cutoff")
	return v > 0 and v or ore.metal.cutoff
end
local function side_label(sd, ore)
	if ore.metal then return sd.key == "p" and S(ore.product) or S("Waste rock") end      -- 銅：高品位銅礦石、廢石（矸石是煤的用語）
	return sd.key == "p" and S(ore.product or "Clean coal") or sd.label
end
-- 金屬礦（銅）：兩座塔吐出來的都是銅礦碎石，塔裡記的是含銅量（噸）；含銅超過原礦刻度的（舊存檔的精礦）出精礦碎石。
-- 一般的礦兩座都是那種礦的碎石、記礦石量
local function out_ore(ore, sd, lv, q)
	local m = ore.metal
	if not m then return ore end
	if lv and lv > 0 and q / lv > m.scale then return cfg.ores[m.conc] or ore end
	return ore
end
-- 塔裡的料 → param2（品位或含銅量的刻度）
local function out_p2(ore, sd, lv, q)
	local o = out_ore(ore, sd, lv, q)
	local g = q / lv
	if o.metal then g = g / o.metal.scale end
	return math.max(0, math.min(255, math.floor(g * 255 + 0.5)))
end
local function title(ore, stopped)
	return stopped and S("Pre-sorting plant   Stopped") or S("Pre-sorting plant   Running")
end

-- 機身 pos、受料倉朝 d：side s 的塔中心、放料口位置與朝外的方向
local function layout(pos, dx, dz, s)
	local px, pz = -dz * s, dx * s
	local tc = {x = pos.x + px * TOWER_OFF, y = pos.y, z = pos.z + pz * TOWER_OFF}
	local chute = {x = tc.x + px * 2, y = pos.y + TOWER_H - 1, z = tc.z + pz * 2}
	return tc, chute, {x = px, z = pz}
end
local function bin_cap() return cfg.plant_bin * NLEV end

-- 放料臂搆得到、停著不動、還裝得下的車（最近的那台）：回傳 車, 車斗上離轉軸最近的那一點
local function truck_in_reach(pivot)
	local best, bp, bd
	for _, o in ipairs(core.get_objects_inside_radius(pivot, cfg.plant_reach + 8)) do
		local e = o:get_luaentity()
		local td = e and e.vkind and V.TYPES[e.vkind]
		if td and td.bed and not td.pushed and (td.cap or 0) > V.load_total(e) and not e.tip
				and vector.length(o:get_velocity()) < 0.3 then
			local bt = V.bed_target(e, pivot)
			local d = math.sqrt((bt.x - pivot.x) ^ 2 + (bt.z - pivot.z) ^ 2)
			if d <= cfg.plant_reach and bt.y < pivot.y + 0.5 and (not bd or d < bd) then best, bp, bd = e, bt, d end
		end
	end
	return best, bp
end

-- 放料臂的樣子：一根從轉軸伸到 tip 的黃色方桿（實體，不存檔，計時器每一步補上、擺到位）
core.register_entity(BOOM, {
	initial_properties = {
		visual = "cube", visual_size = {x = 0.45, y = 0.45, z = 1},
		textures = (function()
			local t = "[fill:16x16:#c8a020^[fill:16x2:0,7:#303030"
			return {t, t, t, t, "[fill:16x16:#303030", "[fill:16x16:#303030"}
		end)(),
		physical = false, collide_with_objects = false, pointable = false, static_save = false,
	},
})
local booms = {}            -- 「機身座標:side」→ 放料臂實體
local function place_boom(key, pivot, tip)
	local o = booms[key]
	if not (o and o:get_pos()) then
		o = core.add_entity(pivot, BOOM)
		booms[key] = o
		if not o then return end
	end
	local d = vector.subtract(tip, pivot)
	o:set_pos(vector.add(pivot, vector.multiply(d, 0.5)))
	o:set_properties({visual_size = {x = 0.45, y = 0.45, z = math.max(0.5, vector.length(d))}})
	o:set_rotation(vector.dir_to_rotation(d))
end

-- 存量用 m³（跟車斗一樣），括號附噸數
local function info(meta)
	local parts = {}
	local ore = ore_of(meta)
	for _, sd in ipairs(SIDES) do
		local label = side_label(sd, ore)
		local lv, coal = meta:get_float(sd.key .. "_lv"), meta:get_float(sd.key .. "_coal")
		local a, b, t = ("%.0f"):format(lv / NLEV), ("%.0f"):format(cfg.plant_bin), ("%.0f"):format(H.tons_of(lv))
		local o = out_ore(ore, sd, lv, coal)
		parts[#parts + 1] = lv >= 1 and S("@1 bin @2 / @3 m³ (@4 t, grade @5%)", label, a, b, t,
			rockmech.grade_num(o, out_p2(ore, sd, lv, coal) / 255))
			or S("@1 bin @2 / @3 m³ (@4 t)", label, a, b, t)   -- 不到 1 級的零頭放不出來，品位也沒意義
	end
	return parts
end

-- 塔身顯示存量：塔高 TOWER_H 層、每層 FILL_STEPS 格，料位線從底下往上漲（有變才換）
local function show_fill(pos, meta, sd)
	local lv = meta:get_float(sd.key .. "_lv")
	local steps = TOWER_H * FILL_STEPS
	local k = lv < 1 and 0 or math.max(1, math.min(steps, math.ceil(lv / bin_cap() * steps)))
	if meta:get_int(sd.key .. "_shown") == k + 1 then return end      -- 存 k + 1：0 是還沒畫過
	local tc = layout(pos, meta:get_int("dx"), meta:get_int("dz"), sd.s)
	for i = 0, TOWER_H - 1 do
		local want = BIN_STAGE[sd.key][math.max(0, math.min(FILL_STEPS, k - i * FILL_STEPS))]
		for x = tc.x - 1, tc.x + 1 do for z = tc.z - 1, tc.z + 1 do
			local p = {x = x, y = pos.y + i, z = z}
			local n = core.get_node(p).name
			if n ~= want and IS_BIN[sd.key][n] then core.swap_node(p, {name = want}) end
		end end
	end
	meta:set_int(sd.key .. "_shown", k + 1)
end

local function step(pos, dtime)
	local meta = core.get_meta(pos)
	local cap = bin_cap()
	local owner = meta:get_string("owner")
	local R, m = rockmech.eff_plant_recovery(owner), rockmech.eff_plant_misplaced(owner)    -- 研究（research.lua）
	-- 1. 吃料、分選：兩座倉都還放得下才吃（每吃 1 級，每座倉最多多 1 級）
	local room = math.min(cap - meta:get_float("p_lv"), cap - meta:get_float("r_lv"))
	local eaten = 0
	local stopped = meta:get_int("stopped") == 1     -- 右鍵選單按「停止」：不吃料也不放料
	if room >= 1 and not stopped then
		local add = {p_lv = 0, p_coal = 0, r_lv = 0, r_coal = 0}
		local target = ore_of(meta)
		local mt = target.metal
		local T, prec = mt and rockmech.plant_cutoff(meta, target), mt and rockmech.eff_sort_precision(owner, target)
		local feed_t, feed_cu = 0, 0
		eaten = H.eat(pos, dtime, cfg.plant_rate, math.floor(room), function(t, base, p2)
			if mt then
				-- 預選拋廢（copper.lua）：低於門檻品位 T 的拋成廢石；塔裡記含銅量
				local c = rockmech.metal_content(base, p2, target)
				local pt, pcu, wt, wcu = rockmech.copper.sort(t, c, T, mt.sort_sigma, prec)
				add.p_lv, add.p_coal = add.p_lv + pt, add.p_coal + pcu
				add.r_lv, add.r_coal = add.r_lv + wt, add.r_coal + wcu
				feed_t, feed_cu = feed_t + t, feed_cu + t * c
				return
			end
			local g = rockmech.grade_for(base, p2, target)
			local coal = t * g
			local prod = R * coal + m * (t - coal)
			add.p_lv, add.p_coal = add.p_lv + prod, add.p_coal + R * coal
			add.r_lv, add.r_coal = add.r_lv + (t - prod), add.r_coal + (1 - R) * coal
		end)
		for k, v in pairs(add) do if v ~= 0 then meta:set_float(k, meta:get_float(k) + v) end end
		-- 最近一批進料（右鍵選單顯示）：含銅、拋掉的量、丟掉的銅
		if mt and feed_t > 0 then
			if rockmech.achieve_account then rockmech.achieve_account(owner, "cutoff") end       -- 成就（achievements.lua）
			meta:set_float("last_c", feed_cu / feed_t)
			meta:set_float("last_w", add.r_lv / feed_t)
			meta:set_float("last_l", feed_cu > 0 and add.r_coal / feed_cu or 0)
		end
	end
	-- 停機（受料倉沒料，或有一座倉滿了）連續 STALL_T 秒：在放料臂下等的車看到這個，車上有半車以上就先走（vehicle_ahs.lua）。
	-- 要連續停：倉裡零星的殘料一點一點流下來時會停停走走，車子不該每次只裝一點就跑
	if dtime > 0 then meta:set_float("stall_t", eaten == 0 and meta:get_float("stall_t") + dtime or 0) end
	-- 2. 放料：車斗停在放料口下面就裝
	local ore = ore_of(meta)
	local per_step = math.max(1, math.floor(cfg.plant_load_rate * dtime / H.tons_of(1)))
	local dx, dz = meta:get_int("dx"), meta:get_int("dz")
	for _, sd in ipairs(SIDES) do
		local lv, coal = meta:get_float(sd.key .. "_lv"), meta:get_float(sd.key .. "_coal")
		local _, chute, out = layout(pos, dx, dz, sd.s)
		local key = core.pos_to_string(pos) .. sd.key
		local e, bt
		if not stopped then e, bt = truck_in_reach(chute) end
		-- 沒有車：放到搆得到的皮帶上（conveyor.lua）
		local belt, by
		if not e and not stopped and rockmech.belt_near then belt, by = rockmech.belt_near(chute, cfg.plant_reach) end
		local tip = e and {x = bt.x, y = bt.y + 0.4, z = bt.z}          -- 伸到車斗上方
			or belt and {x = belt.x, y = by + 0.4, z = belt.z}
		place_boom(key, chute, tip or {x = chute.x + out.x * BOOM_REST, y = chute.y - 0.8, z = chute.z + out.z * BOOM_REST})
		if lv >= 1 then
			if tip then
				local n = math.min(math.floor(lv), per_step)
				local g = coal / lv
				local gi = out_p2(ore, sd, lv, coal)
				local rub = out_ore(ore, sd, lv, coal).rubble
				if e then
					n = math.min(n, V.TYPES[e.vkind].cap - V.load_total(e))
					V.load_put(e, rub, n, gi)
				else
					-- 一格皮帶裝不下這一步的量：往旁邊幾格也放（belt_near 只找還有空位的格子）
					local put, b = 0, belt
					for _ = 1, 4 do
						put = put + rockmech.belt_put(b, rub, n - put, gi)
						if put >= n then break end
						b = rockmech.belt_near(chute, cfg.plant_reach)
						if not b then break end
					end
					n = put
				end
				meta:set_float(sd.key .. "_lv", lv - n)
				meta:set_float(sd.key .. "_coal", coal - n * g)
				rockmech.collapse.rubble_sound(tip, n)
				core.add_particlespawner({amount = 12, time = dtime, glow = 3,
					pos = {min = vector.subtract(tip, {x = 0.3, y = 0.3, z = 0.3}), max = vector.add(tip, {x = 0.3, y = 0, z = 0.3})},
					vel = {min = {x = -0.2, y = -6, z = -0.2}, max = {x = 0.2, y = -4, z = 0.2}}, exptime = 0.5, size = 3,
					texture = "default_gravel.png^[colorize:" .. (sd.key == "p" and out_ore(ore, sd, lv, coal).pure or out_ore(ore, sd, lv, coal).waste_color) .. ":160"})
			end
		end
	end
	for _, sd in ipairs(SIDES) do show_fill(pos, meta, sd) end
	local io = ore_of(meta)
	meta:set_string("infotext", (stopped and S("Pre-sorting plant, stopped. Right-click to view") or S("Pre-sorting plant. Right-click to view"))
		.. "\n" .. table.concat(info(meta), "\n"))
end

-- 銅：門檻品位的選單、最近一批進料的結果
local function pc(x) return ("%.1f%%"):format(x * 100) end
local function sort_rows(meta, ore)
	local T = rockmech.plant_cutoff(meta, ore)
	local list, idx = {}, 1
	for i, v in ipairs(ore.metal.cutoffs) do
		list[i] = pc(v)
		if math.abs(v - T) < 1e-9 then idx = i end
	end
	local c = meta:get_float("last_c")
	-- 下面兩行：還沒進料是說明，進過料是最近一批的結果（分到廢石的比例；進料含銅、銅回收）
	local l1, l2
	if c > 0 then
		l1 = S("Copper ore below the @1 cutoff grade: @2, separated to the waste pile", pc(T), ("%.0f%%"):format(meta:get_float("last_w") * 100))
		l2 = S("Feed @1 Cu, copper recovery @2", ("%.2f%%"):format(c * 100), ("%.0f%%"):format((1 - meta:get_float("last_l")) * 100))
	else
		l1, l2 = S("Copper ore below the cutoff grade is separated to the waste pile"), ""
	end
	return ("label[0.5,1.8;%s]dropdown[2.4,1.45;1.4,0.7;cutoff;%s;%d;false]label[0.5,2.4;%s]label[0.5,3.0;%s]"):format(core.formspec_escape(S("Cutoff grade")),
		table.concat(list, ","), idx, core.formspec_escape(l1), core.formspec_escape(l2))
end

local function formspec(pos)
	local meta = core.get_meta(pos)
	local ore = ore_of(meta)
	local parts = info(meta)
	local stopped = meta:get_int("stopped") == 1
	local dy = ore.metal and 1.2 or 0          -- 銅多兩行（門檻品位的說明或最近進料的結果）
	return table.concat({
		("formspec_version[6]size[9,%g]"):format(4.5 + dy),
		("label[0.5,0.6;%s]"):format(core.formspec_escape(title(ore, stopped))),
		("button[6,0.2;2.6,0.8;toggle;%s]"):format(core.formspec_escape(stopped and S("Start") or S("Stop"))),
		("label[0.5,1.2;%s]"):format(core.formspec_escape(S("Capacity: @1 t/s   Loading: @2 t/s", ("%g"):format(cfg.plant_rate), ("%g"):format(cfg.plant_load_rate)))),
		ore.metal and sort_rows(meta, ore) or ("label[0.5,1.8;%s]"):format(core.formspec_escape(S("Separation: @1 @2% into @3, @4 @5% misplaced into @6", S(ore.label),
			("%.0f"):format(rockmech.eff_plant_recovery(meta:get_string("owner")) * 100), side_label(SIDES[1], ore), rockmech.gangue_label(ore),
			("%.0f"):format(rockmech.eff_plant_misplaced(meta:get_string("owner")) * 100), side_label(SIDES[1], ore)))),
		rockmech.multi_ore() and ("label[3.2,0.6;%s]"):format(core.formspec_escape(S("Sorts:"))) or "",
		rockmech.ore_dropdown(4.2, 0.2, 1.7, "ore", ore),
		("label[0.5,%g;%s]"):format(2.5 + dy, core.formspec_escape(parts[1])),
		("label[0.5,%g;%s]"):format(3.1 + dy, core.formspec_escape(parts[2])),
		("label[0.5,%g;%s]"):format(3.7 + dy, core.formspec_escape(S("When a truck or haul truck stands still within @1 m of a loading boom, the boom swings over and loads it", ("%g"):format(cfg.plant_reach)))),
	})
end

-- 右鍵選單：停止／開始運轉
local form_pos = {}         -- 玩家名稱 → 正在看的選礦場
core.register_on_player_receive_fields(function(player, formname, fields)
	if formname ~= PLANT then return end
	local name = player:get_player_name()
	local pos = form_pos[name]
	if fields.quit then form_pos[name] = nil end
	local pick = fields.ore and rockmech.ore_from_field(fields.ore)
	if pick and pos and core.get_node(pos).name == PLANT and rockmech.owner_ok(core.get_meta(pos):get_string("owner"), name) then
		local meta = core.get_meta(pos)
		if pick ~= ore_of(meta) then
			meta:set_string("ore", pick.key)
			step(pos, 0)
			core.show_formspec(name, PLANT, formspec(pos))
		end
	end
	-- 銅：門檻品位
	local cut = fields.cutoff and tonumber((fields.cutoff:gsub("%%", "")))
	if cut and pos and core.get_node(pos).name == PLANT and rockmech.owner_ok(core.get_meta(pos):get_string("owner"), name) then
		local meta = core.get_meta(pos)
		local ore = ore_of(meta)
		if ore.metal and math.abs(cut / 100 - rockmech.plant_cutoff(meta, ore)) > 1e-9 then
			meta:set_float("cutoff", cut / 100)
			if not fields.quit then core.show_formspec(name, PLANT, formspec(pos)) end
		end
	end
	if not (fields.toggle and pos and core.get_node(pos).name == PLANT) then return true end
	local meta = core.get_meta(pos)
	meta:set_int("stopped", meta:get_int("stopped") == 1 and 0 or 1)
	step(pos, 0)            -- 放料臂馬上收回、狀態文字更新
	core.show_formspec(name, PLANT, formspec(pos))
	return true
end)
core.register_on_leaveplayer(function(player) form_pos[player:get_player_name()] = nil end)

-- 塔和放料口的位置可以蓋嗎：塔腳下實心、塔身與放料口淨空
local function towers_ok(pos, dx, dz)
	local function solid(p) return not V.passable(core.get_node(p).name) end
	for _, sd in ipairs(SIDES) do
		local tc, chute = layout(pos, dx, dz, sd.s)
		for x = tc.x - 1, tc.x + 1 do for z = tc.z - 1, tc.z + 1 do
			if not solid({x = x, y = pos.y - 1, z = z}) then return false end
			for y = pos.y, pos.y + TOWER_H - 1 do
				if solid({x = x, y = y, z = z}) then return false end
			end
		end end
		if solid(chute) then return false end
	end
	return true
end

-- 放置預覽（preview.lua）：能不能蓋、兩座塔的中心
function rockmech.plant_site_ok(pos, dx, dz) return H.site_ok(pos, dx, dz) and towers_ok(pos, dx, dz) end
function rockmech.plant_towers(pos, dx, dz)
	local out = {}
	for _, sd in ipairs(SIDES) do out[#out + 1] = (layout(pos, dx, dz, sd.s)) end
	return out, TOWER_H
end

local function build(pos, dx, dz, name)
	local rec = rockmech.clear_site and rockmech.facility_cells and rockmech.clear_site(rockmech.facility_cells(PLANT, pos, dx, dz), pos)
	if rec == false or not (H.site_ok(pos, dx, dz) and towers_ok(pos, dx, dz)) then rockmech.site_undo(rec); return false end
	rockmech.site_charge(rec, name)
	core.set_node(pos, {name = PLANT})
	H.dig_hopper(pos, dx, dz)
	for _, sd in ipairs(SIDES) do
		local tc, chute = layout(pos, dx, dz, sd.s)
		for x = tc.x - 1, tc.x + 1 do for z = tc.z - 1, tc.z + 1 do
			for y = pos.y, pos.y + TOWER_H - 1 do core.set_node({x = x, y = y, z = z}, {name = BIN[sd.key]}) end
		end end
		core.set_node(chute, {name = CHUTE})
		local cm = core.get_meta(chute)
		local _, _, out = layout(pos, dx, dz, sd.s)
		cm:set_string("plant", core.pos_to_string(pos))
		cm:set_float("ux", out.x)
		cm:set_float("uz", out.z)
		cm:set_string("infotext", S("@1 loading boom: loads trucks stopped within @2 m", sd.label, ("%g"):format(cfg.plant_reach)))
	end
	local meta = core.get_meta(pos)
	meta:set_string("owner", rockmech.account_of(name))     -- 分組時歸整組
	meta:set_int("dx", dx)
	meta:set_int("dz", dz)
	core.get_node_timer(pos):start(H.STEP)
	H.keep_loaded(pos)
	step(pos, 0)
	return true
end

-- 拆掉：塔、放料口一起拆（倉裡的料沒了），格柵變回碎石，放掉強制載入
local function remove_towers(pos, meta)
	local dx, dz = meta:get_int("dx"), meta:get_int("dz")
	for _, sd in ipairs(SIDES) do
		local tc, chute = layout(pos, dx, dz, sd.s)
		for x = tc.x - 1, tc.x + 1 do for z = tc.z - 1, tc.z + 1 do
			for y = pos.y, pos.y + TOWER_H - 1 do
				local p = {x = x, y = y, z = z}
				local n = core.get_node(p).name
				if IS_BIN[sd.key][n] then core.remove_node(p) end
			end
		end end
		if core.get_node(chute).name == CHUTE then core.remove_node(chute) end
		local o = booms[core.pos_to_string(pos) .. sd.key]
		if o and o:get_pos() then o:remove() end
	end
end

-- 無人駕駛（vehicle_ahs.lua）：放料臂 c 那座倉的存量（級）、選礦場是不是停機了；找不到選礦場回傳 nil
function rockmech.plant_chute_state(c)
	local pos = core.string_to_pos(core.get_meta(c):get_string("plant"))
	if not pos or core.get_node(pos).name ~= PLANT then return nil end
	local meta = core.get_meta(pos)
	for _, sd in ipairs(SIDES) do
		local _, chute = layout(pos, meta:get_int("dx"), meta:get_int("dz"), sd.s)
		if chute.x == c.x and chute.y == c.y and chute.z == c.z then
			-- 停止中：當成停機、倉是空的（半車以上的車先走，不在臂下乾等）
			if meta:get_int("stopped") == 1 then return {lv = 0, stalled = true} end
			return {lv = meta:get_float(sd.key .. "_lv"), stalled = meta:get_float("stall_t") >= STALL_T}
		end
	end
end
-- 無人駕駛（vehicle_ahs.lua）：p 附近 r m 內的放料臂轉軸，回傳 {x, y, z, u = 朝外的方向}；沒有回傳 nil
function rockmech.plant_chute_near(p, r)
	local c = core.find_node_near(p, r, CHUTE, true)
	if not c then return nil end
	local cm = core.get_meta(c)
	return {x = c.x, y = c.y, z = c.z, u = {x = cm:get_float("ux"), z = cm:get_float("uz")}}
end

local BODY = "[fill:16x16:#2f7f8f^[fill:16x2:0,0:#303030^[fill:16x2:0,14:#303030"
local function bin_tex(c) return ("[fill:16x16:%s^[fill:16x1:0,0:#303030^[fill:1x16:0,0:#303030"):format(c) end
-- 裝了料的那幾層：料的顏色（精煤黑、矸石灰），框線用塔原本的顏色
local function full_tex(material, paint) return ("[fill:16x16:%s^[fill:16x2:0,0:%s^[fill:2x16:0,0:%s"):format(material, paint, paint) end
local PAINT = {p = "#3c6a3c", r = "#7a5a3c"}
local MATERIAL = {p = main_ore().pure, r = main_ore().waste_color}
for _, sd in ipairs(SIDES) do
	local k = sd.key
	for e = 0, FILL_STEPS do
		-- 側面從底下塗料的顏色到 e/8 高（料位線），頂面空的是塔的顏色、滿的是料的顏色
		local side = e == 0 and bin_tex(PAINT[k]) or e == FILL_STEPS and full_tex(MATERIAL[k], PAINT[k])
			or ("[fill:16x16:%s^[fill:16x%d:0,%d:%s^[fill:16x1:0,0:#303030^[fill:1x16:0,0:#303030"):format(PAINT[k],
				16 * e / FILL_STEPS, 16 - 16 * e / FILL_STEPS, MATERIAL[k])
		local top = e == FILL_STEPS and full_tex(MATERIAL[k], PAINT[k]) or bin_tex(PAINT[k])
		core.register_node(BIN_STAGE[k][e], {
			description = e > 0 and S("Pre-sorting plant @1 tower, @2/8 full", sd.label, tostring(e)) or S("Pre-sorting plant @1 tower", sd.label),
			tiles = {top, side, side, side, side, side}, groups = {not_in_creative_inventory = 1},
			diggable = false, is_ground_content = false, drop = "",
		})
	end
end
core.register_node(CHUTE, {
	description = S("Pre-sorting plant chute"),
	drawtype = "nodebox", paramtype = "light",
	node_box = {type = "fixed", fixed = {{-0.5, 0, -0.5, 0.5, 0.5, 0.5}, {-0.3, -0.5, -0.3, 0.3, 0, 0.3}}},
	tiles = {"[fill:16x16:#404040^[fill:16x2:0,7:#c0a020"},
	groups = {not_in_creative_inventory = 1}, diggable = false, is_ground_content = false, drop = "",
})

core.register_node(PLANT, {
	description = S("Pre-sorting plant\nRight-click on flat ground to build"),
	short_description = S("Pre-sorting plant"),
	drawtype = "nodebox",
	paramtype = "light",
	node_box = {type = "fixed", fixed = {-1.45, -0.5, -1.45, 1.45, 2.4, 1.45}},
	tiles = {BODY},
	inventory_image = "rockmech_icon_plant.png",      -- devtools/make_icons.py
	groups = {cracky = 2},
	is_ground_content = false,
	on_place = function(itemstack, placer, pointed)
		if pointed.type ~= "node" or not placer then return itemstack end
		local pos = pointed.above
		local look = placer:get_look_dir()
		local dx, dz = 0, 0
		if math.abs(look.x) > math.abs(look.z) then dx = look.x > 0 and -1 or 1
		else dz = look.z > 0 and -1 or 1 end
		local name = placer:get_player_name()
		if not build(pos, dx, dz, name) then
			rockmech.notify(name, S("[Pre-sorting plant] Place it on flat ground: the 3×3 m machine, the @1×@2 m receiving hopper in front and the two towers on the sides (each 3×3 m, @3 m tall) need level ground, solid rock below and clear space above",
				tostring(H.SIZE), tostring(H.SIZE), tostring(TOWER_H)))
			return itemstack
		end
		if not core.is_creative_enabled(name) then itemstack:take_item() end
		return itemstack
	end,
	can_dig = function(pos, player)
		return player and rockmech.owner_ok(core.get_meta(pos):get_string("owner"), player:get_player_name())
	end,
	on_rightclick = function(pos, node, clicker)
		local name = clicker:get_player_name()
		form_pos[name] = pos
		core.show_formspec(name, PLANT, formspec(pos))
	end,
	on_timer = function(pos, elapsed)
		step(pos, math.min(elapsed, 5 * H.STEP))
		return true
	end,
	on_destruct = function(pos)
		local meta = core.get_meta(pos)
		for _, c in ipairs(H.grate_cells(meta)) do
			if core.get_node(c).name == H.GRATE then core.swap_node(c, {name = rockmech.RUBBLE}) end
		end
		remove_towers(pos, meta)
		if meta:get_int("forceload") == 1 then H.each_block(pos, function(p) core.forceload_free_block(p, false) end) end
	end,
})
rockmech.plant_build = build   -- 測試用
