# GeoRocker 引擎（Luanti 5.15.1 加補丁）

GeoRocker 用的引擎是 Luanti 5.15.1 加上這個資料夾裡的補丁。Luanti 引擎程式碼是 LGPL 2.1 以上授權，
改過的部分就是這裡的 `.patch`，原始碼是 https://github.com/luanti-org/luanti 的 `5.15.1` 標籤。

## 補丁

- `camera-follow.patch`：掛在物件上的玩家（開車），客戶端每一格畫面照掛載對象實際顯示的方向轉相機，
  開車轉彎時視角完全滑順。版本字串加 `-georocker`，伺服器（mods/rockmech/vehicles.lua 的 `V.client_follows`）
  看到就不再從伺服器轉視角；原版 Luanti 照舊由伺服器轉。
  同一個補丁也做環繞相機（camera.cpp）：玩家掛在 infotext 是 `georocker_orbit=<半徑>` 的物件上時，
  相機放在「掛載點 − 視線方向 × 半徑」，被方塊擋住就拉近，每一格畫面在客戶端算，轉滑鼠不會抖。
  掛載鏈有好幾層時（玩家 → 相機點 → 車子），照最上層（車子）的方向轉。
  轉向跟隨在 step() 之後做（引擎先把這一格的車子移好、轉好，再轉視角），視角不會落後車子一格。
  駕駛室視角：第三人稱位移是 (10, -10, 5) 時（坐在車上強制第一人稱，用不到），第一人稱位移當成車身座標，
  每一格照「視線 − 這一格畫出來的車頭」的夾角轉，眼睛固定在駕駛室裡（mods/rockmech/vehicles.lua 的 `V.third_off`）。

## 編譯（Windows，Visual Studio 2022 + vcpkg）

```powershell
git clone --depth 1 --branch 5.15.1 https://github.com/luanti-org/luanti.git luanti-src
cd luanti-src
git apply ..\GeoRocker\engine\camera-follow.patch
vcpkg install zlib zstd curl[ssl] openal-soft libvorbis libogg libjpeg-turbo sqlite3 freetype luajit gmp jsoncpp gettext[tools] sdl2 --triplet x64-windows --classic
cmake -S . -B ..\luanti-build -G "Visual Studio 17 2022" -A x64 `
  -DCMAKE_TOOLCHAIN_FILE=C:/vcpkg/scripts/buildsystems/vcpkg.cmake -DVCPKG_MANIFEST_MODE=OFF -DVCPKG_TARGET_TRIPLET=x64-windows `
  -DCMAKE_BUILD_TYPE=Release -DENABLE_CURSES=OFF -DRUN_IN_PLACE=TRUE -DVERSION_EXTRA=georocker `
  "-DCMAKE_CXX_FLAGS=/DWIN32 /D_WINDOWS /EHsc /utf-8" "-DCMAKE_C_FLAGS=/DWIN32 /D_WINDOWS /utf-8"
cmake --build ..\luanti-build --config Release --parallel
```

`/utf-8` 一定要加：繁體中文 Windows 的編譯器預設用 Big5 讀原始碼，會編不過。
編好的 `bin\Release\luanti.exe` 連同同一個資料夾的 DLL 一起換掉 Luanti 的 `bin`。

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
