import { getAssetInfoAsync } from 'expo-media-library/legacy';
import * as Sharing from 'expo-sharing';

/**
 * iOS 分享原始媒体文件本体。ph:// URI 接收方无法解析（旧实现缺陷），
 * 改走 legacy getAssetInfoAsync 取相册真实文件路径 localUri 直分享：
 * 零拷贝零转码，实况照片天然出静态原图，HEIC/HEVC 原格式透传。
 *
 * iCloud 优化存储资产首查（shouldDownloadFromNetwork:false）无 localUri，
 * 触发 onPreparing 后二次查询阻塞下载（SDK 58 原生侧代劳，无独立下载 API）。
 * expo-sharing 58 iOS 面板关闭一律 resolve（取消不 reject），
 * cancelled 分支为防御性保留。
 */
export type ShareOutcomeIos = 'shared' | 'cancelled' | 'failed';

export async function shareAssetIos(
  assetId: string,
  opts?: { onPreparing?: () => void }
): Promise<ShareOutcomeIos> {
  // legacy 接口按 PHAsset.localIdentifier 原样查找，必须剥去 ph:// 前缀
  const bare = assetId.startsWith('ph://') ? assetId.slice(5) : assetId;
  try {
    let info = await getAssetInfoAsync(bare, { shouldDownloadFromNetwork: false });
    if (!info?.localUri) {
      opts?.onPreparing?.();
      info = await getAssetInfoAsync(bare, { shouldDownloadFromNetwork: true });
    }
    const localUri = info?.localUri;
    if (!localUri) return 'failed';
    await Sharing.shareAsync(localUri, { dialogTitle: '分享' });
    return 'shared';
  } catch (e: any) {
    const msg = String(e?.message ?? e);
    return /cancel/i.test(msg) ? 'cancelled' : 'failed';
  }
}
