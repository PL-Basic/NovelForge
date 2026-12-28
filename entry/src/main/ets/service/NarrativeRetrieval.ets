import { relationalStore } from '@kit.ArkData'
import { NarrativeRetrievalHit, NarrativeRetrievalResult, RetrievalBudget, ReferenceResolution } from '../model/NarrativeRetrieval'

/** Deterministic retrieval over confirmed story objects, evidence, active states and one-hop relations. */
export class NarrativeRetrieval {
  /** The assistant has already selected IDs. Do not repeat a whole-library lexical/source scan. */
  static async selected(tx:relationalStore.Transaction,storyId:string,ids:number[],conversationId?:string):Promise<NarrativeRetrievalResult>{
    const unique=ids.filter((id,index)=>Number.isSafeInteger(id) && id>0 && ids.indexOf(id)===index)
    if(unique.length>41){throw new Error('本轮对象目录超出场景与资料选择预算')}
    const result=new NarrativeRetrievalResult();if(unique.length===0){return result}
    const rows=await tx.querySql(`SELECT id,object_type,canonical_name FROM story_objects WHERE story_id=? AND is_confirmed=1 AND status='confirmed'
      AND id IN(${unique.map(()=>'?').join(',')}) ${NarrativeRetrieval.privateScope(conversationId)} ORDER BY id`,[storyId,...unique,...(conversationId===undefined?[]:[conversationId])])
    try{if(rows.goToFirstRow()){do{const hit=new NarrativeRetrievalHit();hit.objectId=rows.getLong(0);hit.objectType=rows.getString(1)
      hit.canonicalName=rows.getString(2);hit.reason='selected object';result.hits.push(hit)
    }while(rows.goToNextRow())}}finally{rows.close()}
    return result
  }
  static async search(tx: relationalStore.Transaction, storyId: string, query: string, storyTime: number | null,
    seedIds: number[] = [], budget: RetrievalBudget = new RetrievalBudget(), conversationId?: string): Promise<NarrativeRetrievalResult> {
    const normalizedStoryId = storyId.trim()
    if (normalizedStoryId.length === 0) { throw new Error('storyId is required') }
    const result = new NarrativeRetrievalResult()
    const terms = NarrativeRetrieval.terms(query.slice(0, 16384)).slice(0, Math.max(0, budget.maxTerms))
    const seeds = seedIds.filter((id: number, index: number) => Number.isSafeInteger(id) && id > 0 && seedIds.indexOf(id) === index)
    const objects = await tx.querySql(`SELECT id, object_type, canonical_name, aliases, summary FROM story_objects WHERE story_id = ? AND is_confirmed = 1 AND status = 'confirmed'
      ${NarrativeRetrieval.privateScope(conversationId)}`, [normalizedStoryId,...(conversationId===undefined?[]:[conversationId])])
    const rows: NarrativeRetrievalHit[] = []
    try {
      if (objects.goToFirstRow()) { do {
        const hit = new NarrativeRetrievalHit()
        hit.objectId = objects.getLong(0)
        hit.objectType = objects.getString(1)
        hit.canonicalName = objects.getString(2)
        hit.aliases = objects.getString(3)
        hit.summary = objects.getString(4)
        const stateText = await NarrativeRetrieval.readActiveStateText(tx, normalizedStoryId, hit.objectId, storyTime)
        const canonical = hit.canonicalName.toLowerCase()
        const aliases = NarrativeRetrieval.aliases(hit.aliases)
        const allText = `${hit.canonicalName}|${hit.aliases}|${hit.summary}|${stateText}`.toLowerCase()
        let exact = seeds.indexOf(hit.objectId) >= 0 ? 120 : 0
        let lexical = 0
        for (const term of terms) {
          if (canonical === term) { exact += 100 }
          else if (canonical.indexOf(term) >= 0) { exact += 55 }
          else if (aliases.indexOf(term) >= 0) { exact += 50 }
          else if (stateText.toLowerCase().indexOf(term) >= 0) { exact += 35 }
          else if (allText.indexOf(term) >= 0) { lexical += 8 }
        }
        if (exact + lexical > 0) {
          hit.score = exact + lexical
          hit.reason = stateText.length > 0 && exact > 0 ? 'active-state match' : exact > 0 ? 'name or alias match' : 'summary match'
          rows.push(hit)
        }
      } while (objects.goToNextRow()) }
    } finally { objects.close() }

    const evidenceRanks = new Map<number, number>()
    let evidenceRank = 0
    if (terms.length > 0) {
      const evidenceClauses = terms.map(() => 'm.quote LIKE ?').join(' OR ')
      const evidenceArgs: Array<string | number> = [normalizedStoryId]
      for (const term of terms) { evidenceArgs.push(`%${term}%`) }
      const evidence = await tx.querySql(`SELECT m.object_id, m.quote FROM object_mentions m
        JOIN story_chunks c ON c.id = m.chunk_id AND c.story_id = m.story_id
        WHERE m.story_id = ? AND m.is_confirmed = 1 AND (${evidenceClauses})
        ORDER BY c.sequence_no ASC, m.start_offset ASC LIMIT 240`, evidenceArgs)
      try {
        if (evidence.goToFirstRow()) { do {
          const id = evidence.getLong(0)
          evidenceRank++
          if (!evidenceRanks.has(id)) { evidenceRanks.set(id, evidenceRank) }
        } while (evidence.goToNextRow()) }
      } finally { evidence.close() }
    }

    const relationRows = await tx.querySql(`SELECT subject_object_id, object_object_id FROM object_relations
      WHERE story_id = ? AND is_confirmed = 1 AND (subject_object_id IN (${seeds.length > 0 ? seeds.map(() => '?').join(',') : '0'}) OR object_object_id IN (${seeds.length > 0 ? seeds.map(() => '?').join(',') : '0'}))
      ORDER BY id ASC LIMIT ?`, [normalizedStoryId, ...seeds, ...seeds, Math.max(0, budget.maxRelations)])
    const relationRanks = new Map<number, number>()
    const relationFrom = new Map<number, number>()
    let relationRank = 0
    try {
      if (relationRows.goToFirstRow()) { do {
        const subject = relationRows.getLong(0)
        const object = relationRows.getLong(1)
        const target = seeds.indexOf(subject) >= 0 ? object : subject
        if (seeds.indexOf(target) < 0) {
          relationRank++
          if (!relationRanks.has(target)) {
            relationRanks.set(target, relationRank)
            relationFrom.set(target, seeds.indexOf(subject) >= 0 ? subject : object)
          }
        }
      } while (relationRows.goToNextRow()) }
    } finally { relationRows.close() }

    const byId = new Map<number, NarrativeRetrievalHit>()
    for (const row of rows) { byId.set(row.objectId, row) }
    for (const id of evidenceRanks.keys()) {
      if (!byId.has(id)) {
        const item = await NarrativeRetrieval.readObject(tx, normalizedStoryId, id, conversationId)
        if (item !== undefined) { item.reason = 'source evidence'; byId.set(id, item) }
      }
    }
    for (const id of relationRanks.keys()) {
      if (!byId.has(id)) {
        const item = await NarrativeRetrieval.readObject(tx, normalizedStoryId, id, conversationId)
        if (item !== undefined) { item.reason = 'one-hop relation'; byId.set(id, item) }
      }
    }

    const ranked: NarrativeRetrievalHit[] = []
    for (const hit of byId.values()) {
      const lexicalRank = rows.findIndex((item: NarrativeRetrievalHit) => item.objectId === hit.objectId)
      const rrf = lexicalRank >= 0 ? 1 / (60 + lexicalRank + 1) : 0
      const evidenceScore = evidenceRanks.has(hit.objectId) ? 1 / (60 + (evidenceRanks.get(hit.objectId) ?? 1)) : 0
      const relationScore = relationRanks.has(hit.objectId) ? 1 / (60 + (relationRanks.get(hit.objectId) ?? 1)) : 0
      hit.score = hit.score + 100 * rrf + 80 * evidenceScore + 60 * relationScore
      hit.relationFrom = relationFrom.get(hit.objectId) ?? null
      ranked.push(hit)
    }
    ranked.sort((left: NarrativeRetrievalHit, right: NarrativeRetrievalHit) => right.score - left.score || left.objectId - right.objectId)
    for (const hit of ranked) {
      if (result.hits.length >= Math.max(0, budget.maxObjects)) { result.truncated = true; break }
      const evidenceText = await NarrativeRetrieval.readEvidence(tx, normalizedStoryId, hit.objectId, budget.maxEvidenceChars - result.evidenceChars)
      hit.evidence = evidenceText
      result.evidenceChars += evidenceText.length
      result.hits.push(hit)
    }
    result.ambiguousTerms = await NarrativeRetrieval.ambiguousTerms(tx, normalizedStoryId, terms, conversationId)
    return result
  }

