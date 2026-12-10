-- rockmech/tunnelgoals.lua
-- 隧道的工程目標條件（goals.txt），照 rockmech_tunnel_design 的設計線、設計斷面（幾何在 tunnelsection.lua）：
--   advance 長度        從任一洞口沿設計線挖進幾 m：每 1 m 一片，設計斷面挖開九成五以上才算；
--                       從洞口往裡數到第一片沒挖開的為止；上面沒頂的（洞口外的山坡、路塹）跳過、不算長度
--   fault [前後 m]      任一條斷層帶（設計線穿過斷層角礫岩的那一段，前後各加幾 m，預設 5）每一片都挖開
-- 「挖開」：空氣、走得過去的東西（噴凝土層、火把…）或鋼支保都算；碎石沒清掉不算。
local TS = dofile(core.get_modpath("rockmech") .. "/tunnelsection.lua")
rockmech.tunnelsection = TS
local S = rockmech.S
local cfg = rockmech.cfg

local OPEN_RATIO = 0.95   -- 一片的設計斷面挖開幾成算挖開
local COVER = 16          -- 頂拱上面幾 m 內有岩石才算「有頂」
local KEEP = 5            -- 讀過的 mapblock、算過的片留多久（s）；挖、放方塊那塊馬上丟掉
local BS = 16

local clock = 0
core.register_globalstep(function(dtime) clock = clock + dtime end)

-- 地圖 ---------------------------------------------------------------------
-- 每格分三種：1 挖開、0 實心（算頂）、2 實心但不算頂（樹木、植物）
local kind_cid = {}
local function kind(cid)
	local k = kind_cid[cid]
	if k == nil then
		local name = core.get_name_from_content_id(cid)
		local def = core.registered_nodes[name]
		local g = def and def.groups or {}
		if name == "air" or (name ~= "ignore" and def and def.walkable == false and (def.liquidtype or "none") == "none")
			or (g.rockmech_steelarch or 0) > 0 then
			k = 1
		elseif (g.tree or 0) > 0 or (g.leaves or 0) > 0 or (g.flora or 0) > 0 or (g.wood or 0) > 0 then
			k = 2
		else
			k = 0
		end
		kind_cid[cid] = k
	end
	return k
end

local floor = math.floor
local blocks = {}
local function bkey(bx, by, bz) return bx .. "," .. by .. "," .. bz end
local function block(bx, by, bz)
	local k = bkey(bx, by, bz)
	local b = blocks[k]
	if b and clock - b.t < KEEP then return b end
	local minp = {x = bx * BS, y = by * BS, z = bz * BS}
	local maxp = {x = minp.x + BS - 1, y = minp.y + BS - 1, z = minp.z + BS - 1}
	local vm = VoxelManip()
	local e1, e2 = vm:read_from_map(minp, maxp)
	local data = vm:get_data()
	local area = VoxelArea:new({MinEdge = e1, MaxEdge = e2})
	local v = {}
	for z = 0, BS - 1 do for y = 0, BS - 1 do for x = 0, BS - 1 do
		v[x + y * BS + z * BS * BS + 1] = kind(data[area:index(minp.x + x, minp.y + y, minp.z + z)])
	end end end
	b = {t = clock, v = v}
	blocks[k] = b
	return b
end
local function node(x, y, z)
	local bx, by, bz = floor(x / BS), floor(y / BS), floor(z / BS)
	return block(bx, by, bz).v[(x - bx * BS) + (y - by * BS) * BS + (z - bz * BS) * BS * BS + 1]
end
local function dirty(pos) blocks[bkey(floor(pos.x / BS), floor(pos.y / BS), floor(pos.z / BS))] = nil end
core.register_on_dignode(dirty)
core.register_on_placenode(dirty)

-- 設計線 -------------------------------------------------------------------
local D = cfg.tunnel_design
local line = D and TS.line(D.a, D.b)
local mask = D and TS.mask(D.w, D.h)
local offs = D and TS.offsets(D.w)

