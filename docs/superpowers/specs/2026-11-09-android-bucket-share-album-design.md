# 拾光 Android 功能补齐：文件夹分类 / 照片分享 / 打开相册 — 设计文档

日期：2026-11-09
关联：docs/superpowers/specs/2026-11-08-android-port-design.md（移植总设计）

## 意图与动机

Android 移植主体已完成并真机验证，但有四处功能在 Android 上是缺失或占位状态，本次补齐：

1. **照片分享是坏的**：RN `Share.share({url})` 的 `url` 参数仅 iOS 生效，Android 静默降级为纯文本分享。用户在 day-preview、视频 tab 点分享，对方收不到图片。
2. **跳转系统相册是占位**：photo-info 页"去相册"按钮在 Android 只弹"暂不支持"Toast。
3. **首页分类在 Android 形同虚设**：现有分类（自拍/截屏/实况/长图…）依赖 iOS 的 PHAsset subtype 信号，Android 上这些信号几乎全空，分类菜单基本只剩"照片"。而 MediaStore 自带文件夹分类（相机、截屏录屏、微信、下载…），可直接读取。
4. **相册内定位照片**：经讨论确认系统相册不支持外部 App 定位到网格位置，**本期放弃**（"打开相册"以 VIEW intent 全屏打开该照片作为可达到的近似）。

## 用户已做的决定

- 分类采用**方案 A：替换**——Android 照片 tab 的分类菜单直接换成系统文件夹（不再显示自拍/截屏/实况/长图这套）。曾考虑的 B（类型分类与文件夹并存）被否。
- **分类只管照片 tab，不管视频**：视频 tab 维持现状（无分类菜单）；照片 tab 选了某文件夹后只刷该文件夹里的**图片**（不含视频）。
- **默认分类 = 全部**：进照片 tab 默认混刷所有图片（相机+截屏+微信…），与现有体验最接近；靠文件夹菜单随时收窄。不做"记住上次选择"。
- **iOS 端零改动**：用户明确"iOS 原本的行为/触感已经是完美的"——所有改动必须平台隔离，iOS 路径逐字节不变。

## 目标

- G1 Android 分享出真实图片文件（系统分享面板，微信/QQ 收到图）
- G2 Android "去相册"用系统相册全屏打开这张照片
- G3 Android 照片 tab 分类菜单 = 全部 + 系统文件夹（中文名、按数量降序、无图片的文件夹不显示、聚合相册不显示）
- G4 分类选择正确参与"刷图片"过滤与首页"剩 N 张"计数，且 feed 与计数口径一致
- G5 iOS 全部行为不变（分享、菜单、查询、计数）

## 非目标

- 不做 iOS 文件夹分类（iOS 保持现有 subtype 分类菜单）
- 不做视频的分类过滤
- 不做相册网格定位（已放弃）
- 不做统计页按文件夹维度（统计维持 mediaType 维度）
- 不做"记住上次分类"

## 反目标（做出来也不算成功的情况）

- iOS 端任何行为/触感/文案变化
- Android 选择文件夹后照片流里混进视频
- 扫描变慢到用户可感知（>2 倍现有耗时）
- 老用户数据丢失已读状态
- feed 出现某图但"剩 N 张"不计它，或反之（口径不一致）

## 约束

- 只允许新增 Expo 官方模块 `expo-sharing`（AGENTS.md：优先官方模块）；不引入第三方原生库。`expo-file-system` 已在依赖中，可复用。
- 加原生模块需重跑 `npx expo prebuild`；android/ 被 gitignore，prebuild 会重生成它，**必须重放本地构建开关**（见"构建与 prebuild"节）。
- 数据库变更走 repo.ts 现有 init 的幂等迁移（ALTER TABLE 加列，捕获 duplicate column）。
- 全程可在 AVD/真机验证；验证链沿用 tsc+jest+真机截图。

## 关键技术事实（已核实）

- 照片 tab 的 feed 过滤：`fetchUnreviewedRandom(category='photo')` 实际用 `STILL_TYPES = ['photo','screenshot','selfie','live','gif','long']`（repo.ts:43）。Android 上因 subtype 缺失，实际命中的主要是 `photo` 与 `long`（长图靠宽高比判定，仍会产出）。
- **因此菜单计数与 feed 必须共用同一类型集 `mediaType IN (STILL_TYPES)`**，不能用 `mediaType='photo'`，否则长图会出现在 feed 却不计入文件夹计数（口径错位，违反 G4）。
- Android 上 `Album.getAll()` 返回 MediaStore buckets（title 为系统本地化名，如"相机""截屏录屏"；微信等可能为英文目录名如"WeiXin"，按系统返回原样使用）。

## 方案（技术路线）

### 1. 数据层：bucket 列与扫描采集

- `media` 表新增 `bucket TEXT`（可空；iOS 恒 NULL）。init 幂等迁移：`ALTER TABLE media ADD COLUMN bucket TEXT`，捕获 duplicate column。
- 扫描（scan.ts `startImport`）Android 分支新增：
  - `Album.getAll()` 拿文件夹列表；
  - 对每个文件夹 `new Query().album(album).eq(AssetField.MEDIA_TYPE, MediaType.IMAGE).exeForMetadata()`，建 `Map<assetId, bucketTitle>`（同图属多夹时先到先得，但见 §3 聚合夹过滤）；
  - upsert 行时写入 bucket；`upsertMedia` 的 ON CONFLICT 补 `bucket = excluded.bucket`。
  - iOS 分支跳过整个采集（selfieIds 逻辑不变），bucket 传 null。
