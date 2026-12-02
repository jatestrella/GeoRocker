dofile((debug.getinfo(1, "S").source:match("^@(.*[/\\])") or "./") .. "helper.lua")
local G = load_module("surveygeom")
local function near(a, b, tol) return math.abs(a - b) <= (tol or 1e-6) end

describe("雷射導線的幾何 surveygeom", function()
	it("方位角、坡度 → 方向：由北順時針", function()
		local d = G.dir(0, 0)
		assert.is_true(near(d.x, 0) and near(d.z, 1) and near(d.y, 0))
		d = G.dir(90, 0)
		assert.is_true(near(d.x, 1) and near(d.z, 0))
		d = G.dir(180, 10)
		assert.is_true(near(d.y / math.sqrt(d.x ^ 2 + d.z ^ 2), 0.1) and d.z < 0)
	end)

	it("瞄準另一根樁：方位角、坡度用座標算", function()
		local az, gr = G.aim({x = 0, y = 18, z = 401}, {x = 0, y = 18, z = -361})
		assert.is_true(near(az, 180) and near(gr, 0))
		az, gr = G.aim({x = 0, y = 0, z = 0}, {x = 100, y = -2, z = 100})
		assert.is_true(near(az, 45) and near(gr, -2 / (100 * math.sqrt(2)) * 100))
		-- 方向轉回去，從 a 走水平距離就到 b
		local a, b = {x = 3, y = 10, z = -7}, {x = -250, y = 22, z = 410}
		local az2, gr2 = G.aim(a, b)
		local d = G.dir(az2, gr2)
		local L = math.sqrt((b.x - a.x) ^ 2 + (b.y - a.y) ^ 2 + (b.z - a.z) ^ 2)
		assert.is_true(near(a.x + d.x * L, b.x, 1e-6) and near(a.y + d.y * L, b.y, 1e-6) and near(a.z + d.z * L, b.z, 1e-6))
	end)

	it("點相對雷射線：沿線距離、右手邊偏移、雷射高程", function()
		local O, D = G.origin({x = 0, y = 18, z = 0}), G.dir(0, 1)    -- 朝北、上坡 1%
		local along, right, y = G.offset(O, D, {x = 2, y = 30, z = 100})
		assert.is_true(near(along, 100) and near(right, 2) and near(y, 18.4 + 1))
		local _, r2 = G.offset(O, D, {x = -3, y = 0, z = 50})
		assert.is_true(near(r2, -3))
	end)

	it("鑽堡工作面：雷射線落在哪一格、設計底板", function()
		-- 樁在 (0, 18, 401)，朝南水平；鑽堡在 z = 200、往右偏 2.4 m（x = -2.4，朝南時右手是西）、朝南
		local O, D = G.origin({x = 0, y = 18, z = 401}), G.dir(180, 0)
		local c, y = G.at_face(O, D, {x = -2.4, y = 19.5, z = 200}, {x = 0, z = -1}, 3)
		assert.are.equal(0, c.x)
		assert.are.equal(197, c.z)
		assert.are.equal(18, G.floor_row(y))
		-- 反方向開（朝北）也對得到同一條線
		c = G.at_face(O, D, {x = 1.2, y = 19.5, z = 200}, {x = 0, z = 1}, 3)
		assert.are.equal(0, c.x)
		assert.are.equal(203, c.z)
		-- 車頭跟雷射線垂直：不對齊
		assert.is_nil(G.at_face(O, D, {x = 0, y = 19.5, z = 200}, {x = 1, z = 0}, 3))
		-- 下坡 2%：往前 100 m 底板低 2 層
		local D2 = G.dir(180, -2)
		local _, y2 = G.at_face(O, D2, {x = 0, y = 19.5, z = 304}, {x = 0, z = -1}, 3)
		assert.are.equal(16, G.floor_row(y2))
	end)

	it("車頭偏幾度：正 = 偏右，雷射線兩個方向都算", function()
		local D = G.dir(0, 0)
		assert.is_true(near(G.heading_diff(D, {x = math.sin(math.rad(5)), z = math.cos(math.rad(5))}), 5))
		assert.is_true(near(G.heading_diff(D, {x = -math.sin(math.rad(3)), z = math.cos(math.rad(3))}), -3))
		-- 朝南開、車頭往西偏（朝南時西是右手）
		assert.is_true(near(G.heading_diff(D, {x = -math.sin(math.rad(4)), z = -math.cos(math.rad(4))}), 4))
	end)
end)
