-- rockmech/vehicle_suv.lua
-- 四輪驅動休旅車（代步用）。由 vehicles.lua 載入。
-- 只載人：沒有車斗、沒有作業鍵。輕、快（直線加速到約 79 km/h），四輪驅動爬坡可到 30°（卡車、礦卡 17°）。
-- 太輕不會壓實碎石（rockmech_compact_mass），在鬆碎石上一樣會壓出淺車轍。

local V = rockmech.vehicles
local S = rockmech.S
local box_tex = V.box_tex
local WHEEL, TREAD = V.WHEEL, V.TREAD

local c = "#3a5a8a"
local def = {desc = S("4WD SUV"), short = S("SUV"), color = c, cap = 0, speed = 6,
	top_speed = 22, accel = 3,    -- 直線加速到約 79 km/h
	max_grade = math.rad(30),     -- 四輪驅動
	power = 150,                  -- 馬力 (kW)：2.5 t 的車，緩坡上照樣跑極速，15° 約 70 km/h
	tire = 0.75,
	half = 1.0, top = 0.8, lat = {-0.6, 0.6}, eye_up = 1.1, eye_fwd = 0.15, eye_side = -0.45, rear = 3.5,
	cab_eye = {x = -0.45, y = 0.5, z = -0.6},     -- 駕駛的眼睛：車廂裡、擋風玻璃後 60 cm
	seat = {x = -0.45, y = -0.6, z = -0.7},      -- 駕駛（左前，左駕）；乘客：副駕駛、後座兩人
	passengers = {{x = 0.45, y = -0.6, z = -0.7, front = true}, {x = -0.45, y = -0.6, z = -1.9}, {x = 0.45, y = -0.6, z = -1.9}},
	mirror = {x = 1.1, y = 0.5, z = -0.1}, rearcam = {x = 0, y = 0.6, z = -3.6},   -- 後照鏡（A 柱旁）、倒車攝影機（車尾）
	exhaust = {x = 0.6, y = -0.55, z = -3.6},     -- 排氣管：車尾下方右側
	tilt = {front = 0.9, rear = -3.0, side_z = -1.2, side_x = 0.8},
	tail_lat = {-0.8, 0, 0.8}, tail_dy = {0.6, 1.2},
	item_desc = S("Right-click to get in")}
do   -- 圖示：車身、車窗、兩個輪子
	local r = {}
	r[#r + 1] = {2, 14, 27, 8, c}
	r[#r + 1] = {6, 8, 18, 7, c}; r[#r + 1] = {8, 9, 6, 5, "#9fd0ff"}; r[#r + 1] = {16, 9, 6, 5, "#9fd0ff"}
	r[#r + 1] = {27, 15, 2, 2, "#f0e070"}
	V.icon_wheel(r, 8, 23, 4); V.icon_wheel(r, 23, 23, 4)
	def.inv_image = V.icon(r)
end
do
	local glass = "[fill:16x16:%s^[fill:12x9:2,2:#9fd0ff"
	-- 車廂側面（z −3..0，16 格 = 3 m）：車窗、B 柱在前後門的分界（z −1.1 → 10.1 格）
	local function zc(z) return (z + 3) / 3 * 16 end
	local function zl(z) return (z + 3.5) / 4.5 * 16 end
	local side = V.cab_side(c, {win = {x = 2, y = 2, w = 13, h = 9}, clear = true, pillars = {{x = zc(-1.1) - 0.5, w = 1}},
		doors = {{x = zc(-2.2), y = 0.5, w = zc(-1.1) - zc(-2.2), h = 15.5, no_bottom = true, no_handle = true},
			{x = zc(-1.1), y = 0.5, w = 16 - zc(-1.1), h = 15.5, no_bottom = true, no_front = true, no_handle = true}}})
	-- 下半車身側面（z −3.5..1，16 格 = 4.5 m）：門的下半段、門把
	local lower = V.cab_side(c, {doors = {{x = zl(-2.2), y = 0, w = zl(-1.1) - zl(-2.2), h = 13, no_top = true, handle_y = 2},
		{x = zl(-1.1), y = 0, w = zl(0) - zl(-1.1), h = 13, no_top = true, handle_y = 2}}})
	local front = V.cab_glass(c, 2, 2, 12, 9)
	local nose = ("[fill:16x16:%s^[fill:4x3:1,4:#f0e070^[fill:4x3:11,4:#f0e070^[fill:6x2:5,10:#2a2a2a"):format(c)
	local tail = ("[fill:16x16:%s^[fill:3x3:1,4:#c03030^[fill:3x3:12,4:#c03030"):format(c)
	local paint = ("[fill:16x16:%s"):format(c)
	local wheel = {TREAD, TREAD, WHEEL, WHEEL, TREAD, TREAD}
	def.parts = {
		-- 下半車身（車頭 z +1.0 到車尾 −3.5）
		{pos = {x = 0, y = -0.3, z = -1.25}, size = {x = 2.0, y = 0.7, z = 4.5}, tex = {paint, "[fill:16x16:#2a2a2a", lower, V.flip_side(lower), tail, nose}},
		-- 車廂（擋風玻璃在 z = 0，相機在它前面、引擎蓋上方）
		{pos = {x = 0, y = 0.4, z = -1.5}, size = {x = 1.9, y = 0.7, z = 3.0}, alpha = true, tex = {paint, paint, side, V.flip_side(side), front, front}},
	}
	for _, w in ipairs({{x = -0.95, z = 0.35}, {x = 0.95, z = 0.35}, {x = -0.95, z = -2.6}, {x = 0.95, z = -2.6}}) do
		def.parts[#def.parts + 1] = {pos = {x = w.x, y = -0.62, z = w.z}, size = {x = 0.3, y = 0.75, z = 0.75}, tex = wheel}
	end
end
-- 擋人：車身後段（碰撞箱後方）
def.overhangs = {{x0 = -1.0, x1 = 1.0, z0 = -3.5, z1 = -1.0, y0 = -1.0, y1 = 0.8, body = "z1"}}
function def.hud() return "  " .. S("Personnel carrier") end

V.register("suv", def)
