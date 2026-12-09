// ╔═══════════════════════════════════════════════════════════════════════════╗
// ║ PictureSheet（PictureSheet.ets）—— 画面设置半模态弹窗                         ║
// ╠═══════════════════════════════════════════════════════════════════════════╣
// ║ 【组件职责】                                                                 ║
// ║  点顶部"画面"徽标弹出。集中管理"画面长什么样"与"画不画框"：                    ║
// ║   1. 显示识别框和文字开关（只管画不画，识别/朗读/自动录像不受影响）            ║
// ║   2. 画面增强（USB + 手机前后置全部相机生效）：                                ║
// ║      亮度/锐度/对比度/饱和度四滑条 + 水下推荐值一键恢复（不占算力）            ║
// ║                                                                              ║
// ║ 【数据流（与 Index.ets 的交互契约）】                                         ║
// ║  全部 @Prop 下发 + onXxx 上抛（Index 落盘并热更新 native 管线）；             ║
// ║  四个滑条各自本地缓冲、松手提交；"完成"按钮 commitAndClose 兜底提交当前        ║
// ║  模式全部滑条值（防拖动中断丢值）再关闭弹窗                                   ║
// ╚═══════════════════════════════════════════════════════════════════════════╝
// ★ 画面设置弹窗：识别框/文字开关、画面增强（模式 + 亮度/锐度/对比度/饱和度滑条
//   + 恢复水下默认值）
// ★ PictureSheet：画面设置弹窗主体（显示开关/增强模式条件分段渲染）
import { curves } from '@kit.ArkUI';

@Component
export struct PictureSheet {
  // ★ 识别框/标签画面显示开关：关闭后画面干净不画框/文字（识别与自动录像不受影响）
  @Prop drawBoxesOn: boolean = true;
  // ★ 画面增强（USB + 手机前后置全部相机生效）：模式 0关/1标准增强
  //   （亮度+锐度+对比度+饱和度）
  @Prop usbBrightness: number = 0;
  @Prop usbSharpness: number = 0;
  @Prop usbContrast: number = 0;
  @Prop usbSaturation: number = 0;
  @Prop usbEnhanceMode: number = 0;
  // ── 交互回调：关闭/画框开关/模式切换/四滑条提交/水下默认值 ──
  onClose?: () => void;
  onDrawBoxesToggle?: () => void;
  onUsbModeChange?: (m: number) => void;
  onUsbBrightnessChange?: (v: number) => void;
  onUsbSharpnessChange?: (v: number) => void;
  onUsbContrastChange?: (v: number) => void;
  onUsbSaturationChange?: (v: number) => void;
  onUsbResetDefaults?: () => void;

  @State appear: boolean = false;
  // ★ 滑条本地缓冲：拖动期间只更新本地值，松手才提交父组件
  @State localUsbBright: number = 0;
  @State localUsbSharp: number = 0;
  @State localUsbContrast: number = 0;
  @State localUsbSaturation: number = 0;

  // ★ 入场：四个滑条本地缓冲对齐父状态；延时 30ms 置 appear 触发淡入动画
  aboutToAppear(): void {
    this.localUsbBright = this.usbBrightness;
    this.localUsbSharp = this.usbSharpness;
    this.localUsbContrast = this.usbContrast;
    this.localUsbSaturation = this.usbSaturation;
    setTimeout(() => { this.appear = true; }, 30);
  }

  // ★ 完成：提交增强模式全部本地滑条值（兜底防拖动中断丢值）并关闭弹窗
  commitAndClose(): void {
    if (this.usbEnhanceMode === 1) {
      if (this.localUsbBright !== this.usbBrightness) this.onUsbBrightnessChange?.(this.localUsbBright);
      if (this.localUsbSharp !== this.usbSharpness) this.onUsbSharpnessChange?.(this.localUsbSharp);
      if (this.localUsbContrast !== this.usbContrast) this.onUsbContrastChange?.(this.localUsbContrast);
      if (this.localUsbSaturation !== this.usbSaturation) this.onUsbSaturationChange?.(this.localUsbSaturation);
    }
    this.onClose?.();
  }

