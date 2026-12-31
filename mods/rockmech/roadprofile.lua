-- rockmech/roadprofile.lua
-- 道路縱斷面設計（純函式，tests/roadprofile_spec.lua）。
-- 輸入：沿道路中線每 1 m 的地面高程 g[i]（路面要放的高度：最上面那格實心的頂面）。
-- 1. 前後各 smooth m 平均（短距離的起伏抹掉）
-- 2. 固定點（fixed[i] = 高程：接到別條路的路口、地磅、門前）：每一點離固定點 d m，高程限制在 h ± 坡度 × d 之內
--    （從固定點用最大坡度上下坡接過來）
-- 3. 相鄰兩點高差 ≤ 坡度 × 1 m（前後各掃一次；固定點不動）
-- 4. 豎曲線：再前後各 curve m 平均一次（坡度轉折磨圓），固定點放回去，再限一次坡度
-- 回傳 y[i]（路面高程）、最大挖填（y − g，正：填）
local R = {}

local function movavg(v, w)
	local n, out = #v, {}
	if w <= 0 then for i = 1, n do out[i] = v[i] end return out end
	-- 前綴和
	local cs = {[0] = 0}
	for i = 1, n do cs[i] = cs[i - 1] + v[i] end
	for i = 1, n do
		local a, b = math.max(1, i - w), math.min(n, i + w)
		out[i] = (cs[b] - cs[a - 1]) / (b - a + 1)
	end
	return out
end
R.movavg = movavg

-- 相鄰高差限制在 ±G（固定點不動）：往前掃、再往後掃
local function limit(y, G, fixed)
	local n = #y
	for i = 2, n do
		if not fixed[i] then y[i] = math.max(y[i - 1] - G, math.min(y[i - 1] + G, y[i])) end
	end
	for i = n - 1, 1, -1 do
		if not fixed[i] then y[i] = math.max(y[i + 1] - G, math.min(y[i + 1] + G, y[i])) end
	end
end

-- o.grade（預設 0.08）、o.smooth（預設 8）、o.curve（預設 4）、o.fixed = {[i] = 高程}
function R.design(g, o)
	o = o or {}
	local n = #g
	local G = o.grade or 0.08
	local fixed = o.fixed or {}
	local y = movavg(g, o.smooth or 8)
	-- 固定點的包絡：下限 L、上限 U（從每個固定點用坡度 G 往兩邊擴）
	local L, U = {}, {}
	for i = 1, n do L[i], U[i] = fixed[i] or -math.huge, fixed[i] or math.huge end
	for i = 2, n do L[i] = math.max(L[i], L[i - 1] - G); U[i] = math.min(U[i], U[i - 1] + G) end
	for i = n - 1, 1, -1 do L[i] = math.max(L[i], L[i + 1] - G); U[i] = math.min(U[i], U[i + 1] + G) end
	for i = 1, n do
		if fixed[i] then y[i] = fixed[i]
		elseif L[i] <= U[i] then y[i] = math.max(L[i], math.min(U[i], y[i]))
		else y[i] = (L[i] + U[i]) / 2 end          -- 固定點之間坡度不夠（不可能）：取中間
	end
	limit(y, G, fixed)
	local c = o.curve or 4
	if c > 0 then
		y = movavg(y, c)
		for i, h in pairs(fixed) do if i >= 1 and i <= n then y[i] = h end end
		limit(y, G, fixed)
	end
	local cut = 0
	for i = 1, n do if math.abs(y[i] - g[i]) > math.abs(cut) then cut = y[i] - g[i] end end
	return y, cut
end

-- 折線每 step m 取一點（{x, z} 或 {[1], [2]}），回傳 {{x =, z =}, ...}（含頭尾）
function R.resample(pts, step)
	step = step or 1
	local function P(p) return p.x or p[1], p.z or p[2] end
	local x0, z0 = P(pts[1])
	local res = {{x = x0, z = z0}}
	local carry = 0
	for i = 1, #pts - 1 do
		local ax, az = P(pts[i])
		local bx, bz = P(pts[i + 1])
		local L = math.sqrt((bx - ax) ^ 2 + (bz - az) ^ 2)
		local s = step - carry
		while L > 0 and s <= L + 1e-9 do
			res[#res + 1] = {x = ax + (bx - ax) * s / L, z = az + (bz - az) * s / L}
			s = s + step
		end
		carry = L > 0 and (L - (s - step)) or carry
	end
	local lx, lz = P(pts[#pts])
	local last = res[#res]
	if (last.x - lx) ^ 2 + (last.z - lz) ^ 2 > 0.04 then res[#res + 1] = {x = lx, z = lz} end
	return res
end

return R
