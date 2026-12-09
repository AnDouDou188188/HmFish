// ╔═══════════════════════════════════════════════════════════════════════════╗
// ║ RecordSheet（RecordSheet.ets）—— 记录设置半模态弹窗                           ║
// ╠═══════════════════════════════════════════════════════════════════════════╣
// ║ 【组件职责】                                                                 ║
// ║  长按底部"记录"按钮弹出。配置录像行为三段：                                   ║
// ║   1. 随时保存按钮：未录像=开始录像；录像中=不等时长立即停止并保存              ║
// ║   2. 自动录像开关：识别到勾选类别/运动超阈值时按设定时长自动录                ║
// ║   3. 录像时长滑条 5~30 秒 step5（自动录像的单段时长）                         ║
// ║                                                                              ║
// ║ 【数据流（与 Index.ets 的交互契约）】                                         ║
// ║  isRecording/autoRecordOn/recordDurationSec 由 Index 下发；操作经回调        ║
// ║  上抛（Index 控制 AVRecorder 启停与落盘相册）；时长滑条本地缓冲，             ║
// ║  松手才提交，避免拖动被父状态回写打断                                         ║
// ╚═══════════════════════════════════════════════════════════════════════════╝
/**
 * 记录设置弹窗：随时保存（开始/立即保存当前录像）、自动录像开关、
 * 录像时长 5~30 秒滑动选择
 * 样式照抄 MotionSheet：底部弹窗 + 操作按钮 + 开关行 + 滑条 + 完成按钮
 * 触发音效已挪到识别设置（ModelSheet）
 */
// ★ RecordSheet：记录设置弹窗主体（随时保存/自动录像开关/时长滑条三段）
import { curves } from '@kit.ArkUI';

@Component
export struct RecordSheet {
  // ★ 当前状态（Index 持有真值下发）：是否录像中/自动录像开关/自动录像单段时长（秒）
  @Prop isRecording: boolean = false;
  @Prop autoRecordOn: boolean = false;
  @Prop recordDurationSec: number = 10;

  // ── 交互回调：关闭/随时保存（开始或立即保存）/自动录像开关/时长提交（松手才触发） ──
  onClose?: () => void;
  onSaveNow?: () => void;
  onAutoRecordToggle?: () => void;
  onDurationChange?: (sec: number) => void;

  @State appear: boolean = false;
  // ★ 滑条本地缓冲：拖动期间只更新本地值，松手才提交父组件
  @State localDurationSec: number = 10;

  // ★ 入场：时长本地缓冲对齐父状态；延时 30ms 置 appear 触发淡入动画
  aboutToAppear(): void {
    this.localDurationSec = this.recordDurationSec;
    setTimeout(() => { this.appear = true; }, 30);
  }

