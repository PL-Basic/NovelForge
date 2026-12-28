import { relationalStore } from '@kit.ArkData'
import { NarrativeBranchToken, NarrativeFact } from '../model/NarrativeFact'

export class PlotBranchNode {
  id: number = 0
  parentId: number = 0
  messageId: number = 0
  revision: number = 0
  storyTime: number | null = null
  origin: string = ''
}

/** Append-only alternate plot nodes; original evidence and the calendar are never rewritten. */
export async function ensurePlotBranchSchema(tx: relationalStore.Transaction): Promise<void> {
  await tx.execute(`CREATE TABLE IF NOT EXISTS narrative_plot_nodes(id INTEGER PRIMARY KEY AUTOINCREMENT,
    conversation_id TEXT NOT NULL,story_id TEXT NOT NULL,branch_id TEXT NOT NULL,parent_id INTEGER NOT NULL,
    message_id INTEGER NOT NULL,revision INTEGER NOT NULL,story_time INTEGER,origin TEXT NOT NULL,reference_id INTEGER NOT NULL,
    causal_head INTEGER NOT NULL,status TEXT NOT NULL DEFAULT 'active',UNIQUE(conversation_id,origin,reference_id,revision))`)
  await tx.execute('CREATE INDEX IF NOT EXISTS idx_plot_nodes_scope ON narrative_plot_nodes(conversation_id,status,id)')
  const invalidate = `UPDATE narrative_plot_nodes SET status='retracted' WHERE conversation_id=OLD.conversation_id
    AND status='active' AND (message_id=OLD.id OR causal_head>=OLD.id);`
  await tx.execute(`CREATE TRIGGER IF NOT EXISTS plot_message_edit AFTER UPDATE OF content,timestamp,is_error ON messages
    WHEN OLD.content!=NEW.content OR OLD.timestamp!=NEW.timestamp OR OLD.is_error!=NEW.is_error BEGIN ${invalidate} END`)
  await tx.execute(`CREATE TRIGGER IF NOT EXISTS plot_message_delete AFTER DELETE ON messages BEGIN ${invalidate} END`)
  await tx.execute(`CREATE TRIGGER IF NOT EXISTS plot_conversation_delete AFTER DELETE ON conversations BEGIN DELETE FROM narrative_plot_nodes WHERE conversation_id=OLD.id; END`)
  await tx.execute(`CREATE TRIGGER IF NOT EXISTS plot_conversation_move AFTER UPDATE OF story_id ON conversations WHEN OLD.story_id!=NEW.story_id
    BEGIN DELETE FROM narrative_plot_nodes WHERE conversation_id=OLD.id; END`)
  // Evidence invalidation must also invalidate the corresponding node, never restore a deleted original.
  await tx.execute(`CREATE TRIGGER IF NOT EXISTS plot_fact_retract AFTER UPDATE OF status ON narrative_facts WHEN NEW.status!='active'
    BEGIN UPDATE narrative_plot_nodes SET status='retracted' WHERE origin='confirmed' AND reference_id=OLD.id; END`)
  await tx.execute(`CREATE TRIGGER IF NOT EXISTS plot_fact_delete AFTER DELETE ON narrative_facts
    BEGIN UPDATE narrative_plot_nodes SET status='retracted' WHERE origin='confirmed' AND reference_id=OLD.id; END`)
  await tx.execute(`CREATE TRIGGER IF NOT EXISTS plot_node_retract AFTER UPDATE OF status ON narrative_plot_nodes WHEN OLD.status='active' AND NEW.status!='active'
    BEGIN UPDATE narrative_plot_nodes SET status='retracted' WHERE conversation_id=OLD.conversation_id AND id>OLD.id AND status='active'; END`)
  await tx.execute(`CREATE TRIGGER IF NOT EXISTS plot_node_immutable BEFORE UPDATE ON narrative_plot_nodes WHEN
    NEW.id!=OLD.id OR NEW.conversation_id!=OLD.conversation_id OR NEW.story_id!=OLD.story_id OR NEW.branch_id!=OLD.branch_id OR
    NEW.parent_id!=OLD.parent_id OR NEW.message_id!=OLD.message_id OR NEW.revision!=OLD.revision OR NEW.story_time IS NOT OLD.story_time OR
    NEW.origin!=OLD.origin OR NEW.reference_id!=OLD.reference_id OR NEW.causal_head!=OLD.causal_head OR
    (NEW.status!=OLD.status AND NOT(OLD.status='active' AND NEW.status='retracted'))
    BEGIN SELECT RAISE(ABORT,'plot node immutable'); END`)
}

