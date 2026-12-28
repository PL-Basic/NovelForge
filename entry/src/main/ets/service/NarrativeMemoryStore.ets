import { relationalStore } from '@kit.ArkData'
import { NarrativeBranchToken, NarrativeFactDraft, NarrativeFact, NarrativeFactKind, MessageDependency } from '../model/NarrativeFact'
import { NarrativeOutputReview, NarrativeStateProposal, OutputViolationCode, NarrativeReviewAttempt, NarrativeOutputIssue, NarrativeOutputVerifier } from '../model/NarrativeOutputReview'
import { NarrativeContextPacket, NarrativeInputEvidence, NarrativeNarrationScope, NarrativeParticipantBinding, NarrativeStateFrame } from '../model/NarrativeScene'
import { NarrativeStateTools } from '../model/NarrativeStateTools'
import { NarrativeMentalClaim } from '../model/NarrativeNarrationTools'
import { NarrativeAgencyAudit } from '../model/NarrativeAgencyTools'
import { NarrativePlayCheckpoint } from '../model/NarrativePlayCheckpoint'
import { appendPlotNodeIn, plotRootIn, applyPlotOverrides, PlotBranchNode } from './NarrativePlotBranch'

/** 注入已初始化的 ConversationStore 数据库；所有写入使用独立 IMMEDIATE 事务。 */
export class NarrativeMemoryStore {
  private readonly database: relationalStore.RdbStore
  constructor(database: relationalStore.RdbStore) { this.database = database }

  async capture(conversationId: string): Promise<NarrativeBranchToken> {
    const tx = await this.database.createTransaction({ transactionType: relationalStore.TransactionType.IMMEDIATE })
    try {
      const token = await this.readToken(tx, conversationId)
      await tx.commit()
      return token
    } catch (error) { await this.fail(tx, error); throw new Error('无法读取分支') }
  }

  async messageDependency(conversationId: string, messageId: number): Promise<MessageDependency> {
    const rs = await this.database.querySql('SELECT v.revision FROM narrative_message_versions v JOIN messages m ON m.id = v.message_id AND m.conversation_id = v.conversation_id JOIN conversations c ON c.id = m.conversation_id WHERE v.conversation_id = ? AND v.message_id = ? AND v.is_current = 1 AND m.is_error = 0 AND c.deleted_at = 0', [conversationId, messageId])
    try {
      if (!rs.goToFirstRow()) { throw new Error('消息证据不存在') }
      return new MessageDependency(messageId, rs.getLong(0))
    } finally { rs.close() }
  }

  /** 显式时间快照也绑定消息版本；回退后恢复最近仍有效的快照。 */
  async setStoryTime(token: NarrativeBranchToken, time: number | null, source: MessageDependency): Promise<void> {
    this.validateTime(time)
    const tx = await this.database.createTransaction({ transactionType: relationalStore.TransactionType.IMMEDIATE })
    try {
      await this.checkToken(tx, token)
      await this.checkDependency(tx, token.conversationId, source)
      await tx.execute('UPDATE narrative_branches SET version = version + 1 WHERE conversation_id = ?', [token.conversationId])
      await tx.insert('narrative_time_snapshots', { conversation_id: token.conversationId, version: token.version + 1,
        story_time: time, message_id: source.messageId, message_revision: source.revision, causal_head: token.headMessageId, is_active: 1 })
      await tx.insert('narrative_events', { conversation_id: token.conversationId, version: token.version + 1,
        action: 'time', message_id: source.messageId, created_at: Date.now() })
      await tx.commit()
    } catch (error) { await this.fail(tx, error) }
  }

  async saveFact(draft: NarrativeFactDraft, token?: NarrativeBranchToken): Promise<number> {
    this.validateDraft(draft)
    const tx = await this.database.createTransaction({ transactionType: relationalStore.TransactionType.IMMEDIATE })
    try {
      const conversationId = token?.conversationId ?? ''
      if (draft.kind === 'canon') {
        if (token !== undefined || draft.dependencies.length !== 0 || draft.chunkId === null || draft.evidenceMessageId !== null) {
          throw new Error('原作事实必须来自故事原文，不属于会话分支')
        }
      } else {
        if (token === undefined || draft.storyId !== token.storyId || draft.dependencies.length === 0 ||
          draft.chunkId !== null || draft.evidenceMessageId === null) { throw new Error('分支事实缺少消息版本证据') }
        await this.checkToken(tx, token)
      }
      await this.checkObject(tx, draft.storyId, draft.subjectId, conversationId)
      if (draft.objectId !== null) { await this.checkObject(tx, draft.storyId, draft.objectId, conversationId) }
      if (draft.knowerId !== null) { await this.checkObject(tx, draft.storyId, draft.knowerId, conversationId) }
      const seen: number[] = []
      for (const dependency of draft.dependencies) {
        if (seen.indexOf(dependency.messageId) >= 0) { throw new Error('重复消息依赖') }
        seen.push(dependency.messageId)
        const role = await this.checkDependency(tx, conversationId, dependency)
        if (draft.kind === 'override' && dependency.messageId === draft.evidenceMessageId && role !== 'user') {
          throw new Error('用户覆盖设定必须引用用户消息')
        }
      }
      if (draft.kind !== 'canon' && seen.indexOf(draft.evidenceMessageId ?? 0) < 0) { throw new Error('原文消息未列入依赖') }
      await this.checkEvidence(tx, draft, conversationId)
      const values: relationalStore.ValuesBucket = {
        request_key: draft.requestKey, story_id: draft.storyId, conversation_id: conversationId,
        branch_id: token?.branchId ?? '', created_version: token?.version ?? 0,
        subject_id: draft.subjectId, predicate: draft.predicate, value: draft.value, object_id: draft.objectId,
        kind: draft.kind, canon_scope:draft.canonScope, knower_id: draft.knowerId, valid_from: draft.validFrom, valid_to: draft.validTo,
        confirmed: draft.confirmed ? 1 : 0, chunk_id: draft.chunkId, evidence_message_id: draft.evidenceMessageId,
        evidence_start: draft.evidenceStart, evidence_end: draft.evidenceEnd, quote: draft.quote,
        causal_head: token?.headMessageId ?? 0, status: 'active'
      }
      const existing = await tx.querySql('SELECT * FROM narrative_facts WHERE story_id = ? AND conversation_id = ? AND request_key = ?', [draft.storyId, conversationId, draft.requestKey])
      let existingId = 0
      try {
        if (existing.goToFirstRow()) {
          existingId = existing.getLong(existing.getColumnIndex('id'))
          for (const key of Object.keys(values)) {
            const column = existing.getColumnIndex(key)
            const expected = values[key]
            if (expected === null) {
              if (!existing.isColumnNull(column)) { throw new Error('幂等键对应不同事实') }
            } else if (typeof expected === 'number') {
              if (existing.getLong(column) !== expected) { throw new Error('幂等键对应不同事实') }
            } else if (typeof expected === 'string' && existing.getString(column) !== expected) {
              throw new Error('幂等键对应不同事实')
            }
          }
        }
      } finally { existing.close() }
      if (existingId > 0) {
        const deps = await tx.querySql('SELECT message_id, revision FROM narrative_fact_dependencies WHERE fact_id = ?', [existingId])
        let count = 0
        try {
          if (deps.goToFirstRow()) {
            do {
              count++
              if (!draft.dependencies.some((item: MessageDependency) => item.messageId === deps.getLong(0) && item.revision === deps.getLong(1))) {
                throw new Error('幂等键对应不同依赖')
              }
            } while (deps.goToNextRow())
          }
          if (count !== draft.dependencies.length) { throw new Error('幂等键对应不同依赖') }
        } finally { deps.close() }
        await tx.commit()
        return existingId
      }
      const id = await tx.insert('narrative_facts', values)
      if (id <= 0) { throw new Error('事实保存失败') }
      for (const dep of draft.dependencies) {
        await tx.insert('narrative_fact_dependencies', { fact_id: id, message_id: dep.messageId, revision: dep.revision })
      }
      if (token !== undefined && draft.confirmed && draft.kind !== 'belief' && draft.validFrom !== null &&
        token.storyTime !== null && draft.validFrom <= token.storyTime) {
        const source = draft.dependencies.find((dep) => dep.messageId === draft.evidenceMessageId)!
        await appendPlotNodeIn(tx,token,source.messageId,source.revision,'confirmed',id,draft.validFrom)
      }
      await tx.commit()
      return id
    } catch (error) { await this.fail(tx, error); throw new Error('事实保存失败') }
  }

