import { NarrativeBranchToken } from './NarrativeFact'
import { PlotBranchNode } from '../service/NarrativePlotBranch'
import { selectionJsonText, selectionFields, selectionExistingIds } from '../service/SelectionJson'

export class ContextAssistantSettings {
  enabled: boolean = false
  profileId: string = ''
  fallbackProfileId: string = ''
  dailyLimit: number = 100
  maxTokens: number = 768
  timeoutSeconds: number = 0
  waitPolicyVersion: number = 1
  failureMode: 'local' | 'stop' = 'local'
  revision: number = 0
}
export function validateContextAssistantSettings(value: ContextAssistantSettings): ContextAssistantSettings {
  const fallback = value.fallbackProfileId === undefined ? '' : value.fallbackProfileId
  if (typeof value.enabled !== 'boolean' || typeof value.profileId !== 'string' || value.profileId.length > 200 ||
    typeof fallback !== 'string' || fallback.length > 200 || (fallback !== '' && fallback === value.profileId) ||
    (value.enabled && !value.profileId) || !Number.isSafeInteger(value.dailyLimit) || value.dailyLimit < 1 || value.dailyLimit > 1000000 ||
    !Number.isSafeInteger(value.maxTokens) || value.maxTokens < 1 || value.maxTokens > 1000000 ||
    !Number.isInteger(value.timeoutSeconds) || value.timeoutSeconds < 0 || value.timeoutSeconds > 2147483 ||
    !Number.isSafeInteger(value.revision) || value.revision<0 ||
    ['local', 'stop'].indexOf(value.failureMode) < 0) { throw new Error('请选择资料助手连接；每日调用次数和输出 Token 必须为 1～1000000 的整数，等待秒数填0表示不限') }
  const copy = new ContextAssistantSettings(); copy.enabled = value.enabled; copy.profileId = value.profileId
  copy.fallbackProfileId = fallback
  copy.dailyLimit = value.dailyLimit; copy.maxTokens = value.maxTokens; copy.timeoutSeconds = value.timeoutSeconds
  copy.failureMode = value.failureMode; copy.revision = value.revision
  return copy
}
export class ContextObjectOption {
  id: number = 0
  type: string = ''
  name: string = ''
  aliases: string = ''
}
export class ContextSelectionInput {
  token: NarrativeBranchToken = new NarrativeBranchToken()
  inputMessageId: number = 0
  inputRevision: number = 0
  question: string = ''
  sceneId: number = 0
  plotNode: PlotBranchNode | undefined = undefined
  objects: ContextObjectOption[] = []
  recent: string[] = []
}
export class ContextSelection {
  version: string = 'context-selection-v1'
  objectIds: number[] = []
  query: string = ''
  reason: string = ''
  conversationId: string = ''
  inputMessageId: number = 0
  inputRevision: number = 0
  branchId: string = ''
  branchVersion: number = 0
  sceneId: number = 0
  storyTime: number | null = null
  evidenceVersion: number | null = null
  runId: number = 0
  // A proposal selects existing objects, never authorizes knowledge, time or plot changes.
  local: boolean = false
  fallbackUsed: boolean = false
}
interface ContextSelectionWire { version: string; objectIds: number[]; query: string; reason: string }
export function parseContextSelection(raw: string, input: ContextSelectionInput, finishReason: string, maxTokens: number = 768): ContextSelection {
  const responseLimit = Math.min(8000000, Math.max(12000, Math.ceil(Math.max(1, maxTokens) * 8) + 2048))
  if (finishReason === 'length' || raw.length > responseLimit) { throw new Error('资料选择响应被截断或超出当前输出预算') }
  if (finishReason !== '' && finishReason !== 'stop') { throw new Error('资料选择未正常完成') }
  const value = JSON.parse(selectionJsonText(raw)) as ContextSelectionWire
  if (value === null || typeof value !== 'object' || Array.isArray(value) || value.version !== 'context-selection-v1' ||
    !Array.isArray(value.objectIds) || value.objectIds.length > 8 || new Set(value.objectIds).size !== value.objectIds.length ||
    value.objectIds.some((id: number) => !Number.isSafeInteger(id) || !input.objects.some((item) => item.id === id)) ||
    typeof value.query !== 'string' || value.query.length > 240 || typeof value.reason !== 'string' || value.reason.length > 160 ||
    Object.keys(value).some((key) => ['version', 'objectIds', 'query', 'reason'].indexOf(key) < 0)) { throw new Error('资料选择协议无效；不能新增对象、切换分支或授予知情') }
  return contextSelectionFromWire(value,input)
}

function contextSelectionFromWire(value: ContextSelectionWire, input: ContextSelectionInput): ContextSelection {
  const selection = new ContextSelection(); selection.objectIds = [...value.objectIds]; selection.query = value.query.trim()
  selection.reason = value.reason; selection.conversationId = input.token.conversationId
  selection.branchId = input.token.branchId; selection.branchVersion = input.token.version
  selection.evidenceVersion = input.token.evidenceVersion; selection.inputMessageId = input.inputMessageId; selection.inputRevision = input.inputRevision
  selection.sceneId=input.sceneId; selection.storyTime=input.token.storyTime
  return selection
}

/** Runtime compatibility for harmless wrappers and metadata from provider models. */
export function parseContextSelectionRuntime(raw: string, input: ContextSelectionInput, finishReason: string, maxTokens: number = 768): ContextSelection {
  const responseLimit = Math.min(8000000, Math.max(12000, Math.ceil(Math.max(1, maxTokens) * 8) + 2048))
  if (raw.length > responseLimit) { throw new Error('资料选择响应超出当前输出预算') }
  if (finishReason !== '' && finishReason !== 'stop' && finishReason !== 'length') { throw new Error('资料选择未正常完成') }
  const value = selectionFields(raw,'objectIds')
  const validIds = selectionExistingIds(value.objectIds??[],input.objects.map((item)=>item.id)).slice(0,8)
  return contextSelectionFromWire({version:'context-selection-v1',objectIds:validIds,
    query:typeof value.query==='string'?value.query.trim().slice(0,240):'',
    reason:typeof value.reason==='string'?value.reason.slice(0,160):''},input)
}
export class ContextAssistantRun {
  id: number = 0
  parentRunId: number = 0
  status: string = ''
  model: string = ''
  createdAt: number = 0
  milliseconds: number = 0
  inputChars: number = 0
  outputChars: number = 0
  selection: string = ''
  note: string = ''
}
