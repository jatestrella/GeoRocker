-- rockmech/breakthrough.lua
-- 隧道貫通：工程目標的條件 connect（goals.txt）。判斷在 linkpath.lua（純函式），這裡接引擎：
--   用 VoxelManip 一個 mapblock 一個 mapblock 讀，記每格是實心、空氣、還是有頂的空氣（頭上 16 m 內有實心，樹不算）；
--   粗查、細查放在 coroutine 裡，每個 globalstep 做一點（BUDGET 毫秒），做完隔 EVERY 秒再查一次。
-- goals.txt：connect 一端x,y,z 另一端x,y,z 長度門檻
--   例：connect 0,19,401 0,19,-361 840
--   高度範圍：兩端裡低的減、高的加兩倍隧道高度（rockmech_tunnel_design 的斷面高，沒有就用 8 m）
local LP = dofile(core.get_modpath("rockmech") .. "/linkpath.lua")
rockmech.linkpath = LP
local S = rockmech.S

local EVERY = 10          -- 查完隔幾秒再查（s）
local BUDGET = 4000       -- 每個 globalstep 最多算多久（μs）
local KEEP = 30           -- 讀過的 mapblock 留多久（s），挖、放方塊那塊馬上丟掉
local BS, COVER = 16, 16

-- 地圖 ---------------------------------------------------------------------
local pass_cid = {}
local function passable(cid)
	local p = pass_cid[cid]
	if p == nil then
		local name = core.get_name_from_content_id(cid)
		local def = core.registered_nodes[name]
		p = name == "air" or (name ~= "ignore" and def ~= nil and def.walkable == false
			and (def.liquidtype or "none") == "none") or false
		pass_cid[cid] = p
	end
	return p
end

-- 算不算「頂」（有頂的空氣才算隧道的進度）：實心、而且不是樹木、植物（樹下的空氣不算挖進去）
local roof_cid = {}
local function roof_like(cid)
	local r = roof_cid[cid]
	if r == nil then
		local def = core.registered_nodes[core.get_name_from_content_id(cid)]
		local g = def and def.groups or {}
		r = not passable(cid) and not ((g.tree or 0) > 0 or (g.leaves or 0) > 0 or (g.flora or 0) > 0 or (g.wood or 0) > 0)
		roof_cid[cid] = r
	end
	return r
end

local blocks = {}
local floor = math.floor
local function bkey(bx, by, bz) return LP.key(bx, by, bz) end
local function now() return core.get_us_time() / 1e6 end

-- 一個 mapblock：{t, v = {[i] = 0/1/2}}（i = lx + ly*16 + lz*256 + 1）
local function block(bx, by, bz)
	local k = bkey(bx, by, bz)
	local b = blocks[k]
	local t = now()
	if b and t - b.t < KEEP then return b end
	local minp = {x = bx * BS, y = by * BS, z = bz * BS}
	local maxp = {x = minp.x + BS - 1, y = minp.y + BS - 1 + COVER, z = minp.z + BS - 1}
	local vm = VoxelManip()
	local e1, e2 = vm:read_from_map(minp, maxp)
	local data = vm:get_data()
	local area = VoxelArea:new({MinEdge = e1, MaxEdge = e2})
	local v = {}
	for lz = 0, BS - 1 do for lx = 0, BS - 1 do
		local roof = nil                               -- 往下掃，最近一個實心的高度
		for y = maxp.y, minp.y, -1 do
			local cid = data[area:index(minp.x + lx, y, minp.z + lz)]
			local open = passable(cid)
			if roof_like(cid) then roof = y end
			if y < minp.y + BS then
				local ly = y - minp.y
				v[lx + ly * BS + lz * BS * BS + 1] = not open and 0 or (roof and roof - y <= COVER and 2 or 1)
			end
		end
	end end
	b = {t = t, v = v}
	blocks[k] = b
	return b
end
local function dirty(pos) blocks[bkey(floor(pos.x / BS), floor(pos.y / BS), floor(pos.z / BS))] = nil end
core.register_on_dignode(function(pos) dirty(pos) end)
core.register_on_placenode(function(pos) dirty(pos) end)