  /** 返回分层事实，不把信念当真相，不自动用新消息覆盖原作；未知时间需显式取出。 */
  async listFacts(token: NarrativeBranchToken, subjectId: number, includeProposals: boolean = false,
    includeUnknownTime: boolean = false, knowerId: number | null = null): Promise<NarrativeFact[]> {
    const tx = await this.database.createTransaction({ transactionType: relationalStore.TransactionType.IMMEDIATE })
    try {
      await this.checkToken(tx, token)
      const facts = await this.listFactsInTransaction(tx, token, subjectId, includeProposals, includeUnknownTime, knowerId)
      await tx.commit()
      return facts
    } catch (error) { await this.fail(tx, error); throw new Error('事实读取失败') }
  }

  /** 已持有事务的场景编译器使用，避免嵌套写事务；调用方负责核对 token。 */
  async listFactsInTransaction(tx: relationalStore.Transaction, token: NarrativeBranchToken, subjectId: number,
    includeProposals: boolean = false, includeUnknownTime: boolean = false, knowerId: number | null = null, allTimes: boolean = false,
    baseline: number | null = token.storyTime): Promise<NarrativeFact[]> {
      // Project in SQL rather than loading every historical value of a long-running character.
      const projection=allTimes?` AND f.valid_from IS NOT NULL AND (
        (f.kind='canon' AND f.valid_from<=CASE WHEN f.canon_scope='setting' THEN ? ELSE ? END
          AND (f.valid_to IS NULL OR f.valid_to>CASE WHEN f.canon_scope='setting' THEN ? ELSE ? END)) OR
        (f.kind!='canon' AND f.branch_id=? AND f.valid_from<=? AND (f.kind='belief' OR NOT EXISTS(
          SELECT 1 FROM narrative_facts newer WHERE newer.story_id=f.story_id AND newer.conversation_id=f.conversation_id
            AND newer.branch_id=f.branch_id AND newer.subject_id=f.subject_id AND LOWER(TRIM(newer.predicate))=LOWER(TRIM(f.predicate))
            AND newer.kind IN('branch','override') AND newer.confirmed=1 AND newer.status='active' AND newer.valid_from<=?
            AND (newer.valid_from>f.valid_from OR (newer.valid_from=f.valid_from AND newer.evidence_message_id>f.evidence_message_id) OR
              (newer.valid_from=f.valid_from AND newer.evidence_message_id=f.evidence_message_id AND newer.id>f.id))
            AND NOT EXISTS(SELECT 1 FROM narrative_fact_dependencies nd WHERE nd.fact_id=newer.id AND NOT EXISTS(
              SELECT 1 FROM narrative_message_versions nv JOIN messages nm ON nm.id=nv.message_id AND nm.conversation_id=nv.conversation_id
                WHERE nv.message_id=nd.message_id AND nv.revision=nd.revision AND nv.is_current=1 AND nv.conversation_id=newer.conversation_id AND nm.is_error=0))))) )`:''
      const args:Array<string|number|null>=[token.storyId,subjectId,token.conversationId,includeProposals?1:0,knowerId]
      if(allTimes){args.push(token.storyTime,baseline,token.storyTime,baseline,token.branchId,token.storyTime,token.storyTime)}
      const rs = await tx.querySql(`SELECT f.* FROM narrative_facts f WHERE f.story_id = ? AND f.subject_id = ? AND f.status = 'active'
        AND (f.conversation_id = '' OR f.conversation_id = ?) AND (? = 1 OR f.confirmed = 1)
        AND (f.kind != 'belief' OR f.knower_id = ?)
        AND EXISTS(SELECT 1 FROM story_objects o WHERE o.id = f.subject_id AND o.story_id = f.story_id)
        AND (f.object_id IS NULL OR EXISTS(SELECT 1 FROM story_objects o WHERE o.id = f.object_id AND o.story_id = f.story_id))
        AND (f.knower_id IS NULL OR EXISTS(SELECT 1 FROM story_objects o WHERE o.id = f.knower_id AND o.story_id = f.story_id))
        AND NOT EXISTS(SELECT 1 FROM narrative_fact_dependencies d WHERE d.fact_id = f.id AND NOT EXISTS(
          SELECT 1 FROM narrative_message_versions v JOIN messages m ON m.id = v.message_id AND m.conversation_id = v.conversation_id
          WHERE v.message_id = d.message_id AND v.revision = d.revision AND v.is_current = 1 AND v.conversation_id = f.conversation_id AND m.is_error = 0))
        ${projection} ORDER BY f.id`, args)
      const facts: NarrativeFact[] = []
      try {
        if (rs.goToFirstRow()) {
          do {
            const fact = this.decodeFact(rs)
            const unknown = fact.validFrom === null && fact.validTo === null
            if (allTimes || (unknown ? includeUnknownTime : token.storyTime !== null &&
              (fact.validFrom === null || token.storyTime >= fact.validFrom) &&
              (fact.validTo === null || token.storyTime < fact.validTo))) { facts.push(fact) }
          } while (rs.goToNextRow())
        }
      } finally { rs.close() }
      for (const fact of facts) {
        const deps = await tx.querySql('SELECT message_id, revision FROM narrative_fact_dependencies WHERE fact_id = ? ORDER BY message_id', [fact.id])
        try {
          if (deps.goToFirstRow()) {
            do { fact.dependencies.push(new MessageDependency(deps.getLong(0), deps.getLong(1))) } while (deps.goToNextRow())
          }
        } finally { deps.close() }
      }
      return facts
  }

