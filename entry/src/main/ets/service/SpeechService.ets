import { textToSpeech } from '@kit.CoreSpeechKit'
import { preferences } from '@kit.ArkData'

export class SpeechVoice {
  language: string
  person: number
  online: number
  label: string

  constructor(info: textToSpeech.VoiceInfo, online: number) {
    this.language = info.language
    this.person = info.person
    this.online = online
    this.label = `${info.description || info.style || `音色 ${info.person}`} · ${info.language} · ${online === 1 ? '离线' : '在线'}`
  }

  key(): string { return `${this.online}:${this.language}:${this.person}` }
}

/** 查询真实系统音色；长文章分段朗读，错误通过回调反馈到界面。 */
export class SpeechService {
  private static engine: textToSpeech.TextToSpeechEngine | undefined
  private static engineKey: string = ''
  private static sequence: number = 0
  private static activeRequest: string = ''
  private static chunks: string[] = []
  private static notify: ((message: string) => void) | undefined

  static async listVoices(online: number): Promise<SpeechVoice[]> {
    const engine = await SpeechService.getEngine('zh-CN', 0, online)
    const infos = await engine.listVoices({ requestId: `voices-${Date.now()}`, online: online })
    return infos.map((info: textToSpeech.VoiceInfo): SpeechVoice => new SpeechVoice(info, online))
  }

  static async saveVoice(context: Context, voice: SpeechVoice): Promise<void> {
    const pref = await preferences.getPreferences(context, 'Speech')
    await pref.put('language', voice.language)
    await pref.put('person', voice.person)
    await pref.put('online', voice.online)
    await pref.put('label', voice.label)
    await pref.flush()
  }

  static async selectedKey(context: Context): Promise<string> {
    const pref = await preferences.getPreferences(context, 'Speech')
    return `${await pref.get('online', 1)}:${await pref.get('language', 'zh-CN')}:${await pref.get('person', 0)}`
  }

  static async speak(content: string, context: Context, notify: (message: string) => void): Promise<void> {
    const pref = await preferences.getPreferences(context, 'Speech')
    await SpeechService.start(content, await pref.get('language', 'zh-CN') as string,
      await pref.get('person', 0) as number, await pref.get('online', 1) as number, notify)
  }

  static async preview(voice: SpeechVoice, notify: (message: string) => void): Promise<void> {
    await SpeechService.start('夜色落在书页上，新的故事从这里开始。这是你选择的朗读声音。',
      voice.language, voice.person, voice.online, notify)
  }

  private static async start(content: string, language: string, person: number, online: number,
    notify: (message: string) => void): Promise<void> {
    const text = content.replace(/```[\s\S]*?```/g, '').replace(/[*_~#>`]/g, '').trim()
    if (text.length === 0) { throw new Error('消息没有可朗读的文字') }
    SpeechService.stop()
    await SpeechService.getEngine(language, person, online)
    SpeechService.notify = notify
    // 系统单次文本有上限，按标点分段，避免超过 5000 字直接丢失后半篇。
    let remaining = text
    while (remaining.length > 0) {
      let end = Math.min(remaining.length, 500)
      if (remaining.length > 500) {
        const part = remaining.substring(0, end)
        const boundary = Math.max(part.lastIndexOf('。'), part.lastIndexOf('！'), part.lastIndexOf('？'), part.lastIndexOf('\n'))
        if (boundary >= 250) { end = boundary + 1 }
      }
      SpeechService.chunks.push(remaining.substring(0, end))
      remaining = remaining.substring(end)
    }
    notify('正在准备朗读')
    SpeechService.nextChunk()
  }

  private static async getEngine(language: string, person: number, online: number): Promise<textToSpeech.TextToSpeechEngine> {
    const key = `${online}:${language}:${person}`
    if (SpeechService.engine !== undefined && SpeechService.engineKey !== key) {
      SpeechService.stop()
      SpeechService.engine.shutdown()
      SpeechService.engine = undefined
    }
    if (SpeechService.engine === undefined) {
      const engine = await textToSpeech.createEngine({ language: language, person: person, online: online })
      engine.setListener({
        onStart: (id: string, _response: textToSpeech.StartResponse): void => {
          if (id === SpeechService.activeRequest) { SpeechService.notify?.('正在朗读') }
        },
        onComplete: (id: string, response: textToSpeech.CompleteResponse): void => {
          if (id === SpeechService.activeRequest && response.type === 1) { SpeechService.nextChunk() }
        },
        onStop: (id: string, _response: textToSpeech.StopResponse): void => {
          if (id === SpeechService.activeRequest) { SpeechService.stop() }
        },
        onError: (id: string, code: number, message: string): void => {
          if (id === SpeechService.activeRequest) {
            SpeechService.chunks = []
            SpeechService.activeRequest = ''
            SpeechService.notify?.(`朗读失败（${code}）：${message}`)
          }
        }
      })
      SpeechService.engine = engine
      SpeechService.engineKey = key
    }
    return SpeechService.engine
  }

  private static nextChunk(): void {
    const text = SpeechService.chunks.shift()
    if (text === undefined) {
      SpeechService.activeRequest = ''
      SpeechService.notify?.('朗读完成')
      return
    }
    SpeechService.sequence++
    SpeechService.activeRequest = `novelforge-${Date.now()}-${SpeechService.sequence}`
    try { SpeechService.engine?.speak(text, { requestId: SpeechService.activeRequest }) }
    catch (error) {
      SpeechService.chunks = []
      SpeechService.activeRequest = ''
      SpeechService.notify?.(`朗读失败：${String(error)}`)
    }
  }

  static stop(): void {
    const notify = SpeechService.notify
    SpeechService.notify = undefined
    SpeechService.activeRequest = ''
    SpeechService.chunks = []
    SpeechService.engine?.stop()
    notify?.('已停止朗读')
  }
}
