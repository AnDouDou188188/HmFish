// ★ 权限工具（v3.0.1 审核合规重构）：
//   checkGranted —— 静默查询本应用某权限当前授权状态（绝不弹系统授权框），
//                   供启动/回前台恢复等自动路径判断用（AGC 审核指南 7.17：
//                   用户未主动触发功能前不得发起权限申请）
//   request      —— 用户触发点申请权限（弹系统授权框）：仅在用户点击
//                   摄像头按钮/权限引导门/位置水印开关等主动动作后调用
import { abilityAccessCtrl, bundleManager, common, Permissions } from '@kit.AbilityKit';

export class PermissionUtil {
  // ★ 静默查询当前应用某权限授权状态：true=已授权。任何异常一律按未授权处理，
  //   保证调用方走"未授权"安全分支，绝不因查询失败崩溃
  static async checkGranted(perm: Permissions): Promise<boolean> {
    try {
      const atManager = abilityAccessCtrl.createAtManager();
      const info = bundleManager.getBundleInfoForSelfSync(
        bundleManager.BundleFlag.GET_BUNDLE_INFO_WITH_APPLICATION);
      const status = await atManager.checkAccessToken(info.appInfo.accessTokenId, perm);
      return status === abilityAccessCtrl.GrantStatus.PERMISSION_GRANTED;
    } catch (_) {
      return false;
    }
  }

  // ★ 用户触发点申请权限：返回与 perms 等长的授权结果数组（true=该权限已授权）。
  //   系统授权框由本调用弹出——只能在用户主动点击后调用；请求失败同样按全否返回
  static async request(ctx: common.UIAbilityContext, perms: Permissions[]): Promise<boolean[]> {
    const results: boolean[] = [];
    try {
      const atManager = abilityAccessCtrl.createAtManager();
      const r = await atManager.requestPermissionsFromUser(ctx, perms);
      for (let i = 0; i < perms.length; i++) {
        results.push(i < r.authResults.length && r.authResults[i] === 0);
      }
    } catch (_) {
      for (let i = 0; i < perms.length; i++) {
        results.push(false);
      }
    }
    return results;
  }
}
