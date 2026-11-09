# iOS 照片/视频真实分享 Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** iOS 详情页与视频 Feed 的分享钮分享原始媒体文件本身（实况照片=静态原图），替换当前接收方无法解析的 `ph://` 分享。

**Architecture:** 新建 `src/lib/share.ios.ts`：`MediaLibrary.getAssetInfoAsync` 取 `localUri`（相册真实文件路径），为空则 `downloadAssetsAsync` 后重查，再 `expo-sharing.shareAsync` 直分享。两个调用点仅替换 `Platform.OS === 'ios'` 分支实现。

**Tech Stack:** Expo SDK 58、expo-media-library（legacy API）、expo-sharing、TypeScript、jest（mock expo 模块）。

**Spec:** `docs/superpowers/specs/2026-11-09-ios-photo-share-design.md`

## Global Constraints

- 分支隔离：所有改动在新分支 `feat/ios-photo-share`（从 `feat/quliu-clone` 切出）；`src/lib/share.ts` 与一切安卓代码路径（`Platform.OS !== 'ios'` 分支）**只读不动**
- Expo API 以 SDK 58 版本文档为准（https://docs.expo.dev/versions/v58.0.0/），不凭训练记忆写（AGENTS.md）
- 只用 Expo Go 已内置模块，不新增依赖
- 用户取消静默；仅真实失败才 toast，文案与时长沿用各屏现有 toast 机制
- 每个任务提交前：`npx tsc --noEmit && npx jest src/lib/__tests__/shareIos.test.ts`（任务 1）或全量 `npx jest`（任务 2/3），加 `npx expo lint`

## Review Focus

- **`ph://` 前缀**：新 API 的 `localIdentifier` 带 `ph://` 前缀，legacy `getAssetInfoAsync` 必须先剥除否则查不到（本项目已踩坑）→ 任务 1 测试钉死
- **取消 ≠ 失败**：分享面板被用户取消不得提示失败 → 任务 1 测试钉死
- **iCloud 资产**：`localUri` 为空是常态（优化存储），必须先下载完成再分享，且下载期间触发准备提示回调 → 任务 1 测试钉死
- **HEIC/HEVC 透传**：`localUri` 原样传给 `shareAsync`，不转码、不改扩展名 → 任务 1 断言 URI 逐字相等
- **安卓零回归**：最终 diff 不得含 `src/lib/share.ts` 与安卓分支改动 → 任务 3 验证步骤钉死

---

### Task 1: shareAssetIos 核心模块

**Files:**
- Create: `src/lib/share.ios.ts`
- Test: `src/lib/__tests__/shareIos.test.ts`

**Interfaces:**
- Consumes: 无（基础模块）
- Produces: `shareAssetIos(assetId: string, opts?: { onPreparing?: () => void }): Promise<'shared' | 'cancelled' | 'failed'>` —— 任务 2/3 的调用点依赖此签名

- [ ] **Step 0: 分支隔离设置**

```bash
git checkout -b feat/ios-photo-share feat/quliu-clone
git cherry-pick 1d6df71   # 设计文档从 feat/android-bucket 挪到 iOS 分支
```

- [ ] **Step 1: 写失败测试**

Mock 风格对齐同目录兄弟测试（`jest.mock('expo-media-library')` / `jest.mock('expo-sharing')`）。五个用例：

```ts
// 1. 正常分享：getAssetInfoAsync → {localUri:'file://x/IMG_1.HEIC'}
//    expect(shareAssetIos('ph://ABC')).resolves.toBe('shared')
//    expect(MediaLibrary.getAssetInfoAsync).toHaveBeenCalledWith('ABC')  // 前缀已剥
//    expect(Sharing.shareAsync).toHaveBeenCalledWith('file://x/IMG_1.HEIC', { dialogTitle: '分享' })  // URI 逐字透传
// 2. iCloud 下载：首次 localUri 为 null → downloadAssetsAsync 成功 → 二次查询得 localUri
//    onPreparing 被调用，结果 'shared'
// 3. 下载失败：downloadAssetsAsync reject → 结果 'failed'，shareAsync 未被调用
// 4. 用户取消：shareAsync reject Error('User cancelled') → 结果 'cancelled'
// 5. 无本地文件且二次查询仍空 → 'failed'
```

