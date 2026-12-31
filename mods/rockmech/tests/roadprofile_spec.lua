dofile((debug.getinfo(1, "S").source:match("^@(.*[/\\])") or "./") .. "helper.lua")
local R = load_module("roadprofile")

local function maxgrade(y)
	local m = 0
	for i = 2, #y do m = math.max(m, math.abs(y[i] - y[i - 1])) end
	return m
end

describe("roadprofile.design", function()
	it("平地照舊是平的", function()
		local g = {}
		for i = 1, 50 do g[i] = 3 end
		local y, cut = R.design(g)
		for i = 1, 50 do assert.near(3, y[i], 1e-9) end
		assert.near(0, cut, 1e-9)
	end)
	it("1 m 一階的台階抹成坡道，坡度不超過上限", function()
		local g = {}
		for i = 1, 80 do g[i] = math.floor(i / 10) end      -- 每 10 m 一格台階（10%）
		local y = R.design(g, {grade = 0.08})
		assert.truthy(maxgrade(y) <= 0.08 + 1e-9, "grade " .. maxgrade(y))
		for i = 2, 80 do assert.truthy(math.abs(y[i] - y[i - 1]) < 0.5) end
	end)
	it("陡坡（30%）壓到 8%：從固定的起點用 8% 爬", function()
		local g = {}
		for i = 1, 60 do g[i] = i <= 30 and 0 or (i - 30) * 0.3 end
		local y = R.design(g, {grade = 0.08, fixed = {[1] = 0}})
		assert.truthy(maxgrade(y) <= 0.08 + 1e-9)
		assert.near(0, y[1], 1e-9)
	end)
	it("固定點（地磅）不動，前面用最大坡度接過去", function()
		local g, fixed = {}, {}
		for i = 1, 150 do g[i] = 1 end
		for i = 131, 150 do fixed[i] = 7.5 end               -- 地磅那段比地面高 6.5 m（8% 要 81 m 才接得上）
		local y = R.design(g, {grade = 0.08, fixed = fixed})
		for i = 131, 150 do assert.near(7.5, y[i], 1e-9) end
		assert.truthy(maxgrade(y) <= 0.08 + 1e-9, "grade " .. maxgrade(y))
		assert.near(7.5 - 0.08 * 10, y[121], 0.05)           -- 地磅前 10 m 低 0.8 m
		assert.near(1, y[1], 0.05)                          -- 遠處貼著地面
	end)
	it("兩端都固定：起點接小鎮的路面高程", function()
		local g = {}
		for i = 1, 40 do g[i] = 5 end
		local y = R.design(g, {grade = 0.1, fixed = {[1] = 4, [40] = 6}})
		assert.near(4, y[1], 1e-9); assert.near(6, y[40], 1e-9)
		assert.truthy(maxgrade(y) <= 0.1 + 1e-9)
	end)
end)

describe("roadprofile.resample", function()
	it("每 1 m 一點，含頭尾", function()
		local r = R.resample({{0, 0}, {0, 4}, {3, 4}}, 1)
		assert.are.equal(8, #r)
		assert.near(4, r[5].z, 1e-9); assert.near(3, r[8].x, 1e-9)
	end)
end)
