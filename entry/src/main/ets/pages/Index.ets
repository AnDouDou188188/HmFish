// ╔═══════════════════════════════════════════════════════════════════════════╗
// ║ HmFish 主页面（Index.ets）—— 探鱼相机应用总装入口                            ║
// ╠═══════════════════════════════════════════════════════════════════════════╣
// ║ 【页面职责】                                                                 ║
// ║  本文件是应用唯一 @Entry 页面，负责把所有子系统"总装"成一个完整相机应用：      ║
// ║   1. 相机预览：双层 XComponent（cam_raw 原始层 + preview 显示层），           ║
// ║      手机摄像头（后置/前置）与 USB/UVC 外接摄像头两条供帧链路                 ║
// ║   2. AI 能力调度：YOLO 目标识别（fishm/yolo 双模型切换）/ 水深估计 /          ║
// ║      运动检测 / AI 超分增强，全部端侧推理                                     ║
// ║   3. HUD 与交互：TopHudView（顶部状态徽标）、BottomPanel（底部控制）、        ║
// ║      十余个设置弹窗（识别/画质/能耗/记录/位置…）                              ║
// ║   4. 媒体产出：截图入相册、AVRecorder 录像（native 直供 NV12 帧不中断预览）    ║
// ║   5. 设置持久化：SettingsStore（Preferences）统一读写，150ms 防抖落盘          ║
// ║                                                                              ║
// ║ 【核心数据流】                                                               ║
// ║   相机帧 → native 管线(libentry.so, yuv_pipeline.cpp) →                     ║
// ║     ├─ 处理后 RGBA 推到 preview XComponent 的 surface（用户看到的画面）      ║
// ║     ├─ YOLO/水深/运动 结果 → tsfn 回调 → VisionController 节流分发 →        ║
// ║     │    onResult → 本页 @State → HUD 刷新                                   ║
// ║     └─ 录像帧(NV12) 直供 AVRecorder 的 surface（编码不走 JS 层）             ║
// ║   反向控制：本页调用 entry.xxx()（setYoloEnabled/setPipelineTiming/          ║
// ║     setUsbEnhance/uvcStartStreaming…）原子热更新 native 管线参数              ║
// ║                                                                              ║
// ║ 【两条供帧链路】                                                             ║
// ║   手机摄像头：CameraService → ImageReceiver(createYuvReceiver) → native      ║
// ║   USB/UVC：UsbDeviceScanner(usbManager) 授权拿 fd → libuvc 取流 →            ║
// ║            setupExternalPipeline 外部供帧（无 ImageReceiver）                ║
// ║   两者最终汇入同一套 native 处理/显示/录像管线，页面状态无差别消费             ║
// ║                                                                              ║
// ║ 【生命周期骨架】                                                             ║
// ║   aboutToAppear：隐私同意门（未同意不申请权限）→ continueAfterConsent：       ║
// ║                  设置恢复→模型加载→回调注册→各功能恢复（v3.0.1 起          ║
// ║                  权限不在启动时申请，全部后移到用户主动触发点）              ║
// ║   XComponent.onLoad → startOrRestoreCamera → startCamera/USB 重连            ║
// ║   onPageHide：停管线/停 USB 取流/带超时释放相机（息屏不占带宽）               ║
// ║   onPageShow：按退出前摄像头恢复（USB 优先重连，拔出则回退后置）              ║
// ║   aboutToDisappear：清全部定时器/监听，带超时释放相机与录像资源               ║
// ╚═══════════════════════════════════════════════════════════════════════════╝
import { CameraService } from '../camera/CameraService';
import { CameraSource, CameraStatusEvent } from '../camera/UsbCameraState';
import { SettingsStore } from '../common/SettingsStore';
import { PermissionUtil } from '../common/PermissionUtil';
import { ModelManager } from '../common/ModelManager';
import { AlertService } from '../common/AlertService';
import { UsbDeviceScanner, UsbCamInfo, UsbPipeHandle } from '../common/UsbDeviceScanner';
import { LoadingOverlay } from '../components/LoadingOverlay';

import { TopHudView, DepthRecord } from '../view/TopHudView';
import { GeoService } from '../core/GeoService';
import { BottomPanel, PANEL_OCCUPIED_VP } from '../view/BottomPanel';
import { ModelSheet } from '../view/ModelSheet';
import { PictureSheet } from '../view/PictureSheet';
import { MotionSheet } from '../view/MotionSheet';
import { DepthSheet } from '../view/DepthSheet';
import { RecordSheet } from '../view/RecordSheet';
import { PowerSheet } from '../view/PowerSheet';
import { RecTimerPopup } from '../view/RecTimerPopup';
import { UsbDeviceSheet } from '../view/UsbDeviceSheet';
import { UpdateSheet } from '../view/UpdateSheet';
import { UpdateDialog } from '../view/UpdateDialog';
import { PipManager } from '../core/PipManager';
import { AppUpdater, ReleaseInfo } from '../core/AppUpdater';
import { VisionController } from '../core/VisionController';
import { MediaController } from '../core/MediaController';
import { Det, Merged } from '../common/Types';
import { POWER_PRESETS } from '../common/PowerPresets';
import { common, bundleManager, wantAgent, Want } from '@kit.AbilityKit';
import { backgroundTaskManager } from '@kit.BackgroundTasksKit';
import { promptAction, display, window, curves } from '@kit.ArkUI';
import entry from 'libentry.so';
import { image } from '@kit.ImageKit';
import { fileIo as fs } from '@kit.CoreFileKit';
import { picker } from '@kit.CoreFileKit';
import { photoAccessHelper } from '@kit.MediaLibraryKit';
import { media } from '@kit.MediaKit';
import { BusinessError } from '@kit.BasicServicesKit';
import { pasteboard } from '@kit.BasicServicesKit';
import { batteryInfo } from '@kit.BasicServicesKit';
import { i18n } from '@kit.LocalizationKit';

const SENSOR_ROTATION = 90;



// ★ 能耗三档预设固定值已抽到 common/PowerPresets.ets（Index 应用 + PowerSheet 展示共享）

// ★ 量词映射：识别播报人性化（"发现人1个、电脑1台、草鱼3条"而不是一律"条"）
//   先按中英文关键词匹配常见类名，未命中兜底"个"
function measureFor(name: string): string {
  const n = name.toLowerCase();
  // 人
  if (name.indexOf('人') >= 0 || n.indexOf('person') >= 0 || n.indexOf('people') >= 0 ||
    n.indexOf('man') >= 0 || n.indexOf('child') >= 0 || n.indexOf('baby') >= 0) {
    return '个';
  }
  // 电脑/显示器/相机等台式设备
  if (name.indexOf('电脑') >= 0 || name.indexOf('笔记本') >= 0 || name.indexOf('显示器') >= 0 ||
    name.indexOf('屏幕') >= 0 || name.indexOf('相机') >= 0 || name.indexOf('电视') >= 0 ||
    n.indexOf('computer') >= 0 || n.indexOf('laptop') >= 0 || n.indexOf('monitor') >= 0 ||
    n.indexOf('screen') >= 0 || n.indexOf('camera') >= 0 || n.indexOf('tv') >= 0) {
    return '台';
  }
  // 手机/电话
  if (name.indexOf('手机') >= 0 || name.indexOf('电话') >= 0 || n.indexOf('phone') >= 0) {
    return '部';
  }
  // 车辆（含自行车/摩托车/卡车等）
  if (name.indexOf('车') >= 0 || n.indexOf('car') >= 0 || n.indexOf('truck') >= 0 ||
    n.indexOf('bus') >= 0 || n.indexOf('vehicle') >= 0 || n.indexOf('bike') >= 0 || n.indexOf('bicycle') >= 0) {
    return '辆';
  }
  // 船
  if (name.indexOf('船') >= 0 || n.indexOf('boat') >= 0 || n.indexOf('ship') >= 0) {
    return '艘';
  }
  // 飞机
  if (name.indexOf('飞机') >= 0 || n.indexOf('plane') >= 0 || n.indexOf('airplane') >= 0 || n.indexOf('aircraft') >= 0) {
    return '架';
  }
  // 鱼（钓鱼场景主力类名）
  if (name.indexOf('鱼') >= 0 || n.indexOf('fish') >= 0) {
    return '条';
  }
  // 虾/蟹/猫/狗/鸟等动物
  if (name.indexOf('虾') >= 0 || name.indexOf('蟹') >= 0 || name.indexOf('猫') >= 0 ||
    name.indexOf('狗') >= 0 || name.indexOf('鸟') >= 0 || n.indexOf('cat') >= 0 ||
    n.indexOf('dog') >= 0 || n.indexOf('bird') >= 0 || n.indexOf('shrimp') >= 0 ||
    n.indexOf('crab') >= 0 || n.indexOf('animal') >= 0) {
    return '只';
  }
  // 书
  if (name.indexOf('书') >= 0 || n.indexOf('book') >= 0) {
    return '本';
  }
  // 花
  if (name.indexOf('花') >= 0 || n.indexOf('flower') >= 0) {
    return '朵';
  }
  // 树
  if (name.indexOf('树') >= 0 || n.indexOf('tree') >= 0) {
    return '棵';
  }
  // 伞/椅子
  if (name.indexOf('伞') >= 0 || name.indexOf('椅') >= 0 || n.indexOf('umbrella') >= 0 || n.indexOf('chair') >= 0) {
    return '把';
  }
  // 门/窗
  if (name.indexOf('门') >= 0 || name.indexOf('窗') >= 0 || n.indexOf('door') >= 0 || n.indexOf('window') >= 0) {
    return '扇';
  }
  // 瓶装
  if (name.indexOf('瓶') >= 0 || n.indexOf('bottle') >= 0) {
    return '瓶';
  }
  // 衣物
  if (name.indexOf('衣') >= 0 || n.indexOf('shirt') >= 0 || n.indexOf('cloth') >= 0 || n.indexOf('jacket') >= 0) {
    return '件';
  }
  // 图片/照片
  if (name.indexOf('照片') >= 0 || name.indexOf('图') >= 0 || n.indexOf('picture') >= 0 || n.indexOf('image') >= 0) {
    return '张';
  }
  return '个';
}

// ═══════════════ 页面主体（struct Index）═══════════════
// 成员排布约定（自上而下）：
//   ① @State 响应式状态区（按功能分组：画面/识别/能耗/录像/USB…）
//   ② private 服务实例与非响应式内部状态（定时器句柄、锁标志、Canvas 上下文）
//   ③ 功能方法区（位置循环/录像计时/持久化/生命周期/模型/相机/USB）
//   ④ build()：全屏 Stack 逐层叠放（预览层 → HUD → 弹层 → 弹窗 → loading 遮罩）
@Entry
@Component
struct Index {
  // ───────── ① 画面与加载状态 ─────────
  @State loading: boolean = true;
  @State loadingMsg: string = '正在初始化…';
  // ★ 界面语言：true=英文（驱动 HUD 语言胶囊标签与启动恢复）；explicit 记录用户显式选择
  @State appLangEn: boolean = false;
  private appLangExplicit: string = '';
  @State yoloInited: boolean = false;
  @State previewReady: boolean = false;

  @State cameraPosition: number = 0;
  @State usbConnected: boolean = false;

  // ───────── ② AI 识别结果（native 回调灌入）─────────
  // detList：原始检测框；mergedList：按类名合并后的 HUD 徽标数据
  @State detList: Det[] = [];
  @State mergedList: Merged[] = [];
  @State motionLevel: number = 0;
  @State depthCm: number = 0;
  // ═══════════════ 位置水印循环（GeoService 逆地理）═══════════════
  // ★ 位置水印：启动即取一次；首次成功前每 60s 重试，成功后降频 180s 刷新
  //   （失败保持原水印不动并提示一次原因）
  private geoTimer: number = -1;
  private geoBusy: boolean = false;
  private geoFailToasted: boolean = false;
  private geoSucceeded: boolean = false;

  private startGeoLoop(): void {
    this.refreshGeoPlace();
  }

  // ★ 停止位置循环：清定时器 + 复位忙标志（水印文字清空由调用方负责）
  private stopGeoLoop(): void {
    if (this.geoTimer !== -1) {
      clearTimeout(this.geoTimer);
      this.geoTimer = -1;
    }
    this.geoBusy = false;
  }

  private scheduleGeoNext(delayMs: number): void {
    if (this.geoTimer !== -1) clearTimeout(this.geoTimer);
    this.geoTimer = setTimeout((): void => {
      this.geoTimer = -1;
      this.refreshGeoPlace();
    }, delayMs);
  }

  private async refreshGeoPlace(): Promise<void> {
    if (this.geoBusy) return;
    this.geoBusy = true;
    try {
      const ctx = this.getUIContext().getHostContext() as common.UIAbilityContext;
      const place = await GeoService.getPlace(ctx);
      if (place !== null) {
        this.geoSucceeded = true;
        // ★ HUD 位置行 + 复制弹窗共享的地名/坐标状态
        this.geoPlaceName = place.name;
        this.geoLat = place.lat;
        this.geoLon = place.lon;
        // ★ 画面/图片/录像底部居中：地名 + 经纬度（如 "深圳市南山区 xx路 22.5431°N,113.9512°E"）
        const latStr = `${Math.abs(place.lat).toFixed(4)}°${place.lat >= 0 ? 'N' : 'S'}`;
        const lonStr = `${Math.abs(place.lon).toFixed(4)}°${place.lon >= 0 ? 'E' : 'W'}`;
        const text = place.name.length > 0 ? `${place.name} ${latStr},${lonStr}` : `${latStr},${lonStr}`;
        try { entry.setLocationText(text); } catch (_) {}
      } else if (!this.geoFailToasted) {
        this.geoFailToasted = true;
        const reason = GeoService.lastFailReason();
        if (reason === 'permission') {
          this.showToast(this.tr($r('app.string.i_loc_perm')));
        } else if (reason === 'disabled') {
          this.showToast(this.tr($r('app.string.i_loc_off')));
        } else {
          this.showToast(this.tr($r('app.string.i_loc_retry')));
        }
      }
    } catch (_) {} finally {
      this.geoBusy = false;
      // ★ 首次成功后 180s 降频刷新；未成功前 60s 重试
      this.scheduleGeoNext(this.geoSucceeded ? 180000 : 60000);
    }
  }

  // ★ 位置水印开关（位置弹窗 Toggle）：开启 = 用户触发点——此处才申请定位权限
  //   （弹系统授权框；拒绝则提示，再次开启继续申请）；关闭 = 停止定位并清空水印
  private async toggleGeoWatermark(on: boolean): Promise<void> {
    if (on === this.geoWatermarkOn) return;
    if (!on) {
      this.geoWatermarkOn = false;
      this.stopGeoLoop();
      this.geoPlaceName = '';
      try { entry.setLocationText(''); } catch (_) {}
      this.persistSettings();
      return;
    }
    const ctx = this.getUIContext().getHostContext() as common.UIAbilityContext;
    const granted = await GeoService.requestPermission(ctx);
    if (!granted) {
      // 拒绝：开关保持关 + toast 提醒（再点再申请，继续提醒，绝不崩溃）
      this.showToast(this.tr($r('app.string.i_loc_perm')));
      this.persistSettings();
      return;
    }
    this.geoWatermarkOn = true;
    this.geoFailToasted = false;
    this.geoSucceeded = false;
    this.startGeoLoop();
    this.persistSettings();
  }

  // ★ 复制地址/坐标到剪贴板（位置弹窗按钮）
  private copyGeoText(text: string, label: string): void {
    try {
      const data = pasteboard.createData(pasteboard.MIMETYPE_TEXT_PLAIN, text);
      pasteboard.getSystemPasteboard().setData(data)
        .then((): void => { this.showToast(this.tr($r('app.string.i_copy_ok_fmt'), label)); })
        .catch((): void => { this.showToast(this.tr($r('app.string.c_copy_fail'))); });
    } catch (_) {
      this.showToast(this.tr($r('app.string.c_copy_fail')));
    }
  }

  private formatGeoLat(): string {
    return `${Math.abs(this.geoLat).toFixed(4)}°${this.geoLat >= 0 ? 'N' : 'S'}`;
  }

  private formatGeoLon(): string {
    return `${Math.abs(this.geoLon).toFixed(4)}°${this.geoLon >= 0 ? 'E' : 'W'}`;
  }
  // ★ 硬件变焦支持：后摄真机范围 >1 走 setZoomRatio；前摄多为 [1,1] 走管线数字变焦兜底
  private hwZoomSupported: boolean = true;
  // ★ 水深历史：最近 3 次读数+时间，避免读数被下一次刷新覆盖丢失
  @State depthHistory: DepthRecord[] = [];
  private lastDepthRecMs: number = 0;
  private lastDepthRecCm: number = -1;

  @State hudOpacity: number = 0.45;
  // ★ HUD 顶部偏移：状态栏安全区高度+小间距（不覆盖系统信号/电量栏，折叠/展开自适应）
  @State hudTopOffset: number = 44;
  @State confThresh: number = 0.25;
  @State modelId: string = '';

  @State yoloEnabled: boolean = true;
  @State motionEnabled: boolean = false;
  // ★ 运动触发灵敏度（默认 20%，弹窗可调、持久化）
  @State motionSens: number = 0.35;
  @State motionSheetVisible: boolean = false;
  @State depthEnabled: boolean = false;

  @State isRecording: boolean = false;
  @State zoomRatio: number = 1.0;
  // ★ 双指捏合缩放起点倍数（手势期间以起点×缩放比换算）
  private pinchStartZoom: number = 1.0;
  // ★ 变焦上限按相机支持范围：手机用 getZoomRatioRange，USB 默认 4x
  @State zoomMax: number = 4.0;
  // ★ 预览区实际尺寸（vp）：按当前内容宽高比适配，避免 USB 16:9 被拉伸变形
  @State previewW: number = 0;
  @State previewH: number = 0;
  @State rotateAngle: number = 0;
  @State rotateText: string = '水平';
  @State currentMode: string = '截图';
  // ★ 摄像头主要参数（预览分辨率）：变焦气泡旁展示，信息更丰富
  @State cameraInfo: string = '';

  @State sheetVisible: boolean = false;
  @State modelLabels: string[] = [];
  // ★ 英文类别表（双语显示：HUD 徽标/预览画框标签/弹窗勾选列表）
  @State modelLabelsEn: string[] = [];
  @State alertLabels: number[] = [];
  // ★ 水深设置弹窗（浑浊度/重量）与记录设置弹窗（随时保存/自动录像/时长）
  @State depthSheetVisible: boolean = false;
  @State depthTurbidity: number = 1;
  @State depthWeightG: number = 30;
  @State recordSheetVisible: boolean = false;
  @State recordDurationSec: number = 10;

  // ★ 能耗模式（0省电/1标准/2性能/3自定义）+ 六项节奏参数 + 设置弹窗
  @State powerMode: number = 1;
  @State powerRenderMs: number = 40;
  @State powerYoloMs: number = 300;
  @State powerYoloIdleMs: number = 800;
  @State powerSensorMs: number = 250;
  @State powerOcrMs: number = 1500;
  @State powerThreads: number = 8;
  // ★ 自定义档参数（最近一次手动微调）：点"自定义"按钮恢复这套参数
  @State powerCustom: number[] = [40, 300, 800, 1500, 250, 8];
  @State powerSheetVisible: boolean = false;


  // ★ 位置信息弹窗（复制地址/坐标）+ 当前地名（HUD 位置行展示）
  @State geoPopupVisible: boolean = false;
  @State geoPlaceName: string = '';
  @State geoLat: number = 0;
  @State geoLon: number = 0;
  // ★ 位置水印功能开关（v3.0.1：改为用户主动开启；开启时才申请定位权限，AGC 7.17）
  @State geoWatermarkOn: boolean = false;
  // ★ 相机权限引导门：使用内置相机而相机权限未授权时显示（用户点击才弹授权框）
  @State camPermGateVisible: boolean = false;

  @State albumThumb: image.PixelMap | undefined = undefined;
  @State autoRecordOn: boolean = false;


  // ★ 自动录像触发音效（开关+自定义 MP3）
  @State recordSoundOn: boolean = true;
  @State recordSoundName: string = '';
  private recordSoundPath: string = '';

