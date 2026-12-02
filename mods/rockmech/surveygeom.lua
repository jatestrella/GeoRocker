-- rockmech/surveygeom.lua
-- 測量樁、雷射導線儀的幾何（純函式，survey.lua 和鑽堡用；單元測試 tests/survey_spec.lua）
-- 座標：x 東、y 上、z 北；方位角由北順時針（度），坡度 %（往前每 100 m 升幾 m，下坡是負的）

local G = {}
local atan2 = math.atan2 or math.atan

G.HEAD = 0.4      -- 雷射從樁頂射出：樁那格的中心往上 0.4 m（樁插在路面上第一格＝隧道底板那一層）

-- 方位角、坡度 → 單位向量
function G.dir(az, grade)
	local a = math.rad(az)
	local y = (grade or 0) / 100
	local n = math.sqrt(1 + y * y)
	return {x = math.sin(a) / n, y = y / n, z = math.cos(a) / n}
end

-- 從 a 瞄準 b：方位角（0～360）、坡度 %
function G.aim(a, b)
	local dx, dz = b.x - a.x, b.z - a.z
	local hd = math.sqrt(dx * dx + dz * dz)
	if hd < 1e-6 then return 0, 0 end
	return math.deg(atan2(dx, dz)) % 360, (b.y - a.y) / hd * 100
end

-- 樁（格子座標）→ 雷射起點
function G.origin(p) return {x = p.x, y = p.y + G.HEAD, z = p.z} end

-- 點 p 相對雷射線（起點 O、方向 D，當成直線，兩個方向都算）：
-- 沿線的水平距離 along（往 D 為正）、往右的水平偏移 right（看向 D 的右手邊；x 東、z 北：朝北時右手是東）、雷射在那裡的高程 y
function G.offset(O, D, p)
	local hn = math.sqrt(D.x * D.x + D.z * D.z)
	if hn < 1e-9 then return nil end
	local hx, hz = D.x / hn, D.z / hn
	local dx, dz = p.x - O.x, p.z - O.z
	local along = dx * hx + dz * hz
	return along, dx * hz - dz * hx, O.y + D.y / hn * along
end

-- 鑽堡的工作面：車身中心 P、車頭方向 s（對齊格線的單位向量）、工作面在往前 dist m。
-- 回傳雷射線在工作面那一格的水平位置 {x, z}（四捨五入成格子）、雷射高程；雷射跟車頭方向差超過 60° 回傳 nil
function G.at_face(O, D, P, s, dist)
	local ds = D.x * s.x + D.z * s.z
	local hn = math.sqrt(D.x * D.x + D.z * D.z)
	if hn < 1e-9 or math.abs(ds) < 0.5 * hn then return nil end
	local t = (dist - ((O.x - P.x) * s.x + (O.z - P.z) * s.z)) / ds
	local x, y, z = O.x + D.x * t, O.y + D.y * t, O.z + D.z * t
	return {x = math.floor(x + 0.5), z = math.floor(z + 0.5)}, y
end

-- 雷射高程 → 設計底板那一層（路面上第一格）
function G.floor_row(y) return math.floor(y - G.HEAD + 0.5) end

-- 車頭方向 f（水平單位向量 {x, z}）跟雷射線的夾角（度）：正 = 車頭偏右；雷射線兩個方向取跟車頭比較近的那個
function G.heading_diff(D, f)
	local hn = math.sqrt(D.x * D.x + D.z * D.z)
	local hx, hz = D.x / hn, D.z / hn
	if hx * f.x + hz * f.z < 0 then hx, hz = -hx, -hz end
	return math.deg(atan2(hz * f.x - hx * f.z, hx * f.x + hz * f.z))
end

return G
