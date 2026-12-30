-- rockmech/vehicle_pickup.lua
-- 發財車（單機版開局的車）：平頭的小貨車，車斗裝太空包，不能翻斗。由 vehicles.lua 載入。
--   裝：手上捧著碎石對車按右鍵（career.lua 的 career_load，跟手推車、卡車一樣），怪手也倒得進來。
--     車斗裡看得到太空包：每一格（1 m³）碎石一包，最多 rockmech_pickup_blocks 包。
--   卸：開車的人按空白鍵，袋子一包一包放到車尾後面的地上（太空包方塊，記著裡面碎石的種類、級數、成分）。
--     原木照卡車的倒法橫放在車尾。
--   太空包：放在堆置處、收煤場（stockyard.lua）跟碎石一樣會被收走；徒手、十字鎬、鏟子挖它就是把裡面的碎石捧起來。
--     被炸到變回原地的碎石。

local V = rockmech.vehicles
local S = rockmech.S
local A = rockmech.assay
local NLEV = V.NLEV
local cfg = rockmech.cfg

---------------------------------------------------------------------------
-- 太空包
---------------------------------------------------------------------------
local BAG = "rockmech:bag"
rockmech.BAG = BAG
local BAG_KEY = "bag"
local BAG_SIDE = "[fill:16x16:#e2ded2^[fill:16x1:0,4:#cfcbbf^[fill:16x1:0,8:#cfcbbf^[fill:16x1:0,12:#cfcbbf"
	.. "^[fill:2x16:2,0:#3a6aa8^[fill:2x16:12,0:#3a6aa8"
local BAG_TOP = "[fill:16x16:#e2ded2^[fill:8x8:4,4:#222226^[fill:2x2:2,2:#3a6aa8^[fill:2x2:12,2:#3a6aa8^[fill:2x2:2,12:#3a6aa8^[fill:2x2:12,12:#3a6aa8"

-- 太空包裡的東西：{base, lv, c（成分表）}；不是太空包、資料壞了回傳 nil
function rockmech.bag_read(pos)
	local d = core.deserialize(core.get_meta(pos):get_string(BAG_KEY))
	if not (d and d.base and d.lv and d.lv > 0) then return nil end
	d.c = d.c or A.new(0)
	return d
end
local function bag_write(pos, base, lv, c)
	local meta = core.get_meta(pos)
	meta:set_string(BAG_KEY, core.serialize({base = base, lv = lv, c = c}))
	meta:mark_as_private(BAG_KEY)
	meta:set_string("infotext", S("Bulk bag: @1", ("%.1f t"):format(rockmech.tons_of(lv))))
end

core.register_node(BAG, {
	description = S("Bulk bag"),
	drawtype = "nodebox", paramtype = "light",
	node_box = {type = "fixed", fixed = {
		{-0.45, -0.5, -0.45, 0.45, 0.32, 0.45},
		-- 四個吊帶
		{-0.42, 0.32, -0.42, -0.3, 0.46, -0.36}, {0.3, 0.32, -0.42, 0.42, 0.46, -0.36},
		{-0.42, 0.32, 0.36, -0.3, 0.46, 0.42}, {0.3, 0.32, 0.36, 0.42, 0.46, 0.42},
	}},
	selection_box = {type = "fixed", fixed = {-0.45, -0.5, -0.45, 0.45, 0.46, 0.45}},
	tiles = {BAG_TOP, BAG_SIDE, BAG_SIDE, BAG_SIDE, BAG_SIDE, BAG_SIDE},
	is_ground_content = false, drop = "",
	groups = {crumbly = 3, not_in_creative_inventory = 1},
	sounds = core.global_exists("default") and default.node_sound_leaves_defaults and default.node_sound_leaves_defaults() or nil,
	-- 挖太空包 = 把裡面的碎石捧起來（手要空著）
	on_dig = function(pos, node, digger)
		if not (digger and digger:is_player()) then return false end
		local name = digger:get_player_name()
		if core.is_protected(pos, name) then return false end
		if rockmech.carry_get(digger) then
			rockmech.notify(name, S("Your hands are full: right-click to put it down first"))
			return false
		end
		local d = rockmech.bag_read(pos)
		core.remove_node(pos)
		if d then rockmech.carry_set(digger, {base = d.base, lv = d.lv, p2 = A.g(d.c), x = A.extras(d.c)}) end
		return true
	end,
	-- 炸到：袋子破了，變回原地的碎石
	on_blast = function(pos)
		local d = rockmech.bag_read(pos)
		core.remove_node(pos)
		if d then A.place(pos, d.base, d.lv, d.c) end
	end,
})

