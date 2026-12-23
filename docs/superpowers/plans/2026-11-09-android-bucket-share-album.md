# Android 文件夹分类 / 分享 / 打开相册 Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Android 照片 tab 用系统文件夹（MediaStore buckets）替换分类菜单，修复照片分享，接通"去相册"，iOS 行为零改动。

**Architecture:** 方案 A（用户裁决）：扫描时采集每张图的 bucket 名入 DB；repo 查询加可选 bucket 参数（与 STILL_TYPES 类型集叠加）；CategoryMenu 改为 props 驱动（Android 传动态文件夹列表，iOS 传现有固定列表）；分享走 expo-sharing（content:// 直分享，失败退缓存拷贝）；打开相册走 Linking VIEW intent。

**Tech Stack:** Expo SDK 58 / RN 0.88、expo-media-library（next API：Album.getAll + Query().album）、expo-sharing（新增，唯一新依赖）、expo-file-system（已有，拷贝兜底）、expo-sqlite。

**Spec:** [docs/superpowers/specs/2026-11-09-android-bucket-share-album-design.md](../specs/2026-11-09-android-bucket-share-album-design.md)

## Global Constraints

- **iOS 路径零改动**：所有新参数必须可选且默认退化为现行为；iOS 分支代码不动。每任务收尾 `cd app && npx tsc --noEmit && npm test`（现 96 用例全绿，只增不减）。
- 只新增 `expo-sharing` 一个依赖（`npx expo install expo-sharing`）；不引入第三方原生库。
- 分支：从 `feat/quliu-clone` 切 `feat/android-bucket`。
- 真机靶：一加 PLZ110，adb 一律 `~/Library/Android/sdk/platform-tools/adb -P 5037 -s 3B167L0002V00000`（IDE root adb 独占 USB，勿用默认端口/勿 kill-server）。
- 打包：`export JAVA_HOME=/opt/homebrew/opt/openjdk@17/libexec/openjdk.jdk/Contents/Home; cd app/android && ./gradlew assembleRelease -PreactNativeArchitectures=arm64-v8a`；产物拷 `拾光-v1.0.0-android.apk` 并 `adb install -r`。
- **prebuild 防回归**（Task 7 详述）：android/ 被 gitignore；重生成后必须恢复 ①`enableMinifyInReleaseBuilds=false`（否则 release 启动即崩）②gradle.properties 代理 5 行（127.0.0.1:7890，否则依赖下载失败）。largeHeap 已在 app.json，prebuild 自带。
- MediaRow 新字段用 `bucket?: string | null`（可选，减少构造点 churn；DB 列恒存在）。

## Review Focus

1. **iOS 回归**：不传 bucket 时 SQL 与现在逐字等价、菜单渲染与现在一致——每个改动任务的测试必须含"默认参数=旧行为"用例。
2. **feed/计数口径一致**：照片 feed 用 `STILL_TYPES=['photo','screenshot','selfie','live','gif','long']`（repo.ts:43），文件夹菜单计数必须同一类型集，否则长图"在流里不在数里"。测试钉死。
3. **聚合夹污染菜单**：若设备返回成员≈全库的聚合文件夹，菜单出现巨型项、分类失效。Task 1 纯函数 `filterAggregateBuckets` + Task 0 spike 真机名单钉测试。
4. **重扫丢已读**：upsert ON CONFLICT 新增 bucket 列时绝不碰 lastReviewedDate/lastLocallyReviewedDate/pendingDeletedAt。测试钉死。
5. **prebuild 后 release 启动即崩**：混淆开关丢失=移植台账已知雷。Task 7 打包后必须真机首启不崩才算过。

---

### Task 0: Spike — 真机 bucket 名单（无产品代码）

**Interfaces:**
- Produces: 真机 `bucket_display_name` 全集与各自动态计数（写入本计划执行台账），供 Task 1 `filterAggregateBuckets` 关键词与 Task 4 菜单排序校准。

