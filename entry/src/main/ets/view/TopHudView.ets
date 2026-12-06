// ╔═══════════════════════════════════════════════════════════════════════════╗
// ║ TopHudView（TopHudView.ets）—— 顶部 HUD 状态条                                ║
// ╠═══════════════════════════════════════════════════════════════════════════╣
// ║ 【组件职责】                                                                 ║
// ║  屏幕顶部半透明状态条，集中展示运行状态并聚合功能入口：                        ║
// ║   第 1 行（常显）：HUD 折叠徽标 + 模型名 + hud 透明度滑条 + 置信度 + 电池     ║
// ║   折叠区（collapsed 控制显隐）：摄像头切换胶囊 / 三功能徽标                   ║
// ║     （YOLO·能耗·画面）/ YOLO 合并结果 / 运动等级 /                            ║
// ║     水深读数与历史                                                            ║
// ║   录像时另有红点"正在录像 m:ss"横幅（随 hudOpacity）                          ║
// ║                                                                              ║
// ║ 【数据流（与 Index.ets 的交互契约）】                                         ║
// ║  全部状态 @Prop 由 Index 下发（识别结果经 VisionController 节流合并）；        ║
// ║  开关/弹窗入口/透明度经 onXxx 回调上抛；localOpacity 本地缓冲切断 @Prop        ║
// ║  回写回路（否则拖动滑条会被父状态回写打断/回跳）；collapsed 为本地折叠态      ║
// ║                                                                              ║
// ║ 【关键契约】                                                                 ║
// ║  根容器 hitTestBehavior(Transparent)：本容器 100%×100% 全屏，               ║
// ║  Default 会响应全屏命中测试并阻塞所有低 z 兄弟节点（预览触摸层/捏合缩放）     ║
// ╚═══════════════════════════════════════════════════════════════════════════╝
// ★ 顶部 HUD：合并结果/计数/相机信息等顶部状态展示
import { Merged } from '../common/Types';

// ★ 水深历史记录：最近 N 次读数+时间戳，读数不被下一次覆盖丢失
export interface DepthRecord {
  cm: number;
  time: string;
}

// ★ TopHudView：顶部 HUD 主体（第一行常显 + collapsed 控制折叠区显隐）
@Component
export struct TopHudView {
  // ★ 基础状态：当前摄像头位（0后置/1前置/2USB）/USB 是否在连/各功能开关/HUD 整体透明度
  @Prop cameraPosition: number;
  @Prop usbConnected: boolean;
  @Prop yoloEnabled: boolean;
  @Prop hudOpacity: number;
  // ★ HUD 顶部偏移：状态栏安全区高度+小间距（父组件按窗口安全区计算传入）
  @Prop hudTopOffset: number = 44;
  // ★ 识别与传感数据（Index 节流合并后下发）：YOLO 合并结果列表/
  //   运动等级(0~1)/水深当前读数(cm)
  @Prop mergedList: Merged[];
  @Prop motionLevel: number;
  @Prop motionEnabled: boolean;
  @Prop depthEnabled: boolean;
  @Prop depthCm: number;
  // ★ 最近 3 次水深记录（时间+读数）：避免读数被下一次刷新覆盖丢失
  @Prop depthHistory: DepthRecord[] = [];
  @Prop modelName: string = '';
  @Prop confThresh: number = 0.25;
  // ★ 电池电量：置信度旁显示（-1 表示未取到不显示）；充电中显示 ⚡
  @Prop batterySoc: number = -1;
  @Prop batteryCharging: boolean = false;
  @Prop motionSens: number = 0.35;
  @Prop isRecording: boolean = false;
  @Prop recordSec: number = -1;
  @Prop recBlink: boolean = true;
  // ★ 切换/加载中：禁用相机选择，防止状态错乱（HUD 不选中其他摄像头）
  @Prop busy: boolean = false;
  // ★ 能耗模式：0省电/1标准/2性能/3自定义（胶囊显示当前档位，点击弹设置）
  @Prop powerMode: number = 1;
  // ★ 画面增强模式（画面徽标按设置变色区分）：0关/1非AI/2 AI增强
  @Prop usbEnhanceMode: number = 0;
  // ★ 应用版本与更新：版本胶囊（电池旁，点击弹更新面板）；
  //   有新版本时胶囊变青色"⤓ 新版本"，否则灰色 v2.1
  @Prop appVersion: string = '';
  @Prop updateAvailable: boolean = false;

