# HmFish — 鸿蒙智能探鱼相机 / Smart Fishing Camera for HarmonyOS

![Version](https://img.shields.io/badge/version-3.0.1-blue) ![Platform](https://img.shields.io/badge/platform-HarmonyOS%20NEXT-green) ![Offline](https://img.shields.io/badge/inference-100%25%20on--device-orange)

> **v3.0 USB 水下探鱼摄像头为核心 + 商店合规重构 / USB underwater camera first & store-compliance rework**：核心定位全面强化——**UVC USB 外接探鱼摄像头即插即用**（usbManager 授权 + usbfs fd 注入内嵌 libuvc 直开摄像头，绕过系统相机服务对部分 UVC 设备的兼容性问题）：插入自动授权连接并切换画面，冷启动/回前台检测到摄像头在位同样自动切换，拔出自动回退手机后置；5s/10s 帧看门狗（无帧提示→断开回退）与 UVC 诊断日志落盘 · **自训练 21 种淡水鱼模型 + YOLO 80 类通用模型**（水鸟、船只、风筝等水面目标在探鱼语境下同样计入识别与计数，视为鱼群活动信号）· 识别到目标**自动告警录像**（提示音 + 录像自动存相册）· **首启动合规重构**：先弹《隐私政策》同意弹窗，点击同意后才首次申请相机/麦克风权限（位置权限首次定位时才申请），不同意则退出应用，未同意前不启动任何敏感能力 · 全界面中英双语 · 新增相册按钮 + 录像缩略图（PhotoViewPicker 免权限方案，录像结束 AVImageGenerator 自动抽帧更新缩略图）· **移除语音（播报/命令/唤醒词）、人脸识别、OCR/表格识别等非核心功能**（模型与资源瘦身约 300MB，聚焦探鱼核心，且不涉及任何生物识别敏感能力）· 修复插入 USB 摄像头后重启应用的 native 闪退（libuvc 停流竞态 UAF，SIGSEGV，三处修复 + 真机反复重启验证）
>
> **v3.0 puts the USB underwater camera front and center & reworks store compliance**: the core use case is now first-class — **plug-and-play UVC USB fishing cameras** (usbManager authorization + usbfs fd injection into the bundled libuvc, bypassing the system camera service's compatibility gaps with some UVC devices): plugging in auto-authorizes, connects and switches to the USB view; a camera present at cold start or on return-to-foreground auto-switches too; unplugging falls back to the rear camera — guarded by a 5s/10s frame watchdog (hint → disconnect+fallback) with UVC diagnostic logs written to disk · **self-trained 21-species freshwater-fish model + YOLO 80-class general model** (water-surface objects like birds, boats and kites also count toward detection and counting in the fish-finding context, treated as fish-activity signals) · **auto alarm recording** on detection (alert sound + video saved to the gallery) · **compliant first launch**: a privacy-policy consent dialog now appears before anything else — camera/microphone permissions are only requested after the user agrees (location only at first fix); declining exits the app, and no sensitive capability starts before consent · fully bilingual UI (Chinese ⇄ English) · new gallery button + video thumbnail (permission-free PhotoViewPicker; AVImageGenerator auto-extracts the first frame after each recording) · **removed non-core features** (voice broadcast/commands/wake word, face analysis, OCR/table recognition — ~300MB of models and assets slimmed, no biometric capabilities involved) · fixed the native crash on app restart with a USB camera attached
>
> **v2.3 全面中英双语 / Full bilingual UI (Chinese ⇄ English)**：全界面 i18n —— 三份资源目录（base / zh_CN / en_US）覆盖全部文本（HUD、底部面板、九个设置 Sheet、结果弹窗、更新面板、位置弹窗、人脸详情卡、AI 修复/人脸分析面板与所有 toast），HUD 徽标行新增语言胶囊一键中英切换（`i18n.System.setAppPreferredLanguage` 即时生效并持久化，重启自动恢复）· YOLO 类别名双语（每个模型配中英两份 labels，HUD 徽标与预览画框标签随界面语言切换：`yolo26m` 80 类 / `fishm` 21 种淡水鱼；TTS 播报保持中文）· USB/相机连接、表格识别计时、相册 AI 修复全流程文案、自动录像理由等动态文案全部本地化 · 语音层（TTS 播报、语音命令、唤醒词）为中文引擎，保持中文不翻译。
>
> **v2.3 full bilingual UI (Chinese ⇄ English)**: complete i18n — three resource directories (base / zh_CN / en_US) cover every string (HUD, bottom panel, all nine settings sheets, result popups, update panel, geo popup, face detail card, the album AI-restore / face-analysis panels and every toast), and a new language pill in the HUD row toggles Chinese ⇄ English instantly (`i18n.System.setAppPreferredLanguage`, persisted and restored on restart) · bilingual YOLO class names (each model ships Chinese + English label files; HUD badges and on-frame box labels follow the UI language for `yolo26m`'s 80 classes and `fishm`'s 21 freshwater species, while TTS stays Chinese) · dynamic strings localized throughout: USB/camera connection, table-recognition timer, the album AI-restore flow, and auto-record reasons · the voice layer (TTS broadcast, voice commands, wake word) is a Chinese engine and intentionally stays Chinese.

> **v2.2 画中画后台识别 + 应用内自动更新 + 语音命令 / PiP background, in-app updates & voice commands**：微信式画中画悬浮窗（按 Home 退出后相机预览 + YOLO 识别在小窗继续，录像/语音播报/自动录像不中断；小窗 HUD 芯片显示 REC 计时与识别计数，播放/暂停按钮控制推理；识别设置内一键开关，3s 看门狗兜底回退省电路径）· 应用内 GitHub 自动更新（每小时后台检查 + 24h 节流；发现新版本弹窗提示，支持稍后提醒 3 天/跳过此版本；流式下载断点续传 + 5 次自动重试，下载完成存到下载目录一键安装；GitHub 不可达时可打开发布页浏览器下载；HUD 电池旁版本胶囊 `v2.2` / `⤓ 新版本` 点击打开更新面板）· 离线语音命令（端侧识别 + 热词注入 + 拼音级模糊纠错 NLU + 多轮对话澄清/确认，语音控制全部功能："开始录像""截图""打开人脸识别""变焦两倍""省电模式"等，识别设置内开关，悬浮麦克风入口）
>
> **v2.2 WeChat-style PiP, in-app updates & voice commands**: picture-in-picture floating window keeps camera preview + YOLO detection alive after pressing Home (recording / voice broadcast / auto-record continue uninterrupted; PiP HUD chip shows REC timer and detection count; play/pause button toggles inference; one-tap switch in Detection Settings with a 3s watchdog falling back to the power-saving path) · in-app GitHub auto-updater (hourly background checks with 24h throttle; new-version dialog with 3-day snooze and skip-this-version; streaming download with HTTP Range resume and 5 auto-retries, saved to the Downloads folder for one-tap install; open-the-releases-page browser fallback when GitHub is unreachable; version pill `v2.2` / `⤓ 新版本` next to the battery in the HUD opens the update panel) · fully offline voice commands (on-device recognition + hotword injection + pinyin-level fuzzy-correction NLU + multi-turn clarify/confirm dialog controlling every feature — "start recording", "take a photo", "enable face recognition", "zoom 2x", "power saver"; switch in Detection Settings, floating-mic entry point)
>
> **v2.2 语音唤醒词 + AGC 上架合规加固 / Wake word + store-review compliance**（随 v2.2 一并发布 / shipped with v2.2）：自定义语音唤醒词（默认"钓鱼"，2~8 字可改，同音/口音/叠词均可唤醒；唤醒答"在呢"进入连续命令模式，一句可含多个命令批量执行——"开始录像然后截图"自动拆分，"完毕"/静音自动退出）· 后台 CPU 合规（退后台全停人脸轮询/预览就绪轮询/恢复进度循环/按压动画定时器，回前台自动恢复，后台 CPU 峰值 < 2%）· YOLO 结果变化签名去重（静止场景零分发零刷新，主线程零轮询负担）· 视觉规范合规（全部弹层 250ms 弹簧曲线淡入淡出转场，正文对比度 ≥4.5:1，最小字号 ≥9fp，沉浸式状态栏白字 + 顶部渐隐蒙层）· 新应用图标（分层图标）与应用名"我爱钓鱼"
>
> **v2.2 Wake word + store-review compliance** (shipped with v2.2): custom voice wake word (default "钓鱼"/"fishing", 2–8 chars, homophone/accent/reduplication tolerant; the app answers "在呢" and enters continuous command mode — one sentence can batch multiple commands, "start recording then take a photo" auto-splits, "done"/silence exits) · background-CPU compliance (face polling, preview-ready polling, restore-progress loop and press-animation timers all stop on backgrounding and resume on return; background CPU peak < 2%) · YOLO result change-signature dedup (zero dispatch and zero UI refresh on static scenes) · visual-review compliance (250 ms spring-curve fade transitions on every popup, body-text contrast ≥ 4.5:1, minimum font 9 fp, white immersive status bar with a top gradient scrim) · new layered app icon and app name "我爱钓鱼"

> **v2.1 OCR 提效与稳定性 / OCR efficiency & stability**：OpenCV5 静帧门控（64×64 缩略图比对，画面不变不重复推理）· OCR 自适应预处理（暗光 gamma 提亮 + 低对比度直方图裁剪拉伸，普通/票据两种模式共用，低质量帧识别率提升）· 推理前降采样长边 1024 · 模型切换不再卡死（释放引擎移出主线程，修复切换时 appfreeze 闪退）· 表格识别占用引擎时 OCR 自动让路（try-lock 跳过，不抢占 CPU）· OpenCV 线程池上限 4（与 YOLO/人脸/SR 线程预算隔离）· 画面徽标按增强模式变色区分（灰=关/青=增强/紫=AI）· PictureSheet"完成"按钮提交滑条并关闭
>
> **v2.1 OCR efficiency & stability**: OpenCV5 static-scene gating (64×64 thumbnail diff, no re-inference on unchanged frames) · adaptive OCR preprocessing (dark gamma boost + low-contrast histogram clip-stretch, shared by both OCR model sets) · pre-inference downscale to 1024 long side · no more appfreeze when switching OCR models (engine release moved off the main thread) · OCR worker yields to in-flight table recognition via try-lock · OpenCV thread pool capped at 4 (isolated budget vs YOLO/face/SR threads) · picture badge recolors by enhancement mode (gray=off / cyan=enhance / purple=AI) · PictureSheet "Done" button commits sliders and closes

> **v2.0 全面升级 / Major v2.0 upgrade**：OpenCV 4.12 → **5.1.0**（源码交叉编译，NEON/FP16 + carotene/KleidiCV 加速 HAL）· 全部相机 AI 画质修复层架构（超分细节 / AI 降噪 / 水下去浊 / 色彩还原，四参数独立调节）· 表格识别阶段事件实时预览 · 画面设置全部即时持久化 · 人脸全参数（年龄/颜值总分/7 分项）7 样本环形中值滤波稳定输出 · HUD 识别数据统一排序（人脸 → YOLO → OCR）· 位置行移入底部面板
>
> **v2.0 highlights**: OpenCV 4.12 → **5.1.0** (cross-compiled from source, NEON/FP16 + carotene/KleidiCV accelerated HAL) · repair-layer AI enhancement on all cameras (SR detail / AI denoise / underwater dehaze / color restore, four independent sliders) · staged live preview for table recognition · all picture settings persist instantly · every face parameter (age / beauty total / 7 sub-scores) stabilized with 7-sample ring-buffer median filtering · unified HUD data order (face → YOLO → OCR) · geo row moved into the bottom panel

**中文**

HmFish（我爱钓鱼）是一款**以 USB 水下探鱼摄像头（UVC）为核心**的 HarmonyOS NEXT 智能探鱼应用：USB 探鱼器即插即用（插入自动授权连接并切换画面，冷启动检测到在位也自动切换，拔出自动回退），配合自训练 **21 种淡水鱼识别模型**与 **YOLO 80 类通用模型**（水鸟、船只、风筝等水面目标在探鱼语境下同样计入识别与计数，视为鱼群活动信号），识别到目标可**自动告警录像**（提示音 + 录像存相册）。同时统一接入手机前后摄像头，内置 AI 画质增强（超分细节/降噪/水下去浊/色彩还原），并提供运动检测自动录像、水深估算、能耗档位等实用功能。全部推理在设备本地完成，无需联网，不依赖云端；应用不含人脸识别、语音识别等生物识别功能，不涉及敏感个人信息。

**English**

HmFish is a HarmonyOS NEXT fishing app **built around USB underwater fishing cameras (UVC)**: plug-and-play fish finders (plugging in auto-authorizes, connects and switches to the USB view; a camera present at cold start auto-switches too; unplugging falls back to the phone camera), paired with a **self-trained 21-species freshwater-fish model** and the **YOLO 80-class general model** (water-surface objects like birds, boats and kites also count toward detection and counting in the fish-finding context, treated as fish-activity signals), plus **auto alarm recording** on detection (alert sound + video saved to the gallery). The phone's front/rear cameras are unified in the same UI, alongside AI picture enhancement (SR detail / denoise / underwater dehaze / color restore), motion-triggered recording, water-depth estimation, and power presets. All inference runs locally on the device; no network or cloud service is required. The app contains no face or voice recognition — no biometric capabilities, no sensitive personal data.

---

## 功能总览 / Feature Overview

| 功能 / Feature | 说明 / Description |
|---|---|
| USB 水下探鱼摄像头 / USB underwater camera | **核心功能**：UVC USB 摄像头（探鱼器）即插即用——usbManager 授权 + usbfs fd 注入内嵌 libuvc 直开摄像头（绕过系统相机服务对部分 UVC 设备的兼容性问题）；插入自动授权连接并切换画面，冷启动/回前台检测到摄像头在位也自动切换，拔出自动回退手机后置；5s/10s 帧看门狗（无帧提示→断开回退）、UVC 诊断日志落盘 / **Core feature**: plug-and-play UVC USB fish finders — usbManager authorization + usbfs fd injection into the bundled libuvc (bypassing the system camera service's compatibility gaps); auto-authorize, connect and switch on plug-in, auto-switch at cold start / return-to-foreground when present, auto-fallback to the rear camera on unplug; 5s/10s frame watchdog (hint → disconnect+fallback), UVC diagnostic logs on disk |
| AI 目标检测 / AI object detection | 双模型可切换：自训练 Fish M（21 种淡水鱼：鲫鱼、鲤鱼、草鱼、鲢鱼、鳙鱼、青鱼、鲶鱼、黑鱼、黄颡鱼、罗非鱼、中华倒刺鲃、江团、马口鱼、翘嘴、溪石斑、泥鳅、白条、鳑鲏、麦穗鱼、虾虎鱼、食蚊鱼）与 YOLO 26M（80 类）；探鱼场景下水鸟、船只、风筝等水面目标同样计入识别与计数（鱼群活动信号）；识别框 + 计数标签 + 按类别自动告警录像 / Switchable dual models: self-trained Fish M (21 freshwater species) and YOLO 26M (80 classes); in the fish-finding context, water-surface objects like birds, boats and kites also count toward detection and counting (fish-activity signals); boxes + count labels + category-based alarm recording |
| 相册 / Gallery | 底部相册按钮一键打开系统图库浏览拍摄成果（PhotoViewPicker 免权限方案）；录像结束自动抽取首帧刷新缩略图（AVImageGenerator），拍照即存即显 / One-tap gallery button opens the system photo picker (permission-free PhotoViewPicker); each finished recording auto-extracts its first frame for the thumbnail (AVImageGenerator); captures show up instantly |
| AI 画质增强 / AI enhancement | 全部相机（USB + 手机前后置）生效：AI 档四模块独立调节 —— 超分细节（QuickSRNetMedium ×4）、AI 降噪（SR 引导联合双边滤波）、水下去浊（暗通道先验去雾）、色彩还原（灰世界白平衡），修复层异步合成帧率与推理解耦；或非 AI 的亮度/锐度/对比度/饱和度调节 + 水下场景一键默认值。全部画面设置（含 AI 四参数）改动即时持久化，重启自动恢复 / Works on all cameras (USB + phone front/rear): four independently adjustable AI modules — super-resolution detail (QuickSRNetMedium ×4), AI denoise (SR-guided joint bilateral filtering), underwater dehaze (dark-channel prior), and color restoration (gray-world white balance) — composited asynchronously with frame rate decoupled from inference; plus non-AI brightness/sharpness/contrast/saturation and one-tap underwater defaults. All picture settings (including the four AI parameters) persist instantly on change and restore on restart |
| 录像与拍照 / Recording & capture | 手动录像/拍照、定时录像、运动检测自动录像、识别类别自动录像、自定义触发音效 / Manual record/capture, timed recording, motion-triggered and detection-triggered auto recording, custom trigger sound |
| 运动检测 / Motion detection | 灵敏度可调；画面运动超阈值时 HUD 标红并自动录像 / Adjustable sensitivity; HUD highlights red and auto-records when motion exceeds the threshold |
| 水深估算 / Depth estimation | 入水→触底过程估算水深：水体特征确认 + 浑浊度/摄像头重量参数 + 数据线阻力减速模型 / Estimates depth during descent: water-feature confirmation + turbidity/camera-weight parameters + cable-drag deceleration model |
| HUD 信息栏 / HUD | 可折叠、透明度可调；模型名、相机信息、电池电量、录像计时、识别统计；位置地名行在底部面板变焦行上方 / Collapsible with adjustable opacity; model name, camera info, battery, record timer, detection stats; geo place-name row sits above the zoom row in the bottom panel |
| 能耗档位 / Power presets | 省电/平衡/性能三档（处理间隔），适合长时间挂机 / Power-saver / balanced / performance presets (processing interval) for long sessions |
| 画中画后台识别 / PiP background | 微信式悬浮小窗：按 Home 退出后预览+识别继续（录像/自动录像不中断），小窗 HUD 显示 REC 计时与识别计数，播放/暂停控制推理；识别设置内开关 / WeChat-style floating window: preview + detection keep running after Home (recording/auto-record continue), PiP HUD shows REC timer and detection count, play/pause toggles inference; switchable in Detection Settings |
| 应用内自动更新 / In-app updates | 每小时检查 GitHub Releases（24h 节流 + 稍后提醒/跳过版本）；新版本弹窗、断点续传下载（5 次自动重试）、存下载目录一键安装、浏览器兜底；HUD 版本胶囊入口 / Hourly GitHub Releases checks (24h throttle + snooze/skip); new-version dialog, resumable download (5 auto-retries), save-to-Downloads one-tap install, browser fallback; version pill in the HUD |
| 捏合变焦 / Pinch zoom | 预览区双指捏合调焦（硬件变焦），倍数持久化 / Two-finger pinch on the preview adjusts (hardware) zoom; the ratio persists |

---

## AI 能力详解 / AI Capabilities in Depth

### 内置模型 / Bundled Models

| 模型 / Model | 格式 / Format | 大小 / Size | 用途 / Purpose |
|---|---|---|---|
| yolo26m_640 | NCNN | 78 MB | 通用目标检测，80 类（人/车/动物/日用品等，COCO 类别）/ General object detection, 80 classes (people, vehicles, animals, everyday items — COCO) |
| fishm_640 | NCNN | 36 MB | 淡水鱼检测，21 种（鲫鱼、鲤鱼、草鱼、鲢鱼、鳙鱼、青鱼、鲶鱼、黑鱼、黄颡鱼、罗非鱼、中华倒刺鲃、江团、马口鱼、翘嘴、溪石斑、泥鳅、白条、鳑鲏、麦穗鱼、虾虎鱼、食蚊鱼）/ Freshwater-fish detection, 21 species |
| quicksrnetmedium | ONNX | 0.3 MB | AI 超分辨率（×4）/ AI super-resolution (×4) |

### 目标检测流水线 / Object-Detection Pipeline

**中文** 视频帧经 libyuv 转 RGBA 后进入 C++ 检测线程：letterbox 缩放到 640×640 → NCNN 前向 → NMS 去重 → 坐标逆映射回原图。识别结果以半透明彩框 + "类别 ×N" 计数标签叠加在预览上；HUD 显示实时统计。置信度阈值（5%~95%）可在"识别设置"中调节；勾选特定类别后，画面中出现该类别会自动触发录像并保存到相册。

**English** Frames are converted to RGBA via libyuv and fed to the native detection thread: letterbox to 640×640 → NCNN forward pass → NMS → inverse mapping back to the frame. Results are drawn as translucent colored boxes with "class ×N" count labels; the HUD shows live statistics. The confidence threshold (5%–95%) is adjustable in Detection Settings; selected categories can trigger automatic recording to the gallery.

### AI 画质增强（全部相机）/ AI Enhancement (All Cameras)

**中文** 画面增强对全部相机（USB 探鱼器 + 手机前后置）生效，共三档：关闭（原始画面）、非 AI（亮度/锐度/对比度/饱和度实时调节，不占用 AI 算力，附"恢复水下默认值"一键推荐参数）、AI 增强。AI 档采用"修复层"异步解耦架构，含四个独立调节、互不干扰的模块：① **超分细节**（QuickSRNetMedium ×4，细节层 delta 增益 0~220% 注入）；② **AI 降噪**（以超分输出为无噪引导图做联合双边滤波，抹平暗光噪点、保留真实边缘纹理）；③ **水下去浊**（暗通道先验去雾，对抗水下浑浊散射，提升透视感）；④ **色彩还原**（灰世界白平衡，拉回水下偏绿/偏蓝色偏、补偿红通道衰减）。相机线程每帧照常渲染基底（全帧率，永不因推理丢帧），SR 工作线程以自身节奏（约 2~7Hz）异步产出三张"修复层"快照（细节/降噪/去浊+色彩，显示分辨率、int8、软限幅），相机帧取最新层按龄衰减合成（窗口内全强度，之后 400ms 线性淡出），层间 65/35 时域混合消除闪烁；SR 网格分辨率自适应（2/4/8 倍增梯子，带滞回与死区防震荡），推理过慢时自动升档保流畅。去浊与色彩还原在微缩图（长边 128）上估计环境光，纯低频校正，时域天然稳定不闪烁。

**English** Enhancement applies to all cameras (USB fish finder + phone front/rear) with three modes: off (raw), non-AI (real-time brightness/sharpness/contrast/saturation, no AI cost, plus one-tap underwater defaults), and AI. The AI mode uses an asynchronous "repair-layer" architecture with four independently adjustable modules: ① **SR detail** (QuickSRNetMedium ×4, detail-layer delta injected at 0–220% gain); ② **AI denoise** (joint bilateral filtering guided by the noise-free SR output — smooths low-light noise while preserving true edges); ③ **underwater dehaze** (dark-channel-prior defogging that fights turbid-water scattering and improves depth perception); ④ **color restoration** (gray-world white balance that pulls back the green/blue underwater cast and compensates red-channel attenuation). The camera thread renders the base frame every time (full frame rate, never dropping frames for inference), while the SR worker produces three repair-layer snapshots (detail / denoise / dehaze+color, at display resolution, int8, soft-clamped) at its own pace (~2–7 Hz); each frame composites the latest layers with age-based fading (full strength within the window, then a 400 ms linear fade), and 65/35 temporal blending removes flicker. The SR grid adapts on a 2/4/8 ladder with hysteresis, stepping up automatically when inference falls behind. Dehaze and color are estimated on a tiny (128-px long side) thumbnail — pure low-frequency correction that is temporally stable by construction.

### 画中画后台识别 / Picture-in-Picture Background Detection

**中文** 在"识别设置"中开启"画中画后台识别"后，按 Home 键退出应用时相机管线不拆除，预览画面以画中画悬浮小窗继续显示（微信视频通话式体验）：YOLO 识别、录像、识别触发自动录像全部不中断。小窗内叠加 HUD 芯片（REC 红点 + 录像计时 + "鱼 N" 识别计数，1s 刷新），底部播放/暂停按钮控制识别推理的暂停与恢复（相机与录像不受影响）。回到应用后自动关闭小窗、恢复全屏预览；小窗被用户关闭且应用仍在后台时，自动走原省电释放路径（停管线、释放相机）。系统未开启"自动启动画中画"（设置 → 智慧多窗）时，3s 看门狗兜底回退省电路径，不会黑屏挂死。

**English** With "PiP background detection" enabled in Detection Settings, pressing Home no longer tears down the camera pipeline — the preview continues in a picture-in-picture floating window (WeChat video-call style): YOLO detection, recording, and detection-triggered auto recording all keep running. The PiP window overlays a HUD chip (REC dot + record timer + "fish N" detection count, refreshed every second), and its play/pause button toggles inference (camera and recording are unaffected). Returning to the app closes the window and restores the full-screen preview; if the user dismisses the window while the app is in the background, the original power-saving path takes over (stop pipeline, release camera). When the system "auto-start picture-in-picture" switch (Settings → Smart Multi-Window) is off, a 3-second watchdog falls back to the power-saving path instead of hanging.

### 应用内自动更新 / In-App Auto-Update

**中文** 应用每小时后台检查一次 GitHub Releases（24 小时内不重复，可在更新面板关闭自动检查）。发现新版本时弹出更新提示（版本号、更新说明、安装包大小），支持"立即更新 / 稍后提醒（3 天）/ 跳过此版本"。下载采用 HTTP 流式 + Range 断点续传，网络中断自动重试最多 5 次（3s/10s/30s/60s 退避）；下载完成后经系统保存选择器存入"下载"目录，点击 hap 文件即可安装（普通应用无静默安装权限）。GitHub 无法访问（国内网络常见）时可一键打开发布页用浏览器下载。入口：HUD 第一行电池旁的版本胶囊（`v2.3` 灰色 / `⤓ 新版本` 青色）。

**English** The app checks GitHub Releases hourly in the background (throttled to once per 24 hours; auto-check can be disabled in the update panel). When a newer version is found, an update dialog pops up (version, release notes, package size) with "Update now / Remind me later (3 days) / Skip this version". Downloads are streamed with HTTP Range resume and up to 5 automatic retries (3s/10s/30s/60s backoff); the finished hap is saved to the Downloads folder via the system save picker — tap it to install (ordinary apps cannot install silently). When GitHub is unreachable (common on mainland networks), one tap opens the releases page in a browser. Entry point: the version pill next to the battery in the first HUD row (`v2.3` gray / `⤓ new version` cyan).

### 性能设计 / Performance Design

**中文** 全部视觉处理在 C++ 层完成（libyuv 色彩转换、NCNN/ONNX Runtime 推理、OpenCV 5.1 辅助 —— 针对 OHOS arm64 从源码交叉编译，启用 NEON/FP16 与 carotene/KleidiCV 加速 HAL），ArkTS 层只负责 UI 与状态。检测在独立工作线程运行，采用"永远处理最新帧"的跳帧策略，避免排队积压；多模型推理互不阻塞。AI 画质增强采用"基底实时渲染 + 修复层异步合成"的帧率解耦架构：渲染帧率与推理速度彻底解耦，推理慢只影响修复层刷新率，不影响画面流畅度。相机占用带 3 秒超时保护，防止异常释放卡死。能耗档位通过调节处理间隔平衡续航与流畅度。

**English** All vision processing happens in C++ (libyuv color conversion, NCNN/ONNX Runtime inference, OpenCV 5.1 helpers — cross-compiled from source for OHOS arm64 with NEON/FP16 and the carotene/KleidiCV accelerated HAL); the ArkTS layer only handles UI and state. Detection runs on a dedicated worker thread with an always-newest-frame skipping policy to avoid backlog; multiple models run without blocking each other. AI enhancement uses a "real-time base + asynchronous repair layers" decoupled architecture: render frame rate is fully decoupled from inference speed — slow inference only lowers the repair-layer refresh rate, never the on-screen smoothness. Camera occupancy has a 3-second timeout guard against release deadlocks. Power presets trade battery for smoothness by adjusting the processing interval.

---

## 运行截图与演示录屏 / Screenshots & Demo Video

全部截图与录屏均为**真机 + USB 水下探鱼摄像头**实拍 / All screenshots and the demo video were captured on a real device with a USB underwater fishing camera.

| USB 水下探鱼 + 鱼种识别 / USB camera + fish detection | 识别设置 / Detection settings |
|---|---|
| ![USB fish detect](docs/screenshots/01_usb_fish_detect.jpg) | ![Detection settings](docs/screenshots/02_detect_settings.jpg) |

| 画面设置（AI 增强）/ Picture settings (AI) | 记录设置 / Record settings |
|---|---|
| ![Picture settings](docs/screenshots/03_picture_ai_enhance.jpg) | ![Record settings](docs/screenshots/04_record_settings.jpg) |

| 英文界面 / English UI | USB 主界面 / USB main screen |
|---|---|
| ![English UI](docs/screenshots/05_english_ui.jpg) | ![USB main](docs/screenshots/06_usb_main.jpg) |

| YOLO 80 类：水鸟识别（探鱼信号）/ YOLO 80: bird detection | YOLO 80 类：水下画面 / YOLO 80: underwater view |
|---|---|
| ![YOLO bird](docs/screenshots/07_yolo80_bird.jpg) | ![YOLO underwater](docs/screenshots/08_yolo80_underwater.jpg) |

**演示录屏 / Demo video**：[docs/screenshots/usb_camera_demo.mp4](docs/screenshots/usb_camera_demo.mp4) —— USB 摄像头插入 → 系统授权 → 水下画面 → 21 种鱼模型识别（罗非鱼 84.9%）→ YOLO 80 类识别 → 识别/画面/记录设置 → 录像，全流程真机实录 / full on-device walkthrough: plug in the USB camera → system authorization → underwater view → 21-species fish model (tilapia 84.9%) → YOLO 80-class detection → detection / picture / record settings → recording.

---

## 安装 / Install

**中文**

1. 从 [Releases](https://github.com/AnDouDou188188/HmFish/releases) 下载最新的 `HmFish_*.hap`（已签名）。
2. 将设备开启开发者模式（设置 → 关于 → 连点版本号 → 开发者选项 → USB 调试）。
3. 连接电脑后执行：
   ```
   hdc install -r HmFish_xxxxxxxx.hap
   ```
   或直接将 hap 发送到手机，用系统文件管理器点击安装（需开启"允许安装未知来源应用"）。
4. 系统要求：HarmonyOS 6.1.1（API 24）及以上。首次启动需授予相机、麦克风、位置权限。

**English**

1. Download the latest signed `HmFish_*.hap` from [Releases](https://github.com/AnDouDou188188/HmFish/releases).
2. Enable developer mode on the device (Settings → About → tap build number repeatedly → Developer options → USB debugging).
3. With the device connected, run:
   ```
   hdc install -r HmFish_xxxxxxxx.hap
   ```
   Or send the hap to the phone and install it from the file manager ("install from unknown sources" must be allowed).
4. Requires HarmonyOS 6.1.1 (API 24) or later. Grant camera, microphone, and location permissions on first launch.

---

## 从源码构建 / Build from Source

**中文**

1. 安装 [DevEco Studio](https://developer.huawei.com/consumer/cn/deveco-studio/)（5.0+，含 HarmonyOS SDK，targetSdk 26.0.0 / compatibleSdk 6.1.1）。
2. 克隆本仓库并用 DevEco Studio 打开根目录。
3. 连接真机（需已在开发者选项中允许 USB 调试与 USB 安装），配置自动签名（File → Project Structure → Signing Configs）。
4. 点击 Run，或命令行：
   ```
   hvigorw assembleHap
   ```
   产物位于 `entry/build/default/outputs/default/entry-default-signed.hap`。

**English**

1. Install [DevEco Studio](https://developer.huawei.com/consumer/cn/deveco-studio/) (5.0+, with the HarmonyOS SDK; targetSdk 26.0.0 / compatibleSdk 6.1.1).
2. Clone this repo and open the root folder in DevEco Studio.
3. Connect a real device (USB debugging + USB install allowed in developer options) and configure automatic signing (File → Project Structure → Signing Configs).
4. Press Run, or from the command line:
   ```
   hvigorw assembleHap
   ```
   The artifact is at `entry/build/default/outputs/default/entry-default-signed.hap`.

---

## 发布新版本 / Release Process

**中文**（应用内更新按以下约定解析 Releases，务必遵守）

1. 升版本号：`AppScope/app.json5` 中 `versionName`（如 `"2.3"`）与 `versionCode` 同步 +1。
2. 构建签名包：`hvigorw assembleHap` → `entry-default-signed.hap`。
3. 在 GitHub 创建 Release，**tag 必须为 `vX.Y` 格式**（如 `v2.3`，与应用 `versionName` 一致；应用按"去 v 前缀逐段数值比较"判断新旧）。
4. 将签名 hap 作为附件上传（文件名不限，`.hap` 结尾即可，如 `HmFish_v2.3.hap`）。
5. Release 标题/正文会展示在应用内更新弹窗（正文即"更新说明"）。

已安装旧版本的用户会在 24 小时内收到弹窗提醒；点"立即更新"即断点续传下载该附件并保存到下载目录安装。GitHub 无法访问时可点"打开发布页"用浏览器下载。

**English** (the in-app updater parses Releases by these conventions — follow them)

1. Bump the version in `AppScope/app.json5`: `versionName` (e.g. `"2.3"`) and `versionCode` together.
2. Build the signed package: `hvigorw assembleHap` → `entry-default-signed.hap`.
3. Create a GitHub Release with the **tag in `vX.Y` format** (e.g. `v2.3`, matching `versionName`; the app compares versions numerically segment by segment after stripping the leading `v`).
4. Attach the signed hap (any filename ending in `.hap`, e.g. `HmFish_v2.3.hap`).
5. The release title/body are shown in the in-app update dialog (body = release notes).

Users on older builds get the dialog within 24 hours; "Update now" downloads the attachment with resume support and saves it to the Downloads folder for installation. When GitHub is unreachable, "Open releases page" downloads via a browser instead.

---

## 项目结构 / Project Structure

```
entry/src/main/
├── cpp/                      # C++ 视觉层 / native vision layer
│   ├── yolo_detector.cpp     # NCNN 目标检测（letterbox + NMS）
│   ├── uvc_camera.cpp        # libuvc USB 摄像头直开
│   ├── yuv_pipeline.cpp      # libyuv 色彩转换、绘制叠加、水深估算
│   ├── SrNet.cpp / ColorizeNet.cpp  # AI 超分/画质增强
│   ├── napi_init.cpp         # NAPI 导出（帧捕获、设置项）
│   └── third_party/          # onnxruntime / ncnn / opencv / libyuv / libuvc
├── ets/
│   ├── pages/Index.ets       # 主页面：预览、HUD、弹层、手势
│   ├── view/                 # HUD、底部面板、各设置 Sheet
│   ├── camera/               # 手机相机 / UVC 相机 / 录像服务
│   ├── common/               # 模型管理、电源、设置持久化、USB 扫描
│   └── core/                 # 媒体控制、定位服务、视觉控制器、画中画、更新器
└── resources/rawfile/        # 内置模型 / bundled models
```

---

## 权限说明 / Permissions

| 权限 / Permission | 用途 / Purpose |
|---|---|
| ohos.permission.CAMERA | 相机预览与录像（手机摄像头 + USB 探鱼器画面处理）/ Camera preview and recording (phone cameras + USB fish-finder frames) |
| ohos.permission.MICROPHONE | 录像采集环境声音 / Audio for recordings |
| ohos.permission.LOCATION / APPROXIMATELY_LOCATION | HUD 显示位置地名 / Place name in the HUD |
| ohos.permission.KEEP_BACKGROUND_RUNNING | 录像、画中画后台识别的后台长时任务 / Continuous task for background recording and PiP detection |
| ohos.permission.INTERNET | 检查/下载 GitHub 应用更新 / Checking & downloading app updates from GitHub |

> 首次启动先弹《隐私政策》同意弹窗，同意前不申请任何权限、不启动任何敏感能力，不同意则退出应用。v3.0.1 起，所有敏感权限均改为**用户主动触发功能时才申请**（审核指南 7.5/7.17）：相机/麦克风在用户点击摄像头按钮或引导门"开启摄像头"时申请；定位在用户开启"位置水印"开关时申请，被拒后可再次开启重新申请；USB/UVC 外接探鱼摄像头走 USB 授权，无需相机权限，即插即用。
> / On first launch a privacy-policy consent dialog appears before anything else; no permission is requested and no sensitive capability starts before consent, and declining exits the app. Since v3.0.1 every sensitive permission is requested **only when the user actively triggers the feature** (guide 7.5/7.17): camera/microphone are requested when the user taps the camera button or the "Enable Camera" gate; location is requested when the user turns on the "Location Watermark" switch (re-requestable after denial). USB/UVC fish-finder cameras use USB authorization and need no camera permission — plug and play.

---

## 许可 / License

本项目仅供学习交流使用，内置模型版权归各自所有者。/ This project is for learning purposes; bundled models belong to their respective owners.
