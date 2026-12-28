import { request } from './bridge.js'
class Result {
  constructor({ columns, rows }) {
    Object.assign(this, { columns, rows, columnCount: columns.length, rowCount: rows.length, i: -1 })
  }
  goToFirstRow() {
    this.i = 0
    return this.rowCount > 0
  }
  goToNextRow() {
    return ++this.i < this.rowCount
  }
  getColumnIndex(k) {
    return this.columns.indexOf(k)
  }
  getColumnName(i) {
    return this.columns[i]
  }
  getColumnType(i) {
    const v = this.rows[this.i][i]
    return v == null ? 0 : typeof v === 'number' ? (Number.isInteger(v) ? 1 : 2) : 3
  }
  isColumnNull(i) {
    return this.rows[this.i][i] == null
  }
  getLong(i) {
    return Number(this.rows[this.i][i] ?? 0)
  }
  getDouble(i) {
    return this.getLong(i)
  }
  getString(i) {
    return String(this.rows[this.i][i] ?? '')
  }
  close() {
    this.rows = []
  }
}
function name(s) {
  if (!/^\w+$/.test(s)) throw Error('字段名无效')
  return '"' + s + '"'
}
class Predicate {
  constructor(table) {
    this.table = name(table)
    this.cond = ''
    this.args = []
    this.order = []
    this.limit = ''
  }
  append(s) {
    if (this.cond && !this.cond.endsWith('(') && !this.cond.endsWith(' OR ')) this.cond += ' AND '
    this.cond += s
    return this
  }
  equalTo(c, v) {
    this.args.push(v)
    return this.append(name(c) + '=?')
  }
  notEqualTo(c, v) {
    this.args.push(v)
    return this.append(name(c) + '<>?')
  }
  beginWrap() {
    return this.append('(')
  }
  endWrap() {
    this.cond += ')'
    return this
  }
  or() {
    this.cond += ' OR '
    return this
  }
  orderByDesc(c) {
    this.order.push(name(c) + ' DESC')
    return this
  }
  orderByAsc(c) {
    this.order.push(name(c))
    return this
  }
  limitAs(n) {
    this.limit = ' LIMIT ' + Number(n)
    return this
  }
  get tail() {
    return (
      (this.cond ? ' WHERE ' + this.cond : '') +
      (this.order.length ? ' ORDER BY ' + this.order.join(',') : '') +
      this.limit
    )
  }
}
// Separate handles for the same file share a gate. Other requests wait until the transaction ends.
const gates = new Map()
class Store {
  constructor(file, unlock) {
    this.file = file
    this.unlock = unlock
  }
  async acquire() {
    let release
    const next = new Promise((ok) => (release = ok)),
      prior = gates.get(this.file)
    gates.set(this.file, next)
    if (prior) await prior
    return () => {
      if (gates.get(this.file) === next) gates.delete(this.file)
      release()
    }
  }
  async op(op, sql = '', args = []) {
    if (this.closed) throw Error('事务已结束')
    const done = this.unlock ? null : await this.acquire()
    try {
      return await request('sql', this.file, op, sql, args)
    } finally {
      done?.()
    }
  }
  async createTransaction() {
    const unlock = await this.acquire()
    try {
      await request('sql', this.file, 'begin')
      return new Store(this.file, unlock)
    } catch (e) {
      unlock()
      throw e
    }
  }
  async end(op) {
    if (!this.unlock || this.closed) return
    try {
      await request('sql', this.file, op)
    } catch (e) {
      if (op === 'commit') await request('sql', this.file, 'rollback')
      throw e
    } finally {
      this.closed = true
      this.unlock()
    }
  }
  async commit() {
    return this.end('commit')
  }
  async rollback() {
    return this.end('rollback')
  }
  close() {
    return this.end('rollback')
  }
  execute(sql, args) {
    return this.op('exec', sql, args)
  }
  executeSql(sql, args) {
    return this.execute(sql, args)
  }
  async querySql(sql, args) {
    return new Result(await this.op('query', sql, args))
  }
  query(p, cols) {
    return this.querySql(
      `SELECT ${cols?.length ? cols.map(name).join(',') : '*'} FROM ${p.table}${p.tail}`,
      p.args,
    )
  }
  insert(table, obj) {
    const cols = Object.keys(obj)
    return this.execute(
      `INSERT INTO ${name(table)} (${cols.map(name)}) VALUES (${cols.map(() => '?')})`,
      Object.values(obj),
    )
  }
  update(obj, p) {
    return this.execute(`UPDATE ${p.table} SET ${Object.keys(obj).map((c) => name(c) + '=?')}${p.tail}`, [
      ...Object.values(obj),
      ...p.args,
    ])
  }
  delete(p) {
    return this.execute(`DELETE FROM ${p.table}${p.tail}`, p.args)
  }
}
export const relationalStore = {
  RdbPredicates: Predicate,
  SecurityLevel: { S1: 1 },
  TransactionType: { IMMEDIATE: 1 },
  getRdbStore: async (_, cfg) => new Store(cfg.name),
}
export const preferences = {
  async getPreferences(_, group) {
    const key = (k) => JSON.stringify([group.name ?? group, k])
    return {
      async get(k, d) {
        return JSON.parse(localStorage.getItem(key(k)) ?? 'null') ?? d
      },
      async put(k, v) {
        localStorage.setItem(key(k), JSON.stringify(v))
      },
      async delete(k) {
        localStorage.removeItem(key(k))
      },
      async has(k) {
        return localStorage.getItem(key(k)) != null
      },
      async flush() {},
    }
  },
}