  static async resolveReference(tx: relationalStore.Transaction, storyId: string, term: string, recentObjectIds: number[] = []): Promise<ReferenceResolution> {
    const resolution = new ReferenceResolution()
    resolution.term = term.trim()
    const normalized = resolution.term.toLowerCase()
    const personPronoun = /^(他|她|这人|那人|此人|这个人|那个人)$/.test(resolution.term)
    const placePronoun = /^(这里|那里|此地)$/.test(resolution.term)
    const pronoun = personPronoun || placePronoun || /^(它|这东西|该物品)$/.test(resolution.term)
    if (pronoun) {
      const candidates = recentObjectIds.filter((id: number, index: number) => Number.isSafeInteger(id) && id > 0 && recentObjectIds.indexOf(id) === index)
      if (candidates.length > 0) {
        const allowedTypes: string[] = personPronoun ? ['character'] : placePronoun ? ['location'] : []
        const typeClause = allowedTypes.length > 0 ? ` AND object_type IN (${allowedTypes.map(() => '?').join(',')})` : ''
        const rs = await tx.querySql(`SELECT id FROM story_objects WHERE story_id = ?${typeClause}
          AND is_confirmed = 1 AND status = 'confirmed' AND id IN (${candidates.map(() => '?').join(',')})`, [storyId.trim(), ...allowedTypes, ...candidates])
        try { if (rs.goToFirstRow()) { do { resolution.candidates.push(rs.getLong(0)) } while (rs.goToNextRow()) } } finally { rs.close() }
      }
      if (resolution.candidates.length === 1) { resolution.status = 'resolved'; resolution.objectId = resolution.candidates[0] }
      else if (resolution.candidates.length > 1) { resolution.status = 'ambiguous' }
      return resolution
    }
    const rs = await tx.querySql("SELECT id, canonical_name, aliases FROM story_objects WHERE story_id = ? AND is_confirmed = 1 AND status = 'confirmed'", [storyId.trim()])
    try {
      if (rs.goToFirstRow()) { do {
        const canonical = rs.getString(1).trim().toLowerCase()
        if (canonical === normalized || NarrativeRetrieval.aliases(rs.getString(2)).indexOf(normalized) >= 0) { resolution.candidates.push(rs.getLong(0)) }
      } while (rs.goToNextRow()) }
    } finally { rs.close() }
    if (resolution.candidates.length === 1) { resolution.status = 'resolved'; resolution.objectId = resolution.candidates[0] }
    else if (resolution.candidates.length > 1) { resolution.status = 'ambiguous' }
    return resolution
  }

