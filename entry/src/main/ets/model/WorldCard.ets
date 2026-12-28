export class WorldCard {
  id: string = ''
  name: string = ''
  description: string = ''
  rules: string = ''
  scenario: string = ''
  opening: string = ''
  playerName: string = ''
  characterIds: number[] = []
  novelStoryId: string = ''
  novelSourceId: string = ''
  novelName: string = ''
  updatedAt: number = 0
}

interface WorldCardJson {
  entries?: Object
  name?: string
  description?: string
  background?: string
  rules?: string
  system_prompt?: string
  scenario?: string
  opening?: string
  first_message?: string
  first_mes?: string
  playerName?: string
  user_name?: string
}

export function copyWorldCard(value: WorldCard): WorldCard {
  const card = new WorldCard(); card.id = value.id; card.name = value.name; card.description = value.description
  card.rules = value.rules; card.scenario = value.scenario; card.opening = value.opening; card.playerName = value.playerName
  card.characterIds = [...value.characterIds]; card.updatedAt = value.updatedAt
  card.novelStoryId = value.novelStoryId ?? ''; card.novelSourceId = value.novelSourceId ?? ''; card.novelName = value.novelName ?? ''
  return card
}

export function validateWorldCard(value: WorldCard): WorldCard {
  if (typeof value.name !== 'string' || !value.name.trim()) { throw new Error('请填写世界名称') }
  const card = new WorldCard(); card.id = value.id; card.name = value.name.trim()
  card.novelStoryId = value.novelStoryId ?? ''; card.novelSourceId = value.novelSourceId ?? ''; card.novelName = value.novelName ?? ''
  if ([card.novelStoryId, card.novelSourceId, card.novelName].some((field: string) => typeof field !== 'string' || field.length > 512) ||
    Boolean(card.novelStoryId) !== Boolean(card.novelSourceId)) { throw new Error('请选择完整的小说来源') }
  card.description = value.description; card.rules = value.rules; card.scenario = value.scenario
  card.opening = value.opening; card.playerName = value.playerName; card.updatedAt = value.updatedAt
  const fields = [card.name, card.description, card.rules, card.scenario, card.opening, card.playerName]
  if (fields.some((field: string) => typeof field !== 'string') || fields.join('').length > 32000 || card.name.length > 120 || card.playerName.length > 120) {
    throw new Error('世界资料过长，请精简到 32000 字以内，名称不超过 120 字')
  }
  if (!Array.isArray(value.characterIds) || value.characterIds.length > 24 ||
    value.characterIds.some((id: number) => !Number.isSafeInteger(id) || id <= 0)) { throw new Error('最多选择 24 位有效人物') }
  card.characterIds = value.characterIds.filter((id: number, index: number) => value.characterIds.indexOf(id) === index)
  return card
}

export function parseWorldCardJson(raw: string): WorldCard {
  if (raw.length > 128000) { throw new Error('世界卡文件过大，请精简后导入') }
  const data = JSON.parse(raw.replace(/^\uFEFF/, '')) as WorldCardJson
  if (data === null || typeof data !== 'object' || Array.isArray(data)) { throw new Error('请选择世界卡 JSON 文件') }
  if (data.entries !== undefined) { throw new Error('这是世界书条目文件，暂不能直接导入。请新建世界并填写背景与规则。') }
  const card = new WorldCard()
  card.name = data.name ?? ''; card.description = data.description ?? data.background ?? ''
  card.rules = data.rules ?? data.system_prompt ?? ''; card.scenario = data.scenario ?? ''
  card.opening = data.opening ?? data.first_message ?? data.first_mes ?? ''; card.playerName = data.playerName ?? data.user_name ?? ''
  // 文件中的本机人物 ID 不可信；导入后由用户从自己的人物库重新选择。
  return validateWorldCard(card)
}

export function worldCardSetup(value: WorldCard): string {
  const card = validateWorldCard(value)
  return [`世界：${card.name}`, card.description ? `世界背景：\n${card.description}` : '',
    card.rules ? `世界规则与叙事要求：\n${card.rules}` : '', card.scenario ? `起始场景：\n${card.scenario}` : ''].filter((text: string) => text.length > 0).join('\n\n')
}
