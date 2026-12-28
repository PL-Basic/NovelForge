import { ChatMessage } from './ChatMessage'

/** 为聊天 List 提供可增量刷新的懒数据源，避免 ForEach 一次性创建全部气泡。 */
export class ChatMessageDataSource implements IDataSource {
  private items: ChatMessage[] = []
  private listeners: DataChangeListener[] = []

  totalCount(): number {
    return this.items.length
  }

  getData(index: number): ChatMessage {
    return this.items[index]
  }

  registerDataChangeListener(listener: DataChangeListener): void {
    this.listeners.push(listener)
  }

  unregisterDataChangeListener(listener: DataChangeListener): void {
    const index = this.listeners.indexOf(listener)
    if (index >= 0) {
      this.listeners.splice(index, 1)
    }
  }

  setMessages(messages: ChatMessage[]): void {
    this.items = messages.slice()
    for (let index = 0; index < this.listeners.length; index++) {
      this.listeners[index].onDataReloaded()
    }
  }
}