  // ── 与 Index 的交互回调：选摄像头/各功能开关（短按）与长按弹设置/
  //    透明度实时提交/各弹窗入口 ──
  onCameraSelect?: (pos: number) => void;
  // ★ 画面设置胶囊：USB 增强/识别框统一入口
  onShowPictureSheet?: () => void;
  onYoloToggle?: () => void;
  // ★ YOLO 长按：弹出与底部"识别"长按相同的识别设置菜单
  onYoloLongPress?: () => void;
  onOpacityChange?: (v: number) => void;
  onShowPowerSheet?: () => void;
  // ★ 版本胶囊点击：弹出应用更新面板（检查更新/自动检查/新版本下载）
  onShowUpdateSheet?: () => void;
  // ★ 语言切换胶囊（HUD 徽标旁）：显示目标语言标签（'EN'/'中'），点击回调 Index 切换中英
  @Prop langLabel: string = 'EN';
  onLangToggle?: () => void;

  // ★ 透明度滑条本地缓冲：滑条绑本地值切断 @Prop 回写回路（否则拖动会被打断/回跳），
  //   拖动中实时提交父组件（HUD 背景即时变化）
  @State localOpacity: number = 0.45;
  // ★ HUD 折叠：点模型名前的 HUD 徽标切换；折叠时只显示第一行（模型名+透明度滑条）
  @State collapsed: boolean = false;

  // ★ 入场：透明度滑条本地缓冲对齐父状态（拖动期间以本地值为准）
  aboutToAppear(): void {
    this.localOpacity = this.hudOpacity;
  }

  // ★ 录像秒数格式化为 m:ss
  private fmtSec(): string {
    const s = Math.max(0, this.recordSec);
    const m = Math.floor(s / 60);
    const r = s % 60;
    return `${m < 10 ? '0' + m : m}:${r < 10 ? '0' + r : r}`;
  }

  // ★ 能耗档位文案：0省电/1标准/2性能/3自定义
  private powerLabel(): Resource {
    if (this.powerMode === 0) return $r('app.string.p_saver');
    if (this.powerMode === 2) return $r('app.string.p_perf');
    if (this.powerMode === 3) return $r('app.string.p_custom');
    return $r('app.string.p_standard');
  }

  // ★ 能耗胶囊底色：档位配色（省电绿/标准蓝/性能橙/自定义紫）
  private powerBg(): string {
    if (this.powerMode === 0) return 'rgba(52,199,89,0.75)';
    if (this.powerMode === 2) return 'rgba(255,149,0,0.75)';
    if (this.powerMode === 3) return 'rgba(175,82,222,0.75)';
    return 'rgba(10,132,255,0.75)';
  }