local function pass(x, y, z)
	local bx, by, bz = floor(x / BS), floor(y / BS), floor(z / BS)
	return block(bx, by, bz).v[(x - bx * BS) + (y - by * BS) * BS + (z - bz * BS) * BS * BS + 1]
end

local function cell_fn(j)
	local C = LP.C
	return function(cx, cy, cz)
		local info, t0, t1
		for z = cz * C, cz * C + C - 1 do for y = cy * C, cy * C + C - 1 do for x = cx * C, cx * C + C - 1 do
			if LP.allowed(j, x, y, z) then
				local p = pass(x, y, z)
				if p > 0 then
					info = info or {}
					if p == 2 then
						local t = LP.t(j, x, y, z)
						t0 = t0 and math.min(t0, t) or t
						t1 = t1 and math.max(t1, t) or t
					end
				end
			end
		end end end
		if info then info.tmin, info.tmax = t0, t1 end
		return info
	end
end

-- 工作 ---------------------------------------------------------------------
-- jobs[參數字串] = {j, co, result = {linked, gap, almost}, next = 下次開始的時間}
local jobs = {}

local function run(job)
	local step = function() coroutine.yield() end
	local r = LP.coarse(job.j, cell_fn(job.j), step)
	if r.linked then
		local len = LP.fine(job.j, pass, step)
		r = len and {linked = true, len = len} or {linked = false, almost = true}
	end
	return r
end

local function start(job)
	job.co = coroutine.create(function() return run(job) end)
end

core.register_globalstep(function()
	local t0 = core.get_us_time()
	for _, job in pairs(jobs) do
		if job.co then
			while core.get_us_time() - t0 < BUDGET do
				local ok, res = coroutine.resume(job.co)
				if not ok then
					core.log("error", "[rockmech] breakthrough: " .. tostring(res))
					job.co, job.next = nil, now() + EVERY
					break
				end
				if coroutine.status(job.co) == "dead" then
					job.result, job.co, job.next = res, nil, now() + EVERY
					-- 清掉放太久的 mapblock
					local t = now()
					for k, b in pairs(blocks) do if t - b.t > KEEP then blocks[k] = nil end end
					break
				end
			end
		elseif job.next and now() >= job.next and not job.result.linked then
			start(job)
		end
	end
end)

-- 測試用：同步跑完一次
function rockmech.breakthrough_check(a, b, maxlen, ylo, yhi)
	local co = coroutine.create(function() return run({j = LP.job(a, b, maxlen, ylo, yhi)}) end)
	local ok, res
	repeat ok, res = coroutine.resume(co) until not ok or coroutine.status(co) == "dead"
	return ok and res or nil
end
rockmech.breakthrough_blocks = blocks

-- 工程目標的條件 -------------------------------------------------------------
local function xyz(s)
	local x, y, z = (s or ""):match("^(%-?[%d%.]+),(%-?[%d%.]+),(%-?[%d%.]+)$")
	if not x then return nil end
	return {x = math.floor(tonumber(x) + 0.5), y = math.floor(tonumber(y) + 0.5), z = math.floor(tonumber(z) + 0.5)}
end

rockmech.goals.register("connect", {
	parse = function(s)
		local p1, p2, n = s:match("^(%S+)%s+(%S+)%s+(%S+)$")
		local a, b, maxlen = xyz(p1), xyz(p2), tonumber(n)
		if not (a and b and maxlen) then return nil, S("use: connect x,y,z x,y,z length") end
		local H = rockmech.cfg.tunnel_design and rockmech.cfg.tunnel_design.h or 8
		return {key = s, a = a, b = b, maxlen = maxlen,
			ylo = math.min(a.y, b.y) - 2 * H, yhi = math.max(a.y, b.y) + 2 * H}
	end,
	check = function(player, acc, a)
		local job = jobs[a.key]
		if not job then
			job = {j = LP.job(a.a, a.b, a.maxlen, a.ylo, a.yhi), result = {}}
			jobs[a.key] = job
			start(job)
		end
		local r = job.result
		if r.linked then
			rockmech.achieve_account(acc, "breakthrough")
			return true, ""
		end
		if r.almost then return false, S("Almost through") end
		if r.gap then return false, S("@1 m to go", ("%.0f"):format(r.gap)) end
		return false, S("Checking...")
	end,
})
