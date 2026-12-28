import {
  createApp,
  shallowReactive,
  reactive,
  h,
  watch,
  onBeforeUnmount,
  onMounted,
  nextTick,
  ref,
} from 'vue'
import { stack, initRoutes, overlays, promptAction } from './navigation.js'
import { restoreAppearance } from '../../entry/src/main/ets/service/AppearanceSettings.ets'
const prefs = reactive(new Map()),
  dark = matchMedia('(prefers-color-scheme:dark)')
let themes,
  mode = 'system'
function theme(next) {
  mode = next
  const night = mode === 'dark' || (mode === 'system' && dark.matches)
  document.documentElement.style.colorScheme = night ? 'dark' : 'light'
  for (const [k, v] of Object.entries({ ...themes[0], ...themes[+night] }))
    document.documentElement.style.setProperty('--' + k, color(v))
  prefs.set('appearanceRevision', (prefs.get('appearanceRevision') || 0) + 1)
}
const context = {
  filesDir: '/private',
  getApplicationContext: () => ({ setColorMode: theme }),
  resourceManager: {
    getConfigurationSync: () => ({ colorMode: document.documentElement.style.colorScheme }),
  },
}
const ui = {
  setKeyboardAvoidMode() {},
  getFocusController: () => ({
    clearFocus: () => document.activeElement?.blur(),
    requestFocus: (k) => document.getElementById(k)?.focus(),
  }),
  animateTo: (_, fn) => fn(),
}
class View {
  getUIContext() {
    return ui
  }
}
class Scroller {
  scrollTo({ xOffset, yOffset }) {
    nextTick(() => this.el?.scrollTo(xOffset, yOffset))
  }
  scrollToIndex(i, animate, align) {
    nextTick(() =>
      this.el?.children[i]?.scrollIntoView({
        block: align === 'START' ? 'start' : 'end',
        behavior: animate ? 'smooth' : 'auto',
      }),
    )
  }
  scrollEdge(edge) {
    this.scrollTo({ xOffset: 0, yOffset: edge === 'Top' ? 0 : 1e9 })
  }
  currentOffset() {
    return { xOffset: this.el?.scrollLeft ?? 0, yOffset: this.el?.scrollTop ?? 0 }
  }
}
class Editor {
  deleteText({ start, end }) {
    this.el?.setRangeText('', start, end, 'end')
  }
  addText(text, { offset }) {
    this.el?.setRangeText(text, offset, offset, 'end')
  }
  setTextSelection(start, end) {
    this.el?.setSelectionRange(start, end)
  }
  stopEditing() {
    this.el?.blur()
  }
  caretPosition(pos) {
    this.el?.setSelectionRange(pos, pos)
  }
}
const LINK = Symbol('link')
let tree = []
function collect(fn) {
  const parent = tree
  tree = []
  try {
    fn()
    return tree
  } finally {
    tree = parent
  }
}
function component(Type, name) {
  const Child = {
    name,
    props: ['data', 'page'],
    setup(props) {
      const raw = new Type(),
        bindings = props.data ?? {},
        defaults = { ...raw }
      for (const [k, v] of Object.entries(bindings)) {
        if (v?.[LINK])
          Object.defineProperty(raw, k, {
            get() {
              return v.link[v.key]
            },
            set(x) {
              v.link[v.key] = x
            },
            configurable: true,
          })
        else if (v !== undefined) raw[k] = v
      }
      if (raw.messageDataSource) raw.messageDataSource = shallowReactive(raw.messageDataSource)
      const vm = shallowReactive(raw)
      if (props.page) props.page.vm = vm
      for (const [k, fn] of Object.entries(raw))
        if (k.startsWith('__watch_'))
          watch(
            () => vm[k.slice(8)],
            () => vm[fn](),
            { flush: 'sync' },
          )
      watch(
        () => props.data,
        (values) => {
          for (const [k, v] of Object.entries(values ?? {}))
            if (!v?.[LINK]) vm[k] = v === undefined ? defaults[k] : v
        },
        { flush: 'sync' },
      )
      vm.aboutToAppear?.()
      onMounted(() => vm.onPageShow?.())
      onBeforeUnmount(() => vm.aboutToDisappear?.())
      return () => {
        try {
          return collect(() => vm.build()).map(render)
        } catch (e) {
          console.error(
            'Render failure',
            name,
            Object.keys(raw)
              .filter((k) => vm[k] === undefined)
              .join(','),
          )
          throw e
        }
      }
    },
  }
  const widget = (data = {}) => node('Component', { Child, data })
  widget.Child = Child
  return widget
}
function node(kind, ...args) {
  const n = { kind, args, attrs: {}, children: [] }
  tree.push(n)
  const chain = new Proxy(
    {},
    {
      get:
        (_, key) =>
        (v, ...rest) => {
          if (key === 'children') n.children = collect(v)
          else n.attrs[key] = v
          return chain
        },
    },
  )
  return chain
}
function each(items, fn, key) {
  items.forEach((v, i) => {
    const start = tree.length
    fn(v, i)
    if (key) for (let j = start; j < tree.length; j++) tree[j].key = String(key(v, i)) + ':' + (j - start)
  })
}
const enums =
  'Alignment BarState ButtonStyleMode ButtonType CopyOptions Curve Edge EdgeEffect FlexAlign HorizontalAlign ImageFit ImageSize InputType ItemAlign PanDirection PasteButtonOnClickResult ProgressType ScrollAlign ScrollDirection TextAlign TextContentStyle TextOverflow ToggleType TransitionEdge VerticalAlign WordBreak'
