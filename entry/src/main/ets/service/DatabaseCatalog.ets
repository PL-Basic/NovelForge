import { relationalStore } from '@kit.ArkData'
import { Conversation } from '../model/Conversation'

export class StoryDataRow {
  id: string = ''
  title: string = ''
  archived: boolean = false
  library: boolean = false
  conversations: number = 0
  messages: number = 0
  objects: number = 0
  hidden: number = 0
  imports: number = 0
  novels: number = 0
}

// Direct chats use an internal story ID for persistence. Do not show its empty
// container as an independent story, or hide actual library / import data.
export function storyCatalogRows(rows: StoryDataRow[], direct: Conversation[]): StoryDataRow[] {
  const counts = new Map<string, number>()
  for (const chat of direct) { counts.set(chat.storyId, (counts.get(chat.storyId) ?? 0) + 1) }
  return rows.filter((row: StoryDataRow) => row.library || row.archived || row.imports > 0 || row.novels > 0 ||
    row.objects > 0 || row.conversations > (counts.get(row.id) ?? 0))
}

/** 仅查元数据，不读取聊天正文或原文。 */
export async function databaseCatalog(db: relationalStore.RdbStore, storyId: string): Promise<StoryDataRow[]> {
  const rs = await db.querySql(`SELECT s.id,s.title,s.archived_at,s.is_library,
    (SELECT COUNT(*) FROM conversations c WHERE c.story_id=s.id AND c.deleted_at=0),
    (SELECT COUNT(*) FROM conversations c JOIN messages m ON m.conversation_id=c.id WHERE c.story_id=s.id AND c.deleted_at=0),
    (SELECT COUNT(*) FROM story_objects o WHERE o.story_id=s.id),
    (SELECT COUNT(*) FROM novel_import_tasks t JOIN hidden_import_history h ON t.id=h.task_id WHERE t.story_id=s.id),
    (SELECT COUNT(*) FROM novel_import_tasks t WHERE t.story_id=s.id),
    (SELECT COUNT(*) FROM rag_import_versions v WHERE v.story_id=s.id AND v.version>=3)
    FROM stories s WHERE s.deleted_at=0 ${storyId ? 'AND s.id=?' : ''}
    ORDER BY s.archived_at!=0,s.updated_at DESC,s.id`, storyId ? [storyId] : [])
  const rows: StoryDataRow[] = []
  try {
    if (rs.goToFirstRow()) {
      do {
        const row = new StoryDataRow()
        row.id = rs.getString(0); row.title = rs.getString(1); row.archived = rs.getLong(2) > 0; row.library = rs.getLong(3) === 1
        row.conversations = rs.getLong(4); row.messages = rs.getLong(5); row.objects = rs.getLong(6)
        row.hidden = rs.getLong(7); row.imports = rs.getLong(8); row.novels = rs.getLong(9)
        rows.push(row)
      } while (rs.goToNextRow())
    }
  } finally { rs.close() }
  return rows
}
