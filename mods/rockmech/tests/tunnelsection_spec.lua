dofile((debug.getinfo(1, "S").source:match("^@(.*[/\\])") or "./") .. "helper.lua")
local T = load_module("tunnelsection")

describe("隧道設計斷面 tunnelsection", function()
	it("12 × 8 馬蹄形：頂排 6 格、次頂排 10 格，共 88 格", function()
		local m = T.mask(12, 8)
		assert.are.equal(88, #m)
		local row = {}
		for _, ij in ipairs(m) do row[ij[2]] = (row[ij[2]] or 0) + 1 end
		assert.are.equal(6, row[7])
		assert.are.equal(10, row[6])
		assert.are.equal(12, row[0])
	end)

	it("偶數寬兩種對齊、奇數寬一種", function()
		assert.are.same({5, 6}, T.offsets(12))
		assert.are.same({5}, T.offsets(11))
	end)

	it("設計線：朝南的片、右手是西、底板照坡度", function()
		local L = T.line({x = 0, y = 19, z = 401}, {x = 0, y = 29, z = -361})
		assert.are.equal(762, L.n)
		assert.is_true(math.abs(L.rx + 1) < 1e-9 and math.abs(L.rz) < 1e-9)
		local x, z, y = L.at(381)
		assert.is_true(math.abs(x) < 1e-9 and math.abs(z - 20) < 1e-9)
		assert.are.equal(24, y)
		-- 一片的格子：x 從 5 到 −6（對齊 5），12 格寬
		local xs = {}
		T.cells(L, T.mask(12, 8), 0, 5, function(cx, cy, cz) if cy == 19 then xs[#xs + 1] = cx end end)
		table.sort(xs)
		assert.are.equal(-6, xs[1]); assert.are.equal(5, xs[#xs])
	end)

	it("挖進幾 m：沒頂的跳過、有頂沒挖開的就停", function()
		-- 0–1 洞口外的山坡（沒挖、沒頂）、2–4 路塹（挖開、沒頂）、5–24 洞內挖開、25 沒挖開、26 以後挖開
		local function slice(t)
			if t == 25 then return false, true end
			if t < 2 then return false, false end
			return true, t >= 5
		end
		assert.are.equal(20, T.advance(slice, 0, 100, 1))
		assert.are.equal(12, T.advance(slice, 0, 100, 1, 12))
		-- 從另一端往回數
		assert.are.equal(100 - 26 + 1, T.advance(slice, 100, 0, -1))
	end)

	it("連續區間", function()
		local f = {[0] = false, true, true, false, false, true}
		assert.are.same({{1, 2}, {5, 5}}, T.zones(f, 5))
		assert.are.same({}, T.zones({}, 3))
	end)
end)