  /** Current truth, resolved before role permissions. Raw history remains available through listFacts. */
  async effectiveFactsInTransaction(tx: relationalStore.Transaction, token: NarrativeBranchToken, subjectId: number,
    knowerId: number | null = null): Promise<NarrativeFact[]> {
    if(token.storyTime===null){return []}
    const root=await plotRootIn(tx,token); const baseline=root?.storyTime ?? token.storyTime
    const all=await this.listFactsInTransaction(tx,token,subjectId,false,false,knowerId,true,baseline)
    const canon: NarrativeFact[]=[]
    for(const fact of all){
      const at=fact.canonScope==='setting'?token.storyTime:baseline
      if(fact.kind!=='canon' || fact.validFrom===null || fact.validFrom>at || (fact.validTo!==null && fact.validTo<=at)){continue}
      if(root!==undefined && fact.canonScope!=='setting'){
        // Inherit the state at divergence. An original future death/transformation cannot end it.
        fact.inheritedAtNode=root.id; fact.originalValidTo=fact.validTo; fact.validTo=null
      }
      canon.push(fact)
    }
    return applyPlotOverrides(canon,all.filter((fact)=>fact.kind!=='canon' && fact.branchId===token.branchId),token.storyTime)
  }

  async startPlotBranch(token:NarrativeBranchToken,source:MessageDependency):Promise<void>{
    if(token.storyTime===null){throw new Error('请先确认当前剧情时间；不能按消息日期推断分歧时点')}
    const tx=await this.database.createTransaction({transactionType:relationalStore.TransactionType.IMMEDIATE})
    try{
      await this.checkToken(tx,token);await this.checkDependency(tx,token.conversationId,source)
      await appendPlotNodeIn(tx,token,source.messageId,source.revision,'manual',source.messageId)
      await tx.execute('UPDATE narrative_branches SET version=version+1 WHERE conversation_id=?',[token.conversationId])
      await tx.commit()
    }catch(error){await this.fail(tx,error)}
  }

  async plotNodes(conversationId:string):Promise<PlotBranchNode[]>{
    const rows=await this.database.querySql(`SELECT n.id,n.parent_id,n.message_id,n.revision,n.story_time,n.origin FROM narrative_plot_nodes n
      JOIN conversations c ON c.id=n.conversation_id AND c.story_id=n.story_id AND c.deleted_at=0
      WHERE n.conversation_id=? AND n.status='active' ORDER BY n.id DESC LIMIT 20`,[conversationId])
    const nodes:PlotBranchNode[]=[]
    try{if(rows.goToFirstRow()){do{const node=new PlotBranchNode();node.id=rows.getLong(0);node.parentId=rows.getLong(1)
      node.messageId=rows.getLong(2);node.revision=rows.getLong(3);node.storyTime=rows.isColumnNull(4)?null:rows.getLong(4);node.origin=rows.getString(5);nodes.push(node)
    }while(rows.goToNextRow())}}finally{rows.close()}
    return nodes
  }

  /**
   * Save a durable marker after a successful assistant reply. The marker is
   * derived from the current database state and is never used as a source of
   * truth for generation; facts, scene rows and messages remain authoritative.
   */
  async savePlayCheckpoint(conversationId: string, replyMessageId: number): Promise<NarrativePlayCheckpoint | undefined> {
    if (!Number.isSafeInteger(replyMessageId) || replyMessageId <= 0) { return undefined }
    const tx = await this.database.createTransaction({ transactionType: relationalStore.TransactionType.IMMEDIATE })
    try {
      const reply = await tx.querySql(`SELECT id FROM messages WHERE id=? AND conversation_id=? AND role='assistant' AND is_error=0`, [replyMessageId, conversationId])
      try { if (!reply.goToFirstRow()) { await tx.commit(); return undefined } } finally { reply.close() }
      const token = await this.readToken(tx, conversationId)
      const checkpoint = NarrativePlayCheckpoint.fromToken(token)
      checkpoint.replyMessageId = replyMessageId
      checkpoint.createdAt = Date.now()

      const input = await tx.querySql(`SELECT m.id,v.revision FROM messages m
        JOIN narrative_message_versions v ON v.message_id=m.id AND v.conversation_id=m.conversation_id AND v.is_current=1
        WHERE m.conversation_id=? AND m.role='user' AND m.is_error=0 AND m.id<? ORDER BY m.id DESC LIMIT 1`, [conversationId, replyMessageId])
      try {
        if (input.goToFirstRow()) { checkpoint.inputMessageId = input.getLong(0); checkpoint.inputRevision = input.getLong(1) }
      } finally { input.close() }

      const scene = await tx.querySql(`SELECT id FROM narrative_scenes WHERE conversation_id=? AND status='active' ORDER BY version DESC,id DESC LIMIT 1`, [conversationId])
      try { if (scene.goToFirstRow()) { checkpoint.sceneId = scene.getLong(0) } } finally { scene.close() }

      const facts = await tx.querySql(`SELECT COUNT(*),COALESCE(MAX(id),0) FROM narrative_facts WHERE conversation_id=? AND branch_id=? AND status='active'`, [conversationId, token.branchId])
      let factCount = 0; let factHead = 0
      try { if (facts.goToFirstRow()) { factCount = facts.getLong(0); factHead = facts.getLong(1) } } finally { facts.close() }
      const grants = await tx.querySql(`SELECT COUNT(*),COALESCE(MAX(id),0) FROM narrative_knowledge WHERE conversation_id=? AND status='active'`, [conversationId])
      let knowledgeCount = 0; let knowledgeHead = 0
      try { if (grants.goToFirstRow()) { knowledgeCount = grants.getLong(0); knowledgeHead = grants.getLong(1) } } finally { grants.close() }
      checkpoint.stateJson = JSON.stringify({
        branchId: token.branchId,
        branchVersion: token.version,
        headMessageId: token.headMessageId,
        storyTime: token.storyTime,
        sceneId: checkpoint.sceneId,
        branchFactCount: factCount,
        branchFactHead: factHead,
        knowledgeCount: knowledgeCount,
        knowledgeHead: knowledgeHead
      })
      await tx.insert('narrative_play_checkpoints', {
        conversation_id: checkpoint.conversationId,
        branch_id: checkpoint.branchId,
        branch_version: checkpoint.branchVersion,
        head_message_id: checkpoint.headMessageId,
        input_message_id: checkpoint.inputMessageId,
        input_revision: checkpoint.inputRevision,
        reply_message_id: checkpoint.replyMessageId,
        reply_revision: checkpoint.replyRevision,
        story_time: checkpoint.storyTime,
        scene_id: checkpoint.sceneId,
        state_json: checkpoint.stateJson,
        created_at: checkpoint.createdAt,
        status: checkpoint.status
      })
      await tx.commit()
      return checkpoint
    } catch (error) {
      await this.fail(tx, error)
      return undefined
    }
  }