-- 在 (x, z) 這一欄放一包：從 ytop 往下找地面，放在地面上（或疊在另一包上，最多兩層）。回傳成功與否
local function put_bag(x, z, ytop, base, lv, c)
	local y = ytop
	for _ = 1, 10 do
		local below = core.get_node({x = x, y = y - 1, z = z}).name
		if not V.passable(below) then break end
		y = y - 1
	end
	local here = {x = x, y = y, z = z}
	if not V.passable(core.get_node(here).name) then return false end
	local below = core.get_node({x = x, y = y - 1, z = z}).name
	if below == BAG and core.get_node({x = x, y = y - 2, z = z}).name == BAG then return false end   -- 已經兩層
	core.set_node(here, {name = BAG})
	bag_write(here, base, lv, c)
	return true
end

---------------------------------------------------------------------------
-- 發財車
---------------------------------------------------------------------------
local c = "#5b8fc7"
local BAGS = cfg.pickup_blocks
local def = {desc = S("Light truck"), short = S("Light truck"), color = c, cap = BAGS * NLEV, speed = 5,
	top_speed = 20, accel = 2.5,  -- 直線加速到約 72 km/h
	power = 80,                   -- 馬力 (kW)：空車很快；滿載（三包碎石約 7.5 t）上坡就慢下來
	max_grade = math.rad(20),
	tire = 0.6, no_ahs = true,
	half = 1.0, top = 0.95, lat = {-0.6, 0.6}, eye_up = 1.15, eye_fwd = 1.2, eye_side = -0.45, rear = 3.5,
	seat = {x = -0.45, y = -0.5, z = 0.45},
	cab_eye = {x = -0.4, y = 0.45, z = 0.55},     -- 駕駛的眼睛：駕駛室裡、擋風玻璃後 45 cm、車頂下 45 cm
	passengers = {{x = 0.45, y = -0.5, z = 0.45, front = true}},
	mirror = {x = 1.0, y = 0.6, z = 0.9},
	exhaust = {x = 0.6, y = -0.8, z = -3.5},
	tilt = {front = 0.9, rear = -3.0, side_z = -1.2, side_x = 0.8},
	item_desc = S("Right-click to get in; Space unloads the bags")}