  // ★ 识别框/标签画面显示开关（默认开）：关闭后画面干净不画框/文字，
  //   检测/朗读/自动录像照常；立即保存，重启恢复
  @State drawBoxesOn: boolean = true;
  // ★ 画质增强：亮度/锐度/对比度/饱和度滑条（USB + 手机前后置全部相机生效）
  @State usbBrightness: number = 0;
  // ★ 画质增强模式：0关/1非AI/2 AI增强（超分+降噪+去浊+色彩还原）
  @State usbEnhanceMode: number = 0;
  @State usbSharpness: number = 0;
  @State usbSrStrength: number = 100;
  @State usbContrast: number = 0;
  @State usbSaturation: number = 0;
  // ★ AI 增强附加模块（mode 2 内独立滑条 0~100，修复层异步合成）
  @State aiDenoise: number = 50;
  @State aiClarity: number = 50;
  @State aiColorRestore: number = 60;
  @State pictureSheetVisible: boolean = false;

  // ★ 电池电量（置信度旁显示）：batterySOC 0~100，-1 表示尚未取到；60s 轮询刷新
  @State batterySoc: number = -1;
  @State batteryCharging: boolean = false;
  private batteryTimer: number = -1;

  // ═══════════════ 画中画后台识别（PipManager）═══════════════
  // ★ 退后台不拆管线，以悬浮小窗继续预览+识别（录像/播报/自动录像不中断）
  @State pipEnabled: boolean = false;
  private pipManager: PipManager = new PipManager();
  // PiP 控制器是否创建成功（系统不支持/开关关闭则 false，退后台走原释放路径）
  private pipReady: boolean = false;
  // 退后台时相机是否被 PiP 保活（onPageShow 据此跳过重建直接恢复）
  private cameraKeptAlive: boolean = false;
  // 3s 看门狗：退后台赌系统自动拉起小窗，超时未拉起走原释放路径省电
  private pipWatchdog: number = -1;
  // 小窗 HUD 芯片 1s 轮询（REC/鱼数）
  private pipHudTimer: number = -1;
  // 小窗播放/暂停控件当前态（暂停=停 YOLO 推理）
  private pipPaused: boolean = false;
  // ★ 画中画保活长时任务（audioPlayback）是否在跑：退后台申请、回前台/兜底释放释放
  private pipTaskRunning: boolean = false;

  // ═══════════════ 应用内更新（AppUpdater + GitHub Releases）═══════════════
  @State appVersion: string = '';
  @State updateSheetVisible: boolean = false;
  @State updateDialogVisible: boolean = false;
  // 检查中 / 下载中 / 下载进度 0~100 / 失败原因（弹窗四态驱动）
  @State updateChecking: boolean = false;
  @State updateDownloading: boolean = false;
  @State updateProgressPct: number = 0;
  @State updateErrorMsg: string = '';
  // 有新版本（HUD 胶囊变"⤓ 新版本"）/ 自动检查开关 / 上次检查时间文案
  @State updateAvailable: boolean = false;
  @State updateAutoCheck: boolean = true;
  @State updateLastCheckText: string = '';
  // 最新版本信息（检查成功后填充）
  @State updateInfo: ReleaseInfo | null = null;
  private updater: AppUpdater = new AppUpdater();
  // 每小时检查 tick 定时器 + 上次检查时间戳（24h 节流）+ 稍后提醒截止 + 跳过版本 tag
  private updateTimer: number = -1;
  private updateLastCheck: number = 0;
  private updateSnoozeUntil: number = 0;
  private updateSkipTag: string = '';
  // 检查进行中防重入 / 下载取消标记
  private updateCheckingNow: boolean = false;
  private updateDownloadCanceled: boolean = false;

  // ═══════════════ 隐私同意门（AGC 审核硬性要求：同意前不申请任何权限）═══════════════
  // privacyVisible：隐私同意弹窗可见；privacyConsentDone：已同意（拦相机 onLoad 等敏感能力）
  @State privacyVisible: boolean = false;
  private privacyConsentDone: boolean = false;


  // ★ USB 层（usbManager）设备列表弹窗，照抄 Android UsbManager + 设备选择 Dialog
  @State usbSheetVisible: boolean = false;
  @State usbDevices: UsbCamInfo[] = [];

  private cameraService: CameraService = new CameraService();
  private models: ModelManager = new ModelManager();
  private alertService: AlertService = new AlertService();
  private vision: VisionController = new VisionController();
  private media: MediaController = new MediaController();
  private usbScanner: UsbDeviceScanner = new UsbDeviceScanner();
  private lastUsbNotifyMs: number = 0;
  // ★ USB 设备 pipe 句柄（connectDevice 结果需保持引用，fd 供 native libuvc 使用）
  private usbPipeHandle: UsbPipeHandle | null = null;

  private rawCtrl: XComponentController = new XComponentController();
  private xcController: XComponentController = new XComponentController();

  private started: boolean = false;
  private switching: boolean = false;
  private fontSandboxPath: string = '';
  private releasingCamera: boolean = false;
  private pageHidden: boolean = false;
  private persistTimer: number = -1;
  private recordDurationMs: number = 10000;
  private autoRecording: boolean = false;
  private autoRecordCooldown: boolean = false;
  private recordStartMs: number = 0;
  private recordTimer: number = -1;
  // ★ USB 帧看门狗定时器（连接成功但无画面时给出明确提示并回退）
  private uvcWatchdogTimer: number = -1;

  // ═══════════════ 录像计时（HUD 红点闪烁 + 00:00 计秒浮窗）═══════════════
  @State recordSec: number = -1;
  @State recBlink: boolean = true;

  private startRecordTimer(): void {
    this.recordStartMs = Date.now();
    this.recordSec = 0;
    this.recBlink = true;
    if (this.recordTimer >= 0) clearInterval(this.recordTimer);
    this.recordTimer = setInterval((): void => {
      const elapsed = Date.now() - this.recordStartMs;
      this.recordSec = Math.floor(elapsed / 1000);
      this.recBlink = Math.floor(elapsed / 500) % 2 === 0;
    }, 250);
  }

  private stopRecordTimer(): void {
    if (this.recordTimer >= 0) { clearInterval(this.recordTimer); this.recordTimer = -1; }
    this.recordSec = -1;
  }

  // ═══════════════ 设置持久化（SettingsStore 统一出口）═══════════════
  // 全部功能开关/参数经 persistSettings() 写入 Preferences；restore 在 aboutToAppear
  private persistSettings(): void {
    if (this.persistTimer >= 0) clearTimeout(this.persistTimer);
    // ★ 所有设置更改立即保存（150ms 防抖合并高频滑条），flush 落盘防丢失
    this.persistTimer = setTimeout(() => {
      this.persistTimer = -1;
      SettingsStore.save({
        hudOpacity: this.hudOpacity,
        cameraPosition: this.cameraPosition,
        zoomRatio: this.zoomRatio,
        confThresh: this.confThresh,
        motionSens: this.motionSens,
        modelId: this.modelId,
        alertLabels: this.alertLabels,
        autoRecord: this.autoRecordOn,
        recordDurationMs: this.recordDurationMs,
        yoloEnabled: this.yoloEnabled,
        motionEnabled: this.motionEnabled,
        depthEnabled: this.depthEnabled,
        rotateAngle: this.rotateAngle,
        depthTurbidity: this.depthTurbidity,
        depthWeightG: this.depthWeightG,
        powerMode: this.powerMode,
        powerRenderMs: this.powerRenderMs,
        powerYoloMs: this.powerYoloMs,
        powerYoloIdleMs: this.powerYoloIdleMs,
        powerSensorMs: this.powerSensorMs,
        powerOcrMs: this.powerOcrMs,
        powerThreads: this.powerThreads,
        powerCustom: this.powerCustom,
        recordSoundOn: this.recordSoundOn,
        recordSoundName: this.recordSoundName,
        recordSoundPath: this.recordSoundPath,
        drawBoxesOn: this.drawBoxesOn,
        usbBrightness: this.usbBrightness,
        usbSharpness: this.usbSharpness,
        usbEnhanceMode: this.usbEnhanceMode,
        usbSrStrength: this.usbSrStrength,
        usbContrast: this.usbContrast,
        usbSaturation: this.usbSaturation,
        aiDenoise: this.aiDenoise,
        aiClarity: this.aiClarity,
        aiColorRestore: this.aiColorRestore,
        pipEnabled: this.pipEnabled,
        updateAutoCheck: this.updateAutoCheck,
        appLang: this.appLangExplicit,
        geoWatermarkOn: this.geoWatermarkOn
      });
    }, 150);
  }


  // ═══════════════ 生命周期：aboutToAppear（启动总装）═══════════════
  // 执行顺序：日志自检 → 语言检测 → 屏幕/折叠监听 → 常亮+安全区 →
  //           设置加载 → 隐私同意门（未同意不申请任何权限）→
  //           continueAfterConsent：权限申请 → 设置恢复(含 YOLO) → 模型加载 →
  //           native 开关同步 → 回调注册 → USB 插拔监听 → 位置循环
  async aboutToAppear(): Promise<void> {
    try {
      // ★ 落盘日志自检：每次启动写一行，重连 PC 后检查 files/uvc_debug.log 是否存在即可确认通路
      this.appendUvcLog('app started (log channel ok)');
      // ★ 界面语言检测：按系统/上次设置的偏好语言初始化（appLangEn 驱动语言胶囊标签）
      try {
        let lang = i18n.System.getAppPreferredLanguage().toLowerCase();
        if (lang === 'default') lang = i18n.System.getSystemLanguage().toLowerCase();
        this.appLangEn = lang.indexOf('zh') !== 0;
      } catch (_) {
        this.appLangEn = false;
      }
      this.loadingMsg = this.tr($r('app.string.i_init'));
      // ★ 折叠屏展开/折叠、屏幕旋转：预览区按最近一次内容比例重新适配屏幕尺寸
      //   （display 尺寸更新略滞后于事件，补一次 500ms 延迟重算确保用上新尺寸）
      this.displayChangeListener = (displayId: number): void => {
        this.fitPreviewToAspect(this.previewAspect);
        setTimeout(() => {
          this.fitPreviewToAspect(this.previewAspect);
          this.recoverPreviewOnSurfaceChanged();
        }, 500);
      };
      try { display.on('change', this.displayChangeListener); } catch (_) {}
      // ★ 折叠开合时内外屏切换，'change' 事件可能不触发，必须监听 foldStatusChange；
      //   折叠后 XComponent surface 可能重建，相机输出与管线推流仍绑旧 surface
      //   → 画面卡死在最后一帧，必须重建预览链路
      this.foldStatusListener = (fs: display.FoldStatus): void => {
        this.fitPreviewToAspect(this.previewAspect);
        setTimeout(() => {
          this.fitPreviewToAspect(this.previewAspect);
          this.recoverPreviewAfterFold();
        }, 500);
      };
      try { display.on('foldStatusChange', this.foldStatusListener); } catch (_) {}
      const ctx = this.getUIContext().getHostContext() as common.UIAbilityContext;
      // ★ 识别/录像过程中屏幕不得自动息屏：主窗口常亮
      try {
        const win = await window.getLastWindow(ctx);
        await win.setWindowKeepScreenOn(true);
        // ★ HUD 顶部避让系统状态栏：取安全区上高度，与顶部 0 间距（紧贴状态栏下沿）
        const area = win.getWindowAvoidArea(window.AvoidAreaType.TYPE_SYSTEM);
        this.hudTopOffset = this.getUIContext().px2vp(area.topRect.height);
        win.on('avoidAreaChange', (data: window.AvoidAreaOptions): void => {
          if (data.type === window.AvoidAreaType.TYPE_SYSTEM) {
            this.hudTopOffset = this.getUIContext().px2vp(data.area.topRect.height);
          }
        });
      } catch (_) {}

      // ★ 隐私同意门（AGC 审核硬性要求）：设置加载先于权限申请完成；
      //   未同意隐私政策前不申请任何权限、不初始化任何敏感能力
      await SettingsStore.init(ctx);
      const s = await SettingsStore.load();
      // ★ 语言恢复：用户点过语言按钮则按持久化值强制（'' = 跟随系统）
      this.appLangExplicit = s.appLang;
      if (s.appLang === 'en' || s.appLang === 'zh') {
        this.appLangEn = s.appLang === 'en';
        try { i18n.System.setAppPreferredLanguage(s.appLang === 'en' ? 'en-Latn-US' : 'zh-Hans'); } catch (_) {}
        this.loadingMsg = this.tr($r('app.string.i_init'));
      }
      if (!s.privacyAgreed) {
        this.privacyConsentDone = false;
        this.privacyVisible = true;
        this.loading = false;
        return;
      }
      this.privacyConsentDone = true;
      await this.continueAfterConsent();
    } catch (e) {
      console.error('[aboutToAppear]', e);
      this.loading = false;
    }
  }

  // ★ 隐私同意：落盘同意标志后继续初始化（此后才首次申请相机/麦克风权限）
  private async onPrivacyAgree(): Promise<void> {
    this.privacyVisible = false;
    this.privacyConsentDone = true;
    SettingsStore.save({ privacyAgreed: true });
    this.loading = true;
    this.loadingMsg = this.tr($r('app.string.i_init'));
    await this.continueAfterConsent();
  }

  // ★ 隐私拒绝：不同意则不提供任何服务，直接退出应用
  private onPrivacyDecline(): void {
    try {
      const ctx = this.getUIContext().getHostContext() as common.UIAbilityContext;
      ctx.terminateSelf();
    } catch (_) {}
  }

  // ★ 同意后初始化：设置恢复(含 YOLO 全套) → 模型加载 →
  //   native 开关同步 → 回调注册 → USB 插拔监听 → 位置水印（用户开关）
  //   ★ v3.0.1：不在启动时申请任何权限（AGC 审核指南 7.17）——
  //     相机/麦克风在用户点摄像头按钮/引导门时申请，定位在开启位置水印时申请
  private async continueAfterConsent(): Promise<void> {
    try {
      const ctx = this.getUIContext().getHostContext() as common.UIAbilityContext;

      try { entry.stopPipeline(); } catch (_) {}

      const s = await SettingsStore.load();
      this.hudOpacity = s.hudOpacity;
      this.confThresh = s.confThresh;
      this.motionSens = s.motionSens;
      this.modelId = s.modelId;
      // ★ USB(2) 也恢复：首启/息屏回来按退出前的摄像头走（USB 设备在则重连，含重新授权）
      if (s.cameraPosition === 0 || s.cameraPosition === 1 || s.cameraPosition === 2) {
        this.cameraPosition = s.cameraPosition;
      }
      this.zoomRatio = s.zoomRatio;
      this.alertLabels = s.alertLabels;
      this.recordDurationMs = s.recordDurationMs;
      this.autoRecordOn = s.autoRecord;
      // ★ 所有设置立即保存并完整恢复：功能开关与旋转状态重启不丢
      this.yoloEnabled = s.yoloEnabled;
      this.motionEnabled = s.motionEnabled;
      this.depthEnabled = s.depthEnabled;
      this.rotateAngle = s.rotateAngle;
      if (this.rotateAngle === 90) this.rotateText = '垂直';
      else if (this.rotateAngle === 180) this.rotateText = '反转';
      else if (this.rotateAngle === 270) this.rotateText = '反向';
      // ★ 水深模型参数 + 自动录像时长恢复
      this.depthTurbidity = s.depthTurbidity;
      this.depthWeightG = s.depthWeightG;
      // ★ 能耗模式恢复
      this.powerMode = s.powerMode;
      this.powerRenderMs = s.powerRenderMs;
      this.powerYoloMs = s.powerYoloMs;
      this.powerYoloIdleMs = s.powerYoloIdleMs;
      this.powerSensorMs = s.powerSensorMs;
      this.powerOcrMs = s.powerOcrMs;
      // ★ 旧版迁移：旧标准档触发间隔 4000ms 滞后明显，统一迁到新标准 1500ms
      if (this.powerOcrMs === 4000) {
        this.powerOcrMs = 1500;
      }
      this.powerThreads = s.powerThreads;
      // ★ 自定义档参数恢复（非法长度回退标准预设）
      this.powerCustom = s.powerCustom.length === 6
        ? s.powerCustom : [40, 300, 800, 1500, 250, 8];
      // ★ 触发音效恢复（自定义 MP3 文件校验存在才启用）
      this.recordSoundOn = s.recordSoundOn;
      this.recordSoundName = s.recordSoundName;
      this.recordSoundPath = s.recordSoundPath;
      this.alertService.enabled = this.recordSoundOn;
      this.alertService.customPath = this.recordSoundPath;
      if (this.recordSoundPath.length > 0) {
        try {
          if (!fs.accessSync(this.recordSoundPath)) {
            this.recordSoundPath = '';
            this.recordSoundName = '';
            this.alertService.customPath = '';
          }
        } catch (_) {
          this.recordSoundPath = '';
          this.recordSoundName = '';
          this.alertService.customPath = '';
        }
      }
      // ★ 识别框显示 + USB 画质增强恢复
      this.drawBoxesOn = s.drawBoxesOn;
      this.usbBrightness = s.usbBrightness;
      this.usbSharpness = s.usbSharpness;
      this.usbEnhanceMode = s.usbEnhanceMode;
      this.usbSrStrength = s.usbSrStrength;
      this.usbContrast = s.usbContrast;
      this.usbSaturation = s.usbSaturation;
      this.aiDenoise = s.aiDenoise;
      this.aiClarity = s.aiClarity;
      this.aiColorRestore = s.aiColorRestore;
      // ★ 画中画后台识别 + 应用内更新设置恢复
      this.pipEnabled = s.pipEnabled;
      this.updateAutoCheck = s.updateAutoCheck;
      this.updateSkipTag = s.updateSkipTag;
      this.updateSnoozeUntil = s.updateSnoozeUntil;
      this.updateLastCheck = s.updateLastCheck;
      this.updateLastCheckText = this.fmtCheckTimeFrom(this.updateLastCheck);
      // ★ 当前版本号（bundleManager）：更新比较与 HUD 版本胶囊展示
      try {
        const bi = bundleManager.getBundleInfoForSelfSync(bundleManager.BundleFlag.GET_BUNDLE_INFO_DEFAULT);
        this.appVersion = bi.versionName;
      } catch (_) {
        this.appVersion = '';
      }
      // ★ 旧版迁移（一次性）：仅存增强参数但模式为关 → 升级为非AI增强模式；
      //   之前每次启动都执行，用户选"关闭"重启后被强行改回——加迁移标记只跑一次
      if (!s.usbParamModeMigrated) {
        if ((this.usbBrightness !== 0 || this.usbSharpness !== 0 ||
          this.usbContrast !== 0 || this.usbSaturation !== 0) && this.usbEnhanceMode === 0) {
          this.usbEnhanceMode = 1;
        }
        SettingsStore.save({ usbParamModeMigrated: true });
      }
      let durSec = Math.round(s.recordDurationMs / 1000);
      if (durSec < 5) durSec = 5;
      if (durSec > 30) durSec = 30;
      this.recordDurationSec = durSec;
      this.recordDurationMs = durSec * 1000;

      // ★ YOLO 模型加载：保存的模型不存在时回退默认模型，最终兜底 yolo26m_640
      await this.models.init(ctx);
      if (this.modelId === '' || !this.models.findById(this.modelId)) {
        this.modelId = this.models.getDefaultId();
      }
      if (!this.models.findById(this.modelId)) {
        this.modelId = 'yolo26m_640';
      }
      let modelLoaded = await this.loadModel(this.modelId);
      if (!modelLoaded && this.modelId !== 'yolo26m_640') {
        this.modelId = 'yolo26m_640';
        modelLoaded = await this.loadModel(this.modelId);
      }
      if (!modelLoaded) {
        this.showToast(this.tr($r('app.string.i_model_fail')));
      }
      this.persistSettings();
      await this.loadModel(this.modelId);

      // ★ 自动录像触发类别按模型分别加载：该模型保存过则用它的，否则回退全局
      const modelAlerts = await SettingsStore.getModelAlerts(this.modelId);
      if (modelAlerts !== null) {
        this.alertLabels = modelAlerts;
      }

      // ★ 恢复上次会话的功能开关（native 侧同步）
      try { entry.setMotionEnabled(this.motionEnabled); } catch (_) {}
      try { entry.setDepthEnabled(this.depthEnabled); } catch (_) {}
      try { entry.setDepthParams(this.depthWeightG, this.depthTurbidity); } catch (_) {}
      // ★ 识别框显示开关 + USB 画质增强恢复（native 原子热更新）
      try { entry.setDrawBoxesEnabled(this.drawBoxesOn); } catch (_) {}
      this.applyUsbEnhanceSettings();
      // ★ AI 超分模式恢复：rawfile 提取模型 + initSr（就绪前自动走普通路径兜底）；
      //   失败降级非AI增强并落盘，避免 AI 模式重启后静默失效被误认为设置没保存
      if (this.usbEnhanceMode >= 2) {
        this.initSrModel(this.usbEnhanceMode).then((ok: boolean): void => {
          if (!ok && this.usbEnhanceMode >= 2) {
            this.usbEnhanceMode = 1;
            this.applyUsbEnhanceSettings();
            this.persistSettings();
            this.showToast(this.tr($r('app.string.i_sr_recover_fail')));
          }
        });
      }
      // ★ 电池电量：置信度旁显示，60s 轮询刷新
      this.startBatteryPoll();
      // ★ 应用更新：每小时 tick + 启动 20s 首检（内部 24h 节流）
      this.scheduleUpdateChecks();
      // ★ YOLO 上次是关闭的：native 侧同步关闭（开启时 initYolo 链路已就绪）
      if (!this.yoloEnabled) {
        try { entry.setYoloEnabled(false); } catch (_) {}
      }
      // ★ 能耗模式：档位参数相对固定——省电/标准/性能强制对齐预设表
      //   （清除旧版本残留值；只有自定义档才保留用户滑条值）
      if (this.powerMode >= 0 && this.powerMode <= 2) {
        const p = POWER_PRESETS[this.powerMode];
        this.powerRenderMs = p[0];
        this.powerYoloMs = p[1];
        this.powerYoloIdleMs = p[2];
        this.powerOcrMs = p[3];
        this.powerSensorMs = p[4];
        this.powerThreads = p[5];
      }
      // ★ 能耗模式：节奏参数 + 推理线程数立即应用（native 原子热更新）
      this.applyPowerParams();

      try {
        this.fontSandboxPath = await this.copyFontToSandbox(ctx);
        if (this.fontSandboxPath) entry.setFontPath(this.fontSandboxPath);
      } catch (e) {
        console.warn('[font] copy failed:', e);
      }

      this.vision.onResult = (list: Det[], merged: Merged[], motion: number, depth: number): void => {
        this.detList = list;
        this.mergedList = merged;
        this.motionLevel = motion;
        this.depthCm = depth;
        this.pushDepthRecord(depth);
        this.checkAutoRecord(list);
      };

      const usb = this.cameraService.getUsbState();
      usb.setOnUsbStatusChange((ev: CameraStatusEvent): void => {
        if (ev.action === 'APPEAR') this.notifyUsbAttached();
        else if (ev.action === 'DISAPPEAR') this.notifyUsbDetached();
      });

      // ★ 照抄 Android USB_DEVICE_ATTACHED/DETACHED 广播：
      //   USB 层插拔公共事件（比相机服务 cameraStatus 更早触发）
      this.usbScanner.subscribe(
        (): void => { this.notifyUsbAttached(); },
        (): void => { this.notifyUsbDetached(); }
      );

      this.refreshAlbumThumb();

      // ★ 位置水印（v3.0.1 重构）：改为用户开关（位置弹窗内切换），默认关；
      //   一次性迁移 geoMigrated：老版本已授权定位的用户默认开启保持原功能，
      //   其余默认关闭——不再启动即自动弹定位授权框
      //   （AGC 审核问题1/2 根因修复：定位权限只在用户开启功能时申请）
      if (!s.geoMigrated) {
        const locOk = await GeoService.checkPermission();
        this.geoWatermarkOn = locOk;
        await SettingsStore.save({ geoWatermarkOn: locOk, geoMigrated: true });
      } else {
        this.geoWatermarkOn = s.geoWatermarkOn;
      }
      if (this.geoWatermarkOn) {
        // 已开启：静默同步授权状态（不弹窗）；权限被收回则取数失败 toast 提醒一次
        await GeoService.checkPermission();
        this.startGeoLoop();
      }

      // ★ 首次同意时预览 XComponent 已 onLoad 过（当时被同意门拦截）：
      //   此处手动启动相机链路；已同意的冷启动仍由 onLoad 正常触发
      let cameraStarted = false;
      try {
        const rawId = this.rawCtrl.getXComponentSurfaceId();
        const previewId = this.xcController.getXComponentSurfaceId();
        if (rawId && previewId) {
          this.startOrRestoreCamera(rawId, previewId);
          this.setupPip();
          cameraStarted = true;
        }
      } catch (_) {}

      if (!cameraStarted) {
        this.loading = false;
      }
    } catch (e) {
      console.error('[continueAfterConsent]', e);
      this.loading = false;
    }
  }

