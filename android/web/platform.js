import { native, request } from './bridge.js'
export { preferences, relationalStore } from './storage.js'
export { router, promptAction } from './navigation.js'
export const KeyboardAvoidMode = { RESIZE: 1 },
  ConfigurationConstant = {
    ColorMode: { COLOR_MODE_DARK: 'dark', COLOR_MODE_LIGHT: 'light', COLOR_MODE_NOT_SET: 'system' },
  },
  resourceManager = { ColorMode: { DARK: 'dark' } }
const decode = (s) => Uint8Array.from(atob(s), (c) => c.charCodeAt(0))
function encode(data) {
  const u = new Uint8Array(data)
  let s = ''
  for (let i = 0; i < u.length; i += 16384) s += String.fromCharCode(...u.subarray(i, i + 16384))
  return btoa(s)
}
export const util = {
  generateRandomUUID: () =>
    crypto.randomUUID?.() ??
    Array.from(crypto.getRandomValues(new Uint8Array(16)), (n) => n.toString(16).padStart(2, '0')).join(''),
  TextDecoder: class extends TextDecoder {
    static create(enc) {
      return new this(enc)
    }
    decodeToString(...a) {
      return this.decode(...a)
    }
    decodeWithStream(data) {
      return this.decode(data)
    }
  },
  TextEncoder: class extends TextEncoder {
    encodeInto(s) {
      return this.encode(s)
    }
  },
  Base64Helper: class {
    encodeToStringSync(v) {
      return encode(v)
    }
    decodeSync(s) {
      return decode(s)
    }
    async decode(s) {
      return decode(s)
    }
    async encodeToString(d) {
      return encode(d)
    }
  },
}
export const cryptoFramework = {
  createMd() {
    let parts = []
    return {
      async update({ data }) {
        parts.push(data)
      },
      async digest() {
        const data = await crypto.subtle.digest('SHA-256', await new Blob(parts).arrayBuffer())
        parts = []
        return { data: new Uint8Array(data) }
      },
    }
  },
}
export const ColorMetrics = {
  resourceColor(c) {
    const v = c.startsWith('var(')
      ? getComputedStyle(document.documentElement).getPropertyValue(c.slice(4, -1))
      : c
    let n = parseInt(v.replace('#', ''), 16)
    return { red: (n >> 16) & 255, green: (n >> 8) & 255, blue: n & 255 }
  },
  rgba: (r, g, b, a) => ({ color: `rgba(${r},${g},${b},${a})` }),
}
export const fileUri = { getUriFromPath: (p) => p }
export const fileIo = {
  OpenMode: { READ_ONLY: 0, READ_WRITE: 1, CREATE: 2, TRUNC: 4, WRITE_ONLY: 8 },
  async open(p, m = 0) {
    return { fd: native('open', p, m), path: p }
  },
  async close(f) {
    native('close', f.fd ?? f)
  },
  async read(fd, b) {
    const bytes = decode(native('read', fd, b.byteLength))
    new Uint8Array(b).set(bytes)
    return bytes.length
  },
  async write(fd, b) {
    return native('write', fd, encode(b))
  },
  lseek(fd, pos) {
    native('seek', fd, pos)
  },
  async access(p) {
    return native('exists', p)
  },
  async mkdir(p) {
    native('mkdir', p)
  },
  async stat(p) {
    return { size: native('size', p) }
  },
  async unlink(p) {
    native('delete', p)
  },
  copy: (p, t) => request('copy', p, t),
  async readText(p) {
    const f = await this.open(p)
    try {
      return new TextDecoder().decode(decode(native('read', f.fd, native('size', p))))
    } finally {
      await this.close(f)
    }
  },
}
export const picker = {
  DocumentSelectOptions: class {},
  DocumentSaveOptions: class {},
  DocumentViewPicker: class {
    async select(o) {
      const filters = o?.fileSuffixFilters ?? []
      const allowed = filters
        .flatMap((v) => v.split('|').pop().toLowerCase().split(','))
        .filter((s) => s.startsWith('.'))
      const paths = await request('pick', false, '*/*', '', o?.maxSelectNumber ?? 1)
      if (allowed.length && paths.some((p) => !allowed.some((s) => p.toLowerCase().endsWith(s))))
        throw Error('请选择以下格式的文件：' + allowed.join('、'))
      return paths
    }
    save(o) {
      return request('pick', true, 'application/json', o?.newFileNames?.[0] ?? 'novelforge.json')
    }
  },
}
export const photoAccessHelper = {
  PhotoViewMIMETypes: { IMAGE_TYPE: 'image/*' },
  PhotoViewPicker: class {
    async select(o) {
      return { photoUris: await request('pick', false, 'image/*', '', o.maxSelectNumber) }
    }
  },
}
export const pasteboard = {
  MIMETYPE_TEXT_PLAIN: 'text/plain',
  createData: (_, s) => s,
  getSystemPasteboard: () => ({
    async setData(s) {
      native('clipboardSet', s)
    },
    async getData() {
      return { getPrimaryText: () => native('clipboardGet') }
    },
  }),
}
export const image = {
  createImageSource(data) {
    let bitmap
    return {
      async getImageInfo() {
        bitmap = await createImageBitmap(new Blob([data]))
        return { size: bitmap }
      },
      release() {
        bitmap?.close()
      },
    }
  },
}
let voiceListener
globalThis.__voice = (event, id) =>
  event === 'onError'
    ? voiceListener?.onError(id, 1, '系统语音引擎错误')
    : voiceListener?.[event]?.(id, { type: 1 })
export const textToSpeech = {
  async createEngine(o) {
    const voices = await request('voices')
    return {
      setListener(l) {
        voiceListener = l
      },
      async listVoices({ online }) {
        return voices.filter((v) => v.online === online)
      },
      speak(s, { requestId }) {
        native('speak', s, requestId, o.person, o.language)
      },
      stop() {
        native('silence')
      },
      shutdown() {
        this.stop()
      },
    }
  },
}
const receivers = new Map()
globalThis.__status = (id, c) => {
  const r = receivers.get(id)
  if (r) r.code = c
}
globalThis.__chunk = (id, s) => receivers.get(id)?.accept(decode(s))
class Http {
  handlers = {}
  on(k, f) {
    this.handlers[k] = f
  }
  async send(url, o, stream) {
    const buffers = []
    this.stream = stream
    this.accept = (bytes) => (stream ? this.handlers.dataReceive?.(bytes.buffer) : buffers.push(bytes))
    const p = (this.pending = request('http', url, o))
    receivers.set(p.id, this)
    try {
      const code = await p
      if (stream) {
        this.handlers.dataEnd?.()
        return code
      }
      const data = new Blob(buffers)
      return {
        responseCode: code,
        result: o.expectDataType === 'buffer' ? await data.arrayBuffer() : await data.text(),
      }
    } finally {
      receivers.delete(p.id)
      this.pending = null
    }
  }
  request(url, o) {
    return this.send(url, o, false)
  }
  requestInStream(url, o) {
    return this.send(url, o, true)
  }
  destroy() {
    this.pending?.cancel()
  }
}
export const http = {
  RequestMethod: { GET: 'GET', POST: 'POST' },
  HttpDataType: { STRING: 'string', ARRAY_BUFFER: 'buffer' },
  createHttp: () => new Http(),
}
