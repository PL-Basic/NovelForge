import { common, ConfigurationConstant } from '@kit.AbilityKit'
import { preferences } from '@kit.ArkData'
import { window } from '@kit.ArkUI'
import { resourceManager } from '@kit.LocalizationKit'
import { ConversationStore } from './ConversationStore'
import { ConversationAppearance } from '../model/ConversationAppearance'

export type AppearanceMode = 'system' | 'light' | 'dark'

export function appearanceMode(value: string): AppearanceMode {
  return value === 'light' || value === 'dark' ? value : 'system'
}

export function applyAppearanceMode(context: common.Context, mode: AppearanceMode): void {
  const color = mode === 'dark' ? ConfigurationConstant.ColorMode.COLOR_MODE_DARK : mode === 'light'
    ? ConfigurationConstant.ColorMode.COLOR_MODE_LIGHT : ConfigurationConstant.ColorMode.COLOR_MODE_NOT_SET
  context.getApplicationContext().setColorMode(color)
}

export async function restoreAppearance(context: common.Context): Promise<void> {
  const pref = await preferences.getPreferences(context, 'ChatUi')
  applyAppearanceMode(context, appearanceMode(await pref.get('color_mode', 'system') as string))
  if(await pref.get('conversation_appearance_migrated_v1',false)!==true){
    const legacy=new ConversationAppearance()
    legacy.userAvatar=await pref.get('user_avatar','') as string;legacy.assistantAvatar=await pref.get('assistant_avatar','') as string
    legacy.backgroundImage=await pref.get('background_image','') as string;legacy.backgroundColor=await pref.get('background_color','') as string
    legacy.bubbleTransparency=await pref.get('bubble_transparency',0) as number
    const store=new ConversationStore(context)
    try{await store.init();await (await store.getAppearance()).migrateLegacy(legacy)}finally{await store.close()}
    await pref.put('conversation_appearance_migrated_v1',true);await pref.flush()
  }
}

export function refreshAppearanceWindow(context: common.Context, target: window.Window | undefined): void {
  AppStorage.setOrCreate('appearanceRevision', (AppStorage.get<number>('appearanceRevision') ?? 0) + 1)
  if (target === undefined) { return }
  const dark = context.resourceManager.getConfigurationSync().colorMode === resourceManager.ColorMode.DARK
  target.setWindowSystemBarProperties({ statusBarColor: dark ? '#151C19' : '#F4F3EF',
    navigationBarColor: dark ? '#151C19' : '#F4F3EF',
    statusBarContentColor: dark ? '#E5EDE7' : '#242D2A',
    navigationBarContentColor: dark ? '#E5EDE7' : '#242D2A' })
    .catch(() => { console.warn('外观系统栏颜色未更新') })
}