  // ═══════════════ 生命周期：onPageHide / onPageShow（后台与前台切换）═══════════════
  // onHide：PiP 保活开启且控制器就绪 → 不拆管线赌系统拉起悬浮小窗（3s 看门狗
  //         兜底）；否则走 stopForBackground（停管线/停 USB/带超时释放相机）。
  // onShow：PiP 保活回来 → 停小窗+重绑 surface+恢复推理，不重建相机；
  //         普通回来 → 按退出前摄像头恢复（USB 设备在则重连，拔出回退后置）
  onPageHide(): void {
    this.pageHidden = true;
    this.persistSettings();
    // ★ PiP 保活：预览在跑 + 控制器就绪 → 相机/管线/识别原样保留，
    //   尝试主动拉起小窗并武装 3s 看门狗（未拉起 → stopForBackground 省电）
    if (this.pipEnabled && this.pipReady && this.previewReady && !this.switching) {
      this.cameraKeptAlive = true;
      // ★ 先申请长时任务再拉小窗：无任务后台秒挂起，小窗冻结/拉起失败
      this.startPipKeepAliveTask();
      this.pipManager.start();
      this.armPipWatchdog();
      return;
    }
    this.stopForBackground();
  }

  onPageShow(): void {
    if (!this.pageHidden) return;
    this.pageHidden = false;
    this.disarmPipWatchdog();
    // ★ 回前台：清相机权限缓存（用户可能刚在系统设置里改过授权）
    this.camPermCacheOk = null;
    // ★ 回前台释放画中画保活长时任务（两条恢复路径共用）
    this.stopPipKeepAliveTask();
    this.maybeCheckUpdate(false);
    const self = this;
    // ★ PiP 保活恢复：管线一直在跑，无需重建相机——停小窗、恢复推理开关、
    //   surface 变了重绑、恢复识别结果分发即可
    if (this.cameraKeptAlive) {
      this.cameraKeptAlive = false;
      this.stopPipHudLoop();
      this.pipPaused = false;
      this.pipManager.stop();
      this.pipManager.setPlayPausePlaying(true);
      if (this.yoloEnabled) {
        try { entry.setYoloEnabled(true); } catch (_) {}
      }
      try {
        const previewId = this.xcController.getXComponentSurfaceId();
        if (previewId && previewId !== this.lastAttachedPreviewId) {
          entry.attachPreviewSurface(previewId);
          this.lastAttachedPreviewId = previewId;
        }
      } catch (_) {}
      return;
    }
    const tryStart = (retries: number): void => {
      if ((self.switching || self.releasingCamera) && retries > 0) {
        setTimeout(() => tryStart(retries - 1), 100);
        return;
      }
      if (self.switching || self.releasingCamera) {
        // ★ 重试耗尽仍卡在切换/释放锁（相机服务挂起、释放永不返回）：
        //   强制清锁继续恢复，否则永远黑屏。此时相机多半已死，重建是唯一出路
        self.appendUvcLog('resume: force clear stuck camera flags');
        self.switching = false;
        self.releasingCamera = false;
        self.loading = false;
      }
      const rawId = self.rawCtrl.getXComponentSurfaceId();
      const previewId = self.xcController.getXComponentSurfaceId();
      if (!rawId || !previewId) return;
      // ★ 恢复到退出前选中的摄像头：USB 优先重连（含重新授权），而不是默认后置
      self.startOrRestoreCamera(rawId, previewId);
    };
    tryStart(30);
  }

  // ★ 按退出前选中的摄像头恢复：USB → 重连；否则直接启动手机摄像头
  //   USB 在位（插着摄像头冷启动 / 后台挂起期间插入）→ 无视上次位置直接切 USB 画面，
  //   与前台热插入 notifyUsbAttached 同语义；复用 2.5s 去重令牌防止回前台补投的
  //   插播公共事件与本恢复路径双重连接（connectUsbDevice 不可重入）：
  //   令牌未过期 = notifyUsbAttached 刚发起连接 → 跳过 startCamera 由该流程独占，
  //   连接失败由其内部 restoreCamera 回退，不与手机相机互踩
  private startOrRestoreCamera(rawId: string, previewId: string): void {
    if (this.cameraPosition === 2) {
      this.resumeUsbCamera();
      return;
    }
    const cams = UsbDeviceScanner.scan();
    if (cams.length > 0) {
      if (Date.now() - this.lastUsbNotifyMs > 2500) {
        this.lastUsbNotifyMs = Date.now();
        this.appendUvcLog('restore: usb camera present, auto switch');
        this.connectUsbDevice(cams[0]);
      }
      return;
    }
    this.startCamera(rawId, previewId);
  }

  // ★ 恢复 USB 摄像头：设备还在 → 重连（未授权自动弹系统授权框）；
  //   相机服务仍注册 USB → 走服务切换；设备已拔 → 提示并回退后置
  private resumeUsbCamera(): void {
    const cams = UsbDeviceScanner.scan();
    if (cams.length > 0) {
      this.appendUvcLog('resume: reconnect usb camera');
      this.connectUsbDevice(cams[0]);
      return;
    }
    if (this.cameraService.getUsbState().getUsbCamera() !== null) {
      this.appendUvcLog('resume: usb camera via camera service');
      this.restoreCamera(2);
      return;
    }
    this.appendUvcLog('resume: usb camera gone, fallback to back camera');
    this.showToast(this.tr($r('app.string.i_usb_back_cam')));
    this.cameraPosition = 0;
    this.restoreCamera(0);
  }

  // ═══════════════ 字体与 YOLO 模型加载 ═══════════════
  // copyFontToSandbox：CJK 字体解包到沙箱供 native FreeType 水印绘制；
  // loadModel：释放旧 YOLO → ModelManager 解包 → initYolo → 同步阈值/类名
  private async copyFontToSandbox(ctx: common.UIAbilityContext): Promise<string> {
    const dest = `${ctx.filesDir}/NotoSerifCJKsc-VF.ttf`;
    try { if (fs.accessSync(dest)) return dest; } catch (_) {}
    const data = await ctx.resourceManager.getRawFileContent('NotoSerifCJKsc-VF.ttf');
    const file = fs.openSync(dest, fs.OpenMode.READ_WRITE | fs.OpenMode.CREATE | fs.OpenMode.TRUNC);
    fs.writeSync(file.fd, data.buffer);
    fs.closeSync(file);
    return dest;
  }

  private async loadModel(id: string): Promise<boolean> {
    try {
      entry.releaseYolo();
      const bundle = await this.models.prepare(id);
      if (!bundle) return false;
      const ok = entry.initYolo(bundle.paramPath, bundle.binPath, bundle.model.inputSize);
      if (!ok) return false;
      entry.setConfThresh(this.confThresh);
      this.yoloInited = true;
      this.modelLabels = bundle.labels;
      this.modelLabelsEn = bundle.labelsEn;
      this.vision.setConfig(bundle.labels, bundle.labelsEn, this.appLangEn,
        this.confThresh, this.yoloEnabled);
      // ★ 预览画框标签（native 绘制）随界面语言：英文界面画英文名
      try { entry.setClassNames(this.displayClassNames()); } catch (e) {}
      return true;
    } catch (e) { return false; }
  }

  private toggleYolo(): void {
    this.yoloEnabled = !this.yoloEnabled;
    this.vision.setYoloEnabled(this.yoloEnabled);
    entry.setYoloEnabled(this.yoloEnabled);
    if (!this.yoloEnabled) { this.detList = []; this.mergedList = []; }
    // ★ 照抄 Android toggleRecognize 文案
    this.showToast(this.tr(this.yoloEnabled ? $r('app.string.i_yolo_on') : $r('app.string.i_yolo_off')));
    this.persistSettings();
  }


  // ★ 能耗模式：节奏参数 + 推理线程数统一应用（启动恢复/预设/滑条共用）
  private applyPowerParams(): void {
    try {
      entry.setPipelineTiming(this.powerRenderMs, this.powerYoloMs,
        this.powerYoloIdleMs, this.powerSensorMs);
    } catch (_) {}
    try { entry.setYoloThreads(this.powerThreads); } catch (_) {}
    try { entry.setOcrTriggerInterval(this.powerOcrMs); } catch (_) {}
  }


  // ★ 能耗三档预设：固定参数表立即应用 + 立即保存
  private applyPowerPreset(mode: number): void {
    if (mode < 0 || mode >= POWER_PRESETS.length) return;
    const p = POWER_PRESETS[mode];
    this.powerMode = mode;
    this.powerRenderMs = p[0];
    this.powerYoloMs = p[1];
    this.powerYoloIdleMs = p[2];
    this.powerOcrMs = p[3];
    this.powerSensorMs = p[4];
    this.powerThreads = p[5];
    this.applyPowerParams();
    this.persistSettings();
    const presetNames: Resource[] = [$r('app.string.p_saver'), $r('app.string.p_standard'),
      $r('app.string.p_perf')];
    this.showToast(this.tr($r('app.string.p_switched_to'), this.tr(presetNames[mode])));
  }

  // ★ 能耗滑条微调：任一滑条拖动 → 自定义档，立即应用 + 立即保存
  private markPowerCustom(): void {
    if (this.powerMode !== 3) this.powerMode = 3;
  }

  // ★ 自定义档按钮：恢复上次手动微调的参数（powerCustom 数组）并应用
  private applyPowerCustom(): void {
    this.powerMode = 3;
    this.powerRenderMs = this.powerCustom[0];
    this.powerYoloMs = this.powerCustom[1];
    this.powerYoloIdleMs = this.powerCustom[2];
    this.powerOcrMs = this.powerCustom[3];
    this.powerSensorMs = this.powerCustom[4];
    this.powerThreads = this.powerCustom[5];
    this.applyPowerParams();
    this.persistSettings();
    this.showToast(this.tr($r('app.string.p_switched_to'), this.tr($r('app.string.p_custom'))));
  }


  private applyConfThresh(v: number): void {
    this.confThresh = v;
    try { entry.setConfThresh(v); } catch (_) {}
    this.vision.setConfig(this.modelLabels, this.modelLabelsEn, this.appLangEn, v, this.yoloEnabled);
    this.persistSettings();
  }

  // ★ 运动检测开关（由运动设置弹窗的 Toggle 调用）
  private toggleMotion(): void {
    this.motionEnabled = !this.motionEnabled;
    entry.setMotionEnabled(this.motionEnabled);
    if (!this.motionEnabled) { this.motionLevel = 0; }
    // ★ 照抄 Android toggleMotion 文案
    this.showToast(this.tr(this.motionEnabled ? $r('app.string.i_motion_on') : $r('app.string.i_motion_off')));
    this.persistSettings();
  }

  // ★ 水深检测开关（由水深设置弹窗的 Toggle 调用）
  private toggleDepth(): void {
    this.depthEnabled = !this.depthEnabled;
    entry.setDepthEnabled(this.depthEnabled);
    if (!this.depthEnabled) { this.depthCm = 0; }
    this.showToast(this.tr(this.depthEnabled ? $r('app.string.i_depth_on') : $r('app.string.i_depth_off')));
    this.persistSettings();
  }


  // ═══════════════ i18n 辅助：资源取串 / 语言切换 / 模型名裁剪 ═══════════════
  // ★ tr：Resource → 当前语言字符串（toast/拼接场景用；Text/Button 直接 $r 即可）；
  //   模板串带 %s/%d/%1$d 占位时按序传参
  private tr(res: Resource, ...args: Array<string | number>): string {
    const ctx = this.getUIContext().getHostContext();
    if (!ctx) return '';
    if (args.length === 0) return ctx.resourceManager.getStringSync(res.id);
    return ctx.resourceManager.getStringSync(res.id, ...args);
  }

  // ★ 语言切换胶囊：中 ⇄ 英即时切换（setAppPreferredLanguage 全界面立即生效）+ 持久化
  private toggleLang(): void {
    this.appLangEn = !this.appLangEn;
    this.appLangExplicit = this.appLangEn ? 'en' : 'zh';
    try { i18n.System.setAppPreferredLanguage(this.appLangEn ? 'en-Latn-US' : 'zh-Hans'); } catch (_) {}
    // ★ 类别名三处同步换语言：HUD 徽标（dname）/预览画框标签（native）/弹窗勾选列表
    this.vision.setLangEn(this.appLangEn);
    try { entry.setClassNames(this.displayClassNames()); } catch (e) {}
    this.persistSettings();
  }

  // ★ 类别名显示列表：英文界面且英文标签就绪（与中文表等长）时用英文，否则回退中文。
  //   必须 slice() 拷贝：@State 数组被 ArkUI 包装为状态观察代理（JSProxy），
  //   代理对象传入 native 后 napi_get_array_length 解析失败会静默返回，
  //   导致识别框标签拿不到类名（回退显示序号）；slice() 产物是真正的普通数组
  private displayClassNames(): string[] {
    if (this.appLangEn && this.modelLabels.length > 0 &&
      this.modelLabelsEn.length === this.modelLabels.length) {
      return this.modelLabelsEn.slice();
    }
    return this.modelLabels.slice();
  }

  // ★ 徽标模型名：去掉分辨率后缀（yolo26m_640 → yolo26m）
  private realModelName(): string {
    return this.modelId.replace(/_\d+$/, '');
  }

  // ★ 摄像头名称（界面语言版）：界面提示用本方法
  private camLabelLocal(): string {
    if (this.cameraPosition === 2) return this.tr($r('app.string.cam_usb_short'));
    return this.cameraPosition === 1
      ? this.tr($r('app.string.cam_front_full')) : this.tr($r('app.string.cam_back_full'));
  }




  // ★ 识别框/标签画面显示开关：关闭后画面不画框/文字（识别、朗读、自动录像不受影响）
  private toggleDrawBoxes(): void {
    this.drawBoxesOn = !this.drawBoxesOn;
    try { entry.setDrawBoxesEnabled(this.drawBoxesOn); } catch (_) {}
    this.showToast(this.tr(this.drawBoxesOn ? $r('app.string.i_boxes_show') : $r('app.string.i_boxes_hide')));
    this.persistSettings();
  }

  // ═══════════════ 画质增强（USB 与手机前后置通用）═══════════════
  // 非AI：亮度/锐度/对比度/饱和度四滑条（native OpenCV 实时处理）
  // AI：QuickSRNet x4 超分 + 降噪/去浊/色彩还原三强度（native 异步合成层）
  // ★ 画质增强统一应用入口：模式/亮度/锐度/对比度/饱和度/AI 四模块强度 → native
  private applyUsbEnhanceSettings(): void {
    try {
      entry.setUsbEnhance(this.usbEnhanceMode, this.usbBrightness, this.usbSharpness,
        this.usbContrast, this.usbSaturation, this.usbSrStrength,
        this.aiDenoise, this.aiClarity, this.aiColorRestore);
    } catch (_) {}
  }

  // ★ 非AI增强恢复默认值（水下场景优化：亮度+15 提亮暗水、锐度 60 清晰优先、
  //   对比度+20 对抗浑浊、饱和度+10 适度还原色彩不艳俗）
  private onUsbResetDefaults(): void {
    this.usbBrightness = 15;
    this.usbSharpness = 60;
    this.usbContrast = 20;
    this.usbSaturation = 10;
    this.applyUsbEnhanceSettings();
    this.persistSettings();
    this.showToast(this.tr($r('app.string.i_uw_reset')));
  }

  // ★ SR 模型会话已加载标志：srInit 非幂等（重复调用重建 onnxruntime 会话），
  //   加载成功后置 true，USB 增强（mode 2）与相册 AI 修复共用同一会话不再重载
  private srModelReady: boolean = false;


  // ★ AI 超分模型确保加载：rawfile 提取到沙箱 + native 加载（QuickSRNetMedium x4）
  private async ensureSrModel(): Promise<boolean> {
    if (this.srModelReady) return true;
    try {
      const ctx = this.getUIContext().getHostContext() as common.UIAbilityContext;
      const name = 'quicksrnetmedium.onnx';
      const dest = `${ctx.filesDir}/${name}`;
      if (!fs.accessSync(dest)) {
        const data = await ctx.resourceManager.getRawFileContent(`models/${name}`);
        const file = fs.openSync(dest, fs.OpenMode.READ_WRITE | fs.OpenMode.CREATE | fs.OpenMode.TRUNC);
        fs.writeSync(file.fd, data.buffer);
        fs.closeSync(file);
      }
      const ok = entry.initSr(dest, this.powerThreads);
      this.srModelReady = ok;
      return ok;
    } catch (e) {
      return false;
    }
  }

  // ★ AI 超分模型加载入口（USB 画质增强 mode 2 专用）：内部复用 ensureSrModel
  private async initSrModel(mode: number): Promise<boolean> {
    if (mode !== 2) {
      return false;
    }
    return this.ensureSrModel();
  }

