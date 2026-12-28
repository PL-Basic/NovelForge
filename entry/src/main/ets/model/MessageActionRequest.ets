export type MessageActionType = 'edit' | 'saveEdit' | 'delete' | 'rollback' | 'regenerate' | 'speak' | 'image' | 'proseTools' | 'replyDrafts' | 'chooseOption' | 'approvePending' | 'discardPending' | ''

export class MessageActionRequest {
  messageId: number = -1
  action: MessageActionType = ''
  content: string = ''
  nonce: number = 0
}
