import { native } from './bridge.js'
export class ApiKeyStore {
  static async read(_, name) {
    return native('keyRead', name)
  }
  static async write(_, name, value) {
    native('keyWrite', name, value)
  }
}