  // ★ USB 画质增强模式切换（0关/1非AI/2 AI超分）：AI 模式先加载模型，失败降级非AI增强
  private async onUsbModeChange(mode: number): Promise<void> {
    if (mode === this.usbEnhanceMode) return;
    if (mode === 2) {
      const ok = await this.initSrModel(mode);
      if (!ok) {
        this.showToast(this.tr($r('app.string.i_sr_fail')));
        mode = 1;
      }
    }
    this.usbEnhanceMode = mode;
    this.applyUsbEnhanceSettings();
    this.persistSettings();
  }

  // ★ USB 亮度（-50~+50，正值调亮）：native 立即生效 + 保存
  private onUsbBrightnessChange(v: number): void {
    this.usbBrightness = Math.round(v);
    this.applyUsbEnhanceSettings();
    this.persistSettings();
  }

  // ★ USB 锐度（0~100，unsharp mask）：native 立即生效 + 保存
  private onUsbSharpnessChange(v: number): void {
    this.usbSharpness = Math.round(v);
    this.applyUsbEnhanceSettings();
    this.persistSettings();
  }

  // ★ USB 超分融合强度（0~100，100=全超分）：native 立即生效 + 保存
  private onUsbSrStrengthChange(v: number): void {
    this.usbSrStrength = Math.round(v);
    this.applyUsbEnhanceSettings();
    this.persistSettings();
  }

  // ★ USB 对比度（-50~+50）：native 立即生效 + 保存
  private onUsbContrastChange(v: number): void {
    this.usbContrast = Math.round(v);
    this.applyUsbEnhanceSettings();
    this.persistSettings();
  }

  // ★ USB 饱和度（-50~+50）：native 立即生效 + 保存
  private onUsbSaturationChange(v: number): void {
    this.usbSaturation = Math.round(v);
    this.applyUsbEnhanceSettings();
    this.persistSettings();
  }

  // ★ AI 降噪强度（0~100，SR 引导联合双边滤波层）：native 立即生效 + 保存
  private onAiDenoiseChange(v: number): void {
    this.aiDenoise = Math.round(v);
    this.applyUsbEnhanceSettings();
    this.persistSettings();
  }

  // ★ AI 水下去浊强度（0~100，暗通道先验去雾层）：native 立即生效 + 保存
  private onAiClarityChange(v: number): void {
    this.aiClarity = Math.round(v);
    this.applyUsbEnhanceSettings();
    this.persistSettings();
  }

  // ★ AI 色彩还原强度（0~100，灰世界白平衡层）：native 立即生效 + 保存
  private onAiColorRestoreChange(v: number): void {
    this.aiColorRestore = Math.round(v);
    this.applyUsbEnhanceSettings();
    this.persistSettings();
  }


  // ★ 电池电量刷新（置信度旁显示）：batterySOC 静态快照需轮询读新值
  private refreshBattery(): void {
    try {
      const soc = batteryInfo.batterySOC;
      if (soc >= 0 && soc <= 100) this.batterySoc = soc;
      // chargingStatus：1=充电中 3=已充满（仍插电）均显示 ⚡
      const st = batteryInfo.chargingStatus;
      this.batteryCharging = st === 1 || st === 3;
    } catch (_) {}
  }

  private startBatteryPoll(): void {
    this.refreshBattery();
    if (this.batteryTimer >= 0) clearInterval(this.batteryTimer);
    this.batteryTimer = setInterval((): void => { this.refreshBattery(); }, 60000);
  }

  // ★ 触发音效开关（识别设置弹窗）
  private toggleRecordSound(): void {
    this.recordSoundOn = !this.recordSoundOn;
    this.alertService.enabled = this.recordSoundOn;
    this.showToast(this.tr(this.recordSoundOn ? $r('app.string.i_sound_on') : $r('app.string.i_sound_off')));
    this.persistSettings();
  }

  // ★ 试听当前触发音效（自定义 MP3 或默认提示音）：静音模式明确提示
  //   试听同样按录像时长截断：短于录像全播，长于录像只播高潮段，避免音乐一直播
  private previewRecordSound(): void {
    if (AlertService.isRingerSilent()) {
      this.showToast(this.tr($r('app.string.i_muted')));
      return;
    }
    const ctx = this.getUIContext().getHostContext() as common.UIAbilityContext;
    this.alertService.play(ctx, undefined, this.recordDurationMs);
  }

  // ★ 选择自定义 MP3：文件选择器挑 .mp3 → 拷入沙箱 → 立即试听
  //   未选自定义时点"选择 MP3"也可直接试听默认提示音
  private async pickRecordSound(): Promise<void> {
    const ctx = this.getUIContext().getHostContext() as common.UIAbilityContext;
    try {
      const pickerObj = new picker.DocumentViewPicker();
      const opts = new picker.DocumentSelectOptions();
      opts.fileSuffixFilters = ['.mp3'];
      opts.maxSelectNumber = 1;
      const uris: Array<string> = await pickerObj.select(opts);
      if (uris.length === 0) return;
      const dest = `${ctx.filesDir}/record_sound.mp3`;
      const src = fs.openSync(uris[0], fs.OpenMode.READ_ONLY);
      const dst = fs.openSync(dest, fs.OpenMode.READ_WRITE | fs.OpenMode.CREATE | fs.OpenMode.TRUNC);
      fs.copyFileSync(src.fd, dst.fd);
      fs.closeSync(src);
      fs.closeSync(dst);
      // ★ 文件名展示（URI 末段）
      let name = this.tr($r('app.string.i_custom_sound'));
      const seg = uris[0].split('/');
      if (seg.length > 0 && seg[seg.length - 1].length > 0) name = decodeURIComponent(seg[seg.length - 1]);
      this.recordSoundPath = dest;
      this.recordSoundName = name;
      this.alertService.customPath = dest;
      this.persistSettings();
      this.showToast(this.tr($r('app.string.i_sel_fmt'), name));
      // ★ 选完立即试听：同样按录像时长截断（短于录像全播，长于录像只播高潮段）
      this.alertService.play(ctx, undefined, this.recordDurationMs);
    } catch (e) {
      const err = e as BusinessError;
      if (err.code !== 13900042) {
        // 13900042 = 用户取消选择，不算错误
        this.showToast(this.tr($r('app.string.i_pick_sound_fail')));
        console.error(`[recordSound] pick failed: ${err.code} ${err.message}`);
      }
    }
  }

  // ★ 恢复默认触发音效（清除自定义 MP3）
  private resetRecordSound(): void {
    this.recordSoundPath = '';
    this.recordSoundName = '';
    this.alertService.customPath = '';
    this.persistSettings();
    this.showToast(this.tr($r('app.string.i_sound_reset')));
  }

  // ★ 水深模型参数：水的浑浊度（0清澈/1微浑/2浑浊）
  private onDepthTurbidityChange(idx: number): void {
    this.depthTurbidity = idx;
    try { entry.setDepthParams(this.depthWeightG, this.depthTurbidity); } catch (_) {}
    this.persistSettings();
  }

  // ★ 水深模型参数：摄像头重量(g)
  private onDepthWeightChange(g: number): void {
    this.depthWeightG = g;
    try { entry.setDepthParams(this.depthWeightG, this.depthTurbidity); } catch (_) {}
    this.persistSettings();
  }

  // ★ 录像时长（5~30 秒滑动选择，自动录像按此时长录制）
  private onRecordDurationChange(sec: number): void {
    this.recordDurationSec = sec;
    this.recordDurationMs = sec * 1000;
    this.persistSettings();
  }

  // ★ 随时保存：未录像=开始录像；录像中=不等时长、立即停止并保存
  private onRecordSaveNow(): void {
    this.recordSheetVisible = false;
    this.toggleRecord();
  }

  private toggleAlertLabel(idx: number): void {
    const i = this.alertLabels.indexOf(idx);
    if (i >= 0) {
      const next: number[] = [];
      for (let k = 0; k < this.alertLabels.length; k++) {
        if (this.alertLabels[k] !== idx) next.push(this.alertLabels[k]);
      }
      this.alertLabels = next;
    } else {
      const next = this.alertLabels.slice();
      next.push(idx);
      this.alertLabels = next;
    }
    this.persistSettings();
    // ★ 自动录像触发类别按当前模型分别保存：切换模型回来还能找回
    SettingsStore.setModelAlerts(this.modelId, this.alertLabels);
  }

  private async selectModel(id: string): Promise<void> {
    if (id === this.modelId) return;
    this.loading = true;
    const prevModelId = this.modelId;
    const prevLabels = this.alertLabels;
    const ok = await this.loadModel(id);
    if (ok) {
      this.modelId = id;
      // ★ 自动录像触发类别按模型分别保存/加载：旧模型存档，新模型读档，切换不清空
      await SettingsStore.setModelAlerts(prevModelId, prevLabels);
      const saved = await SettingsStore.getModelAlerts(id);
      this.alertLabels = saved !== null ? saved : [];
      this.persistSettings();
      this.showToast(this.tr($r('app.string.i_model_switched')));
    } else {
      this.showToast(this.tr($r('app.string.i_model_fail_short')));
    }
    this.loading = false;
  }

  private checkAutoRecord(list: Det[]): void {
    if (!this.autoRecordOn) return;
    if (this.isRecording || this.autoRecording || this.autoRecordCooldown) return;
    if (this.switching || this.loading || this.releasingCamera || this.pageHidden) return;
    // ---- 照抄 Android applyDetections：YOLO 命中勾选类别触发 ----
    if (this.yoloEnabled && this.alertLabels.length > 0) {
      // ★ hits=中文类名；hitsLocal=界面语言类名（toast reason 显示）
      const hits: string[] = [];
      const hitsLocal: string[] = [];
      const counts: Record<string, number> = {};
      for (let i = 0; i < list.length; i++) {
        const label = list[i].label;
        if (this.alertLabels.indexOf(label) >= 0) {
          const name = list[i].name;
          if (hits.indexOf(name) < 0) hits.push(name);
          if (hitsLocal.indexOf(list[i].dname) < 0) hitsLocal.push(list[i].dname);
          counts[name] = (counts[name] ?? 0) + 1;
        }
      }
      if (hits.length > 0) {
        // ★ 触发摘要：发现+类名+量词+数量（"发现草鱼3条、人1个"）
        let announce = '发现';
        for (let i = 0; i < hits.length; i++) {
          announce += `${hits[i]}${counts[hits[i]]}${measureFor(hits[i])}`;
          if (i < hits.length - 1) announce += '、';
        }
        // ★ toast reason 走界面语言（i_hits_fmt：识别到 %s / Detected %s）
        this.startAutoRecord(this.tr($r('app.string.i_hits_fmt'), hitsLocal.join(',')), announce);
        return;
      }
    }
    // ---- 照抄 Android applyDetections：运动检测触发（阈值=灵敏度设置，默认 20%）----
    if (this.motionEnabled && this.motionLevel >= this.motionSens) {
      const pct = Math.round(this.motionLevel * 100);
      const sec = Math.round(this.recordDurationMs / 1000);
      // ★ reason=界面语言（toast）；announce=中文触发摘要
      this.startAutoRecord(this.tr($r('app.string.i_motion_fmt'), `${pct}%`),
        `运动检测${pct}%，开始自动录像${sec}秒`);
    }
  }

  private toggleAutoRecord(): void {
    this.autoRecordOn = !this.autoRecordOn;
    this.persistSettings();
    // ★ 照抄 Android toggleAutoRecord 文案
    this.showToast(this.tr(this.autoRecordOn ? $r('app.string.i_autorec_on') : $r('app.string.i_autorec_off')));
  }

  private beginAutoRecordCooldown(): void {
    this.autoRecordCooldown = true;
    setTimeout(() => { this.autoRecordCooldown = false; }, 15000);
  }

  // ═══════════════ 录像（手动/自动/随时保存）═══════════════
  // 手动：底部录像按钮 toggleRecord；自动：checkAutoRecord 由 YOLO 命中/运动触发；
  // 架构：AVRecorder.getInputSurface 交给 native 直供 NV12 帧——预览/识别全程不中断
  // ★ 录像不中断（对齐 Android 录像架构）：AVRecorder getInputSurface 交给
  //   native 直供 NV12 帧，相机/预览/识别/运动/水深全程不重配不中断
  private async beginRecording(durationMs: number): Promise<boolean> {
    if (this.isRecording) return false;
    if (!this.previewReady || this.switching || this.loading || this.pageHidden) {
      this.showToast(this.tr($r('app.string.i_cam_not_ready_fmt'), this.camLabelLocal()));
      return false;
    }
    // 编码尺寸跟随当前画面（手机竖屏 480x640 / USB 640x480）
    let vw = 640;
    let vh = 480;
    try {
      const sz = entry.getFrameSize();
      if (sz && sz.length >= 2 && sz[0] > 0 && sz[1] > 0) {
        vw = sz[0];
        vh = sz[1];
      }
    } catch (_) {}
    const ctx = this.getUIContext().getHostContext() as common.UIAbilityContext;
    const withAudio = this.cameraService.getUsbState().isMicGranted();
    const videoSurface = await this.media.recorder.prepare(ctx, durationMs, withAudio, vw, vh);
    if (!videoSurface) {
      this.showToast(this.tr($r('app.string.i_rec_fail')));
      return false;
    }
    try { entry.attachRecordSurface(videoSurface, vw, vh); } catch (_) {}
    const ok = await this.media.recorder.start();
    if (!ok) {
      try { entry.detachRecordSurface(); } catch (_) {}
      this.showToast(this.tr($r('app.string.i_rec_fail')));
      return false;
    }
    this.isRecording = true;
    this.startRecordTimer();
    return true;
  }

  private async endRecording(): Promise<void> {
    if (!this.isRecording) return;
    this.isRecording = false;
    this.stopRecordTimer();
    try { entry.detachRecordSurface(); } catch (_) {}
    // ★ 编码器排空/封装实测 ~2s：先给"正在保存"反馈，别让用户干等
    this.showToast(this.tr($r('app.string.i_rec_saving')));
    const ctx = this.getUIContext().getHostContext() as common.UIAbilityContext;
    const path = await this.media.recorder.stop();
    if (path) {
      const r = await this.media.saveToGallery(ctx, path, true);
      if (r.success) {
        this.showToast(this.tr($r('app.string.i_rec_saved')));
        // ★ 录像入册后抽帧刷新相册缩略图（与截图行为一致：缩略图=最近一次拍摄画面）
        await this.updateThumbFromVideo(path);
      }
    }
  }

  private async startAutoRecord(reason: string, announce: string): Promise<void> {
    if (this.isRecording || this.autoRecording || this.autoRecordCooldown) return;
    this.autoRecording = true;
    this.beginAutoRecordCooldown();
    // ★ 诊断日志：自动录像触发时的水深/运动上下文，hilog 里可对照 [depth] 状态行
    console.info(`[autoRecord] ${reason} | motion=${(this.motionLevel * 100).toFixed(0)}% sens=${(this.motionSens * 100).toFixed(0)}% depth=${this.depthEnabled ? `${this.depthCm.toFixed(0)}cm` : 'off'}`);
    // ★ 照抄 Android showTip("$reason，开始自动录像 ${sec}s")
    const sec = Math.round(this.recordDurationMs / 1000);
    try { promptAction.showToast({ message: this.tr($r('app.string.i_autorec_start_fmt'), reason, sec), duration: 3000 }); } catch (_) {}
    // ★ 先播 MP3 告警音（MP3 未配置/静音模式时回调立即触发）
    //   MP3 时长上限=录像时长：比录像短全播，比录像长只播高潮段（35% 处起）
    try {
      const actx = this.getUIContext().getHostContext() as common.UIAbilityContext;
      this.alertService.play(actx, (): void => {
      }, this.recordDurationMs);
    } catch (_) {}
    // ★ 照抄 Android autoRecord：到时自动停录；先立即停表（编码器 flush ~2s 不计入显示时长），
    //   native 摘掉录像直供 surface 后再停编码器
    this.media.recorder.onBeforeAutoStop = (): void => {
      this.isRecording = false;
      this.stopRecordTimer();
      try { entry.detachRecordSurface(); } catch (_) {}
      // ★ 编码器排空/封装 ~2s：先给"正在保存"反馈
      this.showToast(this.tr($r('app.string.i_rec_saving')));
    };
    this.media.recorder.onAutoStop = (): void => {
      this.finishAutoRecord();
    };
    const ok = await this.beginRecording(this.recordDurationMs);
    if (!ok) this.autoRecording = false;
  }

  private async finishAutoRecord(): Promise<void> {
    this.isRecording = false;
    this.autoRecording = false;
    this.stopRecordTimer();
    const path = this.media.getRecorderPath();
    if (path) {
      const ctx = this.getUIContext().getHostContext() as common.UIAbilityContext;
      const r = await this.media.saveToGallery(ctx, path, true);
      // ★ 照抄 Android onComplete：提示「自动录像完成」并抽帧刷新相册缩略图
      if (r.success) {
        this.showToast(this.tr($r('app.string.i_autorec_done')));
        await this.updateThumbFromVideo(path);
      } else if (r.reason !== 'canceled') {
        // ★ 保存失败不再静默：明确告知用户，避免"录像去哪了"的困惑
        this.showToast(this.tr($r('app.string.i_rec_fail_fmt'), r.reason));
      }
    }
  }

  private showToast(msg: string): void {
    try { promptAction.showToast({ message: msg, duration: 1800 }); } catch (_) {}
  }

  // 相册按钮缩略图：READ_IMAGEVIDEO 为受限开放权限（三方应用不可申请），
  // 直查媒体库必然被拒；直接使用本应用最近一次截图的本地缓存缩略图
  private async refreshAlbumThumb(): Promise<void> {
    await this.loadCachedAlbumThumb();
  }

  private async loadCachedAlbumThumb(): Promise<void> {
    try {
      const ctx = this.getUIContext().getHostContext() as common.UIAbilityContext;
      const path = `${ctx.filesDir}/album_thumb.jpg`;
      if (!fs.accessSync(path)) return;
      const file = fs.openSync(path, fs.OpenMode.READ_ONLY);
      const source = image.createImageSource(file.fd);
      const pm = await source.createPixelMap({ desiredSize: { width: 96, height: 96 } });
      await source.release();
      fs.closeSync(file);
      this.albumThumb = pm;
    } catch (e) {
      console.warn('[album] load cached thumb failed');
    }
  }

  // ★ 相册按钮：打开系统图库选片器（PhotoViewPicker 免 READ_IMAGEVIDEO 受限权限，
  //   v2.3 同款交互）。三方应用无法直查媒体库"最新照片/视频"，按钮缩略图走本应用
  //   拍摄缓存：截图后写入 album_thumb.jpg（见 onShot），录像后由下方抽帧覆盖
  private async openAlbumPicker(): Promise<void> {
    try {
      const photoPicker = new photoAccessHelper.PhotoViewPicker();
      const selectOpt = new photoAccessHelper.PhotoSelectOptions();
      selectOpt.MIMEType = photoAccessHelper.PhotoViewMIMETypes.IMAGE_TYPE;
      selectOpt.maxSelectNumber = 1;
      await photoPicker.select(selectOpt);
    } catch (e) {
      this.showToast(this.tr($r('app.string.i_picker_fail')));
    }
  }

  // ★ 录像入册后抽帧刷新相册缩略图：AVImageGenerator 取视频首帧（关键帧，原始分辨率
  //   避免宽高比失真），编码覆盖 album_thumb.jpg——缩略图始终是最近一次拍摄的画面
  //   （与截图行为一致，saveToGallery 为 copyFile，源视频在抽帧时仍存在）
  private async updateThumbFromVideo(videoPath: string): Promise<void> {
    let videoFile: fs.File | null = null;
    let gen: media.AVImageGenerator | null = null;
    let frame: image.PixelMap | null = null;
    try {
      if (!fs.accessSync(videoPath)) return;
      const stat = fs.statSync(videoPath);
      videoFile = fs.openSync(videoPath, fs.OpenMode.READ_ONLY);
      gen = await media.createAVImageGenerator();
      const fdSrc: media.AVFileDescriptor = { fd: videoFile.fd, offset: 0, length: stat.size };
      gen.fdSrc = fdSrc;
      const fullSize: media.PixelMapParams = {};
      frame = await gen.fetchFrameByTime(0, media.AVImageQueryOptions.AV_IMAGE_QUERY_NEXT_SYNC, fullSize);
      const ctx = this.getUIContext().getHostContext() as common.UIAbilityContext;
      const thumb = fs.openSync(`${ctx.filesDir}/album_thumb.jpg`,
        fs.OpenMode.READ_WRITE | fs.OpenMode.CREATE | fs.OpenMode.TRUNC);
      try {
        const packer = image.createImagePacker();
        await packer.packToFile(frame, thumb.fd, { format: 'image/jpeg', quality: 85 });
        await packer.release();
      } finally {
        fs.closeSync(thumb);
      }
      await this.refreshAlbumThumb();
    } catch (e) {
      console.warn('[album] video frame thumb failed');
    } finally {
      if (frame !== null) { try { await frame.release(); } catch (_) {} }
      if (gen !== null) { try { await gen.release(); } catch (_) {} }
      if (videoFile !== null) { try { fs.closeSync(videoFile); } catch (_) {} }
    }
  }


