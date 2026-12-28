import { DatabaseSync } from 'node:sqlite'
import { chromium } from 'playwright-core'
import http from 'node:http'
import fs from 'node:fs'
import path from 'node:path'
import assert from 'node:assert/strict'
const checkRoutes = process.argv.includes('--routes')
const root = path.resolve('app/build/generated/frontend'),
  dbs = new Map(),
  keys = new Map(),
  errors = []
const novel = '/private/imports/验收小说.txt'
const files = new Map([
  [novel, Buffer.from('第一章 山门\n叶凡推开山门，走进古城。\n第二章 归途\n叶凡离开了古城。')],
])
let cursor = 0,
  opened
function invoke(method, args) {
  if (method === 'size') {
    if (!files.has(args[0])) throw Error('no such file')
    return files.get(args[0]).length
  }
  if (method === 'exists') return files.has(args[0])
  if (method === 'mkdir' || method === 'close' || method === 'silence') return true
  if (method === 'copy') {
    files.set(args[1], files.get(args[0]))
    return true
  }
  if (method === 'open') {
    opened = files.get(args[0])
    cursor = 0
    return 1
  }
  if (method === 'seek') {
    cursor = args[1]
    return true
  }
  if (method === 'read') {
    const b = opened.subarray(cursor, cursor + args[1])
    cursor += b.length
    return b.toString('base64')
  }
  if (method === 'keyRead') return keys.get(args[0]) ?? ''
  if (method === 'keyWrite') {
    keys.set(...args)
    return true
  }
  if (method !== 'sql') throw Error('Unexpected native call ' + method)
  const [file, op, sql, values = []] = args
  if (!dbs.has(file)) dbs.set(file, new DatabaseSync(':memory:'))
  const db = dbs.get(file)
  if (['begin', 'commit', 'rollback'].includes(op)) {
    db.exec(op)
    return true
  }
  try {
    const q = db.prepare(sql)
    q.setReturnArrays(true)
    if (op === 'query') return { rows: q.all(...values), columns: q.columns().map((c) => c.name) }
    if (/^\s*select/i.test(sql)) return q.get(...values)?.[0]
    const r = q.run(...values)
    return /^\s*(insert|replace)/i.test(sql) ? r.lastInsertRowid : r.changes
  } catch (e) {
    if (!/duplicate column|already exists/i.test(e.message))
      console.error('SQL', sql.slice(0, 120), e.message)
    throw e
  }
}
const server = http.createServer(async (req, res) => {
  if (req.method === 'POST') {
    let data = ''
    for await (const part of req) data += part
    try {
      res.end(JSON.stringify({ value: invoke(...JSON.parse(data)) }))
    } catch (e) {
      res.end(JSON.stringify({ error: e.message }))
    }
    return
  }
  const name = path.resolve(root, '.' + req.url)
  if (!name.startsWith(root + path.sep) || !fs.existsSync(name)) {
    res.writeHead(404)
    return res.end()
  }
  res.setHeader(
    'Content-Type',
    { '.css': 'text/css', '.js': 'application/javascript', '.svg': 'image/svg+xml', '.html': 'text/html' }[
      path.extname(name)
    ] ?? 'application/octet-stream',
  )
  if (name.endsWith('index.html'))
    return res.end(
      fs.readFileSync(name, 'utf8').replace("default-src 'none';", "default-src 'none'; connect-src 'self';"),
    )
  if (checkRoutes && name.endsWith('app.js'))
    return res.end(
      fs
        .readFileSync(name, 'utf8')
        .replace('function initRoutes(r) {', 'function initRoutes(r) { window.__testNav={router,stack};'),
    )
  fs.createReadStream(name).pipe(res)
})
await new Promise((resolve) => server.listen(0, '127.0.0.1', resolve))
const executablePath =
  process.env.CHROME_PATH ?? 'C:/Program Files (x86)/Microsoft/Edge/Application/msedge.exe'
