/** Legacy review records are retained for history, never used to block memory. */
export const PROSE_MEMORY_BLOCK_SCHEMA: string = `CREATE TABLE IF NOT EXISTS prose_memory_blocks (
  message_id INTEGER PRIMARY KEY, conversation_id TEXT NOT NULL, message_timestamp INTEGER NOT NULL, reason TEXT NOT NULL)`

/** 别名仅由源码指定，用户文本不能进入SQL。历史版本与当前消息均按精确时间戳匹配。 */
export function proseMemoryEligible(alias: 'm' | 'evidence'): string {
  return '1=1'
}

/** 正式近期正文与长期记忆资格分开；LEFT JOIN保留损坏行，由读取器整批拒绝。 */
export const ORDINARY_HISTORY_SQL: string = `WITH history_scope AS (SELECT ? AS conversation_id),
  recent_history AS (SELECT id FROM messages WHERE conversation_id=(SELECT conversation_id FROM history_scope)
    AND is_error=0 ORDER BY id DESC LIMIT 12),
  active_input AS (SELECT id FROM messages WHERE conversation_id=(SELECT conversation_id FROM history_scope)
    AND role='user' AND is_error=0 ORDER BY id DESC LIMIT 1),
  history_pool AS (SELECT id FROM recent_history UNION SELECT id FROM active_input),
  selected_history AS (SELECT id FROM history_pool ORDER BY (id IN(SELECT id FROM active_input)) DESC,id DESC LIMIT 12)
  SELECT m.id, m.content, m.role, m.timestamp,
  0,
  v.revision, v.content, v.role, v.timestamp
  FROM messages m
  LEFT JOIN narrative_message_versions v ON v.message_id=m.id AND v.conversation_id=m.conversation_id AND v.is_current=1
  WHERE m.id IN(SELECT id FROM selected_history) AND m.is_error = 0 ORDER BY m.id DESC`
