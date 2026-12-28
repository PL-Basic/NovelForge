/** Only a connection reference is stored here; credentials remain in the encrypted account store. */
export class AutomaticMemorySettings {
  /** 延续既有游玩记忆功能，用户可明确关闭；整理使用独立的资料请求。 */
  enabled: boolean = true
  profileId: string = ''
  maxTokens: number = 8192
  timeoutSeconds: number = 0
  waitPolicyVersion: number = 1
}

export function validateAutomaticMemorySettings(value: AutomaticMemorySettings): AutomaticMemorySettings {
  const enabled = value?.enabled === undefined ? true : value.enabled
  if (!value || typeof enabled !== 'boolean' || typeof value.profileId !== 'string' || value.profileId.length > 200 ||
    !Number.isSafeInteger(value.maxTokens) || value.maxTokens < 1 || value.maxTokens > 1000000 ||
    !Number.isSafeInteger(value.timeoutSeconds) || value.timeoutSeconds < 0 || value.timeoutSeconds > 2147483) {
    throw new Error('请选择已保存的连接；输出 Token 填写1～1000000的整数，等待秒数填0表示不限')
  }
  const copy = new AutomaticMemorySettings()
  copy.enabled = enabled; copy.profileId = value.profileId; copy.maxTokens = value.maxTokens; copy.timeoutSeconds = value.timeoutSeconds
  return copy
}
