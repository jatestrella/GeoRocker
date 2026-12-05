dofile((debug.getinfo(1, "S").source:match("^@(.*[/\\])") or "./") .. "helper.lua")
local M = load_module("linkpath")

-- 小模型：兩端 a (0,0,0)、b (0,0,60)，地面 y < 0 實心；山：|z - 30| < 25 的地方 y ≤ 地形高實心（中間高 40）
-- dig(z0, z1)：挖 3 寬 3 高的隧道（x -1..1、y 0..2）；hole：中間只開 1 格的小洞
local function world(opts)
	opts = opts or {}
	local function ground(x, z)
		local dz = math.abs(z - 30)
		if dz >= 25 then return -1 end
		return math.floor(40 * (1 - dz / 25))
	end
	local function solid(x, y, z)
		if y < 0 then return true end
		if y > ground(x, z) then return false end
		for _, seg in ipairs(opts.dig or {}) do
			if math.abs(x) <= 1 and y <= 2 and z >= seg[1] and z <= seg[2] then return false end
		end
		if opts.hole and x == 0 and y == 1 and z == opts.hole then return false end
		return true
	end
	local function pass(x, y, z)
		if solid(x, y, z) then return 0 end
		return y + 1 <= ground(x, z) and 2 or 1
	end
	local function cell(cx, cy, cz)
		local info, t0, t1
		for z = cz * M.C, cz * M.C + M.C - 1 do for y = cy * M.C, cy * M.C + M.C - 1 do for x = cx * M.C, cx * M.C + M.C - 1 do
			local p = pass(x, y, z)
			if p > 0 then
				info = info or {}
				if p == 2 then t0 = math.min(t0 or z, z); t1 = math.max(t1 or z, z) end
			end
		end end end
		if info then info.tmin, info.tmax = t0, t1 end
		return info
	end
	return pass, cell
end

local a, b = {x = 0, y = 0, z = 0}, {x = 0, y = 0, z = 60}

describe("linkpath 隧道貫通", function()
	it("沒挖：翻山的空氣被高度範圍擋掉，粗查沒連上；還差的長度是兩端之間扣掉山外的空地", function()
		local pass, cell = world()
		local j = M.job(a, b, 66, -4, 12)
		local r = M.coarse(j, cell)
		assert.is_false(r.linked)
		assert.near(60, r.gap, 1e-9)        -- 沒有頂蓋的空氣不算進度
		assert.is_nil(M.fine(j, pass))
	end)
	it("沒有高度範圍的話翻山會連上（所以要擋）", function()
		local pass = world()
		local j = M.job(a, b, 200, -4, 100)
		assert.truthy(M.fine(j, pass))
	end)
	it("兩頭各挖一段：還差的長度＝中間沒挖的", function()
		local _, cell = world({dig = {{5, 20}, {42, 55}}})
		local j = M.job(a, b, 66, -4, 12)
		local r = M.coarse(j, cell)
		assert.is_false(r.linked)
		assert.near(20, r.reach_a, 1e-9)
		assert.near(18, r.reach_b, 1e-9)
		assert.near(22, r.gap, 1e-9)
	end)
	it("挖通：連通，長度不超過門檻", function()
		local pass, cell = world({dig = {{5, 55}}})
		local j = M.job(a, b, 66, -4, 12)
		assert.is_true(M.coarse(j, cell).linked)
		local len = M.fine(j, pass)
		assert.truthy(len)
		assert.truthy(len <= 66 and len >= 60)
	end)
	it("中間留 1 格的牆：粗查說連上，細查沒通", function()
		local pass, cell = world({dig = {{5, 29}, {31, 55}}})
		local j = M.job(a, b, 66, -4, 12)
		assert.is_true(M.coarse(j, cell).linked)
		assert.is_nil(M.fine(j, pass))
	end)
	it("牆上打穿一個小洞就算貫通", function()
		local pass = world({dig = {{5, 29}, {31, 55}}, hole = 30})
		assert.truthy(M.fine(M.job(a, b, 66, -4, 12), pass))
	end)
	it("不能鑽斜角的縫", function()
		-- 隧道 z 5..29 在 y 0..2，另一段 z 31..55 墊高到 y 3..5：只在 (z 30) 斜角相接
		local pass0 = world({dig = {{5, 29}}})
		local function pass(x, y, z)
			if math.abs(x) <= 1 and y >= 3 and y <= 5 and z >= 30 and z <= 55 then return 2 end
			if math.abs(x) <= 1 and y >= 0 and y <= 2 and z > 55 then return 1 end
			return pass0(x, y, z)
		end
		-- 先確認不加斜縫規則會怎樣不重要；這裡只要求沒通
		assert.is_nil(M.fine(M.job(a, b, 80, -4, 12), pass))
	end)
	it("繞太遠：彎過去接上，但全長超過門檻就不算", function()
		-- 往旁邊彎 12 m 再回來
		local pass0 = world()
		local function pass(x, y, z)
			if y >= 0 and y <= 2 then
				if math.abs(x) <= 1 and (z <= 15 or z >= 45) then return 2 end
				if z >= 14 and z <= 16 and x >= 0 and x <= 13 then return 2 end
				if z >= 44 and z <= 46 and x >= 0 and x <= 13 then return 2 end
				if x >= 11 and x <= 13 and z >= 14 and z <= 46 then return 2 end
			end
			return pass0(x, y, z)
		end
		assert.is_nil(M.fine(M.job(a, b, 66, -4, 12), pass))
		local len = M.fine(M.job(a, b, 90, -4, 12), pass)
		assert.truthy(len and len > 66 and len <= 90)
	end)
end)