V.MASS.pickup = 1.3
do   -- 圖示：平頭駕駛室、車斗裡兩包、兩個輪子
	local r = {}
	r[#r + 1] = {2, 15, 27, 6, c}
	r[#r + 1] = {20, 6, 9, 9, c}; r[#r + 1] = {23, 7, 5, 5, "#9fd0ff"}
	r[#r + 1] = {4, 9, 7, 6, "#e2ded2"}; r[#r + 1] = {12, 9, 7, 6, "#e2ded2"}
	V.icon_wheel(r, 8, 23, 4); V.icon_wheel(r, 23, 23, 4)
	def.inv_image = V.icon(r)
end
do
	local paint = ("[fill:16x16:%s"):format(c)
	local dark = "[fill:16x16:#2a2a2a"
	local side = V.cab_side(c, {win = {x = 3, y = 1, w = 11, h = 7}, clear = true,
		doors = {{x = 1, y = 0.5, w = 14, h = 15, no_bottom = true}}})
	local front = V.cab_glass(c, 1, 1, 14, 8)
	local back = paint .. "^[fill:10x5:3,2:#9fd0ff"
	local wheel = {V.TREAD, V.TREAD, V.WHEEL, V.WHEEL, V.TREAD, V.TREAD}
	local bag_tex = {BAG_TOP, BAG_SIDE, BAG_SIDE, BAG_SIDE, BAG_SIDE, BAG_SIDE}
	local body = {
		-- 底盤（車頭 z +1.0 到車尾 −3.5）
		{pos = {x = 0, y = -0.6, z = -1.25}, size = {x = 1.7, y = 0.2, z = 4.5}, tex = {dark, dark, dark, dark, dark, dark}},
		-- 平頭駕駛室（擋風玻璃在 z = +1.0，相機在它前面一點）
		{pos = {x = 0, y = 0.2, z = 0.25}, size = {x = 1.8, y = 1.4, z = 1.5}, alpha = true,
			tex = {paint, paint, side, V.flip_side(side), front, back}},     -- 第五面 +Z 是車頭（擋風玻璃）
		-- 保險桿、車燈
		{pos = {x = 0, y = -0.45, z = 1.02}, size = {x = 1.8, y = 0.2, z = 0.06},
			tex = {dark, dark, dark, dark, dark, "[fill:16x16:#2a2a2a^[fill:3x16:0,0:#f0e070^[fill:3x16:13,0:#f0e070"}},
	}
	for _, w in ipairs({{x = -0.85, z = 0.45}, {x = 0.85, z = 0.45}, {x = -0.85, z = -2.7}, {x = 0.85, z = -2.7}}) do
		body[#body + 1] = {pos = {x = w.x, y = -0.7, z = w.z}, size = {x = 0.22, y = 0.6, z = 0.6}, tex = wheel}
	end
	-- 車斗裡的太空包（一字排開，由前往後）
	for i = 1, BAGS do
		body[#body + 1] = {id = "bag" .. i, pos = {x = 0, y = 0.0, z = -1.15 - (i - 1) * math.min(0.9, 1.8 / math.max(1, BAGS - 1))},
			size = {x = 0.8, y = 0.8, z = 0.8}, tex = bag_tex}
	end
	V.hauler(def, {
		hinge = {x = 0, y = -0.5, z = -3.5}, size = {x = 1.8, y = 0.45, z = 2.9}, body = body, fills = {},
		floor_tex = "[fill:16x16:#5a5e64",
		side_tex = ("[fill:16x16:%s^[fill:16x2:0,0:#d8dde2"):format(c),
		overlap_lat = {-0.8, 0, 0.8}, overlap_dy = {0.6, 1.2}, aim_top = 0.0,
	})
end
def.overhangs = {{x0 = -1.0, x1 = 1.0, z0 = -3.5, z1 = -1.0, y0 = -1.0, y1 = 0.0, body = "z1"}}

-- 車斗裡顯示幾包：一包 = 一格（不滿一格也算一包）
local function show_bags(self)
	if not self.parts then return end
	local n = math.min(BAGS, math.ceil(V.load_total(self) / NLEV))
	if self.bags_shown == n then return end
	self.bags_shown = n
	for i = 1, BAGS do
		local o = self.parts["bag" .. i]
		if o then o:set_properties({is_visible = i <= n}) end
	end
end
local on_spawn, refresh = def.on_spawn, def.refresh
function def.on_spawn(self) self.bags_shown = nil; on_spawn(self); show_bags(self) end
function def.refresh(self) refresh(self); show_bags(self) end
function def.keys(self) return {{S("Space"), S("Unload bags")}} end
function def.hud(self) return "\n" .. S("Space: unload the bags behind the truck") end

-- 卸袋：車尾後面兩排、每排兩欄（照車子的實際朝向），一欄一包，放不下就疊第二層；都放不下的留在車上
local function unload(self, pos, dir)
	local y0 = V.ground_y(pos, def.half)
	local cells = {}
	for r = 0, 1 do
		local d0 = def.rear + 0.6 + r
		local cx, cz = pos.x - dir.x * d0, pos.z - dir.z * d0
		for _, l in ipairs({-0.5, 0.5}) do
			cells[#cells + 1] = {x = math.floor(cx - dir.z * l + 0.5), z = math.floor(cz + dir.x * l + 0.5)}
		end
	end
	local placed, ci = 0, 1
	for base, lv in pairs(self.load) do
		if base ~= "default:tree" and rockmech.rubble_with_level(base, NLEV, 0) then
			local comp = V.load_assay(self, base)
			local rest = lv
			while rest > 0 do
				local put = math.min(NLEV, rest)
				local ok = false
				for _ = 1, #cells * 2 do
					local cell = cells[(ci - 1) % #cells + 1]
					ci = ci + 1
					if put_bag(cell.x, cell.z, y0 + 2, base, put, A.copy(comp)) then ok = true; break end
				end
				if not ok then break end
				rest, placed = rest - put, placed + 1
			end
			V.load_keep(self, base, rest)
		end
	end
	-- 原木（或別的東西）照卡車的倒法
	if V.load_total(self) > 0 then
		local dc = {}
		for _, cell in ipairs(cells) do dc[#dc + 1] = {x = cell.x, y = y0, z = cell.z} end
		V.dump_to_ground(self, dc, y0 + 1)
	end
	if placed > 0 then core.sound_play("default_dig_crumbly", {pos = pos, gain = 0.6, max_hear_distance = 16}, true) end
	return placed
end

function def.action(self, ctx)
	if ctx.ctrl.jump and V.load_total(self) > 0 then
		self.t_act = 0.8
		local placed = unload(self, ctx.pos, ctx.dir)
		if placed == 0 and V.load_total(self) > 0 and ctx.d then
			rockmech.notify(ctx.d:get_player_name(), S("No room behind the truck for the bags"))
		end
		V.refresh(self)
		V.update_hud(self)
	end
end

V.register("pickup", def)
