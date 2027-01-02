# GeoRocker 引擎（Luanti 5.15.1 加補丁）

GeoRocker 用的引擎是 Luanti 5.15.1 加上這個資料夾裡的補丁。Luanti 引擎程式碼是 LGPL 2.1 以上授權，
改過的部分就是這裡的 `.patch`，原始碼是 https://github.com/luanti-org/luanti 的 `5.15.1` 標籤。

## 補丁

- `georocker.patch`（全部的修改）。版本字串帶 `georocker`（`rockmech.own_engine`，mods/rockmech/init.lua），
  伺服器看到就用下面全部的功能，不分版本（引擎跟著「更新遊戲」一起更新）；原版 Luanti 照舊走 Lua 的做法。

**相機**

- 掛在物件上的玩家（開車），客戶端每一格畫面照掛載對象實際顯示的方向轉相機，
  開車轉彎時視角完全滑順。版本字串加 `-georocker`，伺服器（mods/rockmech/vehicles.lua 的 `V.client_follows`）
  看到就不再從伺服器轉視角；原版 Luanti 照舊由伺服器轉。
  同一個補丁也做環繞相機（camera.cpp）：玩家掛在 infotext 是 `georocker_orbit=<半徑>` 的物件上時，
  相機放在「掛載點 − 視線方向 × 半徑」，被方塊擋住就拉近，每一格畫面在客戶端算，轉滑鼠不會抖。
  掛載鏈有好幾層時（玩家 → 相機點 → 車子），照最上層（車子）的方向轉。
  轉向跟隨在 step() 之後做（引擎先把這一格的車子移好、轉好，再轉視角），視角不會落後車子一格。
  駕駛室視角：第三人稱位移是 (10, -10, 5) 時（坐在車上強制第一人稱，用不到），第一人稱位移當成車身座標，
  每一格照「視線 − 這一格畫出來的車頭」的夾角轉，眼睛固定在駕駛室裡（mods/rockmech/vehicles.lua 的 `V.third_off`）。

**效能與車燈**

- 內嵌網格（client.cpp 的 `Client::getMesh`）：實體的 `mesh` 屬性是 `grobj:` + base64(zlib(OBJ 文字)) 時，直接從字串組網格，
  不找媒體檔。節理跡線（mods/rockmech/jointmesh.lua 的 mesh 模式）每個 16³ 區塊一個網格，不再寫檔、不用動態媒體，
  顯示範圍 `rockmech_jointtex_mesh_range_engine`（預設 5 個區塊）。字串上限 65535 位元組，Lua 端超過 60000 就照舊寫檔。
- 車燈聚光燈（game.cpp 的 `gr_update_headlights`、`client/shaders/nodes_shader`、`object_shader` 的 `grHeadlights`）：
  infotext 是 `georocker_light=<距離 m>,<半角 °>` 的物件（mods/rockmech/vehicle_lights.lua 掛在車頭的看不見的實體）
  是一盞往物件 +Z 方向照的聚光燈。每一格畫面挑離相機最近的 4 盞，位置和方向傳給著色器（`grLightPos`、`grLightDir`，
  mat4 的每一欄是一盞），只在環境光暗的地方加亮，光不會被方塊擋住。**著色器檔也要跟著換**（publish.ps1 會一起發佈）。
- 共軛梯度（script/lua_api/l_georocker.cpp）：`core.georocker_fem_system`、`core.georocker_pcg`，主執行緒和背景執行緒都有。
  mods/rockmech/fem.lua 把模版攤平交給它，和 Lua 版是同一個方法（Jacobi 前處理），分給最多 8 條執行緒；
  答案跟 Lua 版只差在加總順序（約 1e-15），整個求解快 3–5 倍。`rockmech_fem_native = false` 一律用 Lua。

**環繞相機的中心移到車身外**

- infotext 是 `georocker_orbit=<半徑>,<車頭>,<車尾>,<側邊>,<上>` 時，環繞中心從掛載點
  沿視線（水平）移出「車身在這個方向的寬度」＝ 側邊 × |sin θ| ＋ 車頭或車尾 × |cos θ|（θ 是視線和這一格畫出來的車頭的夾角），
  再往上移 `<上>`，中間碰到方塊就停在前面 0.4 格。水平方向照視線的左右角度（俯角剛好 ±90° 時視線沒有水平分量）。十字準心落在車子前面，工作目標不會被車身擋住。
  mods/rockmech/vehicles.lua 的 `orbit_pivot` 用同一套算瞄準射線。

## 編譯（Windows，Visual Studio 2022 + vcpkg）

```powershell
git clone --depth 1 --branch 5.15.1 https://github.com/luanti-org/luanti.git luanti-src
cd luanti-src
git apply ..\GeoRocker\engine\georocker.patch
vcpkg install zlib zstd curl[ssl] openal-soft libvorbis libogg libjpeg-turbo sqlite3 freetype luajit gmp jsoncpp gettext[tools] sdl2 --triplet x64-windows --classic
cmake -S . -B ..\luanti-build -G "Visual Studio 17 2022" -A x64 `
  -DCMAKE_TOOLCHAIN_FILE=C:/vcpkg/scripts/buildsystems/vcpkg.cmake -DVCPKG_MANIFEST_MODE=OFF -DVCPKG_TARGET_TRIPLET=x64-windows `
  -DCMAKE_BUILD_TYPE=Release -DENABLE_CURSES=OFF -DRUN_IN_PLACE=TRUE -DVERSION_EXTRA=georocker `
  "-DCMAKE_CXX_FLAGS=/DWIN32 /D_WINDOWS /EHsc /utf-8" "-DCMAKE_C_FLAGS=/DWIN32 /D_WINDOWS /utf-8"
cmake --build ..\luanti-build --config Release --parallel
```

`/utf-8` 一定要加：繁體中文 Windows 的編譯器預設用 Big5 讀原始碼，會編不過。
編好的 `bin\Release\luanti.exe` 連同同一個資料夾的 DLL 一起換掉 Luanti 的 `bin`，`client\shaders` 也換成 luanti-src 的。

## 發佈給玩家（一鍵更新）

編好、測好之後，把 `bin` 複製到 `bin_georocker`，再跑：

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File games\georocker\engine\publish.ps1
```

它把 `bin_georocker` 放到 repo 的 `engine` 分支（`win64\`，加上清單 `win64\engine.txt`：每個檔案的大小與 SHA-256），
commit、push。檔案沒變就什麼都不做。`engine` 分支跟 main 沒有共同歷史；伺服器只抓自己的分支，不會下載引擎。

玩家按「更新遊戲」時，`standalone\update.ps1` 先更新遊戲，再跑新遊戲資料夾裡的 `standalone\update_engine.ps1`：
只有 `luanti.exe` 帶 `-georocker` 版本字串的包（用自己的引擎打包）才會更新引擎；照清單比對雜湊，只下載變了的檔案
（通常只有 `luanti.exe`），下載完核對大小與雜湊才換，換掉的舊檔留在 `bin_backup\`。