export async function plotRootIn(tx: relationalStore.Transaction, token: NarrativeBranchToken): Promise<PlotBranchNode | undefined> {
  const rows = await tx.querySql(`SELECT n.id,n.parent_id,n.message_id,n.revision,n.story_time,n.origin FROM narrative_plot_nodes n
    JOIN narrative_message_versions v ON v.message_id=n.message_id AND v.revision=n.revision AND v.conversation_id=n.conversation_id AND v.is_current=1
    JOIN messages m ON m.id=v.message_id AND m.conversation_id=n.conversation_id AND m.is_error=0
    WHERE n.conversation_id=? AND n.story_id=? AND n.branch_id=? AND n.status='active'
    AND n.story_time IS NOT NULL AND ? IS NOT NULL AND n.story_time<=? ORDER BY n.id LIMIT 1`,
    [token.conversationId,token.storyId,token.branchId,token.storyTime,token.storyTime])
  try {
    if (!rows.goToFirstRow()) { return undefined }
    const node = new PlotBranchNode(); node.id=rows.getLong(0); node.parentId=rows.getLong(1); node.messageId=rows.getLong(2)
    node.revision=rows.getLong(3); node.storyTime=rows.getLong(4); node.origin=rows.getString(5); return node
  } finally { rows.close() }
}

export async function appendPlotNodeIn(tx: relationalStore.Transaction, token: NarrativeBranchToken, messageId: number,
  revision: number, origin: string, referenceId: number, eventTime: number | null = token.storyTime): Promise<void> {
  if (token.storyTime === null || messageId <= 0) { return }
  const parent = await tx.querySql(`SELECT COALESCE(MAX(id),0) FROM narrative_plot_nodes WHERE conversation_id=? AND story_id=? AND status='active'`,[token.conversationId,token.storyId])
  let parentId=0; try { if(parent.goToFirstRow()){parentId=parent.getLong(0)} } finally { parent.close() }
  await tx.execute(`INSERT OR IGNORE INTO narrative_plot_nodes(conversation_id,story_id,branch_id,parent_id,message_id,revision,story_time,origin,reference_id,causal_head)
    VALUES(?,?,?,?,?,?,?,?,?,?)`,[token.conversationId,token.storyId,token.branchId,parentId,messageId,revision,eventTime,origin,referenceId,token.headMessageId])
}

/** Projection only: branch history remains separate and all canonical rows retain their exact original bounds. */
export function applyPlotOverrides(canon: NarrativeFact[], branchHistory: NarrativeFact[], time: number): NarrativeFact[] {
  const latest = new Map<string,NarrativeFact>()
  const beliefs: NarrativeFact[]=[]
  for (const fact of branchHistory) {
    if (!fact.confirmed || fact.validFrom === null || fact.validFrom>time) { continue }
    if (fact.kind === 'belief') {
      if(fact.validTo===null || fact.validTo>time){beliefs.push(fact)}
      continue
    }
    const key=fact.predicate.trim().toLowerCase(); const previous=latest.get(key)
    if(previous===undefined || fact.validFrom>previous.validFrom! ||
      (fact.validFrom===previous.validFrom && (fact.evidenceMessageId ?? 0)>(previous.evidenceMessageId ?? 0)) ||
      (fact.validFrom===previous.validFrom && fact.evidenceMessageId===previous.evidenceMessageId && fact.id>previous.id)){latest.set(key,fact)}
  }
  const result=canon.filter((fact)=>!latest.has(fact.predicate.trim().toLowerCase()))
  for(const fact of latest.values()){
    // An expired branch value becomes unknown; it never resurrects the canonical schedule.
    if(fact.validTo===null || fact.validTo>time){result.push(fact)}
  }
  return [...result,...beliefs]
}
