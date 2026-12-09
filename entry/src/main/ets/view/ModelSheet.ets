// ╔═══════════════════════════════════════════════════════════════════════════╗
// ║ ModelSheet（ModelSheet.ets）—— 识别设置半模态弹窗                             ║
// ╠═══════════════════════════════════════════════════════════════════════════╣
// ║ 【组件职责】                                                                 ║
// ║  长按底部"识别"或顶部 YOLO 徽标弹出。集中管理 YOLO 识别相关配置：             ║
// ║   1. YOLO 识别总开关 + 置信度阈值滑条（5%~95% step5）                        ║
// ║   2. 语音播报开关/音量滑条 + 识别结果朗读独立开关（默认关）                   ║
// ║   3. 触发音效：自动录像触发提示音（默认内置/可选自定义 MP3/可试听/可恢复默认） ║
// ║   4. 识别模型横向卡片列表：点击切换（Index 负责热加载）                       ║
// ║   5. 自动录像类别勾选（LabelChip 流式布局，勾选即触发自动录像）               ║
// ║                                                                              ║
// ║ 【数据流（与 Index.ets 的交互契约）】                                         ║
// ║  models/labels 由 Index 从 ModelManager 取出下发；所有修改经 onXxx 回调      ║
// ║  上抛（Index 落盘 + 热更新）；置信度/音量滑条本地缓冲，松手才提交             ║
// ╚═══════════════════════════════════════════════════════════════════════════╝
// ★ 识别设置弹窗：YOLO 模型选择、自动录像类别、置信度阈值、
//   语音播报/识别朗读/触发音效（画面增强/识别框/人脸已迁至画面设置弹窗）
import { ModelInfo } from '../common/ModelManager';
import { curves } from '@kit.ArkUI';

/**
 * 识别设置弹窗：模型切换、自动录像类别勾选、置信度阈值
 */
// ★ ModelSheet：识别设置弹窗主体（开关/阈值/语音/音效/模型/类别六段）
@Component
export struct ModelSheet {
  // ★ 模型与类别数据（Index 下发）：可选模型列表/当前模型 id/当前模型类别名列表/
  //   已勾选类别下标集合/置信度阈值（0~1，滑条按百分比展示与缓冲）
  @Prop models: ModelInfo[] = [];
  @Prop currentModelId: string = '';
  @Prop labels: string[] = [];
  @Prop checkedLabels: number[] = [];
  @Prop confThresh: number = 0.25;
  @Prop yoloEnabled: boolean = true;
  // ★ 触发音效：自动录像触发时的提示音（默认内置报警音，可选自定义 MP3，可试听）
  @Prop recordSoundOn: boolean = true;
  @Prop recordSoundName: string = '';
  // ★ 画中画后台识别：退出应用后以悬浮窗继续相机预览+YOLO 识别（录像/播报不停）
  @Prop pipEnabled: boolean = false;

  // ── 交互回调：关闭/选模型/勾类别/阈值提交/各开关切换/音效选择·试听·恢复 ──
  onClose?: () => void;
  onSelectModel?: (id: string) => void;
  onToggleLabel?: (idx: number) => void;
  onConfChange?: (v: number) => void;
  onYoloToggle?: () => void;
  onSoundToggle?: () => void;
  onPickSound?: () => void;
  onPreviewSound?: () => void;
  onResetSound?: () => void;
  onPipToggle?: () => void;

  @State appear: boolean = false;
  // ★ 滑条本地缓冲：拖动期间只更新本地值，松手才提交父组件
  @State localConfPct: number = 25;

  // ★ 入场：百分比本地缓冲对齐父状态；延时 30ms 置 appear 触发淡入动画
  aboutToAppear(): void {
    this.localConfPct = this.confThresh * 100;
    setTimeout(() => { this.appear = true; }, 30);
  }

