import { StoryMemory } from '../model/StoryMemory'
import { StoryIndexStore } from './StoryIndexStore'
import { RagStore, formatRagPassages, ragTerms } from './RagStore'
import { NovelProgressStore } from './NovelProgressStore'
import { OrdinaryContextPacket } from '../model/NovelProgress'
import { ordinaryHistoryNotice } from '../model/OrdinaryHistory'
import { WorldbookInput, worldbookWriterPrompt, selectedWorldbookPassages, requestsCanonContinuation } from '../model/WorldbookTurn'
import { worldbookControlledNames } from '../model/WorldbookAgency'
import { WorldbookTurnProvider } from './WorldbookDirector'
import { worldbookHistory } from './WorldbookRequest'
import { passageReferences } from './AiCallContext'
import { proseHistoryWindow } from './ProseHistoryWindow'

/** A bare continuation refers to the active user request. If that request is
 * newer than the structured event, keep its recall; do not search four
 * full AI scenes again or substitute a new topic for it. */
function ordinaryRecallQuery(packet:OrdinaryContextPacket,userMessage:string):string {
  const query=packet.automatic?.recallQuery??userMessage
  if(query.trim()||ragTerms(userMessage).size>0||!packet.automatic?.pendingCount){return query}
  const prior=packet.history.filter((message)=>message.id<packet.inputMessageId&&message.role==='user'&&!message.isError&&
    !packet.worldTasks.some((task)=>task.messageId===message.id&&(task.task==='answer'||task.task==='hypothesis')))
    .reverse().find((message)=>ragTerms(message.content).size>0)
  return prior!==undefined&&prior.id>packet.automatic.currentMessageId?prior.content:query
}

/** 纯格式化函数：记忆只作为资料块发送，不混入会话正文。 */
export function formatStoryMemories(memories: StoryMemory[]): string {
  if (memories.length === 0) {
    return ''
  }
  let context = 'BEGIN_STORY_MEMORY\n【故事背景记忆（仅供参考，不是当前场景）】\n'
  for (let index = 0; index < memories.length; index++) {
    const memory = memories[index]
    context += `- ${memory.entityType === 'character' ? '人物' : memory.entityType === 'location' ? '地点' : '事件'}：${memory.name}`
    if (memory.summary.trim().length > 0) {
      context += `；摘要：${memory.summary.substring(0, 160)}`
    }
    if (memory.sourceLabel.trim().length > 0) {
      context += `；来源：${memory.sourceLabel}`
    }
    if (memory.validFrom > 0 || memory.validTo > 0) {
      context += `；有效时间：${memory.validFrom > 0 ? memory.validFrom : '起始'}～${memory.validTo > 0 ? memory.validTo : '当前'}`
    }
    if (memory.sourceSequence > 0) {
      context += `；来源段序：${memory.sourceSequence}`
    }
    context += '\n'
  }
  return `${context.trim()}\nEND_STORY_MEMORY`
}

/** 将检索结果拼成独立背景块，不污染会话正文。 */
export class StoryContextBuilder {
  private readonly indexStore: StoryIndexStore
  private readonly rag: RagStore | undefined

  constructor(indexStore: StoryIndexStore, rag?: RagStore) {
    this.indexStore = indexStore
    this.rag = rag
  }

  async build(storyId: string, userMessage: string, sequenceNo: number = Number.MAX_SAFE_INTEGER, conversationId: string = ''): Promise<string> {
    if (storyId.trim().length === 0 || userMessage.trim().length === 0) {
      return ''
    }
    const memories = await this.indexStore.searchRelevantMemories(storyId, userMessage, 8, sequenceNo)
    if (this.rag !== undefined) {
      if (conversationId.length > 0) { await this.rag.synchronizeMessages(storyId, conversationId) }
      const passages = await this.rag.search(storyId, conversationId, userMessage)
      if (passages.length > 0) {
        // 已确认状态仍按显式剧情时间查；机器提取的短摘要不覆盖原文。
        const confirmed = memories.filter((memory: StoryMemory) => memory.sourceLabel === '人物状态版本')
        return `${formatStoryMemories(confirmed)}\n${formatRagPassages(passages)}`.trim()
      }
    }
    return formatStoryMemories(memories)
  }