  private static async readObject(tx: relationalStore.Transaction, storyId: string, id: number, conversationId?: string): Promise<NarrativeRetrievalHit | undefined> {
    const rs = await tx.querySql(`SELECT id, object_type, canonical_name, aliases, summary FROM story_objects WHERE story_id = ? AND id = ? AND is_confirmed = 1 AND status = 'confirmed'
      ${NarrativeRetrieval.privateScope(conversationId)}`, [storyId, id,...(conversationId===undefined?[]:[conversationId])])
    try {
      if (!rs.goToFirstRow()) { return undefined }
      const hit = new NarrativeRetrievalHit()
      hit.objectId = rs.getLong(0); hit.objectType = rs.getString(1); hit.canonicalName = rs.getString(2); hit.aliases = rs.getString(3); hit.summary = rs.getString(4)
      return hit
    } finally { rs.close() }
  }

  private static async readEvidence(tx: relationalStore.Transaction, storyId: string, objectId: number, remaining: number): Promise<string> {
    if (remaining <= 0) { return '' }
    const rs = await tx.querySql(`SELECT m.quote, m.start_offset, m.end_offset, c.start_offset AS chunk_start, c.end_offset AS chunk_end, c.text
      FROM object_mentions m JOIN story_chunks c ON c.id = m.chunk_id AND c.story_id = m.story_id
      WHERE m.story_id = ? AND m.object_id = ? AND m.is_confirmed = 1 ORDER BY m.id ASC LIMIT 32`, [storyId, objectId])
    let value = ''
    try {
      if (rs.goToFirstRow()) { do {
        const next = rs.getString(0)
        const start = rs.getLong(1); const end = rs.getLong(2); const chunkStart = rs.getLong(3); const chunkEnd = rs.getLong(4)
        if (start < chunkStart || end > chunkEnd || end <= start || rs.getString(5).substring(start - chunkStart, end - chunkStart) !== next) { continue }
        const separatorLength = value.length > 0 ? 2 : 0
        if (value.length + separatorLength + next.length > remaining) { break }
        value += (value.length > 0 ? '; ' : '') + next
      } while (rs.goToNextRow()) }
    } finally { rs.close() }
    return value
  }