- [ ] **Step 1: 拉图片 bucket 分布**

```bash
ADB=~/Library/Android/sdk/platform-tools/adb
$ADB -P 5037 -s 3B167L0002V00000 shell "content query --uri content://media/external/images/media --projection bucket_display_name" | sed -E 's/.*bucket_display_name=//' | sort | uniq -c | sort -rn
```

- [ ] **Step 2: 判定聚合夹**

若某名称计数占比 >80% 或命中"所有/全部/最近/导入/All/Recent"语义 → 记入剔除名单；若不存在此类（MediaStore bucket 本就是真实文件夹，预期如此）→ 剔除规则只留关键词防御。结论追加到本文件"执行台账"。

- [ ] **Step 3: 建分支**

```bash
git checkout -b feat/android-bucket feat/quliu-clone
```

---

### Task 1: DB 层 — bucket 列、查询参数、菜单派生（TDD）

**Files:**
- Modify: `app/src/db/schema.ts`（media 表加 `bucket TEXT`）
- Modify: `app/src/db/repo.ts`（initDb 迁移、MediaRow、RawMediaRow、upsertMedia、fetchUnreviewedRandom、countUnreviewed、新 fetchBucketCounts、新 filterAggregateBuckets 纯函数）
- Modify: `app/src/testlib/fakeDb.ts`（schema 同步加列）
- Test: `app/src/lib/__tests__/bucketMenu.test.ts`（新建）+ `app/src/db/__tests__/repo.test.ts`（追加）

**Interfaces:**
- Produces:
  - `MediaRow.bucket?: string | null`
  - `fetchUnreviewedRandom(category: Category, n: number, bucket?: string | null): Promise<MediaRow[]>`
  - `countUnreviewed(category: Category, bucket?: string | null): Promise<number>`
  - `fetchBucketCounts(): Promise<{ bucket: string; count: number }[]>`（STILL_TYPES 口径、bucket 非空、count>0、降序）
  - `filterAggregateBuckets(rows: { bucket: string; count: number }[], totalImages: number): { bucket: string; count: number }[]`
  - `ALL_BUCKET = 'all'`（常量，repo.ts 导出）

- [ ] **Step 1: 写失败测试**

bucketMenu.test.ts（用 fakeDb + configureDbForTesting，参照 repo.test.ts 现有模式）钉死：
```ts
// 1) 不传 bucket 时 SQL 行为与旧版一致（photo 类含 long）
// 2) bucket='微信' → 只返回该行；bucket='all'/null/undefined → 不加条件
// 3) countUnreviewed 与 fetchUnreviewedRandom 同口径（长图计入）
// 4) upsertMedia 冲突更新 bucket 但不碰 lastReviewedDate
// 5) fetchBucketCounts：按 STILL_TYPES 过滤、NULL bucket 排除、降序
// 6) filterAggregateBuckets：剔除占比>0.8 与命中"所有|全部|最近|导入|All|Recent"的项；正常夹保留
```

- [ ] **Step 2: 跑测试确认失败**（`npx jest bucketMenu repo`）
- [ ] **Step 3: 实现**
  - schema.ts media 加 `bucket TEXT`；repo.initDb 仿 pendingDeletedAt 模式幂等 `ALTER TABLE media ADD COLUMN bucket TEXT`
  - RawMediaRow/MediaRow 加 bucket（toMediaRow 直接展开即可）
  - upsertMedia INSERT 列与占位符加 bucket（`m.bucket ?? null`），ON CONFLICT 加 `bucket = excluded.bucket`
  - fetchUnreviewedRandom/countUnreviewed：第三/二参 `bucket?: string | null`，`bucket && bucket !== ALL_BUCKET` 时拼 `AND bucket = ?`
  - fetchBucketCounts SQL：`SELECT bucket, COUNT(*) AS count FROM media WHERE mediaType IN (${STILL_TYPES占位}) AND bucket IS NOT NULL GROUP BY bucket HAVING count > 0 ORDER BY count DESC`
  - filterAggregateBuckets：纯函数，规则见测试；totalImages=0 返回 []
