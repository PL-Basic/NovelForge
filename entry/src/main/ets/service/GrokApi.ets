export const GROK_BASE_URL: string = 'https://api.grok.com/v1'
export const GROK_DEFAULT_MODEL: string = 'grok-4.3'
export const GROK_MODEL_CHOICES: string[] = [GROK_DEFAULT_MODEL, 'grok-4.7']

export function isGrokEndpoint(url: string): boolean {
  const root = url.trim().replace(/\/+$/, '').replace(/\/chat\/completions$/, '').toLowerCase()
  return root === GROK_BASE_URL || root === 'https://api.x.ai/v1'
}

export function grokReasoningEffort(model: string): 'none' | 'low' | undefined {
  if (model === GROK_DEFAULT_MODEL) { return 'none' }
  if (['grok-4.5', 'grok-4.6', 'grok-4.7'].includes(model)) { return 'low' }
  return undefined
}