  private pad2(n: number): string { return n < 10 ? `0${n}` : `${n}`; }

  // ★ 水深历史：读数变化 ≥5cm 或距上次记录 ≥30s 记一条（时间 HH:mm:ss），最多保留 3 条
  private pushDepthRecord(cm: number): void {
    if (!(cm > 0)) return;
    const now = Date.now();
    const changed = this.lastDepthRecCm < 0 || Math.abs(cm - this.lastDepthRecCm) >= 5;
    if (!changed && now - this.lastDepthRecMs < 30000) return;
    this.lastDepthRecMs = now;
    this.lastDepthRecCm = cm;
    const d = new Date(now);
    const rec: DepthRecord = {
      cm: cm,
      time: `${this.pad2(d.getHours())}:${this.pad2(d.getMinutes())}:${this.pad2(d.getSeconds())}`
    };
    this.depthHistory = [rec].concat(this.depthHistory).slice(0, 3);
  }



  private pollPreviewReady(): void {
    const check = (): void => {
      // ★ 退后台即断开 150ms 重试链：后台空转轮询推高 CPU 峰值；
      //   回前台恢复相机（startOrRestoreCamera → startCamera）会重新发起本轮询
      if (this.pageHidden) return;
      try {
        const s = entry.getFrameSize();
        if (s && s.length >= 2 && s[0] > 0 && s[1] > 0) {
          this.previewReady = true;
          // ★ 按实际帧宽高比适配预览区（USB 16:9 竖屏显示为横条不变形；手机摄像头按旋转后比例）
          this.fitPreviewToAspect(s[0] / s[1]);
          return;
        }
      } catch (_) {}
      setTimeout(check, 150);
    };
    setTimeout(check, 150);
  }

  // ★ 预览区适配内容宽高比：等比缩放居中，超出屏幕按高度收敛，杜绝拉伸变形
  //   折叠屏展开/折叠、旋转时由 display 'change' 监听按最近一次内容比例重算
  private previewAspect: number = 3 / 4;
  private displayChangeListener: ((displayId: number) => void) | null = null;
  // ★ 折叠开合监听（内外屏切换时 display 'change' 不可靠）
  private foldStatusListener: ((fs: display.FoldStatus) => void) | null = null;
  // ★ 当前已绑定的预览 surfaceId（折叠/展开后变化即需重建链路）
  private lastAttachedPreviewId: string = '';
  // ★ 折叠恢复去重时间戳（半折叠态连续触发防抖）
  private lastFoldRecoverMs: number = 0;

  // ★ 变焦上限：手机按 getZoomRatioRange 支持范围，USB 摄像头无参数默认最大 4 倍；
  //   超限时收敛当前倍率，避免滑条与实际能力不符
  private updateZoomMax(): void {
    if (this.cameraPosition === 2) {
      this.zoomMax = 4.0;
      this.hwZoomSupported = false;
    } else {
      let max = 4.0;
      let hw = false;
      try {
        const r = this.cameraService.getZoomRange();
        // ★ 硬件变焦范围必须 >1：前摄多为 [1,1]，setZoomRatio 无效果 → 走管线数字变焦
        if (r && r[1] > r[0] && r[1] > 1.001) { max = r[1]; hw = true; }
      } catch (_) {}
      this.zoomMax = max;
      this.hwZoomSupported = hw;
    }
    if (this.zoomRatio > this.zoomMax) {
      this.zoomRatio = this.zoomMax;
      this.applyZoomToCamera();
    }
  }

  // ★ 变焦路由：硬件变焦走 setZoomRatio；前摄/USB 等无硬件变焦走管线数字变焦（中心裁剪）
  private applyZoomToCamera(): void {
    try {
      if (this.hwZoomSupported) {
        // ★ 硬件变焦生效时必须把管线数字变焦复位 1x：
        //   前摄残留的 zoomScale_ 会与后摄硬件变焦叠加成双重放大
        entry.setUvcZoom(1.0);
        this.cameraService.setZoomRatio(this.zoomRatio);
      } else {
        entry.setUvcZoom(this.zoomRatio);
      }
    } catch (_) {}
  }

  private fitPreviewToAspect(aspect: number): void {
    if (!(aspect > 0.05 && aspect < 20)) return;
    this.previewAspect = aspect;
    try {
      const d = display.getDefaultDisplaySync();
      const vpw = d.width / d.densityPixels;
      const vph = d.height / d.densityPixels;
      // ★ 宽度优先撑满：预览始终占满屏幕宽度，纵向等比居中；
      //   任何内容比例（4:3/16:9/3:4）都不超出屏幕宽度，杜绝左右裁切（画面不全）。
      //   旧版"极宽内容 50% 屏高兜底"会把宽度撑出屏幕导致左右各裁一刀，已移除
      const w = vpw;
      const h = w / aspect;
      this.previewW = Math.round(w * 10) / 10;
      this.previewH = Math.round(h * 10) / 10;
      // ★ 位置水印可见性：预览在屏幕上垂直居中，底部可能被 BottomPanel 顶边遮挡。
      //   算出预览可见高度占帧高比例，传给 native 把水印条画在面板顶边之上；
      //   完全可见时 ratio=1（水印在帧最底部，照片/录像原样保留）
      const previewTop = (vph - this.previewH) / 2;
      const panelTop = vph - PANEL_OCCUPIED_VP;
      let visibleH = this.previewH;
      if (previewTop + this.previewH > panelTop) {
        visibleH = Math.max(this.previewH * 0.4, panelTop - previewTop);
      }
      let ratio = visibleH / this.previewH;
      if (ratio < 0.4) ratio = 0.4;
      if (ratio > 1) ratio = 1;
      try { entry.setLocationBottomRatio(ratio); } catch (_) {}
      // ★ 预览比例变化同步小窗内容比例（画中画窗口不变形）
      try { this.pipManager.updateContentSize(Math.round(this.previewW), Math.round(this.previewH)); } catch (_) {}
    } catch (_) {
      this.previewW = 0;
      this.previewH = 0;
    }
  }

  // ★ 重建预览链路统一入口：USB 走 UVC 重连，手机摄像头走 restoreCamera
  private restartPreviewChain(): void {
    if (this.cameraPosition === 2) {
      this.resumeUsbCamera();
      return;
    }
    this.restoreCamera(this.cameraPosition);
  }

  // ★ 折叠开合后预览恢复：XComponent surface 可能随内外屏切换重建（surfaceId 变化），
  //   相机输出与 native 管线仍绑旧 surface → 画面卡死在最后一帧；
  //   3 秒去重防止半折叠态连续触发多次重建
  private recoverPreviewAfterFold(): void {
    if (!this.started || this.switching || this.loading) return;
    const now = Date.now();
    if (now - this.lastFoldRecoverMs < 3000) return;
    this.lastFoldRecoverMs = now;
    this.restartPreviewChain();
  }

  // ★ display 变化（旋转等）：仅 surfaceId 真的变化才重建，避免多余相机重启
  private recoverPreviewOnSurfaceChanged(): void {
    if (!this.started || this.switching || this.loading) return;
    try {
      const previewId = this.xcController.getXComponentSurfaceId();
      if (this.lastAttachedPreviewId !== '' && previewId !== ''
        && previewId !== this.lastAttachedPreviewId) {
        this.lastFoldRecoverMs = Date.now();
        this.restartPreviewChain();
      }
    } catch (_) {}
  }

  // ★ 根据实际选中的相机设备设置渲染旋转与镜像：
  //   旋转 = CameraDevice.cameraOrientation（后摄通常 90、前摄通常 270，
  //          此前写死 90 导致前置摄像头画面 180° 反转）
  //   镜像 = 前置摄像头水平镜像（对齐 Android 前摄自拍镜像预览行为）
  private applyCameraRenderMode(): void {
    let orient = SENSOR_ROTATION;
    try { orient = this.cameraService.getActiveOrientation(); } catch (_) {}
    if (orient !== 0 && orient !== 90 && orient !== 180 && orient !== 270) orient = SENSOR_ROTATION;
    try { entry.setRotation(orient); } catch (_) {}
    let mirror = false;
    try { mirror = this.cameraService.isFrontCamera(); } catch (_) {}
    try { entry.setMirror(mirror); } catch (_) {}
  }

  // ★ 摄像头名称统一出口：所有提示/日志必须明确是哪个摄像头
  private camLabel(): string {
    if (this.cameraPosition === 2) return 'USB 摄像头';
    return this.cameraPosition === 1 ? '手机前置摄像头' : '手机后置摄像头';
  }

  // ★ USB 摄像头型号：USB 层枚举的产品名（如 "USB 2.0 Camera"），无则回退通用名
  private usbProductName(): string {
    try {
      const cams = UsbDeviceScanner.scan();
      if (cams.length > 0 && cams[0].productName.length > 0) return cams[0].productName;
    } catch (_) {}
    return 'USB 摄像头';
  }

  // ★ native 管线处理尺寸对齐实际选中的预览档位：createYuvReceiver 的 640x480
  //   只是占位（档位在 camera init 内部才确定）；不对齐则按 640x480 处理
  //   1440x1440/1920x1080 帧，UV 平面偏移错位 → 颜色错乱、录像内容错乱
  private syncPipelineFrameSize(): void {
    try {
      const sz = this.cameraService.getActivePreviewSize();
      if (sz && sz.length >= 2 && sz[0] > 0 && sz[1] > 0) {
        entry.updateFrameSize(sz[0], sz[1]);
        // ★ 变焦气泡旁展示：摄像头型号 + 实际预览分辨率
        const label = this.cameraPosition === 2 ? this.usbProductName() : this.cameraService.getActiveLabel();
        this.cameraInfo = `${label} ${sz[0]}×${sz[1]}`;
      }
    } catch (_) {}
  }

  // ★ 双指捏合缩放：硬件变焦支持的走 setZoomRatio（后摄），
  //   前摄/USB 走管线数字变焦（中心裁剪），范围 [1, zoomMax]
  private applyPinchZoom(v: number): void {
    const clamped = Math.min(Math.max(v, 1.0), this.zoomMax);
    if (Math.abs(clamped - this.zoomRatio) < 0.001) return;
    this.zoomRatio = clamped;
    try {
      if (this.hwZoomSupported) this.cameraService.setZoomRatio(clamped);
      else entry.setUvcZoom(clamped);
    } catch (_) {
      // ★ 性能：捏合手势高频路径，异常静默（与原行为一致：不中断、不弹提示），仅去掉高频日志
    }
  }

  // ★ 释放相机带 3s 超时兜底：相机服务偶发卡死时 release 永不返回，
  //   会把 switching/releasingCamera 锁死 → 镜头切换/恢复永远黑屏；
  //   超时后放弃等待继续走后续重建流程（相机管理器重初始化是唯一出路）
  private async releaseCameraSafe(): Promise<void> {
    try {
      await Promise.race([
        this.cameraService.release(),
        new Promise<void>((_, reject) => setTimeout(() => reject(new Error('release timeout')), 3000))
      ]);
    } catch (_) {}
  }

  // ═══════════════ 手机摄像头生命周期（启动/切换/恢复/释放）═══════════════
  // startCamera：首次启动；selectCamera：用户切换（含 USB 列表/授权流）；
  // restoreCamera：异常后无条件重建；releaseCameraSafe：3s 超时兜底释放
  // ───────── 相机权限（v3.0.1，AGC 审核指南 7.17）─────────
  // 相机权限缓存（1s TTL）：并发启动路径（onLoad + continueAfterConsent）
  // 复用同一次静默查询结果，防止检查窗口内双重进入
  private camPermCacheOk: boolean | null = null;
  private camPermCacheMs: number = 0;

  // ★ 静默检查相机权限：绝不弹系统授权框（自动路径专用）
  private async ensureCameraPermSilent(): Promise<boolean> {
    const now = Date.now();
    if (this.camPermCacheOk !== null && now - this.camPermCacheMs < 1000) {
      return this.camPermCacheOk;
    }
    let ok = false;
    try {
      ok = await PermissionUtil.checkGranted('ohos.permission.CAMERA');
    } catch (_) {
      ok = false;
    }
    this.camPermCacheOk = ok;
    this.camPermCacheMs = now;
    return ok;
  }

  // ★ 相机权限引导门：未授权时不弹框，显示引导卡片等用户主动点击"开启摄像头"
  private showCamPermGate(): void {
    this.camPermGateVisible = true;
    this.loading = false;
  }

  // ★ 用户触发点申请相机+麦克风（HUD 摄像头按钮 / 引导门按钮）：
  //   弹系统授权框；被拒 toast 提示后可再点（继续提醒）；任何异常按被拒处理
  private async requestCameraPermFromUser(): Promise<boolean> {
    if (await this.ensureCameraPermSilent()) return true;
    const ctx = this.getUIContext().getHostContext() as common.UIAbilityContext;
    const res = await PermissionUtil.request(ctx,
      ['ohos.permission.CAMERA', 'ohos.permission.MICROPHONE']);
    if (res.length > 0 && res[0]) {
      this.camPermCacheOk = true;
      this.camPermCacheMs = Date.now();
      return true;
    }
    this.showToast(this.tr($r('app.string.i_perm_cam_denied')));
    return false;
  }

  // ★ 引导门"开启摄像头"：用户主动授权后立即启动预览链路
  private async onGateEnableCamera(): Promise<void> {
    const ok = await this.requestCameraPermFromUser();
    if (!ok) return;
    this.camPermGateVisible = false;
    try {
      const rawId = this.rawCtrl.getXComponentSurfaceId();
      const previewId = this.xcController.getXComponentSurfaceId();
      if (rawId && previewId) {
        this.startOrRestoreCamera(rawId, previewId);
        this.setupPip();
      }
    } catch (_) {}
  }

  // ★ 引导门"去设置"：跳转系统设置的本应用详情页（用户手动开权限；
  //   回前台后 onPageShow 会清权限缓存并按新状态恢复预览）
  private openPermSettings(): void {
    try {
      const ctx = this.getUIContext().getHostContext() as common.UIAbilityContext;
      const want: Want = {
        bundleName: 'com.huawei.hmos.settings',
        abilityName: 'com.huawei.hmos.settings.MainAbility',
        uri: 'application_info_entry',
        parameters: {
          pushParams: 'com.fish.ayf'
        }
      };
      ctx.startAbility(want).catch((): void => {});
    } catch (_) {}
  }

  private async startCamera(rawDisplayId: string, previewDisplayId: string): Promise<void> {
    if (this.switching) return;
    // ★ 权限门（v3.0.1）：内置相机需相机权限——静默检查不弹框，
    //   未授权显示引导门等用户主动开启；USB/UVC 外接不走此路径（免相机权限）
    if (!(await this.ensureCameraPermSilent())) {
      this.showCamPermGate();
      return;
    }
    this.camPermGateVisible = false;
    if (this.switching) return;
    this.switching = true;
    this.loading = true;
    this.previewReady = false;
    try {
      const ctx = this.getUIContext().getHostContext() as common.UIAbilityContext;
      const aiId = entry.createYuvReceiver(640, 480);
      if (!aiId) { this.showToast(this.tr($r('app.string.i_yuv_fail'))); return; }
      try { entry.setRotation(SENSOR_ROTATION); } catch (_) {}
      entry.attachPreviewSurface(previewDisplayId);
      this.lastAttachedPreviewId = previewDisplayId;
      await Promise.race([
        this.cameraService.init(ctx, rawDisplayId, aiId, this.cameraPosition, 'ai'),
        new Promise<void>((_, reject) => setTimeout(() => reject(new Error('timeout')), 8000))
      ]);
      // ★ 管线尺寸对齐实际选中档位（高分辨率下必须，否则 UV 偏移错位颜色错乱）
      this.syncPipelineFrameSize();
      // ★ 按实际选中设备校正旋转与镜像（前摄 270° + 镜像）
      this.applyCameraRenderMode();
      // 按实际设备存在与否刷新 USB 状态（相机服务注册 或 USB 层枚举到 UVC 设备）
      this.usbConnected = UsbDeviceScanner.scan().length > 0
        || this.cameraService.getUsbState().getUsbCamera() !== null;
      // ★ 变焦按相机支持范围：手机用 getZoomRatioRange 上限，超限收敛当前倍率
      this.updateZoomMax();
      this.applyZoomToCamera();
      entry.startPipeline();
      this.started = true;
      this.vision.start();
      this.pollPreviewReady();
    } catch (e) {
      this.showToast(this.tr($r('app.string.i_cam_start_fail_fmt'), this.camLabelLocal()));
    } finally {
      this.loading = false;
      this.switching = false;
    }
  }

  private async captureSnapshot(): Promise<void> {
    let outPath: string = '';
    try {
      const abilityCtx = this.getUIContext().getHostContext() as common.UIAbilityContext;
      if (!abilityCtx) return;
      let rawBuf: ArrayBuffer | null = null;
      let imgW = 0, imgH = 0;
      for (let attempt = 1; attempt <= 3; attempt++) {
        try {
          const b = entry.captureLatestFrame() as ArrayBuffer;
          const s = entry.getFrameSize() as number[];
          if (b && b.byteLength > 0 && s && s.length >= 2 && s[0] > 0 && s[1] > 0) {
            rawBuf = b; imgW = s[0]; imgH = s[1]; break;
          }
        } catch (e) { }
        if (attempt < 3) await new Promise<void>(r => setTimeout(r, 120));
      }
      if (!rawBuf || imgW <= 0 || imgH <= 0) { this.showToast(this.tr($r('app.string.i_not_ready'))); return; }
      const pixelMap = image.createPixelMapSync(rawBuf, {
        size: { width: imgW, height: imgH },
        srcPixelFormat: image.PixelMapFormat.RGBA_8888,
      });
      outPath = `${abilityCtx.cacheDir}/snapshot_${Date.now()}.jpg`;
      const file = fs.openSync(outPath, fs.OpenMode.READ_WRITE | fs.OpenMode.CREATE | fs.OpenMode.TRUNC);
      const packer = image.createImagePacker();
      await packer.packToFile(pixelMap, file.fd, { format: 'image/jpeg', quality: 98 });
      fs.closeSync(file);
      // ★ WRITE_IMAGEVIDEO 为受限开放权限：主路径依赖底部 SaveButton 点击后的
      //   短时临时授权直接入库；其他无授权路径回退系统保存确认弹窗（免权限）
      const r = await this.media.saveToGallery(abilityCtx, outPath, false);
      if (r.success) {
        this.showToast(this.tr($r('app.string.i_shot_saved')));
        try { fs.copyFileSync(outPath, `${abilityCtx.filesDir}/album_thumb.jpg`); } catch (_) {}
        this.refreshAlbumThumb();
      } else if (r.reason !== 'canceled') {
        this.showToast(this.tr($r('app.string.i_shot_fail')));
      }
    } catch (e) {} finally {
      if (outPath) { try { fs.unlinkSync(outPath); } catch (_) {} }
    }
  }