- [ ] **Step 4: 全绿**（tsc + jest 96+新增全过）
- [ ] **Step 5: Commit** `feat(db): media bucket column, bucket-filter queries, aggregate-bucket menu derivation (TDD)`

---

### Task 2: 扫描采集 bucket（Android）

**Files:**
- Modify: `app/src/lib/scan.ts`
- Test: `app/src/lib/__tests__/scan.test.ts`（追加可测部分）

**Interfaces:**
- Consumes: Task 1 的 MediaRow.bucket
- Produces: `collectAndroidBuckets(): Promise<Map<string, string>>`（assetId → bucket 名；仅 Android 调用）；startImport 产出的 rows 在 Android 带 bucket，iOS 恒 null

- [ ] **Step 1: 实现采集**

scan.ts 新增（放 startImport 内 `Platform.OS === 'android'` 分支，整扫前一次）：
```ts
// Album.getAll() → 逐夹 new Query().album(album).eq(AssetField.MEDIA_TYPE, MediaType.IMAGE).exeForMetadata()
// 建 Map（先到先得）；单夹异常 console.warn 后跳过，不中断
```
rows.push 时 `bucket: bucketMap.get(m.id) ?? null`；iOS 分支 bucketMap 为空 Map 等价 null。
- [ ] **Step 2: 校验链**（tsc+jest；本任务纯胶水，逻辑核心已在 Task 1 测过）
- [ ] **Step 3: 真机验证**：debug 包装机或 release 临时包 → 设置页"重新扫描" → 无报错；`adb shell run-as` 不可用（release），改用 Task 3 后的菜单可见性作为验收
- [ ] **Step 4: Commit** `feat(scan): collect MediaStore bucket per image on Android`

---

### Task 3: 会话与照片 tab 的 bucket 透传

**Files:**
- Modify: `app/src/lib/session.ts`
- Modify: `app/src/app/(tabs)/(photos)/index.tsx`
- Modify: `app/src/app/review.tsx`
- Test: `app/src/lib/__tests__/session.test.ts`（追加）

**Interfaces:**
- Consumes: Task 1 查询签名、Task 2 数据
- Produces: `nextGroup(category: Category, bucket?: string | null)`；照片 tab 状态 `bucket: string`（默认 `ALL_BUCKET`），路由参数 `bucket` 传给 review

- [ ] **Step 1: session 测试先行**：nextGroup 透传 bucket 到 fetchUnreviewedRandom（fakeDb 断言只出该夹内容）；不传=旧行为
- [ ] **Step 2: 实现 session.ts**（一行透传）
- [ ] **Step 3: 照片 tab**：
  - `const [bucket, setBucket] = useState<string>(ALL_BUCKET)`（Android 生效；iOS 恒 ALL_BUCKET）
  - useFocusEffect 的 count/fetch 传 bucket（iOS 传 ALL_BUCKET → SQL 与现状等价）
  - `start()` 路由 params 加 `bucket`；review.tsx `useLocalSearchParams` 接 bucket 并透传给 nextGroup('photo', bucket)
- [ ] **Step 4: 校验链全绿 + Commit** `feat(photos-tab): bucket state wired through session/review with default all`

---

### Task 4: CategoryMenu 动态化（Android 文件夹菜单）

**Files:**
- Modify: `app/src/components/CategoryMenu.tsx`
- Modify: `app/src/app/(tabs)/(photos)/index.tsx`
- Test: `app/src/lib/__tests__/bucketMenu.test.ts`（追加派生逻辑，若菜单项构造抽为纯函数 `buildMenuItems`）