const browser = await chromium.launch({ executablePath, headless: true })
const page = await browser.newPage({ viewport: { width: 393, height: 852 }, bypassCSP: false })
page.setDefaultTimeout(45000)
page.setDefaultNavigationTimeout(45000)
page.on('pageerror', (e) => {
  errors.push(e.message)
  console.log(e.stack?.slice(0, 900))
})
page.on('console', (m) => {
  if (m.type() === 'error' && !m.text().includes('404')) {
    console.log('console', m.text().slice(0, 400))
    errors.push(m.text())
  }
})
await page.exposeFunction('runSQL', (a) => invoke('sql', JSON.parse(a)))
await page.addInitScript(() => {
  window.Forge = {
    invoke(m, args) {
      const req = new XMLHttpRequest()
      req.open('POST', '/native', false)
      req.send(JSON.stringify([m, JSON.parse(args)]))
      return req.responseText
    },
    start(id, m, a) {
      if (m === 'sql') {
        window.runSQL(a).then(
          (value) => window.__finish(id, { value }),
          (e) => window.__finish(id, { error: e.message }),
        )
        return
      }
      if (m === 'pick' || m === 'copy' || m === 'voices') {
        const value =
          m === 'pick'
            ? ['/private/imports/验收小说.txt']
            : m === 'voices'
              ? []
              : JSON.parse(window.Forge.invoke(m, a)).value
        queueMicrotask(() => window.__finish(id, { value }))
        return
      }
      if (m !== 'http') throw Error('Unexpected async method ' + m)
      const content = JSON.stringify({
        choices: [{ message: { role: 'assistant', content: '测试回包已接收' }, finish_reason: 'stop' }],
        usage: { prompt_tokens: 120, completion_tokens: 8 },
      })
      setTimeout(() => {
        window.__status(id, 200)
        window.__chunk(id, btoa(String.fromCharCode(...new TextEncoder().encode(content))))
        window.__finish(id, { value: 200 })
      }, 50)
    },
    cancel() {},
  }
})
const click = (id) => page.locator('main:not([hidden]) #' + id).click(),
  fill = (id, v) => page.locator('main:not([hidden]) #' + id).fill(v)