  // ★ 用户切换摄像头：fromUser=true（HUD 摄像头按钮）→ 用户触发点主动申请权限；
  //   fromUser=false（USB 拔出自动回退后置）→ 静默检查，未授权显示引导门不弹框
  private async selectCamera(pos: number, fromUser: boolean = true): Promise<void> {
    // ★ 切换/加载期间禁止再选其他摄像头：防止状态与实际相机不一致
    if (this.switching || this.loading) return;
    if (pos === this.cameraPosition) return;
    if (pos === 2) {
      // 优先：相机服务已注册 USB 相机（CAMERA_CONNECTION_USB_PLUGIN）→ 直接切换
      const usbCam = this.cameraService.getUsbState().getUsbCamera();
      if (!usbCam) {
        // ★ 照抄 Android UsbManager.getDeviceList()：相机服务未注册时走 USB 层枚举 UVC 设备
        const cams = UsbDeviceScanner.scan();
        if (cams.length === 0) {
          // ★ 照抄 Android strings.xml cameranotworked
          this.showToast(this.tr($r('app.string.i_no_usb')));
          return;
        }
        // 有 UVC 设备 → 弹设备列表（点选后走系统授权弹窗），照抄 Android 设备选择 Dialog
        this.usbDevices = cams;
        this.usbSheetVisible = true;
        return;
      }
    }
    // ★ 相机权限门（v3.0.1，AGC 7.17）：用户点击 → 主动申请（拒绝提示后可重点）；
    //   自动回退 → 静默检查，未授权显示引导门
    if (fromUser) {
      if (!(await this.requestCameraPermFromUser())) return;
    } else {
      if (!(await this.ensureCameraPermSilent())) {
        this.showCamPermGate();
        return;
      }
    }
    this.camPermGateVisible = false;
    const prevPos = this.cameraPosition;
    // ★ 从 USB 相机切走：停掉 UVC 取流与帧看门狗（否则后台持续占 USB 带宽）
    if (prevPos === 2) {
      this.stopUvcWatchdog();
      try { entry.uvcStopStreaming(); } catch (_) {}
      try { entry.uvcDisconnect(); } catch (_) {}
      this.usbPipeHandle = null;
    }
    this.cameraPosition = pos;
    this.switching = true;
    this.loading = true;
    this.loadingMsg = this.tr($r('app.string.i_switching'));
    this.previewReady = false;
    this.vision.stop();
    const rawId = this.rawCtrl.getXComponentSurfaceId();
    const previewId = this.xcController.getXComponentSurfaceId();
    if (!rawId || !previewId) { this.switching = false; this.loading = false; return; }
    try {
      // ★ 先停相机会话再停管线（防 Bufferqueue 41202000：生产者往已释放 surface 送帧）
      await this.releaseCameraSafe();
      try { entry.stopPipeline(); } catch (_) {}
      const aiId = entry.createYuvReceiver(640, 480);
      if (aiId) {
        try { entry.setRotation(SENSOR_ROTATION); } catch (_) {}
        entry.attachPreviewSurface(previewId);
        this.lastAttachedPreviewId = previewId;
        const ctx = this.getUIContext().getHostContext() as common.UIAbilityContext;
        await Promise.race([
          this.cameraService.switchTo(ctx, rawId, aiId, pos, 'ai'),
          new Promise<void>((_, reject) => setTimeout(() => reject(new Error('timeout')), 8000))
        ]);
        // ★ 管线尺寸对齐实际选中档位（高分辨率下必须，否则 UV 偏移错位颜色错乱）
        this.syncPipelineFrameSize();
        // ★ 按实际选中设备校正旋转与镜像（前摄 270° + 镜像）
        this.applyCameraRenderMode();
        this.usbConnected = UsbDeviceScanner.scan().length > 0
          || this.cameraService.getUsbState().getUsbCamera() !== null;
        // ★ 照抄 Android strings.xml openedsuccess
        if (pos === 2) this.showToast(this.tr($r('app.string.i_usb_ok')));
        this.updateZoomMax();
        this.applyZoomToCamera();
        entry.startPipeline();
        this.vision.start();
        this.pollPreviewReady();
        this.persistSettings();
      }
    } catch (e) {
      this.showToast(this.tr($r('app.string.i_cam_switch_fail_fmt'), this.camLabelLocal()));
      // ★ 失败回退到上一个正常摄像头：HUD 与设置保持一致，不留黑屏
      this.cameraPosition = prevPos;
      // ★ 先释放切换锁再恢复，否则 restoreCamera 会被 switching 挡住
      this.switching = false;
      await this.restoreCamera(prevPos);
    } finally {
      this.switching = false;
      this.loading = false;
    }
  }

  // ★ 无条件恢复 pos 摄像头（不复用 selectCamera 的 same-position 早退）：
  //   USB 连接失败/切换失败后，管线已停、相机已释放，必须完整重建预览链路
  private async restoreCamera(pos: number): Promise<void> {
    if (this.switching) return;
    // ★ 权限门：恢复路径同样静默检查（不弹框），未授权显示引导门
    if (!(await this.ensureCameraPermSilent())) {
      this.showCamPermGate();
      return;
    }
    if (this.switching) return;
    this.switching = true;
    this.loading = true;
    this.loadingMsg = this.tr($r('app.string.i_restoring_cam'));
    this.previewReady = false;
    this.vision.stop();
    const rawId = this.rawCtrl.getXComponentSurfaceId();
    const previewId = this.xcController.getXComponentSurfaceId();
    if (!rawId || !previewId) { this.switching = false; this.loading = false; return; }
    try {
      // ★ 先停相机会话再停管线（防 Bufferqueue 41202000：生产者往已释放 surface 送帧）
      await this.releaseCameraSafe();
      try { entry.stopPipeline(); } catch (_) {}
      const aiId = entry.createYuvReceiver(640, 480);
      if (aiId) {
        try { entry.setRotation(SENSOR_ROTATION); } catch (_) {}
        entry.attachPreviewSurface(previewId);
        this.lastAttachedPreviewId = previewId;
        const ctx = this.getUIContext().getHostContext() as common.UIAbilityContext;
        await Promise.race([
          this.cameraService.switchTo(ctx, rawId, aiId, pos, 'ai'),
          new Promise<void>((_, reject) => setTimeout(() => reject(new Error('timeout')), 8000))
        ]);
        // ★ 管线尺寸对齐实际选中档位（高分辨率下必须，否则 UV 偏移错位颜色错乱）
        this.syncPipelineFrameSize();
        this.applyCameraRenderMode();
        this.updateZoomMax();
        this.applyZoomToCamera();
        entry.startPipeline();
        this.vision.start();
        this.pollPreviewReady();
        this.persistSettings();
      }
    } catch (e) {
      this.showToast(this.tr($r('app.string.i_cam_recover_fail_fmt'), this.camLabelLocal()));
    } finally {
      this.switching = false;
      this.loading = false;
    }
  }

  private async toggleRecord(): Promise<void> {
    if (this.isRecording) {
      // 手动停掉进行中的自动录像：进入冷却，防止立刻又触发
      if (this.autoRecording) {
        this.autoRecording = false;
        this.beginAutoRecordCooldown();
      }
      await this.endRecording();
      return;
    }
    // ★ 与自动录像同款信息展示：开始提示 + 录像计时浮窗（isRecording 驱动）
    this.showToast(this.tr($r('app.string.i_rec_start')));
    await this.beginRecording(0);
  }

  // ═══════════════ USB/UVC 外接摄像头（授权→fd 注入→libuvc 取流→看门狗）═══════════════
  // 插拔双通道监听（相机服务 cameraStatus + USB 公共事件）→ notifyUsbAttached/Detached；
  // 连接：requestRight 授权 → openPipe 拿 fd → uvcConnect → uvcStartStreaming；
  // 保障：5s/10s 帧看门狗（无帧/全解码失败提示并回退）、UVC 诊断日志落盘
  // ★ 照抄 Android CameraFragment.onAttachDev：插入即申请权限并自动连接
  //   （相机服务 cameraStatus 与 USB 层公共事件可能都触发，2.5s 去重防止重复连接）
  private notifyUsbAttached(): void {
    const cams = UsbDeviceScanner.scan();
    this.usbConnected = cams.length > 0 || this.cameraService.getUsbState().getUsbCamera() !== null;
    if (cams.length > 0 && Date.now() - this.lastUsbNotifyMs > 2500) {
      this.lastUsbNotifyMs = Date.now();
      this.appendUvcLog('usb attached, auto connect');
      this.connectUsbDevice(cams[0]);
    }
  }

  private notifyUsbDetached(): void {
    const cams = UsbDeviceScanner.scan();
    const svcHas = this.cameraService.getUsbState().getUsbCamera() !== null;
    this.usbConnected = cams.length > 0 || svcHas;
    this.usbPipeHandle = null;
    // ★ USB 拔出后帧永远不会再来，先停看门狗再回退
    this.stopUvcWatchdog();
    // ★ 正在切换/加载时不并发重入；空闲时 USB 拔出才回退后置
    //   自动回退路径：静默检查权限（fromUser=false），未授权显示引导门不弹框
    if (this.cameraPosition === 2 && !svcHas && cams.length === 0
      && !this.switching && !this.loading) {
      this.showToast(this.tr($r('app.string.i_usb_gone')));
      this.selectCamera(0, false);
    }
  }

  // UVC 诊断日志：写入应用沙箱 files/uvc_debug.log。
  // 插拔 USB 会断 hdc，hilog 现场易丢；落盘后可在重连 PC 后取回分析
  private appendUvcLog(msg: string): void {
    // ★ 分步定位 EBADF(13900008)：每步带步骤号，失败信息含 code/message
    let step = 'getHostContext';
    try {
      const ctx = this.getUIContext().getHostContext() as common.UIAbilityContext;
      step = 'filesDir';
      const dir: string = ctx.filesDir;
      const line = `${new Date().toISOString()} ${msg}\n`;
      step = `openSync dir=${dir}`;
      // ★ 官方 FAQ 写法：必须带 READ_WRITE，否则 fd 只读，writeSync 报 EBADF(13900008)
      const file = fs.openSync(`${dir}/uvc_debug.log`,
        fs.OpenMode.READ_WRITE | fs.OpenMode.APPEND | fs.OpenMode.CREATE);
      step = `writeSync fd=${file.fd}`;
      fs.writeSync(file.fd, line);
      step = 'closeSync';
      fs.closeSync(file);
    } catch (e) {
      const err = e as BusinessError;
      console.error(`appendUvcLog FAILED @step=${step}, msg=${msg}, ` +
        `code=${err?.code}, name=${err?.name}, message=${err?.message}`);
    }
  }

  // ★ USB 帧看门狗：连接成功 ≠ 有画面（接触不良/带宽不足时帧数为 0）。
  //   5s 无帧 → 明确提示检查接触；10s 仍无帧 → 断开并回退原摄像头，杜绝无信息的黑屏。
  //   有帧后转为断流监测（帧数停增 15s 提示）与解码失败监测（帧到达但全解码失败同样黑屏）
  private startUvcWatchdog(prevPos: number): void {
    this.stopUvcWatchdog();
    let noFrameChecks = 0;
    let lastCount = 0;
    let stallChecks = 0;
    let firstTick = true;
    this.uvcWatchdogTimer = setInterval((): void => {
      let frames = 0;
      let decodeFail = 0;
      try {
        frames = entry.uvcGetFrameCount();
        decodeFail = entry.uvcGetDecodeFailCount();
      } catch (_) { return; }
      // ★ 首个 tick 落盘首帧诊断（帧描述尺寸 vs JPEG 真实尺寸 vs actual_bytes + 解码返回码）：
      //   黑屏时一次定位是空帧/尺寸不符/数据损坏
      if (firstTick) {
        firstTick = false;
        try { this.appendUvcLog(`frame info: ${entry.uvcGetFrameInfo()}`); } catch (_) {}
      }
      if (frames === 0) {
        noFrameChecks++;
        if (noFrameChecks === 1) {
          this.appendUvcLog('watchdog: 5s 无帧，提示检查接触');
          this.showToast(this.tr($r('app.string.i_usb_no_frame_hint')));
        } else {
          this.appendUvcLog(`watchdog: ${noFrameChecks * 5}s 无帧，断开并回退原摄像头`);
          this.stopUvcWatchdog();
          this.showToast(this.tr($r('app.string.i_usb_no_frame')));
          try { entry.uvcStopStreaming(); } catch (_) {}
          try { entry.uvcDisconnect(); } catch (_) {}
          this.usbPipeHandle = null;
          this.cameraPosition = prevPos;
          this.restoreCamera(prevPos);
        }
        return;
      }
      // 帧在到达但全部解码失败：画面同样黑，明确提示而非黑屏无信息
      if (decodeFail >= frames) {
        this.appendUvcLog(`watchdog: ${frames} 帧全部解码失败，断开并回退原摄像头`);
        this.stopUvcWatchdog();
        this.showToast(this.tr($r('app.string.i_usb_decode')));
        try { entry.uvcStopStreaming(); } catch (_) {}
        try { entry.uvcDisconnect(); } catch (_) {}
        this.usbPipeHandle = null;
        this.cameraPosition = prevPos;
        this.restoreCamera(prevPos);
        return;
      }
      if (frames === lastCount) {
        stallChecks++;
        if (stallChecks >= 3) {
          stallChecks = 0;
          this.appendUvcLog(`watchdog: 帧停滞在 ${frames}（15s 无新帧），提示检查接触`);
          this.showToast(this.tr($r('app.string.i_usb_stall')));
        }
      } else {
        stallChecks = 0;
        lastCount = frames;
      }
    }, 5000);
  }

  private stopUvcWatchdog(): void {
    if (this.uvcWatchdogTimer >= 0) {
      clearInterval(this.uvcWatchdogTimer);
      this.uvcWatchdogTimer = -1;
    }
  }

  // ★ 照抄 Android：设备列表点选 → requestRight 系统授权弹窗 → libuvc fd 注入连接
  //   （等价 UVCCamera.connect：uvc_init2 → uvc_get_device_with_fd → uvc_open）
  private async connectUsbDevice(dev: UsbCamInfo): Promise<void> {
    this.usbSheetVisible = false;
    // ★ 回退目标：连接失败/无帧回退时恢复的原摄像头位置
    //   （息屏/回后台恢复场景 cameraPosition 已是 2：USB 连不上应回退后置而非再试 USB）
    const prevPos = this.cameraPosition === 2 ? 0 : this.cameraPosition;
    this.appendUvcLog(`connect start: name=${dev.name} vid=0x${dev.vendorId.toString(16)} ` +
      `pid=0x${dev.productId.toString(16)} bus=${dev.busNum} addr=${dev.devAddress} hasRight=${dev.hasRight}`);
    // 系统弹窗申请 USB 设备访问权限（等价 Android UsbManager.requestPermission 弹窗）
    if (!dev.hasRight) {
      const granted = await UsbDeviceScanner.requestRight(dev.name);
      this.appendUvcLog(`requestRight: ${granted}`);
      if (!granted) { this.showToast(this.tr($r('app.string.i_usb_auth'))); return; }
    }
    this.loading = true;
    this.loadingMsg = this.tr($r('app.string.i_usb_connecting'));
    this.previewReady = false;
    this.vision.stop();
    // ★ 带 3s 超时释放：USB 连接路径相机服务卡死时不能无限挂起（连接失败回退也走得到这里）
    //   先停相机会话再停管线（防 Bufferqueue 41202000：生产者往已释放 surface 送帧）
    await this.releaseCameraSafe();
    try { entry.stopPipeline(); } catch (_) {}

    // ★ 等价 Android UsbManager.openDevice + getFileDescriptor：
    //   connectDevice 拿 pipe → getFileDescriptor 把 usbfs fd dup 进本进程
    const handle = UsbDeviceScanner.openPipe(dev.name);
    if (!handle) {
      this.appendUvcLog('openPipe FAILED (connectDevice/getFileDescriptor 异常或 fd<=0)');
      this.showToast(this.tr($r('app.string.i_usb_open')));
      // ★ 回退到上一个正常摄像头（selectCamera 同位置会早退，必须走 restoreCamera）
      await this.restoreCamera(this.cameraPosition);
      return;
    }
    this.usbPipeHandle = handle;
    this.appendUvcLog(`openPipe ok: fd=${handle.fd}`);

    // ★ 外部供帧管线（无 ImageReceiver，帧由 native uvc 回调注入）
    if (!entry.setupExternalPipeline(640, 480)) {
      this.appendUvcLog('setupExternalPipeline FAILED');
      this.showToast(this.tr($r('app.string.i_pipe_fail')));
      await this.restoreCamera(this.cameraPosition);
      return;
    }
    // ★ 变焦气泡旁先占位，取流成功后按实际协商分辨率刷新
    this.cameraInfo = this.tr($r('app.string.i_connecting'));
    // ★ UVC 相机：外部供帧已正立，关闭前置摄像头遗留的镜像
    try { entry.setMirror(false); } catch (_) {}
    const previewId = this.xcController.getXComponentSurfaceId();
    if (previewId) {
      entry.attachPreviewSurface(previewId);
      this.lastAttachedPreviewId = previewId;
    }

    // ★ fd 注入 libuvc：uvc_init2 → uvc_get_device_with_fd(vid,pid,fd,bus,addr) → uvc_open
    if (!entry.uvcConnect(handle.fd, dev.vendorId, dev.productId, dev.busNum, dev.devAddress)) {
      const detail = entry.uvcGetLastError();
      this.appendUvcLog(`uvcConnect FAILED: ${detail}`);
      this.showToast(this.tr($r('app.string.i_conn_fail_fmt'), detail));
      await this.restoreCamera(this.cameraPosition);
      return;
    }
    this.appendUvcLog('uvcConnect ok');
    // ★ 落盘设备上报的格式/分辨率清单（诊断协商 -51 INVALID_MODE）
    try { this.appendUvcLog(`dev formats: ${entry.uvcDumpFormats()}`); } catch (_) {}
    // ★ native 端 NegotiateMax 直接上设备最高分辨率（MJPEG 优先、≥15fps 优先）；
    //   640×480 仅作为协商失败时的固定参数回退值
    if (!entry.uvcStartStreaming(640, 480, 30)) {
      const detail = entry.uvcGetLastError();
      entry.uvcDisconnect();
      this.appendUvcLog(`uvcStartStreaming FAILED: ${detail}`);
      this.showToast(this.tr($r('app.string.i_usb_stream_fail_fmt'), detail));
      await this.restoreCamera(this.cameraPosition);
      return;
    }
    this.appendUvcLog('uvcStartStreaming ok');
    // ★ native 已直接上设备最高分辨率（NegotiateMax，MJPEG 优先、≥15fps 优先），
    //   读回实际帧尺寸刷新展示与预览比例
    let negW = 0;
    let negH = 0;
    try {
      const sz = entry.getFrameSize();
      if (sz && sz.length >= 2 && sz[0] > 0 && sz[1] > 0) {
        negW = sz[0];
        negH = sz[1];
        this.appendUvcLog(`negotiated size: ${negW}x${negH}`);
      }
    } catch (_) {}

    this.cameraPosition = 2;
    this.usbConnected = true;
    // ★ USB 摄像头展示型号+实际协商分辨率（negotiate 失败时回退 640×480 提示）
    this.cameraInfo = negW > 0
      ? `${this.usbProductName()} ${negW}×${negH}`
      : `${this.usbProductName()} 640×480`;
    // ★ USB 摄像头无变焦参数：默认最大 4 倍；重连/恢复后重新应用已保存的数字变焦
    //   （照抄 Android KEY_ZOOM_SCALE 恢复，updateZoomMax 内含超限收敛）
    this.updateZoomMax();
    this.persistSettings();
    // ★ 照抄 Android strings.xml openedsuccess
    this.showToast(this.tr($r('app.string.i_cam_ok')));
    this.started = true;
    this.vision.start();
    this.pollPreviewReady();
    this.loading = false;
    // ★ 帧看门狗：连接成功后 5s/10s 检查帧数，无帧/全解码失败时明确提示并回退 prevPos
    this.startUvcWatchdog(prevPos);
  }

  // ═══════════════ 生命周期：aboutToDisappear（页面销毁清理）═══════════════
  // 清全部定时器/监听/轮询 → 录像收尾 → 带超时释放相机与音效资源
  aboutToDisappear(): void {
    this.vision.stop();
    this.previewReady = false;
    this.stopRecordTimer();
    this.stopUvcWatchdog();
    if (this.batteryTimer !== -1) { clearInterval(this.batteryTimer); this.batteryTimer = -1; }
    if (this.geoTimer !== -1) { clearTimeout(this.geoTimer); this.geoTimer = -1; }
    // ★ 画中画 + 更新检查清理：看门狗/HUD 轮询/小时 tick/小窗销毁/长时任务
    this.disarmPipWatchdog();
    this.stopPipHudLoop();
    this.stopPipKeepAliveTask();
    if (this.updateTimer >= 0) { clearInterval(this.updateTimer); this.updateTimer = -1; }
    try { this.pipManager.destroy(); } catch (_) {}
    try {
      if (this.displayChangeListener) display.off('change', this.displayChangeListener);
    } catch (_) {}
    this.displayChangeListener = null;
    // ★ 折叠开合监听注销
    try {
      if (this.foldStatusListener) display.off('foldStatusChange', this.foldStatusListener);
    } catch (_) {}
    this.foldStatusListener = null;
    this.usbScanner.unsubscribe();
    const self = this;
    (async (): Promise<void> => {
      try { if (self.isRecording) entry.detachRecordSurface(); } catch (_) {}
      try { if (self.isRecording) await self.media.recorder.stop(); } catch (_) {}
      // ★ 带 3s 超时释放：页面销毁时相机服务卡死会让相机一直被占用（下次启动黑屏）
      await self.releaseCameraSafe();
      try { self.cameraService.releaseAll(); } catch (_) {}
      try { await self.alertService.release(); } catch (_) {}
      try { entry.stopPipeline(); } catch (_) {}
    })();
  }

