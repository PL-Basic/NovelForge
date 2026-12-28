import { preferences } from '@kit.ArkData'
import { huks } from '@kit.UniversalKeystoreKit'
import { cryptoFramework } from '@kit.CryptoArchitectureKit'
import { util } from '@kit.ArkTS'
import { BusinessError } from '@kit.BasicServicesKit'

/** Preferences 只保存 AES-GCM 密文，密钥由本机 HUKS 管理。加密失败不降级为明文。 */
export class ApiKeyStore {
  private static readonly alias: string = 'novelforge.api-key.v1'
  private static keyReady: Promise<void> | undefined

  static async read(context: Context, storeName: string): Promise<string> {
    const pref = await preferences.getPreferences(context, storeName)
    const encrypted = await pref.get('api_key_encrypted', '') as string
    if (encrypted.length > 0) {
      const value = await ApiKeyStore.decrypt(encrypted, storeName)
      // 清理旧版本可能遗留的明文，只有解密成功后才删除。
      if (await pref.has('api_key')) { await pref.delete('api_key'); await pref.flush() }
      return value
    }
    const legacy = await pref.get('api_key', '') as string
    if (legacy.length > 0) {
      await ApiKeyStore.write(context, storeName, legacy)
    }
    return legacy
  }

  static async write(context: Context, storeName: string, value: string): Promise<void> {
    const encrypted = value.length > 0 ? await ApiKeyStore.encrypt(value, storeName) : ''
    const pref = await preferences.getPreferences(context, storeName)
    await pref.put('api_key_encrypted', encrypted)
    // 先落密文再移除旧数据，迁移失败仍可恢复。
    await pref.flush()
    await pref.delete('api_key')
    await pref.flush()
  }

  private static async ensureKey(): Promise<void> {
    if (ApiKeyStore.keyReady === undefined) {
      ApiKeyStore.keyReady = ApiKeyStore.createKey()
    }
    try { await ApiKeyStore.keyReady }
    catch (error) {
      ApiKeyStore.keyReady = undefined
      throw ApiKeyStore.operationError('初始化密钥', error as BusinessError)
    }
  }

  private static async createKey(): Promise<void> {
    try {
      if (await huks.isKeyItemExist(ApiKeyStore.alias, { properties: [] })) { return }
    } catch (error) {
      // 真机在别名尚不存在时会抛出 12000011，而不是返回 false。
      // 只把“未找到”视作首次创建；其他错误仍上报，避免覆盖现存密钥。
      if ((error as BusinessError).code !== 12000011) {
        throw ApiKeyStore.operationError('查询密钥', error as BusinessError)
      }
    }
    await huks.generateKeyItem(ApiKeyStore.alias, { properties: [
      { tag: huks.HuksTag.HUKS_TAG_ALGORITHM, value: huks.HuksKeyAlg.HUKS_ALG_AES },
      { tag: huks.HuksTag.HUKS_TAG_KEY_SIZE, value: huks.HuksKeySize.HUKS_AES_KEY_SIZE_256 },
      { tag: huks.HuksTag.HUKS_TAG_PURPOSE, value: huks.HuksKeyPurpose.HUKS_KEY_PURPOSE_ENCRYPT | huks.HuksKeyPurpose.HUKS_KEY_PURPOSE_DECRYPT }
    ] })
  }

  private static properties(nonce: Uint8Array, storeName: string, decrypt: boolean): huks.HuksParam[] {
    return [
      { tag: huks.HuksTag.HUKS_TAG_ALGORITHM, value: huks.HuksKeyAlg.HUKS_ALG_AES },
      { tag: huks.HuksTag.HUKS_TAG_KEY_SIZE, value: huks.HuksKeySize.HUKS_AES_KEY_SIZE_256 },
      { tag: huks.HuksTag.HUKS_TAG_PURPOSE, value: decrypt ? huks.HuksKeyPurpose.HUKS_KEY_PURPOSE_DECRYPT : huks.HuksKeyPurpose.HUKS_KEY_PURPOSE_ENCRYPT },
      { tag: huks.HuksTag.HUKS_TAG_PADDING, value: huks.HuksKeyPadding.HUKS_PADDING_NONE },
      { tag: huks.HuksTag.HUKS_TAG_BLOCK_MODE, value: huks.HuksCipherMode.HUKS_MODE_GCM },
      { tag: huks.HuksTag.HUKS_TAG_NONCE, value: nonce },
      { tag: huks.HuksTag.HUKS_TAG_ASSOCIATED_DATA, value: new util.TextEncoder().encodeInto(storeName) }
    ]
  }

  private static async run(options: huks.HuksOptions): Promise<Uint8Array> {
    let handle: number | undefined
    let stage = '初始化会话'
    try {
      const session = await huks.initSession(ApiKeyStore.alias, { properties: options.properties })
      handle = session.handle
      stage = '完成会话'
      const finish = await huks.finishSession(handle, { properties: options.properties, inData: options.inData ?? new Uint8Array() })
      const output = finish.outData ?? new Uint8Array()
      if (output.length === 0) { throw new Error('密钥服务返回为空') }
      return output
    } catch (error) {
      if (handle !== undefined) {
        try { await huks.abortSession(handle, { properties: [] }) } catch (_) {}
      }
      throw ApiKeyStore.operationError(stage, error as BusinessError)
    }
  }

  private static operationError(stage: string, error: BusinessError): Error {
    // 只记录阶段和错误码；不输出 Key、密文或会话参数。
    const code = error.code === undefined ? '未知' : error.code.toString()
    console.error(`NovelForge HUKS ${stage}失败，错误码 ${code}`)
    return new Error(`本机密钥服务${stage}失败（${code}）`)
  }

  private static async encrypt(value: string, storeName: string): Promise<string> {
    await ApiKeyStore.ensureKey()
    const nonce = cryptoFramework.createRandom().generateRandomSync(12).data
    const output = await ApiKeyStore.run({
      properties: ApiKeyStore.properties(nonce, storeName, false),
      inData: new util.TextEncoder().encodeInto(value)
    })
    const base64 = new util.Base64Helper()
    return `v1:${base64.encodeToStringSync(nonce)}:${base64.encodeToStringSync(output)}`
  }

  private static async decrypt(value: string, storeName: string): Promise<string> {
    const parts = value.split(':')
    if (parts.length !== 3 || parts[0] !== 'v1') { throw new Error('Key 存储格式异常，请重新配置') }
    const base64 = new util.Base64Helper()
    const nonce = base64.decodeSync(parts[1])
    const data = base64.decodeSync(parts[2])
    if (nonce.length !== 12 || data.length <= 16) { throw new Error('Key 密文损坏，请重新配置') }
    // 不自动重建丢失的解密密钥，以免掩盖换机或数据损坏。
    const properties = ApiKeyStore.properties(nonce, storeName, true)
    properties.push({ tag: huks.HuksTag.HUKS_TAG_AE_TAG, value: data.slice(data.length - 16) })
    const output = await ApiKeyStore.run({ properties: properties, inData: data.slice(0, data.length - 16) })
    return util.TextDecoder.create('utf-8').decodeWithStream(output)
  }
}