  /** 普通聊天实际入口：无时间依据的全书摘要不能回填并绕过原文边界。 */
  async buildOrdinary(progressStore: NovelProgressStore, conversationId: string, userMessage: string, director?: WorldbookTurnProvider): Promise<OrdinaryContextPacket> {
    const packet = await progressStore.capture(conversationId, userMessage)
    if (this.rag === undefined) { throw new Error('普通会话缺少原文检索器') }
    await this.rag.synchronizeMessages(packet.token.storyId, conversationId)
    const p = packet.progress
    if (p === undefined) {
      if(director!==undefined){
        return await this.buildBranchTurn(progressStore,packet,userMessage,director)
      }
      packet.context = await this.build(packet.token.storyId, userMessage,
        packet.token.storyTime ?? 0, conversationId)
      packet.context += `\n${packet.timeline?.context ?? '当前事件锚点未确认，不能从消息日期或原文段序推断剧情时间。'}`
      packet.context = this.channels(packet)
      await progressStore.record(packet, '[]')
      return packet
    }
    const narrativeHistory=packet.history.filter((m)=>m.id===packet.inputMessageId ||
      !packet.worldTasks.some((t)=>t.messageId===m.id && (t.task==='answer' || t.task==='hypothesis')))
    const recent = narrativeHistory.filter((message) => message.role === 'user' && message.id!==packet.inputMessageId).slice(-2)
      .map((message) => message.content.substring(0, 1200)).join('\n')
    const sceneRecent=narrativeHistory.filter((message)=>message.id!==packet.inputMessageId && !message.isError).slice(-4)
      .map((message)=>message.content.substring(0,1200)).join('\n')
    const query = p.wholeBook ? `${userMessage}\n${recent}\n${sceneRecent}` : userMessage
    const passages = await this.rag.search(packet.token.storyId, conversationId, query, p.wholeBook ? 16 : 8, p.wholeBook, p,false,p.wholeBook&&director!==undefined)
    const canon=await this.rag.canonPassages(p,query)
    for(const passage of canon){if(!passages.some((item)=>item.id===passage.id)){passages.push(passage)}}
    packet.backgroundRecords=await this.rag.manualCanonContext(p,query,passages)
    const associated=await this.rag.associatedConversationPassages(packet.token.storyId,conversationId,packet.automatic?.relatedMessageIds??[])
    const recalled=await this.rag.relevantConversationPassages(packet.token.storyId,conversationId,packet.inputMessageId,ordinaryRecallQuery(packet,userMessage))
    for(const passage of [...associated,...recalled]){if(!passages.some((item)=>item.id===passage.id)){passages.push(passage)}}
    if (p.wholeBook) {
      if(director!==undefined){
        const input=new WorldbookInput();input.persona=packet.personaType;input.setup=packet.setup;input.cast=packet.castContext
        input.controlledNames=worldbookControlledNames(input.setup,packet.personaType === 'god' ? '' : packet.personaName)
        input.current=userMessage;input.inputId=packet.inputMessageId
        input.branchState=packet.automatic?.current??''
        input.backgroundRecords=packet.backgroundRecords
        input.timeNodes=packet.automatic?.timeDirectory??'[]'
        input.followCanon=requestsCanonContinuation(userMessage)
        const hadPreviousWorldTurn=packet.previousWorldTurn!==null
        input.history=proseHistoryWindow(narrativeHistory,packet.automatic?.organizedMessageIds??[]);input.tasks=packet.worldTasks
        // 选择器需要同时看到可核对的原文和当前游玩线；之前这里先过滤掉了全部会话消息，
        // 导致它只能回到小说开场找资料。会话消息仍保持原始来源，不能冒充小说证据。
        const referenceMessageIds=new Set<number>(packet.worldTasks
          .filter((task)=>task.task==='answer'||task.task==='hypothesis')
          .map((task)=>task.messageId))
        input.passages=passages.filter((passage)=>!referenceMessageIds.has(passage.messageId))
        const branchPassages=(await this.rag.recentConversationPassages(packet.token.storyId,conversationId,packet.inputMessageId,5))
          .filter((passage)=>!referenceMessageIds.has(passage.messageId))
        for(const passage of branchPassages){if(!input.passages.some((item)=>item.id===passage.id)){input.passages.push(passage)}}
        // 最新明确章节优先；没有新章节声明时，起点仍持续可检索，不只在首轮生效。
        const statedAnchors=await this.rag.chapterAnchors(p,userMessage)
        let anchors=statedAnchors.length>0 ? statedAnchors : await this.rag.chapterAnchors(p,recent)
        if(anchors.length===0){anchors=await this.rag.chapterAnchors(p,packet.setup)}
        for(const passage of anchors){if(!input.passages.some((item)=>item.id===passage.id)){input.passages.push(passage)}}
        const previousAnchor=packet.previousWorldSourceAnchor
        if(previousAnchor!==undefined){
          input.scenePassageIds=[previousAnchor.id]
          const continuation=await this.rag.expandNovelContext(p,[previousAnchor],true)
          for(const passage of continuation){if(!input.passages.some((item)=>item.id===passage.id)){input.passages.push(passage)}}
        }
        if(!hadPreviousWorldTurn){
          const opening=await this.rag.search(packet.token.storyId,conversationId,packet.setup,4,false,p)
          for(const passage of opening){if(passage.sourceKind==='novel' && !input.passages.some((item)=>item.id===passage.id)){input.passages.push(passage)}}
        }
        const recentQuery=input.history.slice(-4).map((message)=>message.content.substring(0,240)).join('\n')
        const sceneQuery=recentQuery.length>0 ? recentQuery : (packet.setup.slice(-800))
        const traits=await this.rag.search(packet.token.storyId,conversationId,
          `${userMessage.slice(0,180)}\n${sceneQuery}`,4,false,p,true)
        for(const passage of traits){if(passage.sourceKind==='novel' && !input.passages.some((item)=>item.text===passage.text)){input.passages.push(passage)}}
        const worldTurn=await director.plan(input,packet.token,packet.inputRevision)
        // 用户明确指向的章节直接保留，不再让一次空选/错选丢掉用户给出的进度。
        if(statedAnchors.length>0){worldTurn.passageIds=[...statedAnchors.map((item)=>item.id),...worldTurn.passageIds]
          .filter((id,index,all)=>all.indexOf(id)===index).slice(0,32)}
        // 选择器只选游玩线时仍保留本线已用原作的衔接依据；空选和资料问答不强行补入。
        if((worldTurn.task==='story' || worldTurn.task==='auto') && previousAnchor!==undefined &&
          worldTurn.passageIds.length>0 && !input.passages.some((item)=>item.sourceKind==='novel' && worldTurn.passageIds.includes(item.id))){
          worldTurn.passageIds=[previousAnchor.id,...worldTurn.passageIds].slice(0,32)
        }
        packet.worldTurn=worldTurn
        const selected=selectedWorldbookPassages(worldTurn,input.passages).sort((a,b)=>worldTurn.passageIds.indexOf(a.id)-worldTurn.passageIds.indexOf(b.id))
        const originalSeeds=selected.filter((item)=>item.sourceKind==='novel')
        const branchEvidence=selected.filter((item)=>item.sourceKind!=='novel')
        // Completion is not proof that an event's title contains its details.
        // Sources of events explicitly named this turn survive a selector omission.
        const eventEvidence=associated.filter((item)=>item.messageId<packet.inputMessageId &&
          !referenceMessageIds.has(item.messageId) && packet.automatic?.requestedEventMessageIds.includes(item.messageId))
        const unresolved=(worldTurn.task==='story'||worldTurn.task==='auto') ?
          await this.rag.unresolvedConversationPassages(packet.token.storyId,conversationId,packet.inputMessageId,
            recalled.filter((item)=>!referenceMessageIds.has(item.messageId))) : []
        const selectedEvidence=await this.rag.associatedConversationPassages(packet.token.storyId,conversationId,
          branchEvidence.map((item)=>item.messageId))
        const continuityEvidence=[...selectedEvidence,...unresolved,...eventEvidence].filter((item,index,all)=>all.findIndex((p)=>p.id===item.id)===index)
        const expandedOriginal=await this.rag.expandNovelContext(p,originalSeeds,worldTurn.task==='story' || worldTurn.task==='auto')
        const selectedPassages=[...expandedOriginal,...continuityEvidence].sort((a,b)=>
          a.sourceKind==='novel' && b.sourceKind!=='novel' ? -1 : b.sourceKind==='novel' && a.sourceKind!=='novel' ? 1 :
          a.sourceKind==='novel' ? a.startOffset-b.startOffset : a.messageId-b.messageId || a.startOffset-b.startOffset)
        packet.backgroundRecords=await this.rag.manualCanonContext(p,query,selectedPassages)
        packet.references=passageReferences(selectedPassages)
        packet.context=worldbookWriterPrompt(worldTurn,formatRagPassages(selectedPassages,worldbookHistory(packet).map((m)=>m.id)),input.controlledNames,input.followCanon)
        packet.context=this.channels(packet)
        await progressStore.record(packet,JSON.stringify(selectedPassages))
        return packet
      }
      packet.context = `BEGIN_WHOLE_NOVEL_WORLDBOOK\n世界书来源=${JSON.stringify(p.sourceId)}；完整原文UTF16范围=0～${p.end}。本轮从全书检索引用。\n背景可能包含原作未来。续写按当前分支，角色仅使用已知信息。\n${passages.some((item) => item.sourceKind === 'novel') ? '' : '本轮没有找到相关原文，不能据此断言书中没有设定。'}\n${formatRagPassages(passages)}\nEND_WHOLE_NOVEL_WORLDBOOK`
      packet.context += `\n${packet.timeline?.context ?? ''}`
      packet.context = this.channels(packet)
      packet.references=passageReferences(passages)
      await progressStore.record(packet, JSON.stringify(passages))
      return packet
    }
    if (!passages.some((item) => item.sourceKind === 'novel')) { throw new Error('所选章节没有可核对的原文资料，请重新选择进度') }
    packet.context = `BEGIN_SOURCE_PROGRESS\n原文来源=${JSON.stringify(p.sourceId)}；章节=${JSON.stringify(p.title)}；当前原文区间UTF16=${p.start}～${p.end}；允许引用原文上界=${p.end}（不含）。\n剧情时间${packet.token.storyTime === null ? '未知' : `坐标=${packet.token.storyTime}`}。原文先后不代表事件发生先后。章节引用是背景，当前以会话场景和角色知情为准。\nEND_SOURCE_PROGRESS\n${formatRagPassages(passages)}`
    packet.context += `\n${packet.timeline?.context ?? '当前事件锚点未确认，不能从章节序号或消息日期推断事件时间。'}`
    packet.context = this.channels(packet)
    packet.references=passageReferences(passages)
    await progressStore.record(packet, JSON.stringify(passages))
    return packet
  }