**Interfaces:**
- Consumes: Task 1 `fetchBucketCounts`/`filterAggregateBuckets`/`ALL_BUCKET`
- Produces: CategoryMenu 新 props：`items: { key: string; label: string; icon: keyof typeof Ionicons.glyphMap }[]`、`currentKey: string`、`onSelectKey: (key: string) => void`；Android 照片 tab 菜单 = `[{key:'all',label:'照片(全部)',icon:'images'}, ...folders(icon:'folder-outline')]`；iOS 传入现有 ORDER 映射（key=Category）

- [ ] **Step 1: CategoryMenu 改 props 驱动**：删内部 ORDER 硬编码渲染，改 `items.map`；✓ 判定用 `currentKey === item.key`；"调整每组数量"行不变
- [ ] **Step 2: 照片 tab 组装**：Android focus 时 `fetchBucketCounts → filterAggregateBuckets(按 STILL_TYPES 总数)` 得 items；选文件夹 → `setBucket(key)`、胶囊 label 显示该夹名（"全部"显示"照片"）；iOS 走原 CATEGORY_LABELS 固定 items、onSelectKey 映射回 setCategory
- [ ] **Step 3: 真机验证**：重扫后菜单出现"相机/截屏录屏/微信…"（对照 Task 0 名单），选"微信"后剩 N 张变化、回顾流里全是微信图；iOS 菜单外观不变（模拟器/真机有则验，无则代码走查）
- [ ] **Step 4: 校验链全绿 + Commit** `feat(category-menu): Android folder-based dynamic menu, iOS fixed list unchanged`

---

### Task 5: 照片分享（expo-sharing）

**Files:**
- Create: `app/src/lib/share.ts`
- Modify: `app/package.json`（expo install）
- Modify: `app/src/app/day-preview.tsx:62-74`
- Modify: `app/src/app/(tabs)/(videos)/index.tsx:299-306`

**Interfaces:**
- Produces: `shareAsset(id: string, mediaType: 'image' | 'video'): Promise<void>`（内部平台分流；调用点只改 Android 分支）

- [ ] **Step 1: 装依赖**：`npx expo install expo-sharing`；按 AGENTS.md 核对 https://docs.expo.dev/versions/v58.0.0/sdk/sharing/ 的 shareAsync 签名后再写实现
- [ ] **Step 2: 实现 share.ts**：
  - Android：`Sharing.shareAsync(id, { dialogTitle: '分享' })`；若抛错/面板不认 content://（真机判定），退 `expo-file-system` 拷缓存 → `shareAsync(fileUri, { mimeType: mediaType==='video'?'video/mp4':'image/jpeg' })`
  - iOS：`throw` 不允许——直接不导出 iOS 路径变更；调用点 iOS 分支原样
- [ ] **Step 3: 替换调用点**：day-preview doShare Android 分支 → `shareAsset(id, row.mediaType==='video'?'video':'image')`；视频 tab 分享按钮 Android 分支同理（删旧 `Share.share({url}).catch(message 兜底)` 链）
- [ ] **Step 4: 真机验证**：day-preview 分享 → 系统面板 → 微信发给自己 → 收到真实图片；视频同理收到可播文件
- [ ] **Step 5: 校验链全绿 + Commit** `feat(share): real file sharing on Android via expo-sharing`

---

### Task 6: 去相册（VIEW intent 全屏打开该照片）

**Files:**
- Modify: `app/src/app/photo-info.tsx:183-191`

- [ ] **Step 1: 实现**：Android 分支替换 Toast 占位为 `Linking.openURL(row.localIdentifier)`（content uri），catch ActivityNotFound → Toast "未找到可打开的相册"；iOS `photos-redirect://` 不动
- [ ] **Step 2: 真机验证**：信息页点相册图标 → ColorOS 相册全屏打开该照片
- [ ] **Step 3: Commit** `feat(photo-info): open photo in system gallery via VIEW intent on Android`

---

### Task 7: prebuild + 构建开关重放 + 全量验收