  // ★ 分区标题行：图标 + 标题 + 右侧补充说明（extra 为空不渲染占位）
  @Builder
  SectionTitle(icon: string, title: ResourceStr, extra: ResourceStr) {
    Row({ space: 6 }) {
      Text(icon).fontSize(13).fontColor('#00E5FF')
      Text(title).fontSize(14).fontColor('#EDEFF2').fontWeight(FontWeight.Bold)
      Blank()
      Text(extra).fontSize(11).fontColor('#8E97A3')
    }
    .width('100%')
    .margin({ top: 20, bottom: 10 })
  }

  // ★ USB 增强模式 pill：选中高亮，点击切换（0关/1标准增强）
  @Builder
  UsbModePill(label: ResourceStr, mode: number) {
    Text(label)
      .fontSize(12)
      .fontColor(this.usbEnhanceMode === mode ? '#FFFFFF' : '#B7BDC7')
      .fontWeight(this.usbEnhanceMode === mode ? FontWeight.Bold : FontWeight.Normal)
      .padding({ left: 12, right: 12, top: 7, bottom: 7 })
      .backgroundColor(this.usbEnhanceMode === mode ? 'rgba(0,229,255,0.22)' : 'rgba(255,255,255,0.07)')
      .borderRadius(14)
      .border({
        width: this.usbEnhanceMode === mode ? 1 : 0.5,
        color: this.usbEnhanceMode === mode ? '#00E5FF' : 'rgba(255,255,255,0.15)'
      })
      .margin({ right: 8, bottom: 8 })
      .onClick(() => {
        if (mode !== this.usbEnhanceMode) this.onUsbModeChange?.(mode);
      })
  }