const title = () => page.locator('main:not([hidden])').innerText()
try {
  await page.goto('http://127.0.0.1:' + server.address().port + '/index.html')
  await page.waitForSelector('#directComposer')
  console.log('home', await title())
  await page.screenshot({ path: '../artifacts/android-home.png' })
  await click('nav_characters')
  await click('characterPasteJson')
  await fill('pasteCardText', JSON.stringify({ name: '试验人物', description: '一位旅人' }))
  await click('pasteCardPreview')
  await page.waitForSelector('#characterName')
  assert.equal(await page.inputValue('#characterName'), '试验人物')
  await click('characterSave')
  await page.getByText('试验人物', { exact: true }).first().waitFor()
  console.log('character saved')
  await click('nav_home')
  await click('newStoryMode')
  await fill('newStoryTitle', '分支验收')
  await fill('newStoryOpening', '山门初开。')
  await click('startStoryChat')
  await page.waitForSelector('#chatComposer')
  await page.getByText('山门初开。', { exact: true }).first().waitFor()
  console.log('story', await title())
  await page.screenshot({ path: '../artifacts/android-story.png' })
  await page.reload()
  await click('nav_conversations')
  await page.getByText('分支验收', { exact: true }).first().waitFor()
  console.log('story reopened')
  await click('nav_home')
  await click('homeModel')
  await page.waitForSelector('#manageAiKeys')
  console.log('models', await title())
  await click('chatAddConnection')
  await click('chatProvider_deepseek')
  await fill('chatApiKey', 'offline-fixture')
  await click('settingsSave')
  await page.waitForSelector('#chatActive_0')
  assert.equal(await page.evaluate(() => JSON.stringify(localStorage).includes('offline-fixture')), false)
  await page.reload()
  await fill('directComposer', '第一句直聊')
  await click('directSend')
  await page.getByText('测试回包已接收', { exact: true }).first().waitFor()
  console.log('direct chat ok')
  await click('directNew')
  await click('directHistoryOpen')
  await page.waitForSelector('#directHistoryDrawer')
  await page.locator('[id^=directOpen_]').first().click()
  await page.getByText('测试回包已接收', { exact: true }).first().waitFor()
  await click('nav_conversations')
  await page.getByText('分支验收', { exact: true }).first().waitFor()
  assert(!(await title()).includes('第一句直聊'))
  console.log('direct/story isolation ok')
  await click('nav_home')
  await click('newStoryMode')
  await click('homeWorldCards')
  await click('worldPasteJson')
  await fill(
    'pasteCardText',
    JSON.stringify({ name: '试验世界', description: '一座古城', opening: '城门大开。' }),
  )
  await click('pasteCardPreview')
  await click('worldCharacter_0')
  await click('worldSave')
  await page.waitForSelector('#worldStart_0')
  console.log('world saved')
  await click('worldStart_0')
  await page.waitForSelector('#chatComposer')
  await page.getByText('城门大开。', { exact: true }).first().waitFor()
  console.log('world started', await title())
  const story = await page.evaluate(() => window.__testNav?.stack.value.slice(-1)[0].vm.currentStoryId)
  const conversation = await page.evaluate(() => window.__testNav?.router.getParams().conversationId)
  await fill('chatComposer', '向前走')
  await click('chatSend')
  await page.getByText('测试回包已接收', { exact: true }).first().waitFor()
  console.log('world chat ok')
  await page.reload()
  await click('pageAction')
  await click('settingsGuide')
  await page.getByText('添加第一个 AI', { exact: true }).first().waitFor()
  await click('pageBack')
  await click('settingsDatabase')
  await page.getByText('第一句直聊', { exact: true }).first().waitFor()
  console.log('database', await title())
  await page.reload()
  await click('nav_stories')
  await click('pageAction')
  await page
    .getByText(/验收小说/)
    .first()
    .waitFor()
  await click('openImportRecords')
  await page.waitForSelector('[id^=canonOpen-]')
  console.log('TXT indexed')
  await page.getByText('移除记录', { exact: true }).click()
  await page.getByRole('button', { name: '移除', exact: true }).click()
  await page.locator('[id^=canonOpen-]').waitFor({ state: 'detached' })
  await page.reload()
  await click('pageAction')
  await click('settingsDatabase')
  await page
    .getByText(/验收小说/)
    .first()
    .click()
  await page.waitForSelector('#dataRestore')
  await page.locator('[id^=dataCanon-]').first().click()
  await page.waitForSelector('main[data-page=CanonKnowledgePage]')
  console.log('hidden TXT still available')
  const source = await page.evaluate(() => window.__testNav?.router.getParams())
  await click('pageBack')
  await click('dataRestore')
  await click('dataHistory')
  await page.waitForSelector('[id^=canonOpen-]')
  console.log('history restored')
  if (checkRoutes) {
    const { routes } = JSON.parse(fs.readFileSync('app/build/port-inventory.json', 'utf8'))
    for (const url of routes) {
      const params = url.includes('Canon')
        ? source
        : { conversationId: conversation, storyId: story, storyTitle: 'Test' }
      await page.evaluate(({ url, params }) => window.__testNav.router.replaceUrl({ url, params }), {
        url,
        params,
      })
      await page.waitForFunction(
        () =>
          new Promise((resolve) => requestAnimationFrame(() => requestAnimationFrame(() => resolve(true)))),
      )
      const rendered = await page
        .locator('main:not([hidden])')
        .evaluate((m) => [
          m.dataset.page,
          m.childElementCount,
          m.innerText.slice(0, 40).replaceAll('\n', ' '),
        ])
      console.log('render', url, ...rendered)
      if (!rendered[1] || 'pages/' + rendered[0] !== url) errors.push('Wrong or empty page ' + url)
    }
  }
  assert.deepEqual(errors, [])
} catch (e) {
  console.log(
    'screen',
    await page
      .locator('body')
      .innerText()
      .catch(() => ''),
  )
  await page.screenshot({ path: '../artifacts/android-failure.png' })
  throw e
} finally {
  await browser.close()
  server.close()
  for (const db of dbs.values()) db.close()
}
