# 拾光安卓图标设计（掠光成痕 · 冷暖对比）

日期：2026-11-13
分支：feat/android-bucket
状态：待用户批准

## 意图与理由

当前 APK 图标仍是 Expo 默认模板图标（浅蓝箭头），没有"拾光"的身份。本设计为安卓端制作一套正式的
自适应图标（adaptive icon），走"拾起光"的意境路线；iOS 暂不同步（用户明确要求安卓为主，后续再议）。

## 目标

- 安卓桌面图标具备品牌识别度，传达"拾起光"的意境
- 满足 Android 自适应图标全部要求：前景/背景分层、66dp 安全区、单色层（Android 13+ 主题图标）
- 矢量源文件入库，改设计 = 改 SVG 重导出，可复现

## 非目标

- iOS 图标同步（下一轮再做）
- 开屏页（splash）图标、通知小图标、Play 商店上架素材

## 反目标（做出来也不能要的东西）

- 圆形/方形遮罩裁掉核心内容（主体必须在 66dp 安全圆内）
- 单色层带渐变或彩色（主题图标模式下必须是纯白剪影，只靠 alpha 通道）
- 动了 iOS 端任何配置或资产（铁律：iOS 行为零改动）

## 约束

- `app.json` 顶层 `"icon": "./assets/icon.png"` 同时被 iOS 构建使用 → **本轮不改 icon.png**，
  iOS 零改动得以保持；安卓现代设备（API 26+，含目标机 OnePlus/ColorOS）桌面图标只走 adaptive 层，
  不受 icon.png 影响。同步 iOS 时再生成合成版 icon.png。
- 导出工具：本机已有 `/opt/homebrew/bin/rsvg-convert`，无需新增依赖
- 背景色从 `#0a0a0f` 改为界面同色 `#151520`（仅安卓 adaptive 背景，不影响 iOS）

## 方案（用户已选定）

1. **矢量绘制 → rsvg-convert 导出分层 PNG**（选定）：几何精确、分层干净、可复现、可微调。
2. AI 直接生图：无法产出透明前景层与单色剪影层，不可复现。已排除。

## 设计定稿

- 概念：B「掠光成痕」——一道冷蓝斜掠光线（呼应刷照片的滑动手势），末端一颗暖金光点（"拾起"的光）
- 配色：B1 冷暖对比
  - 背景 `#151520`（App 界面深蓝黑）
  - 光线 `#4C8DFF`（起笔 15% 透明度渐隐）→ `#7FB0FF` → `#CFE4FF`（收梢亮蓝）
  - 光点：暖金系 `#FFF6D8` / `#FFC94D` / `#FF9A3C`，外罩四角星芒 `#FFF3C4` + 金色光晕
- 画布：108×108 单位；全部主体在中心 r=33（66dp）安全圆内

### 前景层 SVG（透明底，最终几何）

```svg
<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 108 108">
  <defs>
    <linearGradient id="streak" x1="0" y1="0" x2="1" y2="1">
      <stop offset="0" stop-color="#4C8DFF" stop-opacity=".15"/>
      <stop offset=".6" stop-color="#7FB0FF" stop-opacity=".85"/>
      <stop offset="1" stop-color="#CFE4FF"/>
    </linearGradient>
    <radialGradient id="halo" cx=".5" cy=".5" r=".5">
      <stop offset="0" stop-color="#FFD60A" stop-opacity=".55"/>
      <stop offset="1" stop-color="#FFD60A" stop-opacity="0"/>
    </radialGradient>
    <radialGradient id="core" cx=".5" cy=".45" r=".6">
      <stop offset="0" stop-color="#FFF6D8"/>
      <stop offset=".6" stop-color="#FFC94D"/>
      <stop offset="1" stop-color="#FF9A3C"/>
    </radialGradient>
  </defs>
  <path d="M28 32 L56 60" stroke="url(#streak)" stroke-width="9" stroke-linecap="round" fill="none"/>
  <path d="M26 46 L38 58" stroke="#4C8DFF" stroke-opacity=".35" stroke-width="4" stroke-linecap="round" fill="none"/>
  <circle cx="58" cy="62" r="17" fill="url(#halo)"/>
  <path d="M58 46 Q60.5 59.5 74 62 Q60.5 64.5 58 78 Q55.5 64.5 42 62 Q55.5 59.5 58 46 Z" fill="#FFF3C4"/>
  <circle cx="58" cy="62" r="6" fill="url(#core)"/>
  <circle cx="43" cy="47" r="2.2" fill="#CFE4FF" opacity=".9"/>
</svg>
```

### 单色层 SVG（纯白剪影，去光晕/去渐隐回声，保留主线与星芒）

```svg
<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 108 108">
  <path d="M28 32 L56 60" stroke="#FFFFFF" stroke-width="9" stroke-linecap="round" fill="none"/>
  <path d="M26 46 L38 58" stroke="#FFFFFF" stroke-width="4" stroke-linecap="round" fill="none"/>
  <path d="M58 46 Q60.5 59.5 74 62 Q60.5 64.5 58 78 Q55.5 64.5 42 62 Q55.5 59.5 58 46 Z" fill="#FFFFFF"/>
</svg>
```

## 交付物与接线

| 文件 | 动作 |
|---|---|
| `app/assets/icons-src/foreground.svg` | 新增（矢量源，入库） |
| `app/assets/icons-src/monochrome.svg` | 新增（矢量源，入库） |
| `app/assets/android-icon-foreground.png` | 覆盖：`rsvg-convert -w 1024 -h 1024 foreground.svg -o ...` |
| `app/assets/android-icon-monochrome.png` | 覆盖：同上 1024 |
| `app/assets/android-icon-background.png` | 删除（默认模板遗留，未被引用；背景改用纯色配置） |
| `app/app.json` | `adaptiveIcon` 改为 `{ foregroundImage: "./assets/android-icon-foreground.png", backgroundImage 不设, backgroundColor: "#151520", monochromeImage: "./assets/android-icon-monochrome.png" }` |
| `app/assets/icon.png` | **不动**（iOS 共用资产） |

（builder 可自行决定：若 rsvg-convert 对 `stop-opacity` 渐变渲染有出入，以真机观感为准微调 SVG。）

## 验收

1. `npx expo prebuild --platform android` 后检查生成的 `mipmap` 与 `adaptive-icon.xml`：三层齐全、引用正确
2. 构建 debug APK 装 OnePlus：桌面图标为掠光+暖点，圆形遮罩下核心不被裁
3. 系统"主题图标/蒙版图标"开启后显示白色剪影（非空白、非彩色）
4. `git diff` 确认 iOS 相关文件（icon.png、ios 配置）零改动