  /** Standalone world cards have no imported-novel progress, but own the same independent play archive. */
  private async buildBranchTurn(progressStore:NovelProgressStore,packet:OrdinaryContextPacket,userMessage:string,
    director:WorldbookTurnProvider):Promise<OrdinaryContextPacket>{
    const rag=this.rag!
    const referenceIds=new Set<number>(packet.worldTasks.filter((task)=>task.task==='answer'||task.task==='hypothesis').map((task)=>task.messageId))
    const history=packet.history.filter((message)=>!message.isError && (message.id===packet.inputMessageId || !referenceIds.has(message.id)))
    const candidates=await rag.recentConversationPassages(packet.token.storyId,packet.token.conversationId,packet.inputMessageId,5)
    const associated=await rag.associatedConversationPassages(packet.token.storyId,packet.token.conversationId,packet.automatic?.relatedMessageIds??[])
    const recalled=await rag.relevantConversationPassages(packet.token.storyId,packet.token.conversationId,packet.inputMessageId,ordinaryRecallQuery(packet,userMessage))
    const input=new WorldbookInput();input.persona=packet.personaType;input.setup=packet.setup;input.cast=packet.castContext
    input.controlledNames=worldbookControlledNames(packet.setup,packet.personaType === 'god' ? '' : packet.personaName)
    input.current=userMessage;input.inputId=packet.inputMessageId;input.history=proseHistoryWindow(history,packet.automatic?.organizedMessageIds??[]);input.tasks=packet.worldTasks
    input.branchState=packet.automatic?.current??'';input.timeNodes=packet.automatic?.timeDirectory??'[]'
    input.passages=[...candidates,...associated,...recalled].filter((passage,index,all)=>
      !referenceIds.has(passage.messageId) && all.findIndex((item)=>item.id===passage.id)===index)
    const plan=await director.plan(input,packet.token,packet.inputRevision)
    packet.worldTurn=plan
    const selected=selectedWorldbookPassages(plan,input.passages)
    const eventEvidence=associated.filter((passage)=>passage.messageId<packet.inputMessageId &&
      packet.automatic?.requestedEventMessageIds.includes(passage.messageId))
    const unresolved=(plan.task==='story'||plan.task==='auto') ?
      await rag.unresolvedConversationPassages(packet.token.storyId,packet.token.conversationId,packet.inputMessageId,
        recalled.filter((passage)=>!referenceIds.has(passage.messageId))) : []
    // Fetch every original segment of selected messages, including instructions at a long message's end.
    const expanded=await rag.associatedConversationPassages(packet.token.storyId,packet.token.conversationId,
      selected.map((passage)=>passage.messageId))
    const evidence=[...expanded,...unresolved,...eventEvidence].filter((passage,index,all)=>
      !referenceIds.has(passage.messageId) && all.findIndex((item)=>item.id===passage.id)===index)
      .sort((a,b)=>a.messageId-b.messageId || a.startOffset-b.startOffset)
    packet.context=`BEGIN_PLAY_BRANCH_REFERENCE\n本会话游玩档案。以当前事件及最新更正为准，未选行动仍是建议。\n${formatRagPassages(evidence,worldbookHistory(packet).map((m)=>m.id))}\nEND_PLAY_BRANCH_REFERENCE`
    packet.context=this.channels(packet)
    packet.references=passageReferences(evidence)
    await progressStore.record(packet,JSON.stringify(evidence))
    return packet
  }

