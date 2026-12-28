import { relationalStore } from '@kit.ArkData'
import { AutomaticMemorySettings, validateAutomaticMemorySettings } from '../model/AutomaticMemorySettings'
import { AiConfig } from './AiClient'
import { AiConnectionDocument } from './AiConnectionProfiles'
import { copyAiOptions } from './AiConnectionOptions'

export async function ensureAutomaticMemorySettingsIn(tx: relationalStore.Transaction): Promise<void> {
  await tx.execute('CREATE TABLE IF NOT EXISTS automatic_memory_settings(id INTEGER PRIMARY KEY CHECK(id=1),settings_json TEXT NOT NULL)')
  await tx.execute('INSERT OR IGNORE INTO automatic_memory_settings(id,settings_json) VALUES(1,?)', [JSON.stringify(new AutomaticMemorySettings())])
  const oldWait=await tx.querySql('SELECT settings_json FROM automatic_memory_settings WHERE id=1')
  try{if(oldWait.goToFirstRow()){
    const settings=JSON.parse(oldWait.getString(0)) as AutomaticMemorySettings
    if(settings.waitPolicyVersion===undefined || settings.enabled===undefined){
      if(settings.waitPolicyVersion===undefined && settings.timeoutSeconds===30){settings.timeoutSeconds=0}
      if(settings.enabled===undefined){settings.enabled=true}
      settings.waitPolicyVersion=1
      await tx.execute('UPDATE automatic_memory_settings SET settings_json=? WHERE id=1',[JSON.stringify(settings)])
    }
  }}finally{oldWait.close()}
}

/** 关闭时连配置解析都不进入；开启时沿用独立连接或用户选择的跟随模式。 */
export function automaticMemoryOnSendConfig(value:AutomaticMemorySettings,writer:AiConfig,
  connections?:AiConnectionDocument):AiConfig|undefined {
  const settings=validateAutomaticMemorySettings(value)
  return settings.enabled?resolveAutomaticMemoryConfig(settings,writer,connections):undefined
}

export class AutomaticMemorySettingsStore {
  private readonly db: relationalStore.RdbStore
  constructor(db: relationalStore.RdbStore) { this.db = db }
  async settings(): Promise<AutomaticMemorySettings> {
    const rows = await this.db.querySql('SELECT settings_json FROM automatic_memory_settings WHERE id=1')
    try {
      if (!rows.goToFirstRow()) { throw new Error('自动整理设置尚未初始化') }
      return validateAutomaticMemorySettings(JSON.parse(rows.getString(0)) as AutomaticMemorySettings)
    } finally { rows.close() }
  }
  async save(value: AutomaticMemorySettings): Promise<void> {
    const copy = validateAutomaticMemorySettings(value)
    await this.db.executeSql('UPDATE automatic_memory_settings SET settings_json=? WHERE id=1', [JSON.stringify(copy)])
  }
}

/** Snapshot at the start of each send; never activates a profile or changes the writer's options. */
export function resolveAutomaticMemoryConfig(value: AutomaticMemorySettings, writer: AiConfig,
  connections?: AiConnectionDocument): AiConfig {
  const settings = validateAutomaticMemorySettings(value)
  const profile = settings.profileId ? connections?.profiles.find((item) => item.id === settings.profileId) : undefined
  // Older installations may retain a legacy profile ID after its saved
  // connection was migrated. Do not silently disable gameplay memory: use
  // the already authorized chat connection as a safe fallback. A valid
  // explicitly selected profile still wins.
  const usableProfile=profile && profile.apiKey && profile.baseUrl && profile.model ? profile : undefined
  const base: AiConfig = usableProfile ? { apiKey: usableProfile.apiKey, baseUrl: usableProfile.baseUrl, model: usableProfile.model, connectionOptions: usableProfile.options } : writer
  const options = copyAiOptions(base.connectionOptions)
  options.maxTokens = `${settings.maxTokens}`; options.readTimeoutMs = `${settings.timeoutSeconds * 1000}`
  return { apiKey: base.apiKey, baseUrl: base.baseUrl, model: base.model, connectionOptions: options,
    requestScope:'gameplay-memory-extraction',
    maxTokens: settings.maxTokens, readTimeoutMs: settings.timeoutSeconds * 1000 }
}