  // ═══════════════ 画中画后台识别（PipManager 保活）═══════════════
  // stopForBackground：退后台标准释放路径（原 onPageHide 逻辑抽出）——
  //   停分发/停 USB 取流/带超时释放相机/停 native 管线
  private stopForBackground(): void {
    this.cameraKeptAlive = false;
    this.stopPipKeepAliveTask();
    this.disarmPipWatchdog();
    this.stopPipHudLoop();
    this.previewReady = false;
    this.started = false;
    this.vision.stop();
    // ★ USB 取流后台继续占 USB 带宽：息屏/退后台先停流，回前台重连恢复到 USB
    if (this.cameraPosition === 2) {
      this.stopUvcWatchdog();
      try { entry.uvcStopStreaming(); } catch (_) {}
      try { entry.uvcDisconnect(); } catch (_) {}
      this.usbPipeHandle = null;
    }
    this.releasingCamera = true;
    const self = this;
    (async (): Promise<void> => {
      // ★ 带 3s 超时释放：相机服务卡死会锁死 releasingCamera，
      //   onPageShow 恢复重试全部耗尽 → 永远黑屏
      await self.releaseCameraSafe();
      // ★ 顺序不可反：必须先停相机会话（断流）再停 native 管线——
      //   管线释放会销毁 ImageReceiver 消费端，相机 HAL 仍在产帧时
      //   会触发 Bufferqueue 41202000 连环报错（生产者往已释放 surface 送帧）
      try { entry.stopPipeline(); } catch (_) {}
      self.releasingCamera = false;
    })();
  }

  // ★ 画中画保活长时任务：退后台申请 audioPlayback（无此任务应用数秒内被挂起，
  //   小窗拉不起来/画面冻结）；wantAgent 指定点通知回本应用
  private async startPipKeepAliveTask(): Promise<void> {
    if (this.pipTaskRunning) return;
    try {
      const ctx = this.getUIContext().getHostContext() as common.UIAbilityContext;
      const want: Want = { bundleName: 'com.fish.ayf', abilityName: 'EntryAbility' };
      const info: wantAgent.WantAgentInfo = {
        wants: [want],
        actionType: wantAgent.OperationType.START_ABILITY,
        requestCode: 0
      };
      const wa = await wantAgent.getWantAgent(info);
      await backgroundTaskManager.startBackgroundRunning(ctx, ['audioPlayback'], wa);
      this.pipTaskRunning = true;
    } catch (e) {
      this.appendUvcLog(`pip task start failed: ${e}`);
    }
  }

  // ★ 释放画中画保活长时任务（回前台/兜底释放/页面卸载）
  private stopPipKeepAliveTask(): void {
    if (!this.pipTaskRunning) return;
    this.pipTaskRunning = false;
    try {
      const ctx = this.getUIContext().getHostContext() as common.UIAbilityContext;
      backgroundTaskManager.stopBackgroundRunning(ctx).catch((_e: BusinessError): void => {});
    } catch (_) {}
  }

  // ★ 武装 3s 看门狗：退后台赌系统自动拉起小窗，超时未拉起走标准释放省电
  private armPipWatchdog(): void {
    this.disarmPipWatchdog();
    this.pipWatchdog = setTimeout((): void => {
      this.pipWatchdog = -1;
      if (this.pageHidden && this.cameraKeptAlive && !this.pipManager.isStarted()) {
        this.appendUvcLog('pip: watchdog fired, fallback to background release');
        this.stopForBackground();
      }
    }, 3000);
  }

  private disarmPipWatchdog(): void {
    if (this.pipWatchdog >= 0) {
      clearTimeout(this.pipWatchdog);
      this.pipWatchdog = -1;
    }
  }

  // ★ 小窗 HUD 芯片 1s 轮询：REC 红点+秒数 / 识别计数刷进 @Observed 数据
  private startPipHudLoop(): void {
    this.stopPipHudLoop();
    this.pipHudTimer = setInterval((): void => {
      this.pipManager.updateHud(this.isRecording, this.recordSec, this.detList.length);
    }, 1000);
  }

  private stopPipHudLoop(): void {
    if (this.pipHudTimer >= 0) {
      clearInterval(this.pipHudTimer);
      this.pipHudTimer = -1;
    }
  }

  // ★ PiP 生命周期：STARTED → 解除看门狗 + surface 迁移重绑 + 启 HUD 轮询；
  //   STOPPED/ERROR → 停 HUD 轮询 + 600ms 延迟兜底（后台期间用户关小窗 →
  //   释放相机省电；若期间已回前台则 onPageShow 已接管，什么都不做）
  private handlePipStateChange(started: boolean): void {
    if (started) {
      this.disarmPipWatchdog();
      try {
        const previewId = this.xcController.getXComponentSurfaceId();
        if (previewId && previewId !== this.lastAttachedPreviewId) {
          entry.attachPreviewSurface(previewId);
          this.lastAttachedPreviewId = previewId;
        }
      } catch (_) {}
      this.startPipHudLoop();
      return;
    }
    this.stopPipHudLoop();
    setTimeout((): void => {
      if (this.pageHidden && this.cameraKeptAlive) {
        this.appendUvcLog('pip: closed in background, fallback to background release');
        this.stopForBackground();
      }
    }, 600);
  }

  // ★ 小窗播放/暂停：暂停=停 YOLO 推理（相机/录像/播报不停）；恢复=按原开关续推
  private handlePipPause(paused: boolean): void {
    this.pipPaused = paused;
    try { entry.setYoloEnabled(!paused && this.yoloEnabled); } catch (_) {}
    this.pipManager.setPlayPausePlaying(!paused);
  }

  // ★ setupPip：预览就绪后创建 PiP 控制器（幂等；系统不支持/开关关闭静默跳过）
  private async setupPip(): Promise<void> {
    if (!this.pipEnabled || this.pipReady) return;
    try {
      const ctx = this.getUIContext().getHostContext() as common.UIAbilityContext;
      const ok = await this.pipManager.create(ctx, this.xcController,
        (started: boolean): void => { this.handlePipStateChange(started); },
        (paused: boolean): void => { this.handlePipPause(paused); });
      this.pipReady = ok;
      if (ok) this.pipManager.setAutoStart(true);
    } catch (e) {
      this.pipReady = false;
      this.appendUvcLog(`pip setup failed: ${e}`);
    }
  }

  // ★ 画中画开关（识别设置弹窗）：开 → 创建控制器；关 → 弃用（下次退后台走释放）
  private togglePip(): void {
    this.pipEnabled = !this.pipEnabled;
    if (this.pipEnabled) {
      this.setupPip();
      this.showToast(this.tr($r('app.string.i_pip_on')));
    } else {
      this.pipReady = false;
      this.pipManager.stop();
      this.showToast(this.tr($r('app.string.i_pip_off')));
    }
    this.persistSettings();
  }

  // ═══════════════ 应用内更新（AppUpdater + GitHub Releases）═══════════════
  // ★ 每小时 tick + 启动 20s 首检（maybeCheckUpdate 内部 24h 节流 + 提醒门控）
  private scheduleUpdateChecks(): void {
    if (this.updateTimer >= 0) {
      clearInterval(this.updateTimer);
      this.updateTimer = -1;
    }
    if (!this.updateAutoCheck) return;
    this.updateTimer = setInterval((): void => {
      this.maybeCheckUpdate(false);
    }, 3600 * 1000);
    setTimeout((): void => {
      this.maybeCheckUpdate(false);
    }, 20000);
  }

  // ★ 自动检查门控：24h 内不重复 + 稍后提醒期内不打扰；手动检查绕过全部门控
  private maybeCheckUpdate(manual: boolean): void {
    if (!manual) {
      if (!this.updateAutoCheck) return;
      const now = Date.now();
      if (now - this.updateLastCheck < 24 * 3600 * 1000) return;
      if (this.updateSnoozeUntil > now) return;
    }
    this.checkUpdate(manual);
  }

  // ★ 检查更新：GitHub releases/latest（内部 3 次重试）；
  //   发现新版本 → 弹更新窗（跳过过的版本只亮胶囊不弹窗）；已是最新 → toast
  private checkUpdate(manual: boolean): void {
    if (this.updateCheckingNow) return;
    this.updateCheckingNow = true;
    this.updateChecking = true;
    this.updateErrorMsg = '';
    if (manual) {
      this.updateDialogVisible = true;
    }
    this.updater.checkLatest().then((info: ReleaseInfo): void => {
      this.updateCheckingNow = false;
      this.updateChecking = false;
      this.updateLastCheck = Date.now();
      this.updateLastCheckText = this.fmtCheckTimeFrom(this.updateLastCheck);
      SettingsStore.save({ updateLastCheck: this.updateLastCheck });
      if (this.updater.isNewer(info.tag, this.appVersion)) {
        this.updateInfo = info;
        this.updateAvailable = true;
        if (this.updateSkipTag === info.tag) {
          if (manual) {
            this.updateDialogVisible = false;
            this.showToast(this.tr($r('app.string.i_ver_skipped'), info.tag));
          }
          return;
        }
        this.updateDialogVisible = true;
      } else {
        this.updateAvailable = false;
        if (manual) {
          this.updateDialogVisible = false;
          this.showToast(this.tr($r('app.string.i_latest')));
        }
      }
    }).catch((_e: BusinessError): void => {
      this.updateCheckingNow = false;
      this.updateChecking = false;
      if (manual) {
        this.updateErrorMsg = this.tr($r('app.string.i_check_fail'));
      } else {
        this.updateDialogVisible = false;
      }
    });
  }

  // ★ 自动检查开关切换（更新面板）：开 → 重启检查循环；关 → 停 tick
  private toggleUpdateAutoCheck(): void {
    this.updateAutoCheck = !this.updateAutoCheck;
    this.scheduleUpdateChecks();
    this.persistSettings();
  }

  // ★ 稍后提醒：3 天内不再弹窗（胶囊仍提示）
  private snoozeUpdate(): void {
    this.updateSnoozeUntil = Date.now() + 3 * 24 * 3600 * 1000;
    SettingsStore.save({ updateSnoozeUntil: this.updateSnoozeUntil });
    this.updateDialogVisible = false;
    this.showToast(this.tr($r('app.string.i_skip_hint')));
  }

  // ★ 跳过此版本：该 tag 永不弹窗（胶囊仍提示，面板可手动查看）
  private skipUpdate(): void {
    if (this.updateInfo !== null) {
      this.updateSkipTag = this.updateInfo.tag;
      SettingsStore.save({ updateSkipTag: this.updateSkipTag });
    }
    this.updateDialogVisible = false;
    this.showToast(this.tr($r('app.string.i_skipped')));
  }

  // ★ 立即更新：流式下载（断点续传+5 次重试）→ 系统保存选择器存 hap →
  //   用户在下载目录点 hap 由系统安装器安装（普通应用无静默安装权限）
  private startUpdateDownload(): void {
    if (this.updateInfo === null) return;
    const info = this.updateInfo;
    if (info.assetUrl.length === 0) {
      this.updateErrorMsg = this.tr($r('app.string.i_no_pkg'));
      return;
    }
    this.updateDownloadCanceled = false;
    this.updateDownloading = true;
    this.updateProgressPct = 0;
    this.updateErrorMsg = '';
    const ctx = this.getUIContext().getHostContext() as common.UIAbilityContext;
    this.updater.downloadHap(ctx, info, (pct: number): void => {
      this.updateProgressPct = pct;
    }).then((path: string): void => {
      this.updateDownloading = false;
      if (this.updateDownloadCanceled) return;
      const fileName = `HmFish_${info.tag}.hap`;
      this.updater.saveToPublicDir(ctx, path, fileName).then((ok: boolean): void => {
        if (this.updateDownloadCanceled) return;
        if (ok) {
          this.updateDialogVisible = false;
          this.showToast(this.tr($r('app.string.i_saved_fmt'), fileName));
        } else {
          this.updateErrorMsg = this.tr($r('app.string.i_no_save'));
        }
      });
    }).catch((e: BusinessError): void => {
      this.updateDownloading = false;
      if (!this.updateDownloadCanceled) {
        this.updateErrorMsg = this.tr($r('app.string.i_dl_fail_fmt'), e.message);
      }
    });
  }

  // ★ 取消下载：中断重试循环，回到"发现新版本"态（已下部分保留续传）
  private cancelUpdateDownload(): void {
    this.updateDownloadCanceled = true;
    this.updater.cancel();
    this.updateDownloading = false;
    this.updateProgressPct = 0;
  }

  // ★ 关闭更新弹窗：下载中先取消下载再隐藏
  private closeUpdateDialog(): void {
    if (this.updateDownloading) {
      this.cancelUpdateDownload();
    }
    this.updateDialogVisible = false;
  }

  // ★ 打开发布页（浏览器兜底：GitHub 不可达/无 hap 资产时手动下载）
  private openReleasesPage(): void {
    const url = this.updateInfo !== null && this.updateInfo.url.length > 0
      ? this.updateInfo.url : 'https://github.com/AnDouDou188188/HmFish/releases';
    try {
      const ctx = this.getUIContext().getHostContext() as common.UIAbilityContext;
      ctx.openLink(url, { appLinkingOnly: false });
    } catch (_) {
      this.showToast(this.tr($r('app.string.i_browser_fail')));
    }
  }

  // ★ 安装包大小文案（弹窗展示；资产无大小信息返回空）
  private updateSizeText(): string {
    if (this.updateInfo === null || this.updateInfo.assetSize <= 0) return '';
    return `${(this.updateInfo.assetSize / 1024 / 1024).toFixed(1)} MB`;
  }

  // ★ 时间戳 → "M月d日 HH:mm"（更新面板上次检查时间）
  private fmtCheckTimeFrom(ts: number): string {
    if (ts <= 0) return '';
    const d = new Date(ts);
    const two = (n: number): string => n < 10 ? '0' + n : `${n}`;
    return `${this.tr($r('app.string.i_date_fmt'), d.getMonth() + 1, d.getDate())} ${two(d.getHours())}:${two(d.getMinutes())}`;
  }


  // ★ 画面旋转 90°（BottomPanel 旋转按钮）
  private rotatePreview(): void {
    this.rotateAngle = (this.rotateAngle + 90) % 360;
    if (this.rotateAngle === 0) this.rotateText = '水平';
    else if (this.rotateAngle === 90) this.rotateText = '垂直';
    else if (this.rotateAngle === 180) this.rotateText = '反转';
    else this.rotateText = '反向';
    // ★ 水平按钮文字变化时圆圈文字同步跟随
    this.currentMode = this.rotateText;
    this.persistSettings();
  }


  // ═══════════════ build()：全屏 Stack 层级结构 ═══════════════
  // 自下而上叠放顺序（z 轴从低到高）：
  //   1. cam_raw XComponent：相机原始输出层（不可见，仅提供 raw surface，随旋转角转动）
  //   2. preview Stack：preview XComponent（native 推流的显示层，按内容比例适配尺寸）
  //      + 触摸覆盖层（双指捏合变焦）+ 未就绪黑遮罩
  //   3. TopHudView：顶部 HUD 徽标条（识别/电量…，回调全部转发本页方法）
  //   4. BottomPanel：底部控制面板（录像/截图/识别/水深/运动/相册/变焦滑条）
  //   5. 录像计时浮窗 RecTimerPopup / loading 遮罩 LoadingOverlay
  //   6. 各功能弹窗（识别设置/画质/运动/水深/记录/能耗/位置/USB 列表）
  // ★ 弹层统一转场（AGC 规范：淡入淡出、不单帧硬切、优先弹簧曲线）：
  //   sheetExitFade——自带入场动画（appear 遮罩淡入+面板上滑）的设置面板：
  //   入场保持 IDENTITY 交给内部动画，退场统一淡出（原先退场是硬切）
  private sheetExitFade: TransitionEffect = TransitionEffect.asymmetric(
    TransitionEffect.IDENTITY,
    TransitionEffect.OPACITY.animation({ duration: 250, curve: curves.springCurve(0, 1, 200, 22) })
  );
  //   popupFade——无内部动画的弹窗/浮层：进出场都淡入淡出（弹簧曲线）
  private popupFade: TransitionEffect = TransitionEffect.OPACITY
    .animation({ duration: 250, curve: curves.springCurve(0, 1, 200, 22) });