  private channels(packet: OrdinaryContextPacket): string {
    const context=packet.backgroundRecords?`${packet.context}\n${packet.backgroundRecords}`:packet.context
    const timeline=packet.automatic!==null&&packet.automatic.timeNodeId>0?
      `BEGIN_REFERENCE_EVENT_RECORDS\n手动确认的参考事件。续写承接本分支实际进度。\n${packet.timeline?.context??''}\nEND_REFERENCE_EVENT_RECORDS`:
      packet.timeline?.context??''
    if(packet.worldTurn!==null && packet.progress!==undefined){
      const setup=packet.setup.trim() ? `BEGIN_WORLD_CARD_SETUP\n作者设定。世界规则持续适用，起始场景只用于开局，隐藏设定按角色知情范围使用。\n${packet.setup}\nEND_WORLD_CARD_SETUP` : ''
      return `${setup}\n${packet.worldTurn.task==='story' || packet.worldTurn.task==='auto' ? packet.castContext : ''}\n${context}\n${timeline}\n${packet.automatic?.current ?? ''}`
    }
    return `${ordinaryHistoryNotice(packet.historyVersions)}\n${packet.castContext}\nBEGIN_CURRENT_TIMELINE_CONTEXT\n${context}\n${packet.automatic?.current ?? ''}\n当前以本分支有出处的最新状态为准。原作和历史供参考。\nEND_CURRENT_TIMELINE_CONTEXT\nBEGIN_ADVANCE_KNOWLEDGE_CONTEXT\n${packet.automatic?.advance ?? ''}\nEND_ADVANCE_KNOWLEDGE_CONTEXT`
  }
}