for (const e of enums.split(' ')) globalThis[e] = new Proxy({}, { get: (_, k) => k })
const types =
  'Blank Button Checkbox Column Divider Grid GridItem Image List ListItem LoadingProgress PasteButton Progress Row Scroll Select Slider Stack Text TextArea TextInput Toggle'
for (const type of types.split(' ')) globalThis['ark' + type] = (...args) => node(type, ...args)
Object.assign(globalThis, {
  __View: View,
  __widget: component,
  __link: (link, key) => ({ [LINK]: true, link, key }),
  getContext: () => context,
  AppStorage: {
    get: (k) => prefs.get(k),
    setOrCreate: (k, v) => prefs.set(k, v),
    delete: (k) => prefs.delete(k),
  },
  $rawfile: (x) => 'rawfile/' + x,
  $r: (x) =>
    x.includes('.color.') ? `var(--${x.split('.').pop()})` : 'media/' + x.split('.').pop() + '.svg',
  Color: { Transparent: 'transparent', White: '#fff' },
  FontWeight: { Bold: 700, Regular: 400, Normal: 400, Medium: 500 },
  ForEach: each,
  LazyForEach: (data, fn, key) =>
    each(
      Array.from({ length: data.totalCount() }, (_, i) => data.getData(i)),
      fn,
      key,
    ),
  Scroller,
  ListScroller: Scroller,
  TextAreaController: Editor,
  TransitionEffect: { move: (x) => x, OPACITY: 1 },
  LongPressGesture: () => ({ onAction: (fn) => fn }),
  PanGesture: () => ({ onActionEnd: (fn) => fn }),
})
function color(s) {
  return /^#[0-9a-f]{8}$/i.test(s) ? '#' + s.slice(3) + s.slice(1, 3) : s
}
const size = (x) =>
    typeof x === 'number' ? x + 'px' : typeof x === 'string' ? x.replace(/(\d)vp/g, '$1px') : x,
  align = (x) =>
    ({ Start: 'flex-start', End: 'flex-end', Center: 'center', Top: 'flex-start', Bottom: 'flex-end' })[x]