  build() {
    Stack() {
      // ★ HUD 紧凑化：间距/内边距整体收紧，减少对画面的遮挡
        Column({ space: 7 }) {
        // ── 录像横幅：红点闪烁 + "正在录像 m:ss"（仅录像时显示） ──
        if (this.isRecording) {
          Row({ space: 5 }) {
            Row().width(7).height(7).borderRadius(3.5)
              .backgroundColor(this.recBlink ? '#FF3B30' : 'rgba(255,59,48,0.25)')
            Text($r('app.string.h_rec_banner', this.fmtSec()))
              .fontSize(11).fontColor('#FF8A80').fontWeight(FontWeight.Bold)
          }
          .padding({ left: 10, right: 10, top: 3, bottom: 3 })
          .borderRadius(9)
          .backgroundColor('rgba(255,59,48,0.14)')
          .border({ width: 1, color: 'rgba(255,59,48,0.45)' })
          .width('100%').justifyContent(FlexAlign.Center)
          .opacity(this.hudOpacity)
        }

        // ── 第一行（常显，折叠时也保留）：HUD 折叠徽标 / 模型名 /
        //    hud 透明度滑条 / 置信度 / 电池 ──
        Row({ space: 5 }) {
          // ★ HUD 徽标（模型名前）：点击折叠/展开整个 HUD；折叠时只留第一行
          Row({ space: 3 }) {
            Text('HUD').fontSize(9).fontColor('#FFFFFF').fontWeight(FontWeight.Bold)
            Text(this.collapsed ? '▸' : '▾')
              .fontSize(10).fontColor('#FFFFFF').fontWeight(FontWeight.Bold)
          }
          .padding({ left: 5, right: 5, top: 2, bottom: 2 })
          .borderRadius(8)
          .backgroundColor('rgba(0,229,255,0.22)')
          .border({ width: 1, color: 'rgba(0,229,255,0.55)' })
          .opacity(this.hudOpacity)
          .onClick(() => { this.collapsed = !this.collapsed; })

          // ★ 语言切换胶囊（HUD 徽标旁）：点击在中/英间切换，全界面即时跟随；
          //   标签显示目标语言（中文界面显示"EN"，英文界面显示"中"）；
          //   背景色随当前界面语言状态化：中文界面青色系、英文界面橙色系，
          //   切换瞬间背景色突变，当前语言状态一目了然
          Text(this.langLabel)
            .fontSize(9).fontColor('#FFFFFF').fontWeight(FontWeight.Bold)
            .padding({ left: 6, right: 6, top: 2, bottom: 2 })
            .borderRadius(8)
            .backgroundColor(this.langLabel === '中' ? 'rgba(255,149,0,0.55)' : 'rgba(0,229,255,0.45)')
            .border({ width: 1, color: this.langLabel === '中' ? 'rgba(255,149,0,0.9)' : 'rgba(0,229,255,0.8)' })
            .onClick(() => { this.onLangToggle?.(); })

          // ★ 透明度滑条（第一排）：标签精简为"透明度"3 字，拖动实时生效，% 值常显
          Text($r('app.string.h_hud_alpha')).fontSize(9).fontColor('#FFFFFF')
            .padding({ left: 6, right: 6, top: 2, bottom: 2 })
            .borderRadius(7).backgroundColor('rgba(0,0,0,0.5)')
          Slider({ value: this.localOpacity, min: 0.0, max: 0.95, step: 0.05 })
            .width(46)
            .trackThickness(2)
            .blockSize({ width: 8, height: 8 })
            .selectedColor('#FFFFFF')
            .trackColor('rgba(0,0,0,0.5)')
            .blockColor('#FFFFFF')
            .onChange((v: number) => {
              this.localOpacity = v;
              this.onOpacityChange?.(v);
            })
          Text(`${Math.round(this.localOpacity * 100)}%`)
            .fontSize(9).fontColor('#FFFFFF').fontWeight(FontWeight.Bold)
            .width(30).textAlign(TextAlign.End)
          Text($r('app.string.h_conf', `${Math.round(this.confThresh * 100)}%`))
            .fontSize(10).fontColor('#FFFFFF').fontWeight(FontWeight.Bold)
            .opacity(this.hudOpacity)
          // ★ 剩余电池电量（置信度旁）：充电中 ⚡；低电量(≤20%)红色提醒
          if (this.batterySoc >= 0) {
            Text(`${this.batteryCharging ? '⚡' : '🔋'}${this.batterySoc}%`)
              .fontSize(10)
              .fontColor(this.batteryCharging ? '#FFD60A' :
                (this.batterySoc <= 20 ? '#FF6B5E' : '#FFFFFF'))
              .fontWeight(FontWeight.Bold)
              .opacity(this.hudOpacity)
          }
          // ★ 版本/更新胶囊（电池旁）：有新版本青色"⤓ 新版本"，否则灰色 v2.1；
          //   点击弹应用更新面板（检查更新/下载安装包）
          Text(this.updateAvailable ? $r('app.string.h_new_version') : `v${this.appVersion}`)
            .fontSize(9).fontWeight(FontWeight.Bold)
            .fontColor(this.updateAvailable ? '#062A33' : '#B7BDC7')
            .padding({ left: 6, right: 6, top: 2, bottom: 2 })
            .borderRadius(7)
            .backgroundColor(this.updateAvailable ? '#00E5FF' : 'rgba(255,255,255,0.10)')
            .opacity(this.hudOpacity)
            .onClick((): void => { this.onShowUpdateSheet?.(); })
        }.width('100%')

        // ★ 折叠态：以下整块隐藏，只留第一行（HUD 徽标切换）
        if (!this.collapsed) {
      Column({ space: 7 }) {
        Row({ space: 8 }) {
          // ★ 每类摄像头独立配色：USB=橙、后置=蓝、前置=紫；
          //   文案明确是哪个摄像头；选中样式对齐"运动"开启态（半透明彩色底+彩边+彩字）
          this.camPill($r('app.string.h_cam_usb'), 2, '#FF9500', 'rgba(255,149,0,0.28)')
          this.camPill($r('app.string.h_cam_back'), 0, '#0A84FF', 'rgba(10,132,255,0.28)')
          this.camPill($r('app.string.h_cam_front'), 1, '#AF52DE', 'rgba(175,82,222,0.28)')
        }.justifyContent(FlexAlign.SpaceEvenly).width('100%')

        Row({ space: 6 }) {
          // ★ 三徽标统一规格：固定高 28、同圆角/边框、平分整行宽度，仅配色区分；
          //   开关态由背景色表达（绿=开/白=关），不再显示 ✓/✗ 前缀，降低密集感
          Row({ space: 2 }) {
            // ★ 徽标显示真实模型名（如 yolo26m/fishm，由文件名去掉分辨率后缀派生）；
            //   未加载时回退 YOLO
            Text(this.modelName.length > 0 ? this.modelName : 'YOLO').fontSize(10).fontColor('#FFFFFF').fontWeight(FontWeight.Bold)
          }
          .height(28)
          .padding({ left: 2, right: 2 })
          .borderRadius(9)
          .border({ width: 1, color: 'rgba(255,255,255,0.15)' })
          .backgroundColor(this.yoloEnabled ? '#34C759' : 'rgba(255,255,255,0.1)')
          .layoutWeight(1)
          .justifyContent(FlexAlign.Center)
          // ★ YOLO 与底部"识别"一致：短按=开关，长按=弹出识别设置菜单
          .gesture(GestureGroup(GestureMode.Exclusive,
            TapGesture().onAction(() => this.onYoloToggle?.()),
            LongPressGesture({ repeat: false, duration: 500 })
              .onAction(() => this.onYoloLongPress?.())
          ))

          // ★ 能耗模式徽标：显示当前档位（省电/标准/性能/自定义），点击弹设置
          Row({ space: 2 }) {
            Text('⚡').fontSize(10).fontColor('#FFFFFF')
            Text(this.powerLabel()).fontSize(10).fontColor('#FFFFFF').fontWeight(FontWeight.Bold)
          }
          .height(28)
          .padding({ left: 2, right: 2 })
          .borderRadius(9)
          .border({ width: 1, color: 'rgba(255,255,255,0.15)' })
          .backgroundColor(this.powerBg())
          .layoutWeight(1)
          .justifyContent(FlexAlign.Center)
          .onClick(() => this.onShowPowerSheet?.())

          // ★ 画面设置徽标：按增强模式变色变字区分（灰=关/青=非AI增强/紫=AI增强），
          //   一眼看出当前画面增强档位，点开弹设置
          Row({ space: 2 }) {
            Text('⚙').fontSize(10).fontColor('#FFFFFF')
            Text(this.usbEnhanceMode === 2 ? $r('app.string.h_pic_ai') : (this.usbEnhanceMode === 1 ? $r('app.string.h_pic_enh') : $r('app.string.h_pic')))
              .fontSize(10).fontColor('#FFFFFF').fontWeight(FontWeight.Bold).maxLines(1)
          }
          .height(28)
          .padding({ left: 2, right: 2 })
          .borderRadius(9)
          .border({
            width: 1,
            color: this.usbEnhanceMode === 2 ? 'rgba(191,90,242,0.8)' :
              (this.usbEnhanceMode === 1 ? 'rgba(0,229,255,0.55)' : 'rgba(255,255,255,0.15)')
          })
          .backgroundColor(this.usbEnhanceMode === 2 ? 'rgba(191,90,242,0.6)' :
            (this.usbEnhanceMode === 1 ? 'rgba(0,229,255,0.5)' : 'rgba(255,255,255,0.1)'))
          .layoutWeight(1)
          .justifyContent(FlexAlign.Center)
          .onClick(() => this.onShowPictureSheet?.())
        }.width('100%').alignItems(VerticalAlign.Center)

        // ── YOLO 合并结果（最多显示 4 类）：彩点 + 类名 + 数量 + 平均置信度 ──
        if (this.yoloEnabled && this.mergedList.length > 0) {
          Divider().color('rgba(255,255,255,0.1)').margin({ top: 1, bottom: 1 })
          Column({ space: 2 }) {
            ForEach(this.mergedList.slice(0, 4), (item: Merged) => {
              Row({ space: 5 }) {
                Row().width(5).height(5).borderRadius(2.5)
                  .backgroundColor(['#FF3B30', '#34C759', '#0A84FF', '#FF9500'][item.label % 4])
                Text(item.dname).fontSize(11).fontColor('#FFF').fontWeight(FontWeight.Bold).layoutWeight(1)
                Text(`x${item.count}`).fontSize(10).fontColor('#FFFFFF').fontWeight(FontWeight.Bold)
                Text(`${(item.avgScore * 100).toFixed(0)}%`).fontSize(10).fontColor('#FFFFFF').fontWeight(FontWeight.Bold)
              }.width('100%')
            },
              // ★ 核心修复：把动态变化的值（count 和 score）拼进 Key 里
              // 这样一旦数字变了，ArkUI 就会认为这是一个“新元素”，强制重绘！
              // dname 也入 Key：语言切换（中⇄英）时类名变化强制重绘
              (item: Merged, idx: number) => `${idx}_${item.count}_${item.avgScore.toFixed(2)}_${item.dname}`)
          }.width('100%')
        }

        Divider().color('rgba(255,255,255,0.1)').margin({ top: 1, bottom: 1 })

        // ── 运动等级：数值行（越阈值变红点）+ 阈值刻度进度条（越线即触发） ──
        if (this.motionEnabled) {
          Row({ space: 5 }) {
            Row().width(5).height(5).borderRadius(2.5)
              .backgroundColor(this.motionLevel >= this.motionSens ? '#FF3B30' : '#34C759')
            Text($r('app.string.h_motion')).fontSize(10).fontColor('#FFF')
            // ★ 灵敏度跟在"运动"后面：方便查看当前触发阈值（不用进设置页）
            Text($r('app.string.h_sens', `${Math.round(this.motionSens * 100)}%`))
              .fontSize(9).fontColor('rgba(255,255,255,0.65)')
            Blank()
            Text(`${Math.round(this.motionLevel * 100)}%`)
              .fontSize(10).fontColor('#FFF').fontWeight(FontWeight.Bold)
          }.width('100%')

          // ★ 进度条上叠加灵敏度阈值刻度：当前运动值越过刻度即触发
          Stack({ alignContent: Alignment.Start }) {
            Row().width('100%').height(3).borderRadius(1.5).backgroundColor('rgba(255,255,255,0.2)')
            Row().width(`${this.motionLevel * 100}%`).height(3).borderRadius(1.5).backgroundColor('#FF3B30')
            Row().width(1.5).height(9)
              .backgroundColor('#FFFFFF')
              .position({ x: `${this.motionSens * 100}%`, y: -3 })
          }.width('100%')
        }

        // ── 水深：当前读数行 + 最近 3 次历史记录（最新在上，可回看） ──
        if (this.depthEnabled) {
          Column() {
            Row({ space: 5 }) {
              Row().width(5).height(5).borderRadius(2.5)
                .backgroundColor('#00BFFF')
              Text($r('app.string.h_depth')).fontSize(10).fontColor('#FFF')
              Blank()
              Text(`${this.depthCm.toFixed(0)} cm`)
                .fontSize(10).fontColor('#FFF').fontWeight(FontWeight.Bold)
            }.width('100%')

            // ★ 最近 3 次水深记录+时间：最新在上，读数历史可回看
            ForEach(this.depthHistory, (r: DepthRecord) => {
              Row({ space: 5 }) {
                Text(r.time).fontSize(9).fontColor('rgba(255,255,255,0.5)')
                Blank()
                Text(`${r.cm.toFixed(0)} cm`).fontSize(9).fontColor('rgba(160,220,255,0.85)')
              }.width('100%')
            }, (r: DepthRecord) => `${r.time}_${r.cm}`)
          }.width('100%')
        }
        }
        .width('100%')
        .opacity(this.hudOpacity)
        }
      }
      // ★ 顶部菜单：100% 全宽、无边框；顶部偏移=状态栏安全区高度+小间距，
      //   不覆盖系统信号/电量等信息栏
      .width('100%')
      .padding({ left: 10, right: 10, top: 2, bottom: 8 })
      .position({ x: 0, y: this.hudTopOffset })

    }
    .width('100%').height('100%')
    // ★ 必须 Transparent：本容器 100%×100% 全屏，Default 会响应全屏命中测试
    //   并阻塞所有低 z 兄弟节点（预览触摸覆盖层/捏合缩放）——真机注入实证：
    //   HUD 内元素点击正常、覆盖层 onClick 从不触发，根因即在此
    .hitTestBehavior(HitTestMode.Transparent)
  }

