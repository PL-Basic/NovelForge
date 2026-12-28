import { buildMessageBubble } from './MessageBubble'

/** 未配置的旧会话沿用已有面板，新会话由玩家主动开启。 */
export function conversationSystemPanelEnabled(saved:boolean|undefined,recentReplies:string[]):boolean {
  if(saved!==undefined){return saved}
  return recentReplies.slice(-8).some((text:string)=>{
    try{return buildMessageBubble(text).system.length>0}catch(_){return false}
  })
}

/** 只作用于正文；资料选择和整理请求不接收展示指令。 */
export function conversationSystemPanelPrompt(enabled:boolean|undefined,purpose?:string):string {
  if(enabled===undefined||purpose==='claim-extraction'){return ''}
  return enabled?'\n\n正文后以“## 系统面板”附 Markdown 表格，按会话设定列出当前人物的状态、位置和物品，未知标为未说明。行动选项放在面板之后。':
    '\n\n已关闭系统面板，本轮不输出。'
}