function box(style, k, v) {
  if (v == null) return
  if (typeof v !== 'object') style[k] = size(v)
  else for (const [side, n] of Object.entries(v)) style[k + side[0].toUpperCase() + side.slice(1)] = size(n)
}
function styles(kind, a, opt) {
  const s = {
    color: color(a.fontColor ?? a.color),
    fontWeight: a.fontWeight,
    backgroundColor: color(a.backgroundColor),
    opacity: a.opacity,
    alignSelf: align(a.alignSelf),
    alignItems: align(a.alignItems),
    justifyContent: align(a.justifyContent),
    textAlign: a.textAlign?.toLowerCase(),
    objectFit: a.objectFit?.toLowerCase(),
    gap: size(opt?.space),
  }
  for (const k of ['minHeight', 'maxHeight', 'minWidth', 'maxWidth'])
    if (a.constraintSize?.[k] != null) s[k] = size(a.constraintSize[k])
  for (const k of ['width', 'height', 'fontSize', 'lineHeight', 'padding', 'margin', 'borderRadius'])
    box(s, k, a[k])
  if (a.font?.size) s.fontSize = size(a.font.size)
  if (a.layoutWeight) s.flex = `${a.layoutWeight} 1 0px`
  if (a.border) {
    s.borderStyle = 'solid'
    s.borderColor = color(a.border.color)
    s.borderWidth = '0'
    if (typeof a.border.width === 'object') {
      for (const [side, v] of Object.entries(a.border.width)) s[`border-${side}-width`] = size(v)
    } else s.borderWidth = size(a.border.width)
  }
  if (a.backgroundImage) {
    s.backgroundImage = `url(${JSON.stringify(a.backgroundImage)})`
    s.backgroundSize = 'cover'
  }
  if (a.maxLines) {
    Object.assign(s, {
      overflow: 'hidden',
      display: '-webkit-box',
      WebkitLineClamp: String(a.maxLines),
      WebkitBoxOrient: 'vertical',
    })
  }
  if (kind === 'Grid') {
    s.gridTemplateColumns = a.columnsTemplate
    s.columnGap = size(a.columnsGap)
    s.rowGap = size(a.rowsGap)
  }
  if (kind === 'Divider') {
    s.backgroundColor = color(a.color)
    s.height = size(a.strokeWidth ?? 1)
  }
  if (a.scrollable === 'Horizontal') Object.assign(s, { overflowX: 'auto', overflowY: 'hidden' })
  if (a.clip) s.overflow = 'hidden'
  if (a.selectedColor) s.accentColor = color(a.selectedColor)
  return s
}
function render(n) {
  const {
    attrs: a,
    kind: k,
    args: [o],
    children,
  } = n
  if (k === 'Component') return h(o.Child, { data: o.data, key: n.key ?? a.id })
  const style = styles(k, a, o)
  let tag = 'div',
    content = children.map(render)
  const p = {
    style,
    id: a.id,
    class: k,
    key: n.key ?? a.id,
    'aria-label': a.accessibilityText,
    disabled: a.enabled === false ? true : undefined,
  }
  if (a.onClick || a.bindMenu)
    p.onClick = (e) => {
      e.stopPropagation()
      if (!p.disabled) {
        if (a.bindMenu) AlertDialog.show({ buttons: a.bindMenu })
        else a.onClick(e, 'SUCCESS')
      }
    }
  if (a.onFocus) p.onFocus = a.onFocus
  if (a.onBlur) p.onBlur = a.onBlur
  if (a.gesture)
    p.onContextmenu = (e) => {
      e.preventDefault()
      a.gesture(e)
    }
  if (a.parallelGesture) {
    let start
    p.onTouchstart = (e) => (start = e.touches[0].clientX)
    p.onTouchend = (e) => a.parallelGesture({ offsetX: e.changedTouches[0].clientX - start })
  }
  if (k === 'Button' || k === 'PasteButton') {
    tag = 'button'
    if (k === 'PasteButton') content = '粘贴'
    else if (typeof o === 'string') content = o
  }
  if (k === 'Text') content = String(o ?? '')
  if (k === 'Image') {
    tag = 'img'
    content = null
    p.alt = ''
    p.src = o || undefined
    if (a.onComplete)
      p.onLoad = (e) =>
        a.onComplete({ loadingStatus: 1, width: e.target.naturalWidth, height: e.target.naturalHeight })
    if (a.onError) p.onError = a.onError
    if (a.fillColor && String(o).endsWith('.svg')) {
      tag = 'div'
      style.webkitMask = `url("${o}") center / contain no-repeat`
      style.backgroundColor = color(a.fillColor)
      delete p.src
    }
  }
  if (k === 'TextInput' || k === 'TextArea') {
    tag = k === 'TextArea' ? 'textarea' : 'input'
    content = null
    p.value = o?.text ?? ''
    p.placeholder = o?.placeholder
    p.maxlength = a.maxLength
    if (a.enableAutoFill === false || a.type === 'Password') p.autocomplete = 'off'
    if (a.type === 'Password') p.type = 'password'
    if (a.type === 'Number') p.inputmode = 'numeric'
    p.onInput = (e) => {
      a.onChange?.(e.target.value)
      if (k === 'TextArea' && !a.height) autoHeight(e.target)
    }
    if (a.onSubmit)
      p.onKeydown = (e) => {
        if (e.key === 'Enter' && !e.isComposing) a.onSubmit(e.target.value)
      }
  }
  if (k === 'Select') {
    tag = 'select'
    content = (o ?? []).map(({ value }, i) => h('option', { value: i, selected: i === a.selected }, value))
    p.onChange = (e) => a.onSelect?.(e.target.selectedIndex, o[e.target.selectedIndex].value)
  }
  if (k === 'Toggle' || k === 'Checkbox') {
    tag = 'input'
    p.type = 'checkbox'
    p.checked = o?.isOn ?? a.select
    content = null
    p.onChange = (e) => a.onChange?.(e.target.checked)
  }
  if (k === 'Slider') {
    tag = 'input'
    p.type = 'range'
    Object.assign(p, o)
    p.onInput = (e) => a.onChange?.(Number(e.target.value))
    content = null
  }
  if (k === 'Progress' || k === 'LoadingProgress') {
    tag = 'progress'
    p.max = o?.total
    p.value = o?.value
    content = null
  }
  const ctrl = k === 'Scroll' ? o : (o?.controller ?? o?.scroller)
  if (ctrl || a.onAreaChange || k === 'TextArea')
    p.ref = (el) => {
      if (!el) return
      if (ctrl) ctrl.el = el
      if (k === 'TextArea' && !a.height && el.value !== el.__last) autoHeight(el)
      if (a.onAreaChange && !el.__observer) {
        el.__observer = new ResizeObserver(([x]) => a.onAreaChange({}, x.contentRect))
        el.__observer.observe(el)
      }
    }
  if (a.onAreaChange) p.onVnodeBeforeUnmount = (v) => v.el.__observer?.disconnect()
  return h(tag, p, content)
}
function autoHeight(el) {
  el.__last = el.value
  el.style.height = 'auto'
  el.style.height = el.scrollHeight + 2 + 'px'
}
export async function mount(routes, t) {
  themes = t
  theme('system')
  dark.addEventListener('change', () => theme(mode))
  try {
    await restoreAppearance(context)
  } catch (e) {
    promptAction.showToast({ message: '外观设置读取失败：' + e.message })
  }
  const app = createApp({
    render() {
      return [
        ...stack.value.map((page, i) =>
          h(
            'main',
            { key: page.id, 'data-page': page.route.Child.name, hidden: i !== stack.value.length - 1 },
            [h(page.route.Child, { page })],
          ),
        ),
        ...overlays(),
      ]
    },
  })
  app.config.errorHandler = (err) => {
    console.error(err)
    promptAction.showToast({ message: '页面操作失败：' + err.message })
  }
  app.mount('#app')
  await initRoutes(routes)
  document.addEventListener('visibilitychange', () => {
    const vm = stack.value[stack.value.length - 1]?.vm
    if (document.hidden) vm?.onPageHide?.()
    else vm?.onPageShow?.()
  })
}
