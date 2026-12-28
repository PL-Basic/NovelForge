import fs from 'node:fs'
import path from 'node:path'
import { build } from 'esbuild'
import ts from 'typescript'
const root = path.resolve('../entry/src/main'),
  src = root + '/ets',
  assets = path.resolve('app/build/generated/frontend')
const profile = JSON.parse(fs.readFileSync(root + '/resources/base/profile/main_pages.json', 'utf8')).src
const widgets = new Set(
  'Row Column Scroll Grid GridItem Stack List ListItem Button Text Flex RelativeContainer'.split(' '),
)
// ArkUI container blocks become nested render closures. Track real delimiters, not strings/comments.
function blocks(code) {
  const scanner = ts.createScanner(ts.ScriptTarget.Latest, true, ts.LanguageVariant.Standard, code)
  const K = ts.SyntaxKind,
    edits = [],
    stack = [],
    templates = []
  let prev = '',
    container = false
  for (let k = scanner.scan(); k !== K.EndOfFileToken; k = scanner.scan()) {
    const at = scanner.getTokenPos()
    if (k === K.TemplateHead) templates.push(stack.length)
    if (k === K.CloseBraceToken && templates.at(-1) === stack.length) {
      k = scanner.reScanTemplateToken(false)
      if (k === K.TemplateTail) templates.pop()
    }
    if (
      k === K.SlashToken &&
      ['=', '(', ',', 'return', '=>', '!', ':', '[', '||', '&&', '?', ';', '{', '}'].includes(prev)
    )
      k = scanner.reScanSlashToken()
    const token = scanner.getTokenText()
    let next = false
    if (k === K.OpenParenToken) stack.push(widgets.has(prev) ? 'widget' : '(')
    if (k === K.CloseParenToken) next = stack.pop() === 'widget'
    if (k === K.OpenBraceToken) {
      stack.push(container ? 'children' : '{')
      if (container) edits.push([at, '.children(()=>'])
    }
    if (k === K.CloseBraceToken && stack.pop() === 'children') edits.push([at + 1, ')'])
    prev = token
    container = next
  }
  for (const [pos, text] of edits.reverse()) code = code.slice(0, pos) + text + code.slice(pos)
  return code
}
function convert(code, file) {
  if (!code.includes('@Component')) return code
  const defs = []
  code = blocks(code)
    .replace(/(?:export\s+)?struct\s+(\w+)\s*\{/g, (_, name) => {
      defs.push(`export const ${name}=__widget(${name}View, '${name}')`)
      return `class ${name}View extends __View {`
    })
    .replace(/@(State|Entry|Component|Builder|Prop|Link)\b/g, '')
    .replace(/@Watch\('([^']+)'\)\s*(\w+)/g, (_, fn, field) => `__watch_${field} = '${fn}'; ${field}`)
    .replace(
      /@StorageLink\('([^']+)'\)\s*(\w+)\s*:[^=]+=[^\n]+/g,
      (_, key, name) => `get ${name}(){return AppStorage.get('${key}')||0}`,
    )
    .replace(/:\s*\$(historyBusy|selectedCharacterIds|actionRequest|pastedText)\b/g, ": __link(this, '$1')")
  const sf = ts.createSourceFile(file + '.ts', code, ts.ScriptTarget.Latest, true)
  if (sf.parseDiagnostics.length) {
    const d = sf.parseDiagnostics[0]
    throw Error(
      `${file}:${sf.getLineAndCharacterOfPosition(d.start).line + 1} ${d.messageText} ${code.slice(d.start - 36, d.start + 52)}`,
    )
  }
  code = code.replace(
    /(?<![.\w])(Blank|Button|Checkbox|Column|Divider|Grid|GridItem|Image|List|ListItem|LoadingProgress|PasteButton|Progress|Row|Scroll|Select|Slider|Stack|Text|TextArea|TextInput|Toggle)(?=\s*\()/g,
    'ark$1',
  )
  return code + '\n' + defs.join('\n')
}
fs.mkdirSync(assets, { recursive: true })
for (const name of ['rawfile', 'base/media'])
  fs.cpSync(root + '/resources/' + name, assets + '/' + path.basename(name), { recursive: true })
for (const f of ['index.html', 'ui.css']) fs.copyFileSync('web/' + f, assets + '/' + f)
const themes = ['base', 'dark'].map((dir) =>
  Object.fromEntries(
    JSON.parse(fs.readFileSync(`${root}/resources/${dir}/element/color.json`, 'utf8')).color.map((c) => [
      c.name,
      c.value,
    ]),
  ),
)
const entry =
  `import {mount} from './web/ui.js';import './web/platform.js';\n` +
  profile
    .map((route) => `import {${path.basename(route)}} from '${src.replaceAll('\\', '/')}/${route}.ets'`)
    .join('\n') +
  `\nmount({${profile.map((x) => path.basename(x)).join(',')}},${JSON.stringify(themes)})`
const plugin = {
  name: 'novelforge-arkts',
  setup(b) {
    b.onResolve({ filter: /^(@kit\.|libnovelforge_gguf)/ }, () => ({ path: path.resolve('web/platform.js') }))
    b.onResolve({ filter: /\/ApiKeyStore$/ }, () => ({ path: path.resolve('web/keys.js') }))
    b.onLoad({ filter: /\.ets$/ }, ({ path: p }) => ({
      loader: 'ts',
      contents: convert(fs.readFileSync(p, 'utf8'), p),
    }))
  },
}
const result = await build({
  stdin: { contents: entry, resolveDir: process.cwd() },
  bundle: true,
  outfile: assets + '/app.js',
  resolveExtensions: ['.ets', '.ts', '.js', '.json'],
  plugins: [plugin],
  metafile: true,
  target: 'chrome89',
  define: {
    __VUE_OPTIONS_API__: 'false',
    __VUE_PROD_DEVTOOLS__: 'false',
    __VUE_PROD_HYDRATION_MISMATCH_DETAILS__: 'false',
    'process.env.NODE_ENV': '"production"',
  },
  tsconfigRaw: { compilerOptions: { useDefineForClassFields: false } },
})
const modules = Object.keys(result.metafile.inputs).filter((p) => p.endsWith('.ets'))
console.log('Bundled', profile.length, 'routes,', modules.length, 'ArkTS modules')
fs.writeFileSync('app/build/port-inventory.json', JSON.stringify({ routes: profile, modules }, null, 2))
