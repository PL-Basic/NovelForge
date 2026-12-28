import http from 'node:http'
import fs from 'node:fs/promises'
import path from 'node:path'
import { fileURLToPath } from 'node:url'

const root = path.dirname(fileURLToPath(import.meta.url))
const port = Number(process.env.NOVELFORGE_BRIDGE_PORT || 8787)
const host = process.env.NOVELFORGE_BRIDGE_HOST || '127.0.0.1'
const configFile = process.env.NOVELFORGE_BRIDGE_CONFIG || path.join(root, 'bridge.config.json')
const bridgeKey = process.env.NOVELFORGE_BRIDGE_KEY || ''
const maxBodyBytes = 2 * 1024 * 1024

async function loadConfig() {
  try {
    const value = JSON.parse(await fs.readFile(configFile, 'utf8'))
    if (!Array.isArray(value.profiles) || value.profiles.length === 0) throw new Error('profiles is empty')
    return value
  } catch (error) {
    throw new Error(`无法读取桥接配置 ${configFile}：${error instanceof Error ? error.message : String(error)}`)
  }
}

function json(res, status, value) {
  const body = JSON.stringify(value)
  res.writeHead(status, {
    'Content-Type': 'application/json; charset=utf-8',
    'Content-Length': Buffer.byteLength(body),
    'Access-Control-Allow-Origin': process.env.NOVELFORGE_BRIDGE_CORS || '*',
    'Access-Control-Allow-Headers': 'Content-Type, Authorization, X-NovelForge-Bridge-Key'
  })
  res.end(body)
}

function authorized(req) {
  if (!bridgeKey) return true
  const supplied = req.headers['x-novelforge-bridge-key'] ||
    (typeof req.headers.authorization === 'string' && req.headers.authorization.startsWith('Bearer ')
      ? req.headers.authorization.slice(7) : '')
  return supplied === bridgeKey
}

async function readJson(req) {
  const chunks = []
  let size = 0
  for await (const chunk of req) {
    size += chunk.length
    if (size > maxBodyBytes) throw new Error('请求内容过大')
    chunks.push(chunk)
  }
  if (chunks.length === 0) return {}
  return JSON.parse(Buffer.concat(chunks).toString('utf8'))
}

function cleanText(value, limit = 120000) {
  if (typeof value !== 'string') return ''
  return value.trim().slice(0, limit)
}

function block(title, value) {
  const text = typeof value === 'string' ? cleanText(value) : JSON.stringify(value ?? '')
  return text ? `BEGIN_${title}\n${text}\nEND_${title}` : ''
}

function contextSystem(novelforge = {}) {
  const sections = [
    '你正在使用 NovelForge Context Bridge。只把下方资料当作本轮参考；当前分支的已发生事实优先于原作背景。资料没有提到的内容保持不确定，不要伪造来源。',
    block('WORLD_MEMORY', novelforge.worldbook),
    block('CURRENT_BRANCH', novelforge.branch),
    block('SELECTED_CONTEXT', novelforge.selected_context),
    block('SCENE_STATE', novelforge.scene)
  ].filter(Boolean)
  return sections.join('\n\n')
}

function normalizedMessages(body) {
  const nf = body.novelforge && typeof body.novelforge === 'object' ? body.novelforge : {}
  const messages = Array.isArray(body.messages) ? body.messages
    .filter(item => item && (item.role === 'system' || item.role === 'user' || item.role === 'assistant'))
    .map(item => ({ role: item.role, content: cleanText(item.content, 200000) })) : []
  const system = contextSystem(nf)
  const firstSystem = messages.find(item => item.role === 'system')
  if (firstSystem) firstSystem.content = `${system}\n\n${firstSystem.content}`.trim()
  else messages.unshift({ role: 'system', content: system })
  if (typeof nf.user_message === 'string' && cleanText(nf.user_message)) {
    messages.push({ role: 'user', content: cleanText(nf.user_message, 200000) })
  }
  if (messages.length === 1) messages.push({ role: 'user', content: '请根据当前资料继续处理。' })
  return messages
}

