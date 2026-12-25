<div align="center">

<img src=".github/assets/icon.png" width="128" alt="FreeAudio">

# FreeAudio

**macOS 選單列的音訊控制 —— 每個 App 都有自己的音量、輸出裝置與等化器，不用安裝任何音訊驅動。**

[![正式版](https://img.shields.io/github/v/release/ExpTechTW/FreeAudio?label=%E6%AD%A3%E5%BC%8F%E7%89%88&color=1B8A50)](https://github.com/ExpTechTW/FreeAudio/releases/latest)
[![測試版](https://img.shields.io/github/v/tag/ExpTechTW/FreeAudio?sort=date&label=%E6%B8%AC%E8%A9%A6%E7%89%88&color=orange)](https://github.com/ExpTechTW/FreeAudio/releases)
[![建置](https://img.shields.io/github/actions/workflow/status/ExpTechTW/FreeAudio/release.yml?branch=main&label=%E5%BB%BA%E7%BD%AE)](https://github.com/ExpTechTW/FreeAudio/actions/workflows/release.yml)
[![macOS 26+](https://img.shields.io/badge/macOS-26%2B-000000?logo=apple&logoColor=white)](#下載)
[![Discord](https://img.shields.io/discord/926545182407688273?logo=discord&logoColor=white&label=Discord&color=5865F2)](https://discord.gg/5dbHqV8ees)

**繁體中文** • [English](README.en.md) • [日本語](README.ja.md)

[下載](https://github.com/ExpTechTW/FreeAudio/releases/latest) • [更新日誌](https://github.com/ExpTechTW/FreeAudio/releases) • [回報問題](https://github.com/ExpTechTW/FreeAudio/issues)

</div>

## FreeAudio 是什麼

FreeAudio 是住在選單列的 macOS 音訊工具：讓每個 App 有自己的音量、輸出裝置和等化器，把聲音同時送到多個裝置，也能看即時頻譜、量測響度，並防止喇叭和麥克風意外打開。

它用 macOS 內建的 Core Audio process tap 處理聲音，不需要安裝虛擬音訊驅動。只有你調整過的 App 和裝置會經過 FreeAudio，其他聲音照常直接送到硬體。所有處理都在這台 Mac 上即時完成，聲音不會被錄下、儲存或傳送。

## 截圖

<table>
<tr>
<td align="center"><img src="imgs/menu-bar.png" width="240" alt="選單列面板"><br>選單列面板：輸出、輸入與每個 App 的音量</td>
<td align="center"><img src="imgs/visualizer.png" width="520" alt="視覺化視窗"><br>視覺化視窗：山脊畫面與專業量測</td>
</tr>
<tr>
<td align="center"><img src="imgs/parametric-equalizer.png" width="240" alt="參數等化器"><br>參數等化器：在即時頻譜上拖曳曲線</td>
<td align="center"><img src="imgs/settings-statistics.png" width="520" alt="統計"><br>統計：每個裝置與 App 用了多久</td>
</tr>
</table>

<table>
<tr>
<td align="center"><img src="imgs/visualizer-analyzer.png" width="390" alt="頻譜分析儀"><br>頻譜分析儀：20 Hz–20 kHz 與峰值保持</td>
<td align="center"><img src="imgs/visualizer-aurora.png" width="390" alt="極光"><br>極光：跟著音樂起伏的畫面</td>
</tr>
<tr>
<td align="center"><img src="imgs/settings-hearing.png" width="390" alt="聽覺"><br>聽覺：傳到耳朵的音量與今日劑量</td>
<td align="center"><img src="imgs/settings-apps.png" width="390" alt="App"><br>App：每個 App 的聲音設定</td>
</tr>
<tr>
<td align="center"><img src="imgs/settings-general.png" width="390" alt="一般"><br>一般：啟動、語言與權限</td>
<td align="center"><img src="imgs/settings-devices.png" width="390" alt="裝置"><br>裝置：切換裝置與新裝置</td>
</tr>
</table>

## 能做什麼

### 音量與輸出

- **App 音量**：每個 App 有自己的音量（0–200%）、靜音與左右平衡，也能指定輸出裝置，或同時送到多個裝置。不想看到的 App 可以從選單隱藏，改在設定中調整。
- **切換裝置**：在選單切換喇叭與麥克風、調整音量與靜音。HDMI 螢幕這類沒有音量控制的裝置也能調整。
- **全局多輸出**：把所有聲音同時送到多個裝置。在「輸出」按裝置旁的「＋」加入，按「✓」移除；每個裝置各自有音量與音效，個別 App 可以排除。

### 音質與音效

按選單中 App 或輸出裝置旁的 › 調整。

| 功能 | 作用 | 可用在 |
|---|---|---|
| **等化器** | 10 段（32 Hz–16 kHz）、±12 dB 與 22 組預設集，規格與「音樂」App 相同 | App、裝置 |
| **夜間模式** | 縮小大小聲的差距：爆炸、配樂壓低，對白拉高。適合晚上看影片；聽音樂時會少了強弱起伏 | App、裝置 |
| **聲道** | 單聲道，或左右互換 | App、裝置 |
| **延遲** | 讓裝置晚一點播放，和較慢的裝置（例如藍牙喇叭）對齊 | 裝置 |
| **參數等化器** | 在即時頻譜上拖曳自己的曲線，自動算出不會削波的前級擴大；也能匯入 [AutoEq](https://github.com/jaakkopasanen/AutoEq) 為你的耳機型號提供的 `ParametricEQ.txt`，校正耳機的聲音 | 裝置 |
| **耳機交叉饋送** | 左右耳各聽到一點另一邊的聲音，像在聽喇叭 | 耳機 |
| **低音量補償** | 音量小時補回耳朵聽不到的低音，不改變強弱起伏。為了不失真，整體會稍微變小聲 | 裝置 |
| **輸出格式** | 選擇裝置的取樣率與位元深度；和音樂檔案相同時，macOS 不必重新取樣 | 裝置 |

### 視覺化與量測

- **即時頻譜**：選單最上方顯示正在播放的聲音，按一下打開視覺化視窗。不需要時可以在「設定 › 一般」關閉。
- **視覺化視窗**：長條、光環、山脊、極光、示波器、聲譜圖與頻譜分析儀，四種配色，可以全螢幕或保持在最上層。在選單按「視覺化與音訊量測」（⌘T）打開。
- **音訊量測**：整體、瞬時與短期響度（LUFS）、響度範圍、真峰值、峰值響度比、左右電平、立體聲像與相位相關，以及裝置目前的輸出格式。

視覺化視窗的按鍵：

| 按鍵 | 動作 | 按鍵 | 動作 |
|---|---|---|---|
| `1`–`7`、`←` `→` | 切換畫面 | `C` | 切換配色 |
| `M` | 顯示或隱藏量測 | `R` | 重新量測 |
| `F` | 全螢幕 | `T` | 保持在最上層 |

### 避免意外出聲或收音

- **鎖定所選裝置**：只用你在 FreeAudio 選的喇叭和麥克風。macOS 自動切換到其他裝置（例如剛接上的耳機），或你在控制中心切換時，那個裝置會先鎖定並靜音，按「解鎖並使用」才會啟用。所選裝置不見時會提醒你，不會改用別的裝置。
- **新裝置不出聲**：第一次連接的喇叭或麥克風從 0% 並靜音開始。
- **麥克風靜音不會自己解除**：在 FreeAudio 靜音的麥克風，只有在 FreeAudio 解除才會打開；被 macOS 或其他 App 解除時會立即重新靜音。麥克風靜音時，選單列圖示是紅色斜線麥克風。
- **麥克風快捷鍵**：自訂快捷鍵切換、靜音或解除麥克風，在任何 App 裡都能用，螢幕右上角會顯示結果。

### 紀錄

- **統計**：每個裝置與 App 用了多久、音量多大、何時靜音，以每小時分布與一天的時間軸顯示。
- **聽覺**：估算傳到耳朵的音量，顯示今日劑量、每天的音量曲線與每週建議量；太大聲太久時提醒你，每週顯示摘要。

紀錄只存在這台 Mac 上，保留 365 天，可以匯出 CSV 或隨時清除。

### 其他

- **記住聲音設定**：重新開機後恢復裝置、音量與靜音。
- **自動更新**：從 GitHub 取得更新，只安裝同一個開發者簽署的版本。
- **三種語言**：繁體中文、English、日本語，預設跟隨系統。

## 下載

需要 **macOS 26 以上**，Apple silicon 與 Intel 都能用。

1. 到 [Releases](https://github.com/ExpTechTW/FreeAudio/releases/latest) 下載 `FreeAudio-<版本>.zip`，解壓縮後把 FreeAudio.app 放進「應用程式」資料夾再打開。App 經過 Apple 公證，可以直接開啟。
2. 第一次調整 App 的聲音時，macOS 會詢問「系統錄音」權限，請選「允許」。也可以在選單列面板或設定視窗按「允許存取…」。
   - 對話框沒出現：打開「系統設定 › 隱私權與安全性 › 螢幕與系統錄音」，在「僅限系統錄音」清單下方按「＋」加入 FreeAudio。
   - 之前按過「不允許」：在同一個清單把 FreeAudio 的開關打開。
3. 想在重新開機後自動恢復聲音設定，請在設定中開啟「登入時啟動」。

FreeAudio 在啟動時與之後每 6 小時檢查一次更新，有新版本時會通知你；也可以在「設定 › 軟體更新」按「立即檢查」。選單列圖示被收起來時，再次打開 FreeAudio（從 Finder 或 Spotlight）就會顯示設定視窗。

### 正式版與測試版

| | 名稱 | 發布時機 |
|---|---|---|
| 正式版 | `27.1`：年份．第幾版 | 手動發布 |
| 測試版 | `26w52a`：年份、第幾週、當週第幾個 | 每次推送到 `main` 自動發布；未經審查，可能有問題 |

想搶先試用，請在「設定 › 軟體更新」開啟「接收測試版」。正式版只會更新到正式版，測試版只會更新到測試版。選單列面板底部會顯示目前的版本，以及它是正式版還是測試版。

## 已知限制

- 不能和其他同類的音訊工具（BetterAudio、SoundSource、FineTune 等）同時使用，否則聲音會被處理兩次；FreeAudio 偵測到時會在面板上提醒。
- 瀏覽器的所有分頁共用同一個音訊程序，只能整個瀏覽器一起調整。
- 經過 FreeAudio 處理的聲音會多一點點延遲。
- Siri 的語音處理可能不理會麥克風靜音。要確保 Siri 聽不到，請在系統設定中關閉 Siri 的聆聽。
- 即時頻譜與音訊量測看的是系統目前的輸出裝置；指定到其他裝置的 App 不會出現在畫面上。
- 輸出格式要自己選，不會隨歌曲自動切換取樣率：macOS 沒有提供其他 App 播放中檔案的取樣率。
- 「聽覺」的音量是依一般裝置推算的估計值，不是量測值。你的耳機或喇叭比較大聲或比較小聲時，可以在「設定 › 聽覺」個別校正。

## 回報問題

請到 [Issues](https://github.com/ExpTechTW/FreeAudio/issues) 說明發生的情況與使用的版本。FreeAudio 會保留最近 3 天的日誌，記錄裝置切換、音量與靜音的變化；在「設定 › 一般」的「日誌」按「打開資料夾」，附上當時的檔案會更容易找到原因。日誌裡有你的裝置與 App 名稱，附上前可以先看過。

## 參與開發

需要 macOS 26 以上、Xcode 26 以上，以及 [mise](https://mise.jdx.dev)。Swift 的版本由 `mise.toml` 指定，和 CI 相同。

```bash
git clone https://github.com/ExpTechTW/FreeAudio.git
cd FreeAudio
git config core.hooksPath .githooks   # 提交時檢查 commit 訊息
mise install                          # 安裝指定版本的 Swift
mise exec -- swift test               # 跑測試
mise exec -- scripts/build-app.sh     # 建置 build/FreeAudio.app
open build/FreeAudio.app
```

- 建置時用鑰匙圈裡的 Developer ID 或 Apple Development 憑證簽署。沒有憑證時改用 ad-hoc 簽署，每次重新建置後 macOS 都會再詢問權限，也無法自動更新。
- commit 訊息就是更新日誌，格式見 [commit.md](commit.md)，由 git hook 與 CI 檢查。

### 運作方式

FreeAudio 只處理你改過設定的 App 與裝置。每一條「路由」是一個 process tap 加上一個私有的 aggregate device：tap 擷取 App 的聲音並讓原本的輸出靜音，FreeAudio 在 IO 回呼裡套用音量、平衡、等化器與限幅器，再輸出到目標裝置。

- 跟隨系統輸出的 App 只擷取送往該裝置的聲音；指定了輸出裝置的 App 則擷取它全部的聲音。
- 輸出裝置的等化器與全局多輸出，用的是排除 FreeAudio 自己與其他音訊工具的 tap，所以不會產生回授。
- 路由在有聲音時才啟動，App 停止播放 15 秒後回到待命，讓輸出裝置可以休眠。
- 輸出裝置本身是 aggregate（例如「多重輸出裝置」）時，改用它的成員裝置組成路由。
- 開啟聽覺監測，或是打開有即時頻譜的選單、視覺化視窗時，另一個不靜音、也不輸出的 tap 會聽預設輸出裝置播放的聲音。頻譜、響度與視覺化都由它計算，視窗被遮住時停止繪製、只繼續量測，關掉就全部停止。
- 聽覺監測用同一個 tap 量測預設輸出裝置播放的聲音（每秒的 A 加權音量），再加上裝置音量與裝置類型的參考值，估算傳到耳朵的音量。

| 檔案 | 內容 |
|---|---|
| `App/` | App 的進入點、設定模型與儲存、語言、快捷鍵、日誌、權限，以及自動更新（比較版本、下載、驗證與替換） |
| `Audio/` | Core Audio：裝置與程序、依設定算出路由（`RoutePlan`）、開關路由（`RouteEngine`）、tap 與 aggregate device（`AudioRoute`）、即時處理（`DSP`）、參數等化器、交叉饋送與低音量補償、輸出格式、鎖定裝置與麥克風靜音保護的規則 |
| `Controller/` | `AudioController`：監聽裝置與程序，套用設定。依主題分檔：音量、鎖定、麥克風、記住的設定、App、輸出、紀錄 |
| `Live/` | 即時聲音：頻譜、響度與真峰值、電平與波形，以及選單裡逐格繪製的畫布 |
| `Visualizer/` | 視覺化視窗：Metal 著色器與繪製、七種畫面、量測面板 |
| `Records/` | 統計與聽覺的紀錄與計算；以分鐘為單位存進 SQLite |
| `Interface/` | 選單列面板、設定視窗與各頁面、提醒與共用元件 |
| `Resources/` | 三種語言的字串 |
| `Packaging/AppIcon.icon` | 圖示的 SVG 圖層；用 Icon Composer 修改後執行 `scripts/make-icon.sh` |

### 等化器來源

- 頻段與範圍：「音樂」App 的 AppleScript 字典（`Music.app/Contents/Resources/com.apple.Music.sdef`）列出 10 段 32 Hz–16 kHz，每段與前級擴大都是 −12 到 +12 dB。
- 預設集：22 組的數值全部照抄 `~/Library/Preferences/com.apple.Music.eq.plist`（`eqps:129:EQPresets`，單位 0.01 dB）；名稱用「音樂」App 的在地化字串，包含新版改名的「增加低音」等五組。
- 濾波器：「音樂」App 沒有公開濾波器形狀，FreeAudio 每段用一個八度寬的 peaking 濾波器（Audio EQ Cookbook）。

### 量測與進階音質的依據

- 響度與真峰值：[ITU-R BS.1770](https://www.itu.int/rec/R-REC-BS.1770) 的 K 加權與門檻，瞬時、短期與響度範圍依 [EBU Tech 3341](https://tech.ebu.ch/docs/tech/tech3341.pdf) 與 [Tech 3342](https://tech.ebu.ch/docs/tech/tech3342.pdf)。
- 耳機交叉饋送：[bs2b](https://bs2b.sourceforge.net/) 的濾波器與三組設定（自然、Chu Moy、Jan Meier）。
- 低音量補償：依 [SMC 2019 的響度補償論文](https://zenodo.org/record/3249289)，用一個低頻棚架濾波器近似等響曲線的差異。

## 授權

[FreeAudio Public License](LICENSE)。**這是 source-available 授權，不是開放原始碼授權** —— 原始碼公開可閱讀、可貢獻，但禁止商業使用，也禁止用來做出與 FreeAudio 競爭的產品。完整條款見 [LICENSE](LICENSE)。
