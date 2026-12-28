const callbacks = new Map()
let seq = 0
export function native(method, ...args) {
  const reply = JSON.parse(window.Forge.invoke(method, JSON.stringify(args)))
  if (reply.error) throw new Error(reply.error)
  return reply.value
}
export function request(method, ...args) {
  const id = ++seq
  const result = new Promise((resolve, reject) => {
    callbacks.set(id, { resolve, reject })
    try {
      window.Forge.start(id, method, JSON.stringify(args))
    } catch (e) {
      callbacks.delete(id)
      reject(e)
    }
  })
  result.id = id
  result.cancel = () => window.Forge.cancel(id)
  return result
}
window.__finish = (id, reply) => {
  const cb = callbacks.get(id)
  if (!cb) return
  callbacks.delete(id)
  if (reply.error) cb.reject(new Error(reply.error))
  else cb.resolve(reply.value)
}