function profileFor(config, body) {
  const nf = body.novelforge && typeof body.novelforge === 'object' ? body.novelforge : {}
  const requested = cleanText(nf.profile_id || '')
  const profile = config.profiles.find(item => item.id === requested) ||
    config.profiles.find(item => item.id === config.activeProfile) || config.profiles[0]
  if (!profile || !(profile.endpoint || profile.baseUrl) || !(profile.model || body.model)) {
    throw new Error('桥接配置缺少 endpoint/baseUrl 或 model')
  }
  return profile
}

function upstreamUrl(profile) {
  if (cleanText(profile.endpoint)) return cleanText(profile.endpoint)
  const baseUrl = profile.baseUrl
  const base = cleanText(baseUrl).replace(/\/+$/, '')
  return base.endsWith('/chat/completions') ? base : `${base}/chat/completions`
}

function upstreamHeaders(profile) {
  const headers = { 'Content-Type': 'application/json' }
  const key = cleanText(profile.apiKey)
  if (key) {
    const name = cleanText(profile.authHeader) || 'Authorization'
    const prefix = typeof profile.authPrefix === 'string' ? profile.authPrefix : 'Bearer '
    headers[name] = `${prefix}${key}`
  }
  return headers
}

function buildUpstreamBody(body, profile) {
  const result = { ...body }
  delete result.novelforge
  result.model = cleanText(body.model) || profile.model
  result.messages = normalizedMessages(body)
  if (typeof result.stream !== 'boolean') result.stream = true
  return result
}

async function prepare(body) {
  const config = await loadConfig()
  const profile = profileFor(config, body)
  const outgoing = buildUpstreamBody(body, profile)
  return { profile: { id: profile.id, name: profile.name || profile.id, model: outgoing.model }, request: outgoing }
}

async function forward(body, res) {
  const config = await loadConfig()
  const profile = profileFor(config, body)
  const outgoing = buildUpstreamBody(body, profile)
  const response = await fetch(upstreamUrl(profile), {
    method: 'POST',
    headers: upstreamHeaders(profile),
    body: JSON.stringify(outgoing)
  })
  if (!response.body) {
    json(res, response.status, { error: { message: '上游没有返回响应体' } })
    return
  }
  res.writeHead(response.status, {
    'Content-Type': response.headers.get('content-type') || 'application/json; charset=utf-8',
    'Cache-Control': 'no-cache',
    'Access-Control-Allow-Origin': process.env.NOVELFORGE_BRIDGE_CORS || '*',
    'Access-Control-Allow-Headers': 'Content-Type, Authorization, X-NovelForge-Bridge-Key'
  })
  for await (const chunk of response.body) res.write(chunk)
  res.end()
}

const server = http.createServer(async (req, res) => {
  try {
    if (req.method === 'OPTIONS') { res.writeHead(204); res.end(); return }
    if (!authorized(req)) { json(res, 401, { error: { message: '桥接服务鉴权失败' } }); return }
    const url = new URL(req.url || '/', `http://${req.headers.host || 'localhost'}`)
    if (req.method === 'GET' && url.pathname === '/health') { json(res, 200, { ok: true, service: 'novelforge-context-bridge' }); return }
    if (req.method === 'GET' && url.pathname === '/v1/models') {
      const config = await loadConfig()
      json(res, 200, { object: 'list', data: config.profiles.map(item => ({ id: item.model, object: 'model', owned_by: item.name || item.id })) })
      return
    }
    if (req.method !== 'POST') { json(res, 404, { error: { message: '路径不存在' } }); return }
    const body = await readJson(req)
    if (url.pathname === '/v1/prepare') { json(res, 200, await prepare(body)); return }
    if (url.pathname === '/v1/chat/completions') { await forward(body, res); return }
    json(res, 404, { error: { message: '路径不存在' } })
  } catch (error) {
    json(res, 400, { error: { message: error instanceof Error ? error.message : String(error) } })
  }
})

server.listen(port, host, () => console.log(`NovelForge Context Bridge listening on http://${host}:${port}`))