  build() {
    Stack({ alignContent: Alignment.Center }) {
      Stack() {
        XComponent({ id: 'cam_raw', type: XComponentType.SURFACE, controller: this.rawCtrl })
          .width('100%').height('100%')
      }
      .width('100%').height('100%').opacity(0).hitTestBehavior(HitTestMode.None).rotate({ angle: this.rotateAngle })

      Stack({ alignContent: Alignment.Center }) {
        XComponent({ id: 'preview', type: XComponentType.SURFACE, controller: this.xcController })
          // ★ 按实际内容宽高比适配（fitPreviewToAspect 计算）：
          //   USB 16:9 → 全宽横条；手机摄像头 3:4 → 竖向适配，均不拉伸变形
          .width(this.previewW > 0 ? this.previewW : '100%')
          .height(this.previewH > 0 ? this.previewH : '100%')
          .onLoad(() => {
            setTimeout(() => {
              // ★ 隐私同意前不触碰相机/权限（AGC 审核硬性要求）；
              //   首次同意后由 continueAfterConsent 手动启动相机链路
              if (!this.privacyConsentDone) return;
              const rawId = this.rawCtrl.getXComponentSurfaceId();
              const previewId = this.xcController.getXComponentSurfaceId();
              if (rawId && previewId) this.startOrRestoreCamera(rawId, previewId);
              // ★ PiP 控制器随预览就绪创建（幂等；开关关闭/系统不支持则静默跳过）
              this.setupPip();
            }, 200);
          })
        // ★ 触摸覆盖层：承载双指捏合缩放（与 XComponent 同在居中 Stack 内同尺寸，
        //   ClickEvent 坐标即预览本地坐标）
        Column()
          .width(this.previewW > 0 ? this.previewW : '100%')
          .height(this.previewH > 0 ? this.previewH : '100%')
          .gesture(PinchGesture({ fingers: 2 })
            .onActionStart((event: GestureEvent) => {
              this.pinchStartZoom = this.zoomRatio;
              this.appendUvcLog(`[pinch] start zoom=${this.zoomRatio.toFixed(2)} hw=${this.hwZoomSupported}`);
            })
            .onActionUpdate((event: GestureEvent) => {
              this.applyPinchZoom(this.pinchStartZoom * event.scale);
            })
            .onActionEnd(() => {
              this.persistSettings();
            }))
        if (!this.previewReady) {
          Column().width('100%').height('100%').backgroundColor('#000').justifyContent(FlexAlign.Center).hitTestBehavior(HitTestMode.Transparent)
        }
      }
      .width('100%').height('100%').rotate({ angle: this.rotateAngle })

      // ★ 状态栏沉浸适配（AGC 规范）：顶部全宽黑色渐隐蒙层，自状态栏向预览
      //   自然过渡——沉浸一体化不切割状态栏区域；配合白色状态栏内容
      //   （EntryAbility 已设 statusBarContentColor），明亮画面（水面反光/
      //   天空）下时间/信号/电量依然可读；全宽等色，无左右半区对比差异
      Column()
        .width('100%')
        .height(this.hudTopOffset + 14)
        .linearGradient({
          direction: GradientDirection.Bottom,
          colors: [['rgba(0,0,0,0.55)', 0], ['rgba(0,0,0,0)', 1]]
        })
        .position({ x: 0, y: 0 })
        .hitTestBehavior(HitTestMode.None)

      TopHudView({
        cameraPosition: this.cameraPosition,
        usbConnected: this.usbConnected,
        yoloEnabled: this.yoloEnabled,
        hudOpacity: this.hudOpacity,
        // ★ HUD 顶部偏移：状态栏安全区高度+间距（不遮挡系统信号/电量栏）
        hudTopOffset: this.hudTopOffset,
        mergedList: this.mergedList,
        motionLevel: this.motionLevel,
        motionEnabled: this.motionEnabled,
        motionSens: this.motionSens,
        depthEnabled: this.depthEnabled,
        depthCm: this.depthCm,
        depthHistory: this.depthHistory,
        modelName: this.realModelName(),
        confThresh: this.confThresh,
        // ★ 电池电量：置信度旁显示（🔋xx%，充电中 ⚡xx%）
        batterySoc: this.batterySoc,
        batteryCharging: this.batteryCharging,
        isRecording: this.isRecording,
        recordSec: this.recordSec,
        recBlink: this.recBlink,
        busy: this.switching || this.loading,
        powerMode: this.powerMode,
        // ★ 画面徽标按增强模式变色区分（0关/1非AI/2 AI）
        usbEnhanceMode: this.usbEnhanceMode,
        onCameraSelect: (pos: number): void => { this.selectCamera(pos); },
        // ★ 画面设置胶囊：USB 增强/识别框统一入口
        onShowPictureSheet: (): void => { this.pictureSheetVisible = true; },
        onYoloToggle: (): void => { this.toggleYolo(); },
        // ★ YOLO 长按：弹出与底部"识别"长按相同的识别设置菜单
        onYoloLongPress: (): void => { this.sheetVisible = true; },
        onShowPowerSheet: (): void => { this.powerSheetVisible = true; },
        onOpacityChange: (v: number): void => { this.hudOpacity = v; this.persistSettings(); },
        // ★ 版本/更新胶囊（电池旁）：v2.1 / ⤓ 新版本，点击弹应用更新面板
        appVersion: this.appVersion,
        updateAvailable: this.updateAvailable,
        onShowUpdateSheet: (): void => { this.updateSheetVisible = true; },
        // ★ 语言切换胶囊（徽标旁）：标签显示目标语言（中文界面"EN"，英文界面"中"）
        langLabel: this.appLangEn ? '中' : 'EN',
        onLangToggle: (): void => { this.toggleLang(); }
      })


      BottomPanel({
        isRecording: $isRecording,
        zoomRatio: $zoomRatio,
        albumThumb: $albumThumb,
        rotateText: this.rotateText,
        zoomMax: this.zoomMax,
        cameraInfo: this.cameraInfo,
        yoloEnabled: $yoloEnabled,
        motionEnabled: $motionEnabled,
        depthEnabled: $depthEnabled,
        currentMode: this.currentMode,
        recordSec: this.recordSec,
        autoRecordOn: this.autoRecordOn,
        // ★ 位置行（移自顶部 HUD）：置于变焦气泡行上方
        geoName: this.geoPlaceName,
        geoWatermarkOn: this.geoWatermarkOn,
        onShowGeoPopup: (): void => { this.geoPopupVisible = true; },
        onToggleRecord: (): void => { this.toggleRecord(); },
        // ★ 记录按钮与识别/水深/运动一致：短按=开关自动记录，长按=弹记录设置菜单
        onAutoRecordToggle: (): void => { this.toggleAutoRecord(); },
        onAutoRecordLongPress: (): void => { this.recordSheetVisible = true; },
        onSnapshot: async (): Promise<void> => {
          // ★ 保存图片=截图模式：圆圈文字跟随显示"截图"
          this.currentMode = '截图';
          this.loading = true; this.loadingMsg = '正在保存截图…';
          await this.captureSnapshot();
          this.loading = false;
        },
        onRotate: (): void => {
          this.rotatePreview();
        },
        // ★ 照抄 Android：识别/水深/运动 短按=切换开关，长按=弹出配置菜单
        onYoloToggle: (): void => { this.currentMode = '识别'; this.toggleYolo(); },
        onYoloLongPress: (): void => { this.sheetVisible = true; },
        onDepthToggle: (): void => { this.currentMode = '水深'; this.toggleDepth(); },
        onDepthLongPress: (): void => { this.depthSheetVisible = true; },
        onMotionToggle: (): void => { this.currentMode = '运动'; this.toggleMotion(); },
        onMotionLongPress: (): void => { this.motionSheetVisible = true; },
        // ★ 相册按钮：打开系统图库选片器（免相册读权限，v2.3 同款交互）
        onAlbumPreview: (): void => { this.openAlbumPicker(); },
        onShowToast: (msg: string): void => { this.showToast(msg); },
        onZoomChange: (v: number): void => {
          this.zoomRatio = v;
          this.applyZoomToCamera();
          this.persistSettings();
        }
      })

      // ★ 录像计时浮窗（照抄 Android recTimerLayout：红点+00:00 白字 20sp，
      //   浮于控制面板上方居中，录像时显示）
      if (this.isRecording) {
        Stack({ alignContent: Alignment.Bottom }) {
          RecTimerPopup({ recordSec: this.recordSec })
            .margin({ bottom: 200 })
        }
        .width('100%')
        .height('100%')
        .hitTestBehavior(HitTestMode.Transparent)
        .transition(this.popupFade)
      }


      // ★ loading 期间与首帧未就绪的间隙统一用 loading.gif 遮罩（纯 gif，无文案）：
      //   此前 previewReady=false 且 loading=false 时（切换/连接刚完成、首帧未到）
      //   只剩纯黑遮罩，看起来像"没用 gif 的黑屏 loading"
      LoadingOverlay({
        // ★ 相机权限引导门显示时不叠 loading 遮罩（门内按钮直接可点）
        visible: this.loading ||
          (!this.previewReady && !this.pageHidden && !this.camPermGateVisible)
      })

      // ───────── 弹窗层：功能设置与结果展示（互不叠加，各自 visible 独立）─────────
      if (this.sheetVisible) {
        ModelSheet({
          models: this.models.getModels(),
          currentModelId: this.modelId,
          labels: this.displayClassNames(),
          checkedLabels: this.alertLabels,
          confThresh: this.confThresh,
          yoloEnabled: this.yoloEnabled,
          recordSoundOn: this.recordSoundOn,
          recordSoundName: this.recordSoundName,
          // ★ 画中画后台识别开关（退后台悬浮小窗继续预览+识别）
          pipEnabled: this.pipEnabled,
          onClose: (): void => { this.sheetVisible = false; },
          onSelectModel: (id: string): void => { this.selectModel(id); },
          onToggleLabel: (idx: number): void => { this.toggleAlertLabel(idx); },
          onConfChange: (v: number): void => { this.applyConfThresh(v); },
          onYoloToggle: (): void => { this.toggleYolo(); },
          onSoundToggle: (): void => { this.toggleRecordSound(); },
          onPickSound: (): void => { this.pickRecordSound(); },
          onPreviewSound: (): void => { this.previewRecordSound(); },
          onResetSound: (): void => { this.resetRecordSound(); },
          onPipToggle: (): void => { this.togglePip(); }
        })
        .transition(this.sheetExitFade)
      }

      // ★ 画面设置弹窗：识别框显示 + USB 增强（亮度/锐度/对比度/饱和度/AI强度）
      if (this.pictureSheetVisible) {
        PictureSheet({
          drawBoxesOn: this.drawBoxesOn,
          usbBrightness: this.usbBrightness,
          usbSharpness: this.usbSharpness,
          usbContrast: this.usbContrast,
          usbSaturation: this.usbSaturation,
          usbEnhanceMode: this.usbEnhanceMode,
          usbSrStrength: this.usbSrStrength,
          aiDenoise: this.aiDenoise,
          aiClarity: this.aiClarity,
          aiColorRestore: this.aiColorRestore,
          onClose: (): void => { this.pictureSheetVisible = false; },
          onDrawBoxesToggle: (): void => { this.toggleDrawBoxes(); },
          onUsbModeChange: (m: number): void => { this.onUsbModeChange(m); },
          onUsbBrightnessChange: (v: number): void => { this.onUsbBrightnessChange(v); },
          onUsbSharpnessChange: (v: number): void => { this.onUsbSharpnessChange(v); },
          onUsbContrastChange: (v: number): void => { this.onUsbContrastChange(v); },
          onUsbSaturationChange: (v: number): void => { this.onUsbSaturationChange(v); },
          onUsbSrStrengthChange: (v: number): void => { this.onUsbSrStrengthChange(v); },
          onUsbResetDefaults: (): void => { this.onUsbResetDefaults(); },
          onAiDenoiseChange: (v: number): void => { this.onAiDenoiseChange(v); },
          onAiClarityChange: (v: number): void => { this.onAiClarityChange(v); },
          onAiColorRestoreChange: (v: number): void => { this.onAiColorRestoreChange(v); }
        })
        .transition(this.sheetExitFade)
      }




      // ★ 运动设置弹窗（照抄识别设置：开关 + 灵敏度滑条 + 完成）
      if (this.motionSheetVisible) {
        MotionSheet({
          motionEnabled: this.motionEnabled,
          motionSens: this.motionSens,
          onClose: (): void => { this.motionSheetVisible = false; },
          onMotionToggle: (): void => { this.toggleMotion(); },
          onSensChange: (v: number): void => {
            this.motionSens = v;
            this.persistSettings();
          }
        })
        .transition(this.sheetExitFade)
      }

      // ★ 水深设置弹窗（开关 + 浑浊度 + 摄像头重量）
      if (this.depthSheetVisible) {
        DepthSheet({
          depthEnabled: this.depthEnabled,
          depthTurbidity: this.depthTurbidity,
          depthWeightG: this.depthWeightG,
          onClose: (): void => { this.depthSheetVisible = false; },
          onDepthToggle: (): void => { this.toggleDepth(); },
          onTurbidityChange: (idx: number): void => { this.onDepthTurbidityChange(idx); },
          onWeightChange: (g: number): void => { this.onDepthWeightChange(g); }
        })
        .transition(this.sheetExitFade)
      }

      // ★ 记录设置弹窗（随时保存 + 自动录像开关 + 录像时长 5~30s）
      if (this.recordSheetVisible) {
        RecordSheet({
          isRecording: this.isRecording,
          autoRecordOn: this.autoRecordOn,
          recordDurationSec: this.recordDurationSec,
          onClose: (): void => { this.recordSheetVisible = false; },
          onSaveNow: (): void => { this.onRecordSaveNow(); },
          onAutoRecordToggle: (): void => { this.toggleAutoRecord(); },
          onDurationChange: (sec: number): void => { this.onRecordDurationChange(sec); }
        })
        .transition(this.sheetExitFade)
      }

      // ★ 能耗设置弹窗（三档预设 + 六项节奏滑条，改完立即生效并保存）
      if (this.powerSheetVisible) {
        PowerSheet({
          powerMode: this.powerMode,
          powerRenderMs: this.powerRenderMs,
          powerYoloMs: this.powerYoloMs,
          powerYoloIdleMs: this.powerYoloIdleMs,
          powerSensorMs: this.powerSensorMs,
          powerOcrMs: this.powerOcrMs,
          powerThreads: this.powerThreads,
          onClose: (): void => { this.powerSheetVisible = false; },
          onPresetSelect: (mode: number): void => { this.applyPowerPreset(mode); },
          onCustomSelect: (): void => { this.applyPowerCustom(); },
          onRenderMsChange: (v: number): void => {
            this.powerRenderMs = v; this.powerCustom[0] = v; this.markPowerCustom(); this.applyPowerParams(); this.persistSettings();
          },
          onYoloMsChange: (v: number): void => {
            this.powerYoloMs = v; this.powerCustom[1] = v; this.markPowerCustom(); this.applyPowerParams(); this.persistSettings();
          },
          onYoloIdleMsChange: (v: number): void => {
            this.powerYoloIdleMs = v; this.powerCustom[2] = v; this.markPowerCustom(); this.applyPowerParams(); this.persistSettings();
          },
          onSensorMsChange: (v: number): void => {
            this.powerSensorMs = v; this.powerCustom[4] = v; this.markPowerCustom(); this.applyPowerParams(); this.persistSettings();
          },
          onOcrMsChange: (v: number): void => {
            this.powerOcrMs = v; this.powerCustom[3] = v; this.markPowerCustom(); this.applyPowerParams(); this.persistSettings();
          },
          onThreadsChange: (v: number): void => {
            this.powerThreads = v; this.powerCustom[5] = v; this.markPowerCustom(); this.applyPowerParams(); this.persistSettings();
          }
        })
        .transition(this.sheetExitFade)
      }


      // ★ 位置信息弹窗（点 HUD 位置行弹出：位置水印开关 + 复制地址/坐标）
      if (this.geoPopupVisible) {
        Column() {
          Column() {
            Text($r('app.string.i_loc_cur')).fontSize(15).fontColor('#FFFFFF').fontWeight(FontWeight.Bold)
            Text(this.geoPlaceName.length > 0 ? this.geoPlaceName : this.tr($r('app.string.i_loc_none')))
              .fontSize(12).fontColor('#8E97A3').margin({ top: 6 })
              .constraintSize({ maxWidth: '80%' })
            Row({ space: 10 }) {
              Text(`${this.formatGeoLat()},${this.formatGeoLon()}`)
                .fontSize(12).fontColor('#00E5FF')
            }
            .margin({ top: 4 })

            // ★ 位置水印开关（v3.0.1，AGC 7.17）：开启动作即用户触发点，
            //   此时才申请定位权限；关闭则停止定位并清空画面水印
            Row({ space: 8 }) {
              Text($r('app.string.i_geo_wm'))
                .fontSize(14).fontColor('#EDEFF2').fontWeight(FontWeight.Medium)
              Blank()
              Toggle({ type: ToggleType.Switch, isOn: this.geoWatermarkOn })
                .selectedColor('#00E5FF')
                .onChange((isOn: boolean): void => {
                  this.toggleGeoWatermark(isOn);
                })
            }
            .width('100%').margin({ top: 12 })
            Text($r('app.string.i_geo_wm_hint'))
              .fontSize(10).fontColor('#8E97A3').margin({ top: 4 })

            Row({ space: 10 }) {
              Button($r('app.string.i_copy_addr'))
                .fontSize(13).fontColor('#003B44').backgroundColor('#00E5FF')
                .borderRadius(16).height(32).layoutWeight(1)
                .onClick((): void => {
                  this.copyGeoText(this.geoPlaceName, this.tr($r('app.string.i_addr')));
                })
              Button($r('app.string.i_copy_coord'))
                .fontSize(13).fontColor('#FFFFFF').backgroundColor('rgba(255,255,255,0.12)')
                .borderRadius(16).height(32).layoutWeight(1)
                .onClick((): void => {
                  this.copyGeoText(`${this.formatGeoLat()},${this.formatGeoLon()}`,
                    this.tr($r('app.string.i_coord')));
                })
            }
            .width('100%').margin({ top: 14 })

            Button($r('app.string.c_close'))
              .fontSize(13).fontColor('#8E97A3').backgroundColor(Color.Transparent)
              .height(30).margin({ top: 2 })
              .onClick((): void => { this.geoPopupVisible = false; })
          }
          .width('78%')
          .padding({ left: 18, right: 18, top: 18, bottom: 14 })
          .backgroundColor('#16191F')
          .borderRadius(18)
          .alignItems(HorizontalAlign.Center)
        }
        .width('100%').height('100%')
        .justifyContent(FlexAlign.Center)
        .backgroundColor('rgba(0,0,0,0.55)')
        .onClick((): void => { this.geoPopupVisible = false; })
        .transition(this.popupFade)
      }

      // ★ USB 设备列表弹窗（照抄 Android 设备选择 Dialog）
      if (this.usbSheetVisible) {
        Column() {
          UsbDeviceSheet({
            devices: this.usbDevices,
            onConnect: (d: UsbCamInfo): void => { this.connectUsbDevice(d); },
            onRescan: (): void => { this.usbDevices = UsbDeviceScanner.scan(); },
            onClose: (): void => { this.usbSheetVisible = false; }
          })
        }
        .width('100%')
        .height('100%')
        .justifyContent(FlexAlign.End)
        .backgroundColor('rgba(0,0,0,0.55)')
        .onClick((): void => { this.usbSheetVisible = false; })
        .transition(this.popupFade)
      }

      // ★ 应用更新面板（点 HUD 版本胶囊弹出：当前版本/检查更新/自动检查/发布页）
      if (this.updateSheetVisible) {
        UpdateSheet({
          appVersion: this.appVersion,
          latestTag: this.updateInfo !== null ? this.updateInfo.tag : '',
          updateAvailable: this.updateAvailable,
          checking: this.updateChecking,
          lastCheckText: this.updateLastCheckText,
          autoCheck: this.updateAutoCheck,
          onClose: (): void => { this.updateSheetVisible = false; },
          onCheckNow: (): void => { this.checkUpdate(true); },
          onAutoCheckToggle: (): void => { this.toggleUpdateAutoCheck(); },
          onViewUpdate: (): void => {
            this.updateSheetVisible = false;
            this.updateDialogVisible = true;
          },
          onOpenReleases: (): void => { this.openReleasesPage(); }
        })
        .transition(this.sheetExitFade)
      }

      // ★ 更新弹窗（检查中/发现新版本/下载进度/失败重试四态居中卡片）
      if (this.updateDialogVisible) {
        UpdateDialog({
          tag: this.updateInfo !== null ? this.updateInfo.tag : '',
          versionName: this.updateInfo !== null ? this.updateInfo.name : '',
          notes: this.updateInfo !== null ? this.updateInfo.notes : '',
          sizeText: this.updateSizeText(),
          checking: this.updateChecking,
          downloading: this.updateDownloading,
          progressPct: this.updateProgressPct,
          errorMsg: this.updateErrorMsg,
          onUpdateNow: (): void => { this.startUpdateDownload(); },
          onSnooze: (): void => { this.snoozeUpdate(); },
          onSkip: (): void => { this.skipUpdate(); },
          onRetry: (): void => { this.checkUpdate(true); },
          onOpenReleases: (): void => { this.openReleasesPage(); },
          onCancelDownload: (): void => { this.cancelUpdateDownload(); },
          onClose: (): void => { this.closeUpdateDialog(); }
        })
        .transition(this.popupFade)
      }

      // ★ 相机权限引导门（v3.0.1，AGC 审核指南 7.17）：使用内置相机而相机权限
      //   未授权时显示本卡片——用户点击"开启摄像头"才弹系统授权框，之前任何
      //   时刻不申请权限；USB/UVC 外接摄像头即插即用不受此门限制
      if (this.camPermGateVisible) {
        Column() {
          Column() {
            Text($r('app.string.i_cam_gate_title'))
              .fontSize(20).fontColor('#FFFFFF').fontWeight(FontWeight.Bold)
            Text($r('app.string.i_cam_gate_body'))
              .fontSize(14).fontColor('#B8C0CC')
              .margin({ top: 16 })
              .lineHeight(22)
            Row({ space: 12 }) {
              Button($r('app.string.i_cam_gate_settings'))
                .fontSize(15).fontColor('#8E97A3').backgroundColor('rgba(255,255,255,0.10)')
                .borderRadius(22).height(44).layoutWeight(1)
                .onClick((): void => { this.openPermSettings(); })
              Button($r('app.string.i_cam_gate_btn'))
                .fontSize(15).fontColor('#003B44').backgroundColor('#00E5FF')
                .borderRadius(22).height(44).layoutWeight(1)
                .onClick((): void => { this.onGateEnableCamera(); })
            }
            .width('100%').margin({ top: 24 })
          }
          .width('86%')
          .padding({ left: 22, right: 22, top: 26, bottom: 22 })
          .backgroundColor('#16191F')
          .borderRadius(20)
          .alignItems(HorizontalAlign.Center)
        }
        .width('100%').height('100%')
        .justifyContent(FlexAlign.Center)
        .backgroundColor('rgba(0,0,0,0.55)')
        .transition(this.popupFade)
      }

      // ★ 隐私同意门（AGC 审核：同意前不申请任何权限、不初始化任何敏感能力）
      if (this.privacyVisible) {
        Column() {
          Column() {
            Text($r('app.string.privacy_title'))
              .fontSize(20).fontColor('#FFFFFF').fontWeight(FontWeight.Bold)
            Text($r('app.string.privacy_body'))
              .fontSize(14).fontColor('#B8C0CC')
              .margin({ top: 16 })
              .lineHeight(22)
            Row({ space: 12 }) {
              Button($r('app.string.privacy_decline'))
                .fontSize(15).fontColor('#8E97A3').backgroundColor('rgba(255,255,255,0.10)')
                .borderRadius(22).height(44).layoutWeight(1)
                .onClick((): void => { this.onPrivacyDecline(); })
              Button($r('app.string.privacy_agree'))
                .fontSize(15).fontColor('#003B44').backgroundColor('#00E5FF')
                .borderRadius(22).height(44).layoutWeight(1)
                .onClick((): void => { this.onPrivacyAgree(); })
            }
            .width('100%').margin({ top: 24 })
          }
          .width('86%')
          .padding({ left: 22, right: 22, top: 26, bottom: 22 })
          .backgroundColor('#16191F')
          .borderRadius(20)
          .alignItems(HorizontalAlign.Center)
        }
        .width('100%').height('100%')
        .justifyContent(FlexAlign.Center)
        .backgroundColor('#0B0D10')
        .transition(this.popupFade)
      }
    }
    .width('100%').height('100%').backgroundColor('#000')
  }
}
