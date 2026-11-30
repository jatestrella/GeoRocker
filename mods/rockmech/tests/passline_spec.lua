dofile((debug.getinfo(1, "S").source:match("^@(.*[/\\])") or "./") .. "helper.lua")
local PL = load_module("passline")

describe("翻山道路線形 passline", function()
	-- 東西向的山：山脊在 z = 0、高 150 m、半寬 400 m（cos 鐘形）
	local function ground(x, z)
		local s = math.abs(z) / 400
		return s < 1 and 150 * (1 + math.cos(math.pi * s)) / 2 or 0
	end
	local o = {ground = ground, crest = function() return 0 end, W = 400, x0 = 0, grade = 0.1, leg = 200, r = 10, blend = 100, notch = 3, floor = 8}
	local line, top = PL.plan(o)

	it("鞍部路塹比山脊低 notch，兩頭到山腳", function()
		assert.is_true(math.abs(top - 147) < 1e-6)
		assert.is_true(line[1].z > 0 and line[#line].z < 0)
		assert.is_true(line[1].y <= 8.5 and line[#line].y <= 8.5)
	end)

	it("坡度不超過設定，路段沿等高線（離開髮夾彎的地方挖填很小）", function()
		local maxd = 0
		for i = 2, #line do
			local a, b = line[i - 1], line[i]
			local h = math.sqrt((b.x - a.x) ^ 2 + (b.z - a.z) ^ 2)
			if h > 0.2 then assert.is_true(math.abs(b.y - a.y) / h <= 0.1 + 1e-6) end
			maxd = math.max(maxd, math.abs(b.y - ground(b.x, b.z)))
		end
		assert.is_true(maxd < 10)
	end)

	it("不同的路段之間至少隔 2r − 一點（不重疊）", function()
		local acc = {0}
		for i = 2, #line do acc[i] = acc[i - 1] + math.sqrt((line[i].x - line[i - 1].x) ^ 2 + (line[i].z - line[i - 1].z) ^ 2) end
		local worst = math.huge
		for i = 1, #line, 3 do for j = i + 1, #line, 3 do
			if acc[j] - acc[i] > 60 then
				worst = math.min(worst, math.sqrt((line[i].x - line[j].x) ^ 2 + (line[i].z - line[j].z) ^ 2))
			end
		end end
		assert.is_true(worst > 12)
	end)
end)
