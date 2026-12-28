import { preferences } from '@kit.ArkData'
import { ApiKeyStore } from './ApiKeyStore'
import { AiConnectionProfile, AiConnectionStorage, AiConnectionRepository, aiProviderPresets } from './AiConnectionProfiles'

export class EncryptedAiConnectionStorage implements AiConnectionStorage {
  private context: Context
  private storeName: string
  private legacyName: string
  constructor(context: Context, storeName: string = 'AiConnections', legacyName: string = 'ApiAndUrl') {
    this.context = context; this.storeName = storeName; this.legacyName = legacyName
  }
  async read(): Promise<string> { return ApiKeyStore.read(this.context, this.storeName) }
  async write(raw: string): Promise<void> {
    await ApiKeyStore.write(this.context, this.storeName, raw)
    // 新文档已成功加密落盘后，再清除旧密钥副本；删除连接后不会遗留可恢复的旧 Key。
    const legacy = await preferences.getPreferences(this.context, this.legacyName)
    if (await legacy.has('api_key') || await legacy.has('api_key_encrypted')) {
      await legacy.delete('api_key'); await legacy.delete('api_key_encrypted'); await legacy.flush()
    }
  }
  async legacy(): Promise<AiConnectionProfile | undefined> {
    const pref = await preferences.getPreferences(this.context, this.legacyName)
    const baseUrl = (await pref.get('base_url', '') as string).trim()
    const apiKey = await ApiKeyStore.read(this.context, this.legacyName)
    const model = await pref.get('model', 'deepseek-chat') as string
    if (!baseUrl && !apiKey) { return undefined }
    const root = baseUrl.replace(/\/+$/, '').replace(/\/chat\/completions$/, '')
    const preset = aiProviderPresets().find((item) => item.baseUrl.length > 0 &&
      (item.baseUrl.replace(/\/+$/, '') === root ||
        (item.id === 'dzmm' && root === 'https://www.gpt4novel.com/api/xiaoshuoai/ext/v1')))
    const profile = new AiConnectionProfile('legacy-connection', preset?.name ?? '原有聊天连接', preset?.id ?? 'custom', baseUrl, model, apiKey)
    profile.options.stream = preset?.id === 'dzmm'
    return profile
  }
}

/** 全部生产入口共享一个队列，避免设置保存和聊天切换交错覆盖。 */
export class AiConnectionStore {
  private static repository: AiConnectionRepository | undefined
  static get(context: Context): AiConnectionRepository {
    if (AiConnectionStore.repository === undefined) {
      AiConnectionStore.repository = new AiConnectionRepository(new EncryptedAiConnectionStorage(context))
    }
    return AiConnectionStore.repository
  }
}