  private static async readActiveStateText(tx: relationalStore.Transaction, storyId: string, objectId: number, storyTime: number | null): Promise<string> {
    if (storyTime === null) { return '' }
    const rs = await tx.querySql(`SELECT state_name, description FROM object_states WHERE story_id = ? AND object_id = ? AND is_confirmed = 1
      AND valid_from <= ? AND (valid_to = 0 OR ? < valid_to) ORDER BY valid_from DESC, id DESC LIMIT 2`, [storyId, objectId, storyTime, storyTime])
    let value = ''
    try { if (rs.goToFirstRow()) { do { value += '|' + rs.getString(0) + '|' + rs.getString(1) } while (rs.goToNextRow()) } } finally { rs.close() }
    return value
  }

  private static async ambiguousTerms(tx: relationalStore.Transaction, storyId: string, terms: string[], conversationId?: string): Promise<string[]> {
    const rs = await tx.querySql(`SELECT canonical_name, aliases FROM story_objects WHERE story_id = ? AND is_confirmed = 1 AND status = 'confirmed'
      ${NarrativeRetrieval.privateScope(conversationId)}`, [storyId,...(conversationId===undefined?[]:[conversationId])])
    const counts = new Map<string, number>()
    try {
      if (rs.goToFirstRow()) { do {
        const objectNames: string[] = [rs.getString(0).trim().toLowerCase(), ...NarrativeRetrieval.aliases(rs.getString(1))]
        for (const name of objectNames) {
          if (name.length > 0 && objectNames.indexOf(name) === objectNames.lastIndexOf(name)) { counts.set(name, (counts.get(name) ?? 0) + 1) }
        }
      } while (rs.goToNextRow()) }
    } finally { rs.close() }
    const ambiguous: string[] = []
    for (const term of terms) { if ((counts.get(term) ?? 0) > 1) { ambiguous.push(term) } }
    return ambiguous
  }

  private static aliases(value: string): string[] {
    return value.split(/[,，、]/).map((item: string) => item.trim().toLowerCase()).filter((item: string) => item.length > 0)
  }

  /** Conversation callers filter before ranking/LIMIT; source-only tools do not have a gameplay owner. */
  private static privateScope(conversationId?:string):string {
    return conversationId===undefined?'':`AND NOT EXISTS(SELECT 1 FROM narrative_cast_identities private_owner
      WHERE private_owner.object_id=story_objects.id AND private_owner.conversation_id!=?)`
  }

  private static terms(query: string): string[] {
    const normalized = query.trim().toLowerCase()
    const terms: string[] = []
    const ascii = normalized.split(/[^a-z0-9_]+/)
    for (const item of ascii) { if (item.length >= 2 && terms.indexOf(item) < 0) { terms.push(item) } }
    const chinese = normalized.replace(/[^\u4e00-\u9fff]/g, '')
    for (let i = 0; i + 1 < chinese.length; i++) { const item = chinese.substring(i, i + 2); if (terms.indexOf(item) < 0) { terms.push(item) } }
    return terms
  }
}