**Files:**
- Modify: `app/app.json`（若用 expo-build-properties 则加插件配置）
- Regenerate: `app/android/`（prebuild）

- [ ] **Step 1: 备份**：`cp app/android/gradle.properties /tmp/gradle.properties.bak`
- [ ] **Step 2: prebuild**：`cd app && npx expo prebuild --platform android`（expo-sharing 进原生工程）
- [ ] **Step 3: 重放开关**：确认 `android.enableMinifyInReleaseBuilds=false` 在（丢失则从备份找回并连同代理 5 行一起补）；`android.largeHeapEnabled` 由 app.json 生成，grep 验证 manifest 含 `largeHeap="true"`
- [ ] **Step 4: 打包首启断言**：assembleRelease → install -r → 冷启不崩、进照片 tab 正常（混淆丢失回归探测）
- [ ] **Step 5: 全量真机验收**（对照 Spec 验收清单 1-6）+ 台账追加本会话结论到 Spec 末尾
- [ ] **Step 6: iOS 回归**：`npx tsc --noEmit`；iOS 代码走查 diff 确认仅新增可选参数与平台分支；有条件则 dev build 冒烟
- [ ] **Step 7: Commit + push**（经用户确认后走 PR 流程）

---

## 执行台账

2026-11-09 会话执行完毕（分支 feat/android-bucket，PR #2）：

- Task 0 spike：真机 30+ 真实文件夹（Camera 2496/35%、WeiXin 653、100~109APPLE、开侨、Screenshots、那琴半岛、MiShare、WeChat、周末·赤坎看花、杭州·西湖、我的下载、卡证档案、Shanghai、MACAO…），无聚合夹 → 剔除规则保留关键词防御即可
- Task 1–6 完成（f78be76/d0ba410/25290d5/4003ccd/2004a3c/bb2ab34），每任务 tsc+jest 全绿，测试 96→109
- Task 5 关键实证：expo-sharing Android 原生只接受 file://（SharingModule.kt:94）→ content:// 先 legacy copyAsync 拷缓存
- Task 7 完成（e5c7886 + 修复波 7857c4c）：
  - 根因修复：app.json `largeHeapEnabled` 非 expo 字段从未生效 → 本地插件 plugins/withLargeHeap.js + expo-build-properties 持久化 largeHeap/关混淆，prebuild 免手工重放
  - 真机全量验收通过：菜单/选夹筛选（Camera 590 未回顾、IMG_*.jpg）/空态/切回/去相册全屏/微信收图/视频 mp4 分享/视频 tab 不受分类影响/冷启动不崩
  - 首次升级扫描回填 7285 行时暂态黑屏（同步 SQL 阻塞 JS），完成后所有路径复测正常，非本计划引入
- Final review：1 阻塞（iOS 菜单 padding 回归）+ 8 MINOR；修复 B1/M1/M3/M5/M6/M7（7857c4c，110/110），M2（分享 MIME 硬编码）/M4（单夹设备唯一夹被 0.8 阈值剔除）/M8（doShare row 时序）记账不修
- iOS 零改动逐文件确认（reviewer + controller 复核）；iOS 真机冒烟未跑（无设备）

Rulings（本计划执行中代做的决定）：
1. nextGroup 透传 bucket 为可选第三参、默认 ALL_BUCKET、iOS 不传 — 兼容旧行为 — 错则 Android 首页/回顾口径分裂（测试钉死）
2. CategoryMenu 面板加滚动容器（maxHeight 60%）— 真机 30+ 夹不封顶 — 代价小夹需滚动
3. largeHeap/minify 开关改 config plugin 持久化（新增 expo-build-properties 依赖，与"只新增一个依赖"字面冲突但 spec §构建背书）— 免每次 prebuild 手工重放 — 代价多一个本地插件文件与一个官方包
4. 修复波后重打 APK 真机回归通过后才推送