local ends      -- 兩個洞口：{t0, t1, step, 名稱}
if line then
	local a, b = D.a, D.b
	local ns = math.abs(b.z - a.z) >= math.abs(b.x - a.x)
	local function nm(p, q)
		if ns then return p.z > q.z and S("North portal") or S("South portal") end
		return p.x > q.x and S("East portal") or S("West portal")
	end
	ends = {{0, line.n, 1, nm(a, b)}, {line.n, 0, -1, nm(b, a)}}
end

-- 第 t 片：挖開了沒（設計斷面九成五以上）、上面有沒有頂（中心往上 COVER m 內有實心）
local slices = {}
local function slice(t)
	local s = slices[t]
	if s and clock - s.t < KEEP then return s.ok, s.roofed end
	local need = #mask * OPEN_RATIO
	local ok = false
	for _, c in ipairs(offs) do
		local open = 0
		TS.cells(line, mask, t, c, function(x, y, z) if node(x, y, z) == 1 then open = open + 1 end end)
		if open >= need then ok = true break end
	end
	local x, z, y0 = line.at(t)
	x, z = floor(x + 0.5), floor(z + 0.5)
	local roofed = false
	for y = y0 + mask.h, y0 + mask.h + COVER do
		if node(x, y, z) == 0 then roofed = true break end
	end
	slices[t] = {t = clock, ok = ok, roofed = roofed}
	return ok, roofed
end

-- 斷層帶在設計線上的區間（斷面中間的高度在斷層角礫岩裡）
local fault_zones
local function zones()
	if fault_zones then return fault_zones end
	local st = cfg.strata
	local flags = {}
	if st and st.faults and rockmech.stress.strata_domain then
		for t = 0, line.n do
			local x, z, y0 = line.at(t)
			flags[t] = rockmech.stress.strata_domain(st, x, z, y0 + mask.h / 2) == nil
		end
	end
	fault_zones = TS.zones(flags, line.n)
	return fault_zones
end

-- 工程目標的條件 -------------------------------------------------------------
rockmech.goals.register("advance", {
	parse = function(s)
		local n = tonumber(s:match("^%s*(%S+)%s*$") or "")
		if not n or n <= 0 then return nil, S("use: advance length") end
		if not line then return nil, S("this map has no tunnel design") end
		return {len = math.floor(n + 0.5)}
	end,
	check = function(player, acc, a)
		local best, who = -1, ""
		for _, e in ipairs(ends) do
			local n = TS.advance(slice, e[1], e[2], e[3], a.len)
			if n > best then best, who = n, e[4] end
		end
		if best >= a.len then return true, "" end
		return false, S("@1 @2/@3 m", who, best, a.len)
	end,
})

rockmech.goals.register("fault", {
	parse = function(s)
		local m = s:match("^%s*$") and 5 or tonumber(s:match("^%s*(%S+)%s*$") or "")
		if not m or m < 0 then return nil, S("use: fault [margin]") end
		if not line then return nil, S("this map has no tunnel design") end
		return {margin = math.floor(m + 0.5)}
	end,
	check = function(player, acc, a)
		local zs = zones()
		if #zs == 0 then return false, S("No fault zone on the tunnel line") end
		local best, blen = -1, 0
		for _, zn in ipairs(zs) do
			local t0, t1 = math.max(0, zn[1] - a.margin), math.min(line.n, zn[2] + a.margin)
			local n = 0
			for t = t0, t1 do if slice(t) then n = n + 1 end end
			local len = t1 - t0 + 1
			if n >= len then return true, "" end
			if best < 0 or n / len > best / blen then best, blen = n, len end
		end
		return false, S("Fault zone @1/@2 m", best, blen)
	end,
})

-- 測試用
rockmech.tunnelgoals = {slice = slice, zones = zones, line = line, mask = mask,
	clear = function() blocks, slices = {}, {} end}