  async latestPlayCheckpoint(conversationId: string): Promise<NarrativePlayCheckpoint | undefined> {
    const rs = await this.database.querySql(`SELECT id,conversation_id,branch_id,branch_version,head_message_id,
      input_message_id,input_revision,reply_message_id,reply_revision,story_time,scene_id,state_json,created_at,status
      FROM narrative_play_checkpoints WHERE conversation_id=? AND status='active' ORDER BY id DESC LIMIT 1`, [conversationId])
    try {
      if (!rs.goToFirstRow()) { return undefined }
      const checkpoint = new NarrativePlayCheckpoint()
      checkpoint.id = rs.getLong(0); checkpoint.conversationId = rs.getString(1); checkpoint.branchId = rs.getString(2)
      checkpoint.branchVersion = rs.getLong(3); checkpoint.headMessageId = rs.getLong(4)
      checkpoint.inputMessageId = rs.isColumnNull(5) ? null : rs.getLong(5); checkpoint.inputRevision = rs.isColumnNull(6) ? null : rs.getLong(6)
      checkpoint.replyMessageId = rs.getLong(7); checkpoint.replyRevision = rs.getLong(8)
      checkpoint.storyTime = rs.isColumnNull(9) ? null : rs.getLong(9); checkpoint.sceneId = rs.isColumnNull(10) ? null : rs.getLong(10)
      checkpoint.stateJson = rs.getString(11); checkpoint.createdAt = rs.getLong(12)
      checkpoint.status = rs.getString(13) === 'retracted' ? 'retracted' : 'active'
      return checkpoint
    } finally { rs.close() }
  }

  async readToken(tx: relationalStore.Transaction, id: string): Promise<NarrativeBranchToken> {
    const rs = await tx.querySql(`SELECT b.story_id, b.branch_id, b.version,
      (SELECT COALESCE(MAX(id), 0) FROM messages WHERE conversation_id = b.conversation_id),
      (SELECT story_time FROM (SELECT t.story_time, t.version FROM narrative_time_snapshots t WHERE t.conversation_id = b.conversation_id AND is_active = 1
        AND EXISTS(SELECT 1 FROM narrative_message_versions v JOIN messages m ON m.id = v.message_id
          WHERE v.message_id = t.message_id AND v.revision = t.message_revision AND v.is_current = 1 AND m.is_error = 0)
        UNION ALL SELECT s.story_time, s.version FROM narrative_scenes s WHERE s.conversation_id = b.conversation_id AND s.status = 'active') ORDER BY version DESC LIMIT 1)
      FROM narrative_branches b JOIN conversations c ON c.id = b.conversation_id WHERE b.conversation_id = ? AND c.deleted_at = 0`, [id])
    try {
      if (!rs.goToFirstRow()) { throw new Error('会话不存在或已删除') }
      const token = new NarrativeBranchToken()
      token.conversationId = id; token.storyId = rs.getString(0); token.branchId = rs.getString(1)
      token.version = rs.getLong(2); token.headMessageId = rs.getLong(3)
      token.storyTime = rs.isColumnNull(4) ? null : rs.getLong(4)
      return token
    } finally { rs.close() }
  }

  async checkToken(tx: relationalStore.Transaction, token: NarrativeBranchToken): Promise<void> {
    const current = await this.readToken(tx, token.conversationId)
    if (current.storyId !== token.storyId || current.branchId !== token.branchId || current.version !== token.version ||
      current.headMessageId !== token.headMessageId || current.storyTime !== token.storyTime) { throw new Error('会话版本已变化，过期任务不得提交') }
    if (token.evidenceVersion !== null && token.evidenceVersion !== await this.evidenceVersion(tx, token.storyId)) {
      throw new Error('事实库已变化，过期请求不得提交')
    }
  }

  async evidenceVersion(tx: relationalStore.Transaction, storyId: string): Promise<number> {
    const rs = await tx.querySql('SELECT version FROM narrative_story_versions WHERE story_id = ?', [storyId])
    try { return rs.goToFirstRow() ? rs.getLong(0) : 0 } finally { rs.close() }
  }

  /** 保存生成后核验结果。核验记录与消息版本绑定，状态提案只进入 pending，不自动升级为事实。 */
  async saveOutputReview(review: NarrativeOutputReview, messageId: number, messageRevision: number = 1): Promise<number> {
    if (review.conversationId.trim().length === 0 || !Number.isSafeInteger(messageId) || messageId <= 0 ||
      !Number.isSafeInteger(messageRevision) || messageRevision <= 0) { throw new Error('输出核验来源无效') }
    const tx = await this.database.createTransaction({ transactionType: relationalStore.TransactionType.IMMEDIATE })
    try {
      const reviewId = await this.saveOutputReviewInTransaction(tx, review, messageId, messageRevision)
      await tx.commit()
      return reviewId
    } catch (error) { await this.fail(tx, error); throw new Error('输出核验记录保存失败') }
  }

