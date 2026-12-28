import { AbilityConstant, UIAbility, Want, Configuration } from '@kit.AbilityKit'
import { KeyboardAvoidMode, window } from '@kit.ArkUI'
import { restoreAppearance, refreshAppearanceWindow } from '../service/AppearanceSettings'

export default class EntryAbility extends UIAbility {
  private appearanceReady: Promise<void> = Promise.resolve()
  private mainWindow: window.Window | undefined
  onCreate(want: Want, launchParam: AbilityConstant.LaunchParam): void {
    this.appearanceReady = restoreAppearance(this.context).catch(() => { console.warn('未能读取外观，沿用当前样式') })
  }

  onConfigurationUpdate(newConfig: Configuration): void {
    refreshAppearanceWindow(this.context, this.mainWindow)
  }

  onWindowStageCreate(windowStage: window.WindowStage): void {
    try {
      // 让软键盘出现时窗口按可用高度重新布局，输入栏保持在键盘上方。
      const mainWindow = windowStage.getMainWindowSync()
      this.mainWindow = mainWindow
      mainWindow.setWindowLayoutFullScreen(false)
      // RESIZE 会把页面可用高度缩到键盘顶部，底部输入栏随页面一起上移。
      // 默认 OFFSET 只移动焦点控件，聊天底栏仍可能被键盘覆盖。
      mainWindow.getUIContext().setKeyboardAvoidMode(KeyboardAvoidMode.RESIZE)
    } catch (error) {
      console.error('设置窗口键盘避让布局失败', error)
    }
    this.appearanceReady.then(() => {
      refreshAppearanceWindow(this.context, this.mainWindow)
      return windowStage.loadContent('pages/HomePage')
    })
      .catch((err: string) => console.error('跳转失败',err));
  }

}