  build() {
    Stack({ alignContent: Alignment.Bottom }) {
      // ── 全屏半透明遮罩：appear 驱动 220ms 淡入，点击任意处关闭 ──
      Column()
        .width('100%').height('100%')
        .backgroundColor(this.appear ? 'rgba(0,0,0,0.5)' : 'rgba(0,0,0,0)')
        .animation({ duration: 220, curve: curves.springCurve(0, 1, 200, 22) })
        .onClick(() => this.onClose?.())

      // ── 底部面板容器：淡入入场（AGC 转场规范：淡入淡出+弹簧曲线，禁位移），限高 82%，底部"完成"常显 ──
      Column() {
        Row()
          .width(42).height(4).borderRadius(2)
          .backgroundColor('rgba(255,255,255,0.25)')
          .margin({ top: 10 })

        Row() {
          Text($r('app.string.ps_title')).fontSize(17).fontColor('#FFFFFF').fontWeight(FontWeight.Bold)
          Blank()
          Text('✕').fontSize(15).fontColor('#8E97A3')
            .padding({ left: 14, right: 14, top: 6, bottom: 6 })
            .onClick(() => this.onClose?.())
        }
        .width('100%')
        .padding({ left: 20, right: 10, top: 12 })

        // ── 滚动配置区：按 usbEnhanceMode 条件渲染 关闭说明 / 增强四滑条 ──
        Scroll() {
          Column() {
            // ★ 画面显示：识别框和文字开关（关闭后画面干净不画框/文字）
            Row({ space: 8 }) {
              Text('🎛').fontSize(14).fontColor('#00E5FF')
              Text($r('app.string.ps_boxes')).fontSize(14).fontColor('#EDEFF2').fontWeight(FontWeight.Bold)
              Text(this.drawBoxesOn ? $r('app.string.c_on') : $r('app.string.c_off')).fontSize(11)
                .fontColor(this.drawBoxesOn ? '#00E5FF' : '#6E7681')
              Blank()
              Toggle({ type: ToggleType.Switch, isOn: this.drawBoxesOn })
                .selectedColor('#00E5FF')
                .onChange((isOn: boolean) => {
                  if (isOn !== this.drawBoxesOn) this.onDrawBoxesToggle?.();
                })
            }
            .width('100%')
            .margin({ top: 12 })

            Text($r('app.string.ps_boxes_desc'))
              .fontSize(10).fontColor('#8E97A3')
              .width('100%').margin({ top: 6 })

            // ★ 画面增强：USB + 手机前后置全部相机生效（关/标准增强）
            this.SectionTitle('▣', $r('app.string.ps_enhance'), $r('app.string.ps_all_cams'))

            Flex({ wrap: FlexWrap.Wrap, alignItems: ItemAlign.Center }) {
              this.UsbModePill($r('app.string.c_opt_off'), 0)
              this.UsbModePill($r('app.string.ps_nonai'), 1)
            }
            .width('100%')
            .margin({ top: 12, bottom: 2 })

            if (this.usbEnhanceMode === 0) {
              Text($r('app.string.ps_enh_off_desc'))
                .fontSize(10).fontColor('#8E97A3')
                .width('100%').margin({ top: 6 })
            } else {
              Text($r('app.string.ps_nonai_desc'))
                .fontSize(10).fontColor('#8E97A3')
                .width('100%').margin({ top: 6 })

              // ★ 恢复默认值（水下场景优化）：一键回到推荐参数（清晰优先，饱和度适度）
              Row({ space: 8 }) {
                Text('💧').fontSize(13).fontColor('#00E5FF')
                Text($r('app.string.ps_uw_hint'))
                  .fontSize(10).fontColor('#8E97A3').layoutWeight(1)
                Text($r('app.string.ps_reset')).fontSize(12).fontColor('#00E5FF').fontWeight(FontWeight.Bold)
                  .padding({ left: 12, right: 12, top: 6, bottom: 6 })
                  .backgroundColor('rgba(0,229,255,0.15)')
                  .borderRadius(12)
                  .border({ width: 1, color: 'rgba(0,229,255,0.5)' })
                  .onClick(() => {
                    // 本地滑条立即跳到默认值 + 提交父组件
                    this.localUsbBright = 15;
                    this.localUsbSharp = 60;
                    this.localUsbContrast = 20;
                    this.localUsbSaturation = 10;
                    this.onUsbResetDefaults?.();
                  })
              }
              .width('100%')
              .margin({ top: 10, bottom: 2 })

              Row({ space: 6 }) {
                Text('☀').fontSize(13).fontColor('#00E5FF')
                Text($r('app.string.ps_brightness')).fontSize(14).fontColor('#EDEFF2').fontWeight(FontWeight.Bold)
                Blank()
                Text(this.localUsbBright > 0 ? `+${this.localUsbBright.toFixed(0)}` :
                  `${this.localUsbBright.toFixed(0)}`)
                  .fontSize(13).fontColor('#00E5FF').fontWeight(FontWeight.Bold)
              }
              .width('100%')
              .margin({ top: 14, bottom: 8 })

              Row({ space: 10 }) {
                Text($r('app.string.ps_darker')).fontSize(10).fontColor('#8E97A3')
                Slider({ value: this.localUsbBright, min: -50, max: 50, step: 5 })
                  .layoutWeight(1)
                  .selectedColor('#00E5FF')
                  .trackColor('rgba(255,255,255,0.15)')
                  .blockColor('#FFFFFF')
                  .onChange((v: number, mode: SliderChangeMode) => {
                    this.localUsbBright = v;
                    // ★ 松手提交：立即生效并保存
                    if (mode === SliderChangeMode.End || mode === SliderChangeMode.Click) {
                      this.onUsbBrightnessChange?.(v);
                    }
                  })
                Text($r('app.string.ps_brighter')).fontSize(10).fontColor('#8E97A3')
              }
              .width('100%')

              Row({ space: 6 }) {
                Text('🔺').fontSize(13).fontColor('#00E5FF')
                Text($r('app.string.ps_sharpness')).fontSize(14).fontColor('#EDEFF2').fontWeight(FontWeight.Bold)
                Blank()
                Text(this.localUsbSharp > 0 ? `+${this.localUsbSharp.toFixed(0)}` : $r('app.string.c_opt_off'))
                  .fontSize(13).fontColor(this.localUsbSharp > 0 ? '#00E5FF' : '#6E7681')
                  .fontWeight(FontWeight.Bold)
              }
              .width('100%')
              .margin({ top: 16, bottom: 8 })

              Row({ space: 10 }) {
                Text($r('app.string.ps_soft')).fontSize(10).fontColor('#8E97A3')
                Slider({ value: this.localUsbSharp, min: 0, max: 100, step: 5 })
                  .layoutWeight(1)
                  .selectedColor('#00E5FF')
                  .trackColor('rgba(255,255,255,0.15)')
                  .blockColor('#FFFFFF')
                  .onChange((v: number, mode: SliderChangeMode) => {
                    this.localUsbSharp = v;
                    if (mode === SliderChangeMode.End || mode === SliderChangeMode.Click) {
                      this.onUsbSharpnessChange?.(v);
                    }
                  })
                Text($r('app.string.ps_sharp_strong')).fontSize(10).fontColor('#8E97A3')
              }
              .width('100%')

              Row({ space: 6 }) {
                Text('◐').fontSize(13).fontColor('#00E5FF')
                Text($r('app.string.ps_contrast')).fontSize(14).fontColor('#EDEFF2').fontWeight(FontWeight.Bold)
                Blank()
                Text(this.localUsbContrast > 0 ? `+${this.localUsbContrast.toFixed(0)}` :
                  (this.localUsbContrast < 0 ? `${this.localUsbContrast.toFixed(0)}` : $r('app.string.c_opt_off')))
                  .fontSize(13).fontColor(this.localUsbContrast !== 0 ? '#00E5FF' : '#6E7681')
                  .fontWeight(FontWeight.Bold)
              }
              .width('100%')
              .margin({ top: 16, bottom: 8 })

              Row({ space: 10 }) {
                Text($r('app.string.ps_low')).fontSize(10).fontColor('#8E97A3')
                Slider({ value: this.localUsbContrast, min: -50, max: 50, step: 5 })
                  .layoutWeight(1)
                  .selectedColor('#00E5FF')
                  .trackColor('rgba(255,255,255,0.15)')
                  .blockColor('#FFFFFF')
                  .onChange((v: number, mode: SliderChangeMode) => {
                    this.localUsbContrast = v;
                    if (mode === SliderChangeMode.End || mode === SliderChangeMode.Click) {
                      this.onUsbContrastChange?.(v);
                    }
                  })
                Text($r('app.string.ps_high')).fontSize(10).fontColor('#8E97A3')
              }
              .width('100%')

              Row({ space: 6 }) {
                Text('🎨').fontSize(13).fontColor('#00E5FF')
                Text($r('app.string.ps_saturation')).fontSize(14).fontColor('#EDEFF2').fontWeight(FontWeight.Bold)
                Blank()
                Text(this.localUsbSaturation > 0 ? `+${this.localUsbSaturation.toFixed(0)}` :
                  (this.localUsbSaturation < 0 ? `${this.localUsbSaturation.toFixed(0)}` : $r('app.string.c_opt_off')))
                  .fontSize(13).fontColor(this.localUsbSaturation !== 0 ? '#00E5FF' : '#6E7681')
                  .fontWeight(FontWeight.Bold)
              }
              .width('100%')
              .margin({ top: 16, bottom: 8 })

              Row({ space: 10 }) {
                Text($r('app.string.ps_plain')).fontSize(10).fontColor('#8E97A3')
                Slider({ value: this.localUsbSaturation, min: -50, max: 50, step: 5 })
                  .layoutWeight(1)
                  .selectedColor('#00E5FF')
                  .trackColor('rgba(255,255,255,0.15)')
                  .blockColor('#FFFFFF')
                  .onChange((v: number, mode: SliderChangeMode) => {
                    this.localUsbSaturation = v;
                    if (mode === SliderChangeMode.End || mode === SliderChangeMode.Click) {
                      this.onUsbSaturationChange?.(v);
                    }
                  })
                Text($r('app.string.ps_vivid')).fontSize(10).fontColor('#8E97A3')
              }
              .width('100%')
            }
          }
          .width('100%')
          .padding({ left: 20, right: 20, bottom: 30 })
        }
        .scrollBar(BarState.Off)
        .width('100%')
        .layoutWeight(1)
        .align(Alignment.Center)

        // ★ 底部固定"完成"按钮：提交当前模式全部滑条值并关闭
        Column() {
          Row() {
            Text($r('app.string.ps_done'))
              .fontSize(15)
              .fontColor('#06131A')
              .fontWeight(FontWeight.Bold)
          }
          .justifyContent(FlexAlign.Center)
          .width('100%')
          .height(46)
          .backgroundColor('#00E5FF')
          .borderRadius(23)
          .onClick(() => this.commitAndClose())
        }
        .width('100%')
        .padding({ left: 20, right: 20, top: 8, bottom: 22 })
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