  build() {
    Stack({ alignContent: Alignment.Bottom }) {
      // ── 全屏半透明遮罩：appear 驱动 220ms 淡入，点击任意处关闭 ──
      Column()
        .width('100%').height('100%')
        .backgroundColor(this.appear ? 'rgba(0,0,0,0.5)' : 'rgba(0,0,0,0)')
        .animation({ duration: 220, curve: curves.springCurve(0, 1, 200, 22) })
        .onClick(() => this.onClose?.())

      // ── 底部面板容器：淡入入场（AGC 转场规范：淡入淡出+弹簧曲线，禁位移），限高 82% ──
      Column() {
        Row()
          .width(42).height(4).borderRadius(2)
          .backgroundColor('rgba(255,255,255,0.25)')
          .margin({ top: 10 })

        Row() {
          Text($r('app.string.rs_title')).fontSize(17).fontColor('#FFFFFF').fontWeight(FontWeight.Bold)
          Blank()
          Text('✕').fontSize(15).fontColor('#8E97A3')
            .padding({ left: 14, right: 14, top: 6, bottom: 6 })
            .onClick(() => this.onClose?.())
        }
        .width('100%')
        .padding({ left: 20, right: 10, top: 12 })

        // ★ 确认配置置顶：不用滑到底部就能关弹窗
        Button($r('app.string.c_confirm'))
          .width('92%').height(40)
          .margin({ top: 10 })
          .fontSize(14).fontWeight(FontWeight.Bold)
          .fontColor('#062A33')
          .backgroundColor(Color.Transparent)
          .linearGradient({
            angle: 90,
            colors: [['#00E5FF', 0], ['#4DF0FF', 1]]
          })
          .borderRadius(20)
          .onClick(() => this.onClose?.())

        // ── 配置内容区：随时保存大按钮 / 自动录像开关行 / 时长滑条 ──
        Column() {
          // ★ 随时保存：未录像=开始录像；录像中=不等时长、立即停止并保存
          Button(this.isRecording ? $r('app.string.rs_save_now') : $r('app.string.rs_start'))
            .width('100%').height(44)
            .margin({ top: 14 })
            .fontSize(15).fontWeight(FontWeight.Bold)
            .fontColor(this.isRecording ? '#FFFFFF' : '#062A33')
            .backgroundColor(Color.Transparent)
            .linearGradient({
              angle: 90,
              colors: this.isRecording
                ? [['#FF5252', 0], ['#FF7853', 1]]
                : [['#00E5FF', 0], ['#4DF0FF', 1]]
            })
            .borderRadius(22)
            .onClick(() => this.onSaveNow?.())

          Row({ space: 8 }) {
            Text($r('app.string.rs_auto')).fontSize(14).fontColor('#EDEFF2').fontWeight(FontWeight.Medium)
            Text(this.autoRecordOn ? $r('app.string.c_on') : $r('app.string.c_off')).fontSize(11)
              .fontColor(this.autoRecordOn ? '#00E5FF' : '#6E7681')
            Blank()
            Toggle({ type: ToggleType.Switch, isOn: this.autoRecordOn })
              .selectedColor('#00E5FF')
              .onChange((isOn: boolean) => {
                if (isOn !== this.autoRecordOn) this.onAutoRecordToggle?.();
              })
          }
          .width('100%')
          .margin({ top: 18 })

          Row({ space: 6 }) {
            Text('⏱').fontSize(13).fontColor('#00E5FF')
            Text($r('app.string.rs_duration')).fontSize(14).fontColor('#EDEFF2').fontWeight(FontWeight.Bold)
            Blank()
            Text(`${this.localDurationSec.toFixed(0)}秒`)
              .fontSize(13).fontColor('#00E5FF').fontWeight(FontWeight.Bold)
          }
          .width('100%')
          .margin({ top: 16, bottom: 10 })

          Row({ space: 10 }) {
            Text($r('app.string.rs_5s')).fontSize(10).fontColor('#8E97A3')
            Slider({ value: this.localDurationSec, min: 5, max: 30, step: 5 })
              .layoutWeight(1)
              .selectedColor('#00E5FF')
              .trackColor('rgba(255,255,255,0.15)')
              .blockColor('#FFFFFF')
              .onChange((v: number, mode: SliderChangeMode) => {
                this.localDurationSec = v;
                if (mode === SliderChangeMode.End || mode === SliderChangeMode.Click) {
                  this.onDurationChange?.(v);
                }
              })
            Text($r('app.string.rs_30s')).fontSize(10).fontColor('#8E97A3')
          }
          .width('100%')

          Text($r('app.string.rs_desc'))
            .fontSize(10).fontColor('#8E97A3')
            .width('100%').margin({ top: 8 })
        }
        .width('100%')
        .padding({ left: 20, right: 20, bottom: 30 })
      }
      .width('100%')
      .constraintSize({ maxHeight: '82%' })
      .backgroundColor('#16191F')
      .borderRadius({ topLeft: 24, topRight: 24 })
      .opacity(this.appear ? 1 : 0)
      .animation({ duration: 280, curve: curves.springCurve(0, 1, 200, 22) })
    }
    .width('100%').height('100%')
  }
}