  // ★ 摄像头切换胶囊：选中半透明彩色底+彩边+彩字（每类专属配色）；
  //   busy（切换/加载中）或 USB 未连接时半透明禁点，防止状态错乱
  @Builder
  camPill(text: ResourceStr, pos: number, activeColor: string, activeBg: string) {
    Row({ space: 4 }) {
      if (this.cameraPosition !== pos) Row().width(5).height(5).borderRadius(2.5).backgroundColor('#8E8E93')
      Text(text).fontSize(11)
        .fontColor(this.cameraPosition === pos ? activeColor : '#8E8E93')
        .fontWeight(FontWeight.Bold)
    }
    // ★ 选中样式与"运动"开启的胶囊一致：半透明彩色底 + 彩色描边 + 彩色字（每类保留专属配色）
    .padding({ left: 10, right: 10, top: 4, bottom: 4 })
    .borderRadius(13)
    .backgroundColor(this.cameraPosition === pos ? activeBg : 'rgba(0,0,0,0.55)')
    .border({ width: 1, color: this.cameraPosition === pos ? activeColor : 'rgba(255,255,255,0.25)' })
    .opacity(this.busy ? 0.45 : (pos === 2 && !this.usbConnected ? 0.45 : 1.0))
    .onClick(() => {
      // ★ 切换/加载期间禁点：不响应、不改变选中态
      if (this.busy) return;
      this.onCameraSelect?.(pos);
    })
  }
}
