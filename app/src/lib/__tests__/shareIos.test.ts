import { getAssetInfoAsync } from 'expo-media-library/legacy';
import { shareAsync } from 'expo-sharing';
import { shareAssetIos } from '../share.ios';

jest.mock('expo-media-library/legacy', () => ({
  getAssetInfoAsync: jest.fn(),
}));
jest.mock('expo-sharing', () => ({
  shareAsync: jest.fn(),
}));

const mockInfo = getAssetInfoAsync as jest.MockedFunction<typeof getAssetInfoAsync>;
const mockShare = shareAsync as jest.MockedFunction<typeof shareAsync>;

beforeEach(() => {
  mockInfo.mockReset();
  mockShare.mockReset();
});

describe('shareAssetIos', () => {
  it('本地有文件：剥 ph:// 前缀查询，localUri 逐字透传给 shareAsync → shared', async () => {
    mockInfo.mockResolvedValue({ localUri: 'file://x/IMG_1.HEIC' } as any);
    mockShare.mockResolvedValue(undefined);

    await expect(shareAssetIos('ph://ABC')).resolves.toBe('shared');

    expect(mockInfo).toHaveBeenCalledWith('ABC', { shouldDownloadFromNetwork: false });
    expect(mockShare).toHaveBeenCalledWith('file://x/IMG_1.HEIC', { dialogTitle: '分享' });
  });

  it('iCloud 资产：首查无 localUri → onPreparing → 阻塞下载重查成功 → shared', async () => {
    mockInfo
      .mockResolvedValueOnce({ localUri: undefined } as any)
      .mockResolvedValueOnce({ localUri: 'file://x/MOV_2.MOV' } as any);
    mockShare.mockResolvedValue(undefined);
    const onPreparing = jest.fn();

    await expect(shareAssetIos('ph://DEF', { onPreparing })).resolves.toBe('shared');

    expect(onPreparing).toHaveBeenCalledTimes(1);
    expect(mockInfo).toHaveBeenNthCalledWith(2, 'DEF', { shouldDownloadFromNetwork: true });
    expect(mockShare).toHaveBeenCalledWith('file://x/MOV_2.MOV', { dialogTitle: '分享' });
  });

  it('iCloud 下载失败（重查 reject）→ failed，且不拉起分享面板', async () => {
    mockInfo
      .mockResolvedValueOnce({ localUri: undefined } as any)
      .mockRejectedValueOnce(new Error('download failed'));

    await expect(shareAssetIos('ph://GHI')).resolves.toBe('failed');

    expect(mockShare).not.toHaveBeenCalled();
  });

  it('分享面板被取消（reject User cancelled）→ cancelled', async () => {
    mockInfo.mockResolvedValue({ localUri: 'file://x/IMG_3.JPG' } as any);
    mockShare.mockRejectedValue(new Error('User cancelled'));

    await expect(shareAssetIos('ph://JKL')).resolves.toBe('cancelled');
  });

  it('SDK58 真实取消形态：shareAsync resolve（面板关闭一律 resolve）→ shared，调用侧静默', async () => {
    mockInfo.mockResolvedValue({ localUri: 'file://x/IMG_4.JPG' } as any);
    mockShare.mockResolvedValue(undefined);

    await expect(shareAssetIos('ph://PQR')).resolves.toBe('shared');
  });

  it('无前缀 localIdentifier 原样查询（不剥不误伤）', async () => {
    mockInfo.mockResolvedValue({ localUri: 'file://x/IMG_5.HEIC' } as any);
    mockShare.mockResolvedValue(undefined);

    await expect(shareAssetIos('ABC123')).resolves.toBe('shared');

    expect(mockInfo).toHaveBeenCalledWith('ABC123', { shouldDownloadFromNetwork: false });
  });

  it('重查后仍无本地文件 → failed', async () => {
    mockInfo
      .mockResolvedValueOnce({ localUri: undefined } as any)
      .mockResolvedValueOnce({ localUri: undefined } as any);

    await expect(shareAssetIos('ph://MNO')).resolves.toBe('failed');

    expect(mockShare).not.toHaveBeenCalled();
  });
});