  async saveOutputReviewInTransaction(tx: relationalStore.Transaction, review: NarrativeOutputReview, messageId: number, messageRevision: number = 1): Promise<number> {
    if (review.conversationId.trim().length === 0 || !Number.isSafeInteger(messageId) || messageId <= 0 ||
      !Number.isSafeInteger(messageRevision) || messageRevision <= 0) { throw new Error('输出核验来源无效') }
    if ((review.messageId > 0 && review.messageId !== messageId) ||
      (review.messageId > 0 && review.messageRevision !== messageRevision)) { throw new Error('review source mismatch') }
    if (review.attempts.length === 0 || review.attempts.length > 8 || review.violations.length > 16 ||
      review.doubts.length > 32 || review.sourceFactIds.length > 64 || review.sourceMessageIds.length > 64 ||
      review.proposals.length > 16 || review.revisionCount < 0 || review.requestCount < 0) { throw new Error('invalid review structure') }
    const role = await this.checkDependency(tx, review.conversationId, new MessageDependency(messageId, messageRevision))
    if (role !== 'assistant') { throw new Error('review source must be assistant message') }
    const currentMessage = await tx.querySql('SELECT content FROM messages WHERE id = ? AND conversation_id = ?', [messageId, review.conversationId])
    let content = ''
    try { if (!currentMessage.goToFirstRow()) { throw new Error('review message unavailable') }; content = currentMessage.getString(0) } finally { currentMessage.close() }
    if (review.attempts[review.attempts.length - 1].content !== content) { throw new Error('review draft differs from saved message') }
    const conversation = await tx.querySql('SELECT story_id FROM conversations WHERE id = ? AND deleted_at = 0', [review.conversationId])
    let storyId = ''
    try {
      if (!conversation.goToFirstRow()) { throw new Error('review conversation unavailable') }
      storyId = conversation.getString(0)
    } finally { conversation.close() }
    const uniqueNumbers = (values: number[]): void => {
      const seen: number[] = []
      for (const value of values) {
        if (!Number.isSafeInteger(value) || value <= 0 || seen.indexOf(value) >= 0) { throw new Error('invalid review source ids') }
        seen.push(value)
      }
    }
    uniqueNumbers(review.sourceFactIds); uniqueNumbers(review.sourceMessageIds)
    const packet = new NarrativeContextPacket()
    packet.factIds = review.sourceFactIds.slice()
    for (const sourceMessageId of review.sourceMessageIds) {
      const source = await tx.querySql('SELECT id FROM messages WHERE conversation_id = ? AND id = ? AND is_error = 0', [review.conversationId, sourceMessageId])
      try { if (!source.goToFirstRow()) { throw new Error('review references another conversation') } } finally { source.close() }
    }
    for (const sourceFactId of review.sourceFactIds) {
      const source = await tx.querySql(`SELECT f.id FROM narrative_facts f
        WHERE f.id = ? AND f.story_id = ? AND (f.conversation_id = '' OR f.conversation_id = ?) AND f.status = 'active'`, [sourceFactId, storyId, review.conversationId])
      try { if (!source.goToFirstRow()) { throw new Error('review references unavailable fact') } } finally { source.close() }
    }
    const scopes: string[] = []
    const frames: string[] = []
    const runs = await tx.querySql("SELECT narration_scope, state_frame FROM narrative_context_runs WHERE conversation_id = ? AND branch_version = ? AND narration_scope != ''", [review.conversationId, review.branchVersion])
    try { if (runs.goToFirstRow()) { do {
      scopes.push(runs.getString(0))
      if (runs.getString(1).length > 0) { frames.push(runs.getString(1)) }
    } while (runs.goToNextRow()) } } finally { runs.close() }
    for (const attempt of review.attempts) {
      if (attempt.issues.length > 16 || attempt.doubts.length > 32) { throw new Error('invalid review attempt') }
      if (scopes.length > 0 && (attempt.narrationScope === null || scopes.indexOf(JSON.stringify(attempt.narrationScope)) < 0)) {
        throw new Error('叙述范围与已编译的请求快照不一致，不能删除或替换范围证据')
      }
      if (frames.length > 0 && (attempt.currentState === null || frames.indexOf(JSON.stringify(attempt.currentState)) < 0)) {
        throw new Error('当前状态快照与已编译请求不一致，不能删除或替换状态证据')
      }
      NarrativeOutputVerifier.validateIssues(packet, attempt.content, attempt.issues)
      NarrativeOutputVerifier.validateProse(attempt)
      if (attempt.narrationScope !== null) {
        const scope = attempt.narrationScope
        if (scope.sceneId !== review.sceneId) { throw new Error('叙述范围指向其他场景') }
        const scene = await tx.querySql(`SELECT s.focus_id, s.user_id, COALESCE(l.canonical_name, ''), s.story_time
          FROM narrative_scenes s LEFT JOIN story_objects l ON l.id = s.location_id
          WHERE s.id = ? AND s.conversation_id = ? AND s.status = 'active'`, [scope.sceneId, review.conversationId])
        let focus: number | null = null; let user: number | null = null
        try {
          if (!scene.goToFirstRow()) { throw new Error('叙述场景已失效') }
          focus = scene.isColumnNull(0) ? null : scene.getLong(0); user = scene.isColumnNull(1) ? null : scene.getLong(1)
          packet.locationName = scene.getString(2)
          packet.token.storyTime = scene.isColumnNull(3) ? null : scene.getLong(3)
        } finally { scene.close() }
        packet.sceneId = scope.sceneId; packet.actorId = scope.actorId; packet.userId = user; packet.participants = []
        let slotted = false
        const actors = await tx.querySql(`SELECT o.id, o.canonical_name, a.slot_index FROM narrative_scene_actors a
          JOIN story_objects o ON o.id = a.object_id WHERE a.scene_id = ? AND o.story_id = ?
          AND o.object_type = 'character' AND o.is_confirmed = 1 AND o.status = 'confirmed' ORDER BY o.id`, [scope.sceneId, storyId])
        try { if (actors.goToFirstRow()) { do {
          packet.participants.push(new NarrativeParticipantBinding(actors.getLong(0), actors.getString(1)))
          if (actors.getLong(0) === scope.actorId && actors.getLong(2) >= 0) { slotted = true }
        } while (actors.goToNextRow()) } } finally { actors.close() }
        if (scope.actorId !== focus && !slotted) { throw new Error('叙述主体未绑定当前AI焦点或槽位') }
      }
      if (attempt.inputEvidence !== null) {
        const input = attempt.inputEvidence
        if (review.sourceMessageIds.indexOf(input.messageId) < 0 ||
          await this.checkDependency(tx, review.conversationId, new MessageDependency(input.messageId, input.revision)) !== 'user') {
          throw new Error('行动授权缺少本会话用户消息版本')
        }
        const original = await tx.querySql('SELECT content FROM messages WHERE id = ? AND conversation_id = ? AND is_error = 0', [input.messageId, review.conversationId])
        try { if (!original.goToFirstRow() || original.getString(0) !== input.text) { throw new Error('行动授权原文与数据库不一致') } } finally { original.close() }
        const latest = await tx.querySql("SELECT MAX(id) FROM messages WHERE conversation_id = ? AND role = 'user' AND is_error = 0", [review.conversationId])
        try { if (!latest.goToFirstRow() || latest.getLong(0) !== input.messageId) { throw new Error('行动授权不是本轮最新用户消息') } } finally { latest.close() }
      }
      packet.inputEvidence = attempt.inputEvidence
      if (attempt.currentState !== null) {
        const frame = attempt.currentState
        packet.token.conversationId = review.conversationId; packet.token.version = review.branchVersion
        const sourceRun = await tx.querySql(`SELECT fact_ids, belief_ids FROM narrative_context_runs
          WHERE conversation_id = ? AND branch_version = ? AND state_frame = ?`,
          [review.conversationId, review.branchVersion, JSON.stringify(frame)])
        try {
          if (!sourceRun.goToFirstRow() || sourceRun.getString(0) !== JSON.stringify(review.sourceFactIds)) {
            throw new Error('当前状态快照缺少同一编译事务的事实来源')
          }
          packet.beliefIds = JSON.parse(sourceRun.getString(1)) as number[]
        } finally { sourceRun.close() }
        // 编译时间来自当时的branch token；scene的配置时间不一定是最后一次明确时间快照。
        packet.token.storyTime = frame.storyTime
        NarrativeStateTools.validate(packet, frame)
        if (frame.truncated && attempt.doubts.indexOf('当前状态快照超过64条，不能把未投影属性视为已经核对') < 0) {
          throw new Error('不能删除当前状态快照的预算疑点')
        }
      }
      if (attempt.narrationScope !== null && packet.userId !== null && packet.actorId !== packet.userId &&
        (attempt.inputEvidence === null || attempt.agencyAudit === null || !attempt.agencyAudit.enabled)) {
        throw new Error('严格场景的用户行动核验不能删除或关闭')
      }
      if (attempt.inputEvidence !== null && attempt.narrationScope !== null) { NarrativeOutputVerifier.validateAgency(packet, attempt) }
      NarrativeOutputVerifier.validateNarration(packet, attempt)
      if (attempt.narrationScope !== null) { NarrativeOutputVerifier.validatePresence(packet, attempt) }
      for (const issue of attempt.issues) {
        if (issue.code !== 'scene_presence') { continue }
        const basis = await tx.querySql(`SELECT s.id FROM narrative_scenes s JOIN narrative_scene_actors a ON a.scene_id = s.id
          WHERE s.id = ? AND s.conversation_id = ? AND a.object_id = ?`, [issue.sceneId, review.conversationId, issue.subjectId])
        try { if (issue.sceneId !== review.sceneId || !basis.goToFirstRow()) { throw new Error('在场冲突缺少本场景人物依据') } } finally { basis.close() }
      }
    }
    const finalIssues = review.attempts[review.attempts.length - 1].issues
    const finalAttempt = review.attempts[review.attempts.length - 1]
    if (finalAttempt.agencyAudit !== null && finalAttempt.doubts.length > 0 &&
      (review.warning.trim().length === 0 || JSON.stringify(review.doubts) !== JSON.stringify(finalAttempt.doubts))) {
      throw new Error('未解决的行动或叙述疑点不能伪装为已通过')
    }
    if (review.accepted !== (finalIssues.length === 0) ||
      review.violations.some((code: OutputViolationCode) => !finalIssues.some((issue: NarrativeOutputIssue) => issue.code === code)) ||
      finalIssues.some((issue: NarrativeOutputIssue) => review.violations.indexOf(issue.code) < 0)) { throw new Error('review result differs from final issues') }
    for (const proposal of review.proposals) {
      if (!Number.isSafeInteger(proposal.subjectId) || proposal.subjectId <= 0 || proposal.predicate.trim().length === 0 ||
        proposal.value.trim().length === 0 || proposal.predicate.length > 80 || proposal.value.length > 2000 ||
        proposal.status !== 'pending') { throw new Error('invalid state proposal') }
      const object = await tx.querySql('SELECT id FROM story_objects WHERE story_id = ? AND id = ?', [storyId, proposal.subjectId])
      try { if (!object.goToFirstRow()) { throw new Error('state proposal object unavailable') } } finally { object.close() }
      packet.objectIds.push(proposal.subjectId)
    }
    NarrativeOutputVerifier.validateProposals(packet, content, review.proposals)
    {
      const values: relationalStore.ValuesBucket = {
        conversation_id: review.conversationId,
        message_id: messageId,
        message_revision: messageRevision,
        branch_version: review.branchVersion,
        scene_id: review.sceneId,
        accepted: review.accepted ? 1 : 0,
        violations: JSON.stringify(review.violations),
        doubts: JSON.stringify(review.doubts),
        source_fact_ids: JSON.stringify(review.sourceFactIds),
        source_message_ids: JSON.stringify(review.sourceMessageIds),
        attempts: JSON.stringify(review.attempts),
        warning: review.warning,
        request_count: review.requestCount,
        revision_count: review.revisionCount,
        created_at: review.createdAt > 0 ? review.createdAt : Date.now()
      }
      const existing = await tx.querySql('SELECT id FROM narrative_output_reviews WHERE conversation_id = ? AND message_id = ? AND message_revision = ?', [review.conversationId, messageId, messageRevision])
      let reviewId = 0
      try { if (existing.goToFirstRow()) { reviewId = existing.getLong(0) } } finally { existing.close() }
      if (reviewId > 0) {
        await tx.execute('DELETE FROM narrative_state_proposals WHERE review_id = ?', [reviewId])
        const predicates = new relationalStore.RdbPredicates('narrative_output_reviews')
        predicates.equalTo('id', reviewId)
        await tx.update(values, predicates)
      } else {
        reviewId = await tx.insert('narrative_output_reviews', values)
      }
      for (const proposal of review.proposals) {
        await tx.insert('narrative_state_proposals', {
          review_id: reviewId, conversation_id: review.conversationId, subject_id: proposal.subjectId,
          predicate: proposal.predicate, value: proposal.value, valid_from: proposal.validFrom,
          valid_to: proposal.validTo, status: proposal.status, created_at: Date.now()
          , quote: proposal.quote, start_offset: proposal.start, end_offset: proposal.end
        })
      }
      return reviewId
    }
  }

