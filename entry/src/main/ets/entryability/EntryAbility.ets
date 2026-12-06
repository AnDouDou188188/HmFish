// ★ 应用入口 Ability：创建窗口加载 pages/Index，并设置全屏沉浸布局。
//   v3.0.1 审核合规重构：启动时不再申请任何权限（原"loadContent 前申请
//   相机/麦克风"是审核驳回问题1/2的根因）——相机/麦克风/定位申请全部
//   后移到 Index 页面的用户主动触发点（摄像头按钮/权限引导门/位置水印开关）
import { AbilityConstant, UIAbility, Want } from '@kit.AbilityKit';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { window } from '@kit.ArkUI';

// ★ hilog 日志域与标签（hdc 过滤本应用日志用）
const DOMAIN = 0x0000;
const TAG = 'EntryAbility';

export default class EntryAbility extends UIAbility {
  // ★ onCreate：进程/Ability 创建（当前无额外初始化，仅生命周期打点）
  onCreate(want: Want, launchParam: AbilityConstant.LaunchParam): void {
    hilog.info(DOMAIN, TAG, 'onCreate');
  }

  onDestroy(): void {
    hilog.info(DOMAIN, TAG, 'onDestroy');
  }

  // ★ onWindowStageCreate：加载首页 → 全屏化
  //   ★ 不申请权限：隐私同意前后均由 Index 按用户主动触发时机申请
  async onWindowStageCreate(windowStage: window.WindowStage): Promise<void> {
    hilog.info(DOMAIN, TAG, 'onWindowStageCreate');

    windowStage.loadContent('pages/Index', (err) => {
      if (err.code) {
        hilog.error(DOMAIN, TAG, `loadContent failed: ${err.message}`);
        return;
      }
      hilog.info(DOMAIN, TAG, 'loadContent succeeded');
      // ★ 折叠屏展开/旋转后 app 整体全屏：内容铺满整个窗口（含系统栏区域），
      //   否则展开态窗口按安全区缩排，app 看起来不是全屏
      try {
        const win = windowStage.getMainWindowSync();
        win.setWindowLayoutFullScreen(true);
        // ★ 状态栏适配（AGC 规范）：沉浸布局下显式指定状态栏内容为白色——
        //   应用整体深色调 + 页面顶部黑色渐隐蒙层（见 Index），任何画面下
        //   （含水面反光/亮天空）状态栏时间/信号/电量均清晰可读
        win.setWindowSystemBarProperties({ statusBarContentColor: '#FFFFFF' })
          .catch((): void => {});
      } catch (e) {
        hilog.error(DOMAIN, TAG, 'setWindowLayoutFullScreen failed');
      }
    });
  }

  onWindowStageDestroy(): void {
    hilog.info(DOMAIN, TAG, 'onWindowStageDestroy');
  }

  // ★ 前后台切换回调：当前仅打点（相机释放/恢复由 Index 页面生命周期负责）
  onForeground(): void {
    hilog.info(DOMAIN, TAG, 'onForeground');
  }

  onBackground(): void {
    hilog.info(DOMAIN, TAG, 'onBackground');
  }
}