- 单个文件夹采集失败（权限/异常）跳过该文件夹，不中断整扫。
- 性能：文件夹数 ~10-30，总查询量 ≈ 图片数一遍，与现有全量扫描同量级。实测超预算再降级（仅采集数量前 N 的文件夹）。

### 2. 查询与会话：照片 tab 的 bucket 过滤

- repo：`fetchUnreviewedRandom` / `countUnreviewed` 增加可选参数 `bucket?: string | null`——非空且非 'all' 时追加 `AND bucket = ?`；'all'/null 不加条件。类型集仍用 `STILL_TYPES`（category='photo' 时）。
- session.nextGroup 透传 bucket。
- 照片 tab（(tabs)/(photos)/index.tsx）：Android 下 category 固定为 `photo`，新增 `bucket` 选择状态（默认 `'all'`），胶囊 label 显示当前 bucket 名或"照片"；iOS 下 bucket 恒 `'all'`、菜单维持现状。
- 进 `/review` 路由透传 bucket（否则回顾页与首页口径不一致）。
- "剩 N 张"计数走同一过滤（category='photo' + bucket）。

### 3. 分类菜单（CategoryMenu）

- Android 照片 tab 菜单项 = `全部` + 文件夹列表，派生 SQL：
  `SELECT bucket, COUNT(*) c FROM media WHERE mediaType IN (STILL_TYPES) AND bucket IS NOT NULL GROUP BY bucket HAVING c>0 ORDER BY c DESC`
- **聚合相册过滤**：ColorOS 可能返回"所有照片/最近添加"等聚合夹（成员≈全库）。先 spike 打印 `Album.getAll()` 真机实际 title 列表，再定过滤规则（默认：剔除名称命中"所有/全部/最近/导入"等聚合语义、或成员占比 >80% 的文件夹）。此项真机确认后固化。
- 菜单项图标统一 `folder-outline`（"全部"用 `images`）。
- CategoryMenu 组件改为通过 props 接收动态列表；iOS 传入现有固定 ORDER 列表，行为不变。
- 视频 tab 不接入菜单（现状保持）。

### 4. 分享（G1）

- `npx expo install expo-sharing`。
- 新增 lib/share.ts 封装 `shareAsset(id, mediaType)`：
  - Android：`Sharing.shareAsync(id, { dialogTitle: '分享' })`（mimeType 省略，由系统按 content uri 推断；若真机验证微信收到的文件类型/扩展名不对，再按 mediaType 传 image/jpeg 或 video/mp4）。
  - **Fallback**：若分享面板不接受 MediaStore `content://`（历史常见问题），用已在依赖中的 `expo-file-system` 把资产拷到缓存目录为 file://，再 `shareAsync`。此为 Plan B，不新增第三方库。
  - iOS：原逻辑不动（`Share.share({url})`）。
- 替换调用点：day-preview `doShare` Android 分支、视频 tab 分享按钮 Android 分支。review 顶栏的推广文案分享（纯文本）不动。

### 5. 打开相册（G2）

- photo-info "去相册"按钮 Android 分支：`Linking.openURL(row.localIdentifier)`（content uri → ACTION_VIEW，系统相册全屏打开；相册自身持 READ_MEDIA 权限，无需额外授权）。
- 失败（ActivityNotFound）Toast "未找到可打开的相册"。iOS `photos-redirect://` 不变。

## 构建与 prebuild（关键流程，防回归）

加 expo-sharing 需 prebuild，会重生成 android/。本地构建开关必须重放：
- **关闭 release 混淆**（否则启动即崩，移植台账已记）：优先用官方 config plugin `expo-build-properties` 在 app.json 固化 `android.enableMinifyInReleaseBuilds=false`，让 prebuild 自带；若不加该插件，则 prebuild 后脚本重写 gradle.properties 该行。
- **gradle 代理**（本机 127.0.0.1:7890）：prebuild 前备份 `app/android/gradle.properties`，prebuild 后 diff 找回代理行。
- **largeHeap**：已在 app.json（`android.largeHeapEnabled=true`），prebuild 自动带上，无需手工。
- 计划里把"prebuild → 重放构建开关 → 打包"作为独立步骤，并加断言：打完包首启不崩（回归混淆丢失）。

## 迁移与兼容

- 老库升级：init 幂等加列；bucket 全 NULL → 菜单只显示"全部"（不崩不空）。设置页"重新扫描"回填后出现文件夹项。计划把"重扫"列为验收步骤。
- 已读状态：upsert 的 ON CONFLICT 不碰 lastReviewedDate（现状语义），重扫安全。

## 留给 builder 的判断

- CategoryMenu 动态列表的加载时机（进照片 tab 查一次，重扫后刷新）——builder 定。
- 聚合夹过滤的具体阈值/关键词——spike 后定。
- expo-sharing 在 ColorOS 的分享面板样式差异——真机验证即可，不做定制。

## 验收

- tsc + jest 全绿（含 bucket 过滤、菜单派生、feed/计数口径一致的新纯函数测试）
- 真机（一加 PLZ110）：
  1. 重扫后照片 tab 菜单出现"全部/相机/截屏录屏/微信…"（无聚合夹），选"微信"只刷出微信图片、计数与 feed 一致
  2. 默认进入照片 tab = 全部混刷
  3. day-preview/视频 分享 → 系统面板 → 微信收到图片/视频文件
  4. photo-info"去相册" → ColorOS 相册全屏打开该照片
  5. 视频 tab 行为与分类无关（不受 bucket 影响）
  6. 打完 release 包首启不崩（混淆开关重放成功）
- iOS 回归：Expo Go/dev build 冒烟分类菜单与分享（不变即过）