  async getOutputReview(conversationId: string, messageId: number, messageRevision: number = 1): Promise<NarrativeOutputReview | undefined> {
    const rs = await this.database.querySql('SELECT * FROM narrative_output_reviews WHERE conversation_id = ? AND message_id = ? AND message_revision = ?', [conversationId, messageId, messageRevision])
    try {
      if (!rs.goToFirstRow()) { return undefined }
      const review = new NarrativeOutputReview()
      review.conversationId = rs.getString(rs.getColumnIndex('conversation_id'))
      review.messageId = rs.getLong(rs.getColumnIndex('message_id'))
      review.messageRevision = rs.getLong(rs.getColumnIndex('message_revision'))
      review.branchVersion = rs.getLong(rs.getColumnIndex('branch_version'))
      review.sceneId = rs.getLong(rs.getColumnIndex('scene_id'))
      review.accepted = rs.getLong(rs.getColumnIndex('accepted')) === 1
      review.violations = this.parseStringArray(rs.getString(rs.getColumnIndex('violations'))) as OutputViolationCode[]
      review.doubts = this.parseStringArray(rs.getString(rs.getColumnIndex('doubts')))
      review.sourceFactIds = this.parseNumberArray(rs.getString(rs.getColumnIndex('source_fact_ids')))
      review.sourceMessageIds = this.parseNumberArray(rs.getString(rs.getColumnIndex('source_message_ids')))
      review.attempts = this.parseAttempts(rs.getString(rs.getColumnIndex('attempts')))
      review.warning = rs.getString(rs.getColumnIndex('warning'))
      review.requestCount = rs.getLong(rs.getColumnIndex('request_count'))
      review.revisionCount = rs.getLong(rs.getColumnIndex('revision_count'))
      review.status = review.accepted && review.warning.length === 0 ? 'checked' : 'needs_review'
      review.createdAt = rs.getLong(rs.getColumnIndex('created_at'))
      const proposals = await this.database.querySql('SELECT subject_id, predicate, value, valid_from, valid_to, status, quote, start_offset, end_offset FROM narrative_state_proposals WHERE review_id = ? ORDER BY id', [rs.getLong(rs.getColumnIndex('id'))])
      try {
        if (proposals.goToFirstRow()) {
          do {
            const item = new NarrativeStateProposal(proposals.getLong(0), proposals.getString(1), proposals.getString(2))
            item.validFrom = proposals.isColumnNull(3) ? null : proposals.getLong(3)
            item.validTo = proposals.isColumnNull(4) ? null : proposals.getLong(4)
            item.status = proposals.getString(5) as 'pending' | 'confirmed' | 'rejected'
            item.quote = proposals.getString(6); item.start = proposals.getLong(7); item.end = proposals.getLong(8)
            review.proposals.push(item)
          } while (proposals.goToNextRow())
        }
      } finally { proposals.close() }
      return review
    } finally { rs.close() }
  }

