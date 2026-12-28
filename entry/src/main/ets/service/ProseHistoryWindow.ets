import { ChatMessage } from '../model/ChatMessage'

export const RECENT_PROSE_MESSAGES:number=6
export const RAW_HISTORY_MESSAGES:number=12

/** The archive is unchanged. Only sources with verified completed organization
 * may leave the older part of the request window. Recent prose is always whole. */
export function proseHistoryWindow(history:ChatMessage[],organizedMessageIds:number[]=[]):ChatMessage[]{
  const valid=history.filter((message)=>!message.isError)
  const current=valid.slice().reverse().find((message)=>message.role==='user')
  let candidates=valid.slice(-RAW_HISTORY_MESSAGES)
  if(current!==undefined&&!candidates.includes(current)){candidates=[current,...candidates.slice(1)]}
  const recentStart=Math.max(0,candidates.length-RECENT_PROSE_MESSAGES)
  return candidates.filter((message,index)=>message===current || index>=recentStart || !organizedMessageIds.includes(message.id))
}