- [ ] **Step 2: 跑测试确认失败**

Run: `npx jest src/lib/__tests__/shareIos.test.ts`
Expected: FAIL（模块不存在）

- [ ] **Step 3: 实现 `src/lib/share.ios.ts`**

按签名实现流程：剥 `ph://` 前缀 → `getAssetInfoAsync` → `localUri` 空则 `onPreparing?.()` + `downloadAssetsAsync` + 重查 → `Sharing.shareAsync(localUri, { dialogTitle: '分享' })`。错误分类：查 SDK 58 文档确认取消场景的异常形态，按 message 归为 `cancelled`，其余 `failed`。`downloadAssetsAsync` 与 `getAssetInfoAsync` 的确切入参形态以 SDK 58 文档为准，不凭记忆。

- [ ] **Step 4: 跑测试确认通过**

Run: `npx jest src/lib/__tests__/shareIos.test.ts && npx tsc --noEmit`
Expected: PASS

- [ ] **Step 5: Commit**

```bash
git add src/lib/share.ios.ts src/lib/__tests__/shareIos.test.ts
git commit -m "feat(ios-share): shareAssetIos 核心模块（localUri 直分享 + iCloud 下载兜底）"
```

---

### Task 2: day-preview 接线

**Files:**
- Modify: `src/app/day-preview.tsx`（`doShare` iOS 分支，约 65-76 行）

**Interfaces:**
- Consumes: 任务 1 的 `shareAssetIos(assetId, { onPreparing })`

- [ ] **Step 1: 替换 iOS 分支**

`doShare()` 中 `Platform.OS === 'ios'` 分支改为：调用 `shareAssetIos(id, { onPreparing: () => setToast('正在准备…') })`；结果 `failed` 时 toast `'分享失败'`，`cancelled`/`shared` 静默；toast 自动消失沿用本屏现有机制。安卓分支与 `shareAssetAndroid` import 不动。

- [ ] **Step 2: 验证**

Run: `npx tsc --noEmit && npx expo lint && npx jest`
Expected: 全绿

- [ ] **Step 3: Commit**

```bash
git add src/app/day-preview.tsx
git commit -m "feat(ios-share): 详情页分享走 shareAssetIos 真实文件"
```

---

### Task 3: 视频 Feed 接线 + 整体回归

**Files:**
- Modify: `src/app/(tabs)/(videos)/index.tsx`（分享钮 onPress，约 300-307 行）

**Interfaces:**
- Consumes: 任务 1 的 `shareAssetIos`

- [ ] **Step 1: 替换 iOS 分支**

分享钮 onPress 的 iOS 分支改为 `shareAssetIos(cur.localIdentifier, { onPreparing: () => setToast('正在准备…') })`，结果处理同任务 2（本屏已有 `toast` state）。安卓分支不动。

- [ ] **Step 2: 全量验证**

Run: `npx tsc --noEmit && npx expo lint && npx jest`
Expected: 全绿

- [ ] **Step 3: 安卓隔离验证**

Run: `git diff feat/quliu-clone...HEAD --stat`
Expected: 改动文件仅限 `src/lib/share.ios.ts`、`src/lib/__tests__/shareIos.test.ts`、两个屏文件、docs 两份；**无** `src/lib/share.ts`、无安卓分支行改动

- [ ] **Step 4: Commit**

```bash
git add "src/app/(tabs)/(videos)/index.tsx"
git commit -m "feat(ios-share): 视频 Feed 分享走 shareAssetIos 真实文件"
```

---

### Task 4: 真机验收（Expo Go via CF 隧道）

**Files:** 无代码改动；发现问题回到任务 1-3 修复

- [ ] **Step 1: 手机连 CF 隧道加载新分支代码**（Metro 服务从工作树取代码，切分支后 Expo Go 下拉刷新/Reload 即可）
- [ ] **Step 2: 详情页分享普通照片** → 面板出现真实预览，「存储到文件」得到原图
- [ ] **Step 3: 详情页分享实况照片** → 出静态原图
- [ ] **Step 4: 视频 Feed 分享视频** → 出原视频文件
- [ ] **Step 5: iCloud 资产场景**（挑一张仅缩略图在本地的大视频）→ 出现"正在准备…"后正常分享
- [ ] **Step 6: 取消路径** → 面板上滑取消，无失败 toast