  private parseStringArray(value: string): string[] {
    try {
      const parsed = JSON.parse(value) as string[]
      return Array.isArray(parsed) ? parsed.map((item: string): string => String(item)) : []
    } catch (_) { return [] }
  }

  private parseNumberArray(value: string): number[] {
    try {
      const parsed = JSON.parse(value) as number[]
      return Array.isArray(parsed) ? parsed.filter((item: number): boolean => Number.isSafeInteger(item)).map((item: number): number => item) : []
    } catch (_) { return [] }
  }

  private parseAttempts(value: string): NarrativeReviewAttempt[] {
    try {
      const parsed = JSON.parse(value) as Array<Object>
      const result: NarrativeReviewAttempt[] = []
      if (!Array.isArray(parsed)) { return result }
      for (const raw of parsed) {
        const item = raw as Record<string, Object>
        const attempt = new NarrativeReviewAttempt()
        attempt.content = String(item['content'] ?? '')
        const rawDoubts = item['doubts'] as string[]
        attempt.doubts = Array.isArray(rawDoubts) ? rawDoubts.map((doubt: string): string => String(doubt)) : []
        const evidence = item['inputEvidence'] as Record<string, Object> | null
        if (evidence !== undefined && evidence !== null) {
          attempt.inputEvidence = new NarrativeInputEvidence(Number(evidence['messageId']), Number(evidence['revision']), String(evidence['text']))
        }
        const agency = item['agencyAudit'] as NarrativeAgencyAudit | null
        if (agency !== undefined && agency !== null) { attempt.agencyAudit = agency }
        const frame = item['currentState'] as NarrativeStateFrame | null
        if (frame !== undefined && frame !== null) { attempt.currentState = frame }
        const narration = item['narrationScope'] as Record<string, Object> | null
        if (narration !== undefined && narration !== null) {
          const scope = new NarrativeNarrationScope(); scope.sceneId = Number(narration['sceneId'])
          scope.actorId = narration['actorId'] === null ? null : Number(narration['actorId'])
          scope.userId = narration['userId'] === null ? null : Number(narration['userId'])
          const internal = narration['internalActorIds'] as number[]
          scope.internalActorIds = Array.isArray(internal) ? internal.map((id: number) => Number(id)) : []
          attempt.narrationScope = scope
        }
        const claims = item['mentalClaims'] as Array<Object>
        if (Array.isArray(claims)) {
          for (const rawClaim of claims) {
            const data = rawClaim as Record<string, Object>; const claim = new NarrativeMentalClaim()
            claim.subjectId = data['subjectId'] === null ? null : Number(data['subjectId'])
            claim.quote = String(data['quote']); claim.start = Number(data['start']); claim.end = Number(data['end'])
            claim.mode = String(data['mode']) as 'assertion' | 'appearance'; claim.historical = data['historical'] === true
            attempt.mentalClaims.push(claim)
          }
        }
        const rawIssues = item['issues'] as Array<Object>
        if (Array.isArray(rawIssues)) {
          for (const rawIssue of rawIssues) {
            const issueMap = rawIssue as Record<string, Object>
            const issue = new NarrativeOutputIssue()
            issue.code = String(issueMap['code'] ?? 'state') as OutputViolationCode
            issue.quote = String(issueMap['quote'] ?? '')
            issue.start = Number(issueMap['start'] ?? 0)
            issue.end = Number(issueMap['end'] ?? 0)
            issue.reason = String(issueMap['reason'] ?? '')
            issue.sceneId = Number(issueMap['sceneId'] ?? 0)
            issue.subjectId = Number(issueMap['subjectId'] ?? 0)
            const rawFactIds = issueMap['factIds'] as number[]
            issue.factIds = Array.isArray(rawFactIds) ? rawFactIds.filter((id: number): boolean => Number.isSafeInteger(id)) : []
            attempt.issues.push(issue)
          }
        }
        result.push(attempt)
      }
      return result
    } catch (_) { return [] }
  }

