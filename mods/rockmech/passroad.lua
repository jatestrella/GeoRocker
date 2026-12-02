-- rockmech/passroad.lua
-- 翻山道路（穿山地圖：rockmech_terrain = ridge、rockmech_pass_road = 鞍部 x,南邊終點 z）：
-- 小鎮 → 北邊山腳 → 之字形（10%、沿等高線、平的髮夾彎）爬上鞍部 → 南坡下山 → 南邊谷地。線形在 passline.lua。
-- 路面跟往電廠的道路一樣（柏油、寬 8 m，底下壓實碎石填到實心、上面清空）。只蓋一次（mod storage pass_road），小鎮的地形做好之後
local cfg = rockmech.cfg
if not (cfg.career and cfg.pass_road and cfg.terrain and cfg.terrain.mode == "ridge") then return end
local storage = rockmech.collapse.storage
local stress = rockmech.stress
local PL = dofile(core.get_modpath("rockmech") .. "/passline.lua")
local BUILT = "pass_road"
local WIDTH = 8
local GRADE, LEG, R, BLEND, NOTCH, FLOOR = 0.10, 200, 10, 100, 3, 8

local function ground(x, z) return (stress.terrain_rise(cfg, math.floor(x + 0.5), math.floor(z + 0.5))) end
-- 每 1 m 一點（線性內插 x、z、y）
local function resample(pts)
	local out = {{x = pts[1].x, z = pts[1].z, y = pts[1].y}}
	local carry = 0
	for i = 1, #pts - 1 do
		local a, b = pts[i], pts[i + 1]
		local L = math.sqrt((b.x - a.x) ^ 2 + (b.z - a.z) ^ 2)
		local s = 1 - carry
		while s <= L do
			local t = s / L
			out[#out + 1] = {x = a.x + (b.x - a.x) * t, z = a.z + (b.z - a.z) * t, y = a.y + (b.y - a.y) * t}
			s = s + 1
		end
		carry = L - (s - 1)
	end
	return out
end

-- 谷地那一段：from → to（A*，坡度由緩到陡試），每 1 m 一點；縱斷面貼地面，to 那一端接到 end_y
local function valley_leg(RL, from, to, end_y)
	local box = {x1 = math.min(from.x, to.x) - 120, z1 = math.min(from.z, to.z) - 120,
		x2 = math.max(from.x, to.x) + 120, z2 = math.max(from.z, to.z) + 120}
	local path
	for _, mg in ipairs({0.08, 0.12, 0.18, 10}) do
		path = RL.route(from, to, 6, function() return false end, {}, box, mg)
		if path then break end
	end
	path = path or {from}
	path[#path + 1] = {x = to.x, z = to.z}
	local line = RL.smooth_line(path)
	return line, RL.profile(line, end_y)
end

local building = false
local function build()
	local RL = rockmech.roadlib
	if building or not RL or storage:get_string(BUILT) == "1" then return end
	building = true
	local sy = cfg.surface_y or 0
	local x0 = cfg.pass_road.x
	local mtn = resample(PL.plan({ground = ground, crest = function(x) return (stress.ridge_crest(cfg, x)) end,
		W = cfg.terrain.scale * 1.15, x0 = x0, grade = GRADE, leg = LEG, r = R, blend = BLEND, notch = NOTCH, floor = FLOOR}))
	local ys = {}
	for i, p in ipairs(mtn) do ys[i] = sy + p.y + 1 end
	-- 北段：小鎮最靠近北邊山腳的路點 → 山腳
	local a, b = mtn[1], mtn[#mtn]
	local from = {x = x0, z = a.z + 150}
	local V2 = rockmech.village
	local P = V2 and V2.get()
	if P then
		local best = math.huge
		for _, r in ipairs(P.roads) do
			for _, q in ipairs(r.points) do
				local dd = (q[1] - a.x) ^ 2 + (q[2] - a.z) ^ 2
				if dd < best then best, from = dd, {x = q[1], z = q[2]} end
			end
		end
	end
	local nline, nys = valley_leg(RL, from, {x = math.floor(a.x + 0.5), z = math.floor(a.z + 0.5)}, ys[1])
	-- 南段：終點 → 南邊山腳（再倒過來：山腳 → 終點）
	local sline, sys = valley_leg(RL, {x = x0, z = cfg.pass_road.south}, {x = math.floor(b.x + 0.5), z = math.floor(b.z + 0.5)}, ys[#ys])
	local cells = {}
	local skip = function(x, z) return V2 and V2.in_village and V2.in_village(x, z, 1) or false end
	RL.stamp(cells, nline, nys, skip, WIDTH)
	RL.stamp(cells, mtn, ys, skip, WIDTH)
	RL.stamp(cells, sline, sys, skip, WIDTH)
	-- 道路中線（每 2 m 一點，小鎮 → 南邊）
	local keep = {}
	local function add(line) for i = 1, #line, 2 do keep[#keep + 1] = {math.floor(line[i].x * 10 + 0.5) / 10, math.floor(line[i].z * 10 + 0.5) / 10} end end
	add(nline); add(mtn)
	local rev = {}
	for i = #sline, 1, -1 do rev[#rev + 1] = sline[i] end
	add(rev)
	storage:set_string("pass_line", core.serialize(keep))
	core.log("action", ("[rockmech] 翻山道路：山上 %d m（鞍部路面 y = %.0f）、北段 %d m、南段 %d m"):format(#mtn, ys[math.floor(#ys / 2)], #nline, #sline))
	RL.pave_cells(cells, "翻山道路", function()
		storage:set_string(BUILT, "1")
		building = false
	end, true)
end
rockmech.pass_road_build = build

-- 小鎮的地形做好之後才蓋
local bt = 0
core.register_globalstep(function(dtime)
	bt = bt + dtime
	if bt < 5 then return end
	bt = 0
	if storage:get_string(BUILT) == "1" or building then return end
	local ready = cfg.village and storage:get_string("village_ground") == "1" or (not cfg.village and storage:get_string("career_site") ~= "")
	if ready then build() end
end)
