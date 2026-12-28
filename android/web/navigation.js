import { h, shallowRef, nextTick } from 'vue'
export const stack = shallowRef([]),
  modal = shallowRef(null),
  toast = shallowRef('')
let routes,
  seq = 0,
  timer
export function initRoutes(r) {
  routes = r
  return move({ url: 'pages/HomePage' })
}
async function move({ url, params }, replace = false) {
  const route = routes[url.split('/').pop()]
  if (!route) throw Error('找不到页面 ' + url)
  const pages = stack.value.slice()
  pages[pages.length - 1]?.vm?.onPageHide?.()
  if (replace) pages.pop()
  const page = { route, params: params ?? {}, id: ++seq }
  stack.value = [...pages, page]
  await nextTick()
}
export const router = {
  pushUrl: (o) => move(o),
  replaceUrl: (o) => move(o, true),
  getParams: () => stack.value[stack.value.length - 1]?.params,
  async back(o) {
    const pages = stack.value.slice()
    if (pages.length < 2) return
    pages.pop().vm?.onPageHide?.()
    if (o?.url) {
      const i = pages.map((x) => x.route).lastIndexOf(routes[o.url.split('/').pop()])
      if (i >= 0) pages.splice(i + 1)
    }
    stack.value = pages
    await nextTick()
    pages[pages.length - 1].vm?.onPageShow?.()
  },
}
function showDialog(cfg) {
  return new Promise((resolve, reject) => {
    modal.value = { ...cfg, resolve, reject }
  })
}
export const promptAction = {
  showDialog,
  showActionMenu: showDialog,
  showToast({ message, duration }) {
    toast.value = message
    clearTimeout(timer)
    timer = setTimeout(() => (toast.value = ''), duration || 2300)
  },
}
function dismiss(i) {
  const m = modal.value
  if (!m) return
  modal.value = null
  if (i < 0) {
    m.cancel?.()
    m.reject?.(Error('取消'))
    return
  }
  const button = m.buttons[i]
  button.action?.()
  m.resolve?.({ index: i })
}
globalThis.AlertDialog = {
  show(cfg) {
    modal.value = {
      ...cfg,
      buttons: cfg.buttons ?? [cfg.primaryButton, cfg.secondaryButton, cfg.confirm].filter(Boolean),
    }
  },
}
export function overlays() {
  const m = modal.value
  return [
    toast.value ? h('output', toast.value) : null,
    m
      ? h('div', { class: 'scrim', onClick: () => dismiss(-1) }, [
          h('section', { role: 'dialog', onClick: (e) => e.stopPropagation() }, [
            h('strong', m.title),
            m.message ? h('p', m.message) : null,
            ...m.buttons.map((b, i) =>
              h(
                'button',
                { style: { color: b.color ?? b.fontColor }, onClick: () => dismiss(i) },
                b.text ?? b.value,
              ),
            ),
          ]),
        ])
      : null,
  ]
}
globalThis.__back = () => {
  if (modal.value) {
    dismiss(-1)
    return true
  }
  if (stack.value[stack.value.length - 1]?.vm?.onBackPress?.()) return true
  if (stack.value.length > 1) {
    router.back()
    return true
  }
  return false
}