  private async checkObject(tx: relationalStore.Transaction, storyId: string, id: number, conversationId: string): Promise<void> {
    if (!Number.isSafeInteger(id) || id <= 0) { throw new Error('对象 ID 无效') }
    const rs = await tx.querySql(`SELECT id FROM story_objects WHERE story_id = ? AND id = ?
      AND NOT EXISTS(SELECT 1 FROM narrative_cast_identities private_owner WHERE private_owner.object_id=story_objects.id AND private_owner.conversation_id!=?)`, [storyId, id, conversationId])
    try { if (!rs.goToFirstRow()) { throw new Error('对象不属于当前故事或会话') } } finally { rs.close() }
  }

  async checkDependency(tx: relationalStore.Transaction, conversationId: string, dep: MessageDependency): Promise<string> {
    if (!Number.isSafeInteger(dep.messageId) || dep.messageId <= 0 || !Number.isSafeInteger(dep.revision) || dep.revision <= 0) { throw new Error('消息版本无效') }
    const rs = await tx.querySql('SELECT m.role FROM messages m JOIN narrative_message_versions v ON v.message_id = m.id AND v.conversation_id = m.conversation_id WHERE m.conversation_id = ? AND m.id = ? AND m.is_error = 0 AND v.revision = ? AND v.is_current = 1', [conversationId, dep.messageId, dep.revision])
    try {
      if (!rs.goToFirstRow()) { throw new Error('消息版本已失效') }
      return rs.getString(0)
    } finally { rs.close() }
  }

  private async checkEvidence(tx: relationalStore.Transaction, draft: NarrativeFactDraft, conversationId: string): Promise<void> {
    const rs = draft.kind === 'canon' ? await tx.querySql('SELECT text, start_offset FROM story_chunks WHERE id = ? AND story_id = ?', [draft.chunkId, draft.storyId]) :
      await tx.querySql('SELECT content, 0 FROM messages WHERE id = ? AND conversation_id = ?', [draft.evidenceMessageId, conversationId])
    try {
      if (!rs.goToFirstRow()) { throw new Error('原文证据不存在') }
      const text = rs.getString(0)
      const offset = rs.getLong(1)
      if (draft.evidenceStart < offset || draft.evidenceEnd > offset + text.length ||
        text.substring(draft.evidenceStart - offset, draft.evidenceEnd - offset) !== draft.quote) { throw new Error('原文引用与偏移不一致') }
    } finally { rs.close() }
  }

  private validateDraft(draft: NarrativeFactDraft): void {
    if(['setting','plot'].indexOf(draft.canonScope)<0 || (draft.kind!=='canon' && draft.canonScope!=='plot')){throw new Error('只有原作规则可标记为共享世界设定')}
    if (draft.requestKey.trim().length === 0 || draft.storyId.trim().length === 0 || draft.predicate.trim().length === 0 ||
      (draft.value.trim().length === 0 && draft.objectId === null) || draft.quote.length === 0 ||
      !Number.isSafeInteger(draft.evidenceStart) || !Number.isSafeInteger(draft.evidenceEnd) ||
      draft.evidenceStart < 0 || draft.evidenceEnd <= draft.evidenceStart ||
      ['canon', 'override', 'branch', 'belief'].indexOf(draft.kind) < 0 ||
      (draft.kind === 'belief' ? draft.knowerId === null : draft.knowerId !== null)) { throw new Error('事实结构无效') }
    this.validateTime(draft.validFrom); this.validateTime(draft.validTo)
    if (draft.validFrom === null && draft.validTo !== null) { throw new Error('未确定起点的事实不能当作已知时间区间') }
    if (draft.validFrom !== null && draft.validTo !== null && draft.validTo <= draft.validFrom) { throw new Error('剧情时间区间必须为非空半开区间') }
    if (draft.chunkId !== null && (!Number.isSafeInteger(draft.chunkId) || draft.chunkId <= 0)) { throw new Error('原文块 ID 无效') }
  }

  private validateTime(time: number | null): void {
    if (time !== null && !Number.isSafeInteger(time)) { throw new Error('剧情时间必须是明确的整数坐标或未知') }
  }

  private decodeFact(rs: relationalStore.ResultSet): NarrativeFact {
    const f = new NarrativeFact()
    f.id = rs.getLong(rs.getColumnIndex('id')); f.requestKey = rs.getString(rs.getColumnIndex('request_key'))
    f.storyId = rs.getString(rs.getColumnIndex('story_id')); f.branchId = rs.getString(rs.getColumnIndex('branch_id'))
    f.createdVersion = rs.getLong(rs.getColumnIndex('created_version')); f.subjectId = rs.getLong(rs.getColumnIndex('subject_id'))
    f.predicate = rs.getString(rs.getColumnIndex('predicate')); f.value = rs.getString(rs.getColumnIndex('value'))
    f.kind = rs.getString(rs.getColumnIndex('kind')) as NarrativeFactKind
    f.confirmed = rs.getLong(rs.getColumnIndex('confirmed')) === 1
    f.objectId = this.nullableLong(rs, 'object_id'); f.knowerId = this.nullableLong(rs, 'knower_id')
    f.validFrom = this.nullableLong(rs, 'valid_from'); f.validTo = this.nullableLong(rs, 'valid_to')
    f.canonScope=rs.getString(rs.getColumnIndex('canon_scope')) as 'setting'|'plot'
    f.chunkId = this.nullableLong(rs, 'chunk_id'); f.evidenceMessageId = this.nullableLong(rs, 'evidence_message_id')
    f.evidenceStart = rs.getLong(rs.getColumnIndex('evidence_start')); f.evidenceEnd = rs.getLong(rs.getColumnIndex('evidence_end'))
    f.quote = rs.getString(rs.getColumnIndex('quote')); f.status = rs.getString(rs.getColumnIndex('status'))
    return f
  }

  private nullableLong(rs: relationalStore.ResultSet, key: string): number | null {
    const column = rs.getColumnIndex(key)
    return rs.isColumnNull(column) ? null : rs.getLong(column)
  }

  private async fail(tx: relationalStore.Transaction, error: Object): Promise<void> {
    const message = error instanceof Error ? error.message : String(error)
    try { await tx.rollback() } catch (rollbackError) { throw new Error(`${message}；事务回滚失败：${String(rollbackError)}`) }
    throw new Error(message)
  }
}