  // ★ 类别是否勾选：checkedLabels 存的是类别在 labels 中的下标
  private isChecked(idx: number): boolean {
    return this.checkedLabels.indexOf(idx) >= 0;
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

  // ★ 模型卡片：名称 + "模型id · 输入尺寸px"；当前模型青色高亮底 + ✓ 前缀
  @Builder
  ModelCard(m: ModelInfo) {
    Column({ space: 5 }) {
      Row({ space: 4 }) {
        if (m.id === this.currentModelId) {
          Text('✓').fontSize(12).fontColor('#00E5FF').fontWeight(FontWeight.Bold)
        }
        Text(m.name).fontSize(13)
          .fontColor(m.id === this.currentModelId ? '#FFFFFF' : '#B7BDC7')
          .fontWeight(m.id === this.currentModelId ? FontWeight.Bold : FontWeight.Normal)
      }
      Text(`${m.id} · ${m.inputSize}px`).fontSize(10)
        .fontColor(m.id === this.currentModelId ? '#00E5FF' : '#6E7681')
    }
    .alignItems(HorizontalAlign.Start)
    .padding({ left: 14, right: 14, top: 11, bottom: 11 })
    .borderRadius(12)
    .backgroundColor(m.id === this.currentModelId ? 'rgba(0,229,255,0.12)' : 'rgba(255,255,255,0.05)')
    .border({
      width: 1.2,
      color: m.id === this.currentModelId ? '#00E5FF' : 'rgba(255,255,255,0.08)'
    })
    .onClick(() => this.onSelectModel?.(m.id))
  }

  // ★ 类别勾选芯片：勾选显示 ✓ + 青色实底；外层 Flex 流式布局自动换行排布
  @Builder
  LabelChip(name: string, idx: number) {
    Row({ space: 4 }) {
      if (this.isChecked(idx)) {
        Text('✓').fontSize(11).fontColor('#FFFFFF').fontWeight(FontWeight.Bold)
      }
      Text(name).fontSize(12)
        .fontColor(this.isChecked(idx) ? '#FFFFFF' : '#B7BDC7')
    }
    .padding({ left: 10, right: 10, top: 6, bottom: 6 })
    .borderRadius(14)
    .backgroundColor(this.isChecked(idx) ? '#0090AC' : 'rgba(255,255,255,0.06)')
    .border({
      width: 1,
      color: this.isChecked(idx) ? '#00E5FF' : 'rgba(255,255,255,0.08)'
    })
    .margin(3)
    .onClick(() => this.onToggleLabel?.(idx))
  }

  build() {
    Stack({ alignContent: Alignment.Bottom }) {
      // ── 全屏半透明遮罩：appear 驱动 220ms 淡入，点击任意处关闭 ──
      Column()
        .width('100%').height('100%')
        .backgroundColor(this.appear ? 'rgba(0,0,0,0.5)' : 'rgba(0,0,0,0)')
        .animation({ duration: 220, curve: curves.springCurve(0, 1, 200, 22) })
        .onClick(() => this.onClose?.())

      // ── 底部面板容器：淡入入场（AGC 转场规范：淡入淡出+弹簧曲线，禁位移），限高 82%，滚动区自适应 ──
      Column() {
        Row()
          .width(42).height(4).borderRadius(2)
          .backgroundColor('rgba(255,255,255,0.25)')
          .margin({ top: 10 })

        Row() {
          Text($r('app.string.ms_title')).fontSize(17).fontColor('#FFFFFF').fontWeight(FontWeight.Bold)
          Blank()
          Text('✕').fontSize(15).fontColor('#8E97A3')
            .padding({ left: 14, right: 14, top: 6, bottom: 6 })
            .onClick(() => this.onClose?.())
        }
        .width('100%')
        .padding({ left: 20, right: 10, top: 12 })

        // ★ 确认配置置顶（滚动区外常显）：不用滑到底部就能关弹窗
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

        // ── 滚动配置区：内容超一屏时纵向滚动，条目多也不撑爆面板 ──
        Scroll() {
          Column() {
            // ── YOLO 识别总开关行 ──
            Row({ space: 8 }) {
              Text($r('app.string.ms_yolo')).fontSize(14).fontColor('#EDEFF2').fontWeight(FontWeight.Medium)
              Text(this.yoloEnabled ? $r('app.string.c_on') : $r('app.string.c_off')).fontSize(11)
                .fontColor(this.yoloEnabled ? '#00E5FF' : '#6E7681')
              Blank()
              Toggle({ type: ToggleType.Switch, isOn: this.yoloEnabled })
                .selectedColor('#00E5FF')
                .onChange((isOn: boolean) => {
                  if (isOn !== this.yoloEnabled) this.onYoloToggle?.();
                })
            }
            .width('100%')
            .margin({ top: 12 })

            // ── 置信度阈值滑条：5%~95% step5，松手才按 0~1 提交父组件 ──
            Row({ space: 6 }) {
              Text('◐').fontSize(13).fontColor('#00E5FF')
              Text($r('app.string.ms_conf')).fontSize(14).fontColor('#EDEFF2').fontWeight(FontWeight.Bold)
              Blank()
              Text(`${this.localConfPct.toFixed(0)}%`)
                .fontSize(13).fontColor('#00E5FF').fontWeight(FontWeight.Bold)
            }
            .width('100%')
            .margin({ top: 16, bottom: 10 })
            Row({ space: 10 }) {
              Text('5%').fontSize(10).fontColor('#8E97A3')
              Slider({ value: this.localConfPct, min: 5, max: 95, step: 5 })
                .layoutWeight(1)
                .selectedColor('#00E5FF')
                .trackColor('rgba(255,255,255,0.15)')
                .blockColor('#FFFFFF')
                .onChange((v: number, mode: SliderChangeMode) => {
                  this.localConfPct = v;
                  if (mode === SliderChangeMode.End || mode === SliderChangeMode.Click) {
                    this.onConfChange?.(v / 100);
                  }
                })
              Text('95%').fontSize(10).fontColor('#8E97A3')
            }
            .width('100%')

            // ★ 触发音效：自动录像触发时播放提示音（可自定义 MP3、可试听）
            Row({ space: 8 }) {
              Text('🔔').fontSize(14).fontColor('#00E5FF')
              Text($r('app.string.ms_sound')).fontSize(14).fontColor('#EDEFF2').fontWeight(FontWeight.Bold)
              Text(this.recordSoundOn ? $r('app.string.c_on') : $r('app.string.c_off')).fontSize(11)
                .fontColor(this.recordSoundOn ? '#00E5FF' : '#6E7681')
              Blank()
              Toggle({ type: ToggleType.Switch, isOn: this.recordSoundOn })
                .selectedColor('#00E5FF')
                .onChange((isOn: boolean) => {
                  if (isOn !== this.recordSoundOn) this.onSoundToggle?.();
                })
            }
            .width('100%')
            .margin({ top: 20 })

            if (this.recordSoundOn) {
              Row({ space: 8 }) {
                Text('♪').fontSize(13).fontColor('#00E5FF')
                Text($r('app.string.ms_cur_sound')).fontSize(12).fontColor('#B7BDC7')
                Text(this.recordSoundName.length > 0 ? this.recordSoundName : $r('app.string.c_sound_default'))
                  .fontSize(12).fontColor(this.recordSoundName.length > 0 ? '#00E5FF' : '#8E97A3')
                  .constraintSize({ maxWidth: 92 })
                  .maxLines(1)
                  .textOverflow({ overflow: TextOverflow.Ellipsis })
                  .layoutWeight(1)
                // ★ 试听：播放当前音效（自定义 MP3 或默认提示音）
                Button($r('app.string.c_preview'))
                  .fontSize(12).fontColor('#062A33').backgroundColor('#00E5FF')
                  .borderRadius(12).height(28)
                  .onClick((): void => { this.onPreviewSound?.(); })
                Button($r('app.string.ms_pick_mp3'))
                  .fontSize(12).fontColor('#D7DAE1').backgroundColor('rgba(255,255,255,0.08)')
                  .borderRadius(12).height(28)
                  .onClick((): void => { this.onPickSound?.(); })
                if (this.recordSoundName.length > 0) {
                  Button($r('app.string.ms_reset'))
                    .fontSize(12).fontColor('#8E97A3').backgroundColor('rgba(255,255,255,0.08)')
                    .borderRadius(12).height(28)
                    .onClick((): void => { this.onResetSound?.(); })
                }
              }
              .width('100%')
              .margin({ top: 12 })

              Text($r('app.string.ms_sound_desc'))
                .fontSize(10).fontColor('#8E97A3')
                .width('100%').margin({ top: 6 })
            }

            // ★ 画中画后台识别：退出 App 后以悬浮小窗继续预览+识别，
            //   录像/语音播报/自动录像不中断（需系统"自动启动画中画"开关配合）
            Row({ space: 8 }) {
              Text('▤').fontSize(14).fontColor('#00E5FF')
              Text($r('app.string.ms_pip')).fontSize(14).fontColor('#EDEFF2').fontWeight(FontWeight.Bold)
              Text(this.pipEnabled ? $r('app.string.c_on') : $r('app.string.c_off')).fontSize(11)
                .fontColor(this.pipEnabled ? '#00E5FF' : '#6E7681')
              Blank()
              Toggle({ type: ToggleType.Switch, isOn: this.pipEnabled })
                .selectedColor('#00E5FF')
                .onChange((isOn: boolean) => {
                  if (isOn !== this.pipEnabled) this.onPipToggle?.();
                })
            }
            .width('100%')
            .margin({ top: 20 })

            Text($r('app.string.ms_pip_desc'))
              .fontSize(10).fontColor('#8E97A3')
              .width('100%').margin({ top: 6 })

            // ── 识别模型横向列表：点卡片切换模型（Index 负责卸载/热加载） ──
            this.SectionTitle('◆', $r('app.string.ms_model'), $r('app.string.ms_tap_switch'))

            Scroll() {
              Row({ space: 10 }) {
                ForEach(this.models, (m: ModelInfo) => {
                  this.ModelCard(m)
                }, (m: ModelInfo) => `${m.id}_${m.id === this.currentModelId ? 1 : 0}`)
              }
              .padding({ right: 10 })
            }
            .scrollable(ScrollDirection.Horizontal)
            .scrollBar(BarState.Off)
            .width('100%')

            // ── 自动录像类别勾选：勾选后画面出现所选类别即自动录像并保存相册 ──
            Row({ space: 6 }) {
              Text('◉').fontSize(13).fontColor('#00E5FF')
              Text($r('app.string.ms_autorec_cat')).fontSize(14).fontColor('#EDEFF2').fontWeight(FontWeight.Bold)
              Blank()
              Text(this.checkedLabels.length > 0 ? $r('app.string.ms_selected_fmt', this.checkedLabels.length) : $r('app.string.c_not_selected'))
                .fontSize(11).fontColor('#8E97A3')
            }
            .width('100%')
            .margin({ top: 20, bottom: 10 })
            if (this.labels.length === 0) {
              Text($r('app.string.ms_no_cat')).fontSize(11).fontColor('#8E97A3')
                .width('100%').textAlign(TextAlign.Center).padding(10)
            } else {
              Column({ space: 0 }) {
                Text($r('app.string.ms_autorec_desc'))
                  .fontSize(10).fontColor('#8E97A3').margin({ bottom: 6 })
                Flex({ wrap: FlexWrap.Wrap }) {
                  ForEach(this.labels, (name: string, idx: number) => {
                    this.LabelChip(name, idx)
                  }, (name: string, idx: number) => `${idx}_${name}_${this.isChecked(idx) ? 1 : 0}`)
                }
                .width('100%')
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
