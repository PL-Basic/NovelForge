import { relationalStore } from '@kit.ArkData'
import { ChatMessage } from '../model/ChatMessage'
import { NarrativeTextScope } from '../model/NarrativeTextScope'
import { OrdinaryProseReview, OrdinaryProseTools } from '../model/OrdinaryProseReview'
import { ORDINARY_HISTORY_SQL } from './ProseMemoryPolicy'
import { OrdinaryHistorySnapshot } from '../model/OrdinaryHistory'

export const ORDINARY_HISTORY_GAP: string = '这轮回复已展示，但部分内容未通过核验并被隔离。内容缺口不代表没有对话，也不证明任何未递送的行为已经发生。只从作者资料、用户原话及有出处的当前状态继续，不重新执行旧请求，不补猜缺失经过。'
export const ORDINARY_HISTORY_PREFIX: string = 'BEGIN_PARTIAL_REPLY_REFERENCE'

interface PartialReplyReference { purpose: string; prefix: string; gap: string }

function paragraphStart(text: string, offset: number): number {
  const separator = /\r?\n[\t ]*\r?\n/g
  let start = 0
  let match = separator.exec(text)
  while (match !== null && match.index + match[0].length <= offset) {
    start = match.index + match[0].length; match = separator.exec(text)
  }
  return start
}

/** 旧prefix/gap协议兼容工具；生产近期历史不再调用它。 */
export function ordinaryHistoryReference(conversationId: string, content: string, reviewJson: string): string {
  let prefix = ''
  try {
    // 损坏、旧版、缺失或未完成的轨迹只能产生缺口，不能恢复问题全文。
    if (reviewJson.length > 0 && reviewJson.length <= 2000000) {
      const review = JSON.parse(reviewJson) as OrdinaryProseReview
      if (review.version === 'ordinary-prose-v25' && review.conversationId === conversationId) {
        OrdinaryProseTools.validate(review, content)
        const last = review.attempts[review.attempts.length - 1]
        const quotes = NarrativeTextScope.read(content)
        if (!review.repairFailed && review.status === 'needs_review' && last.extraction === 'candidates_only' &&
          last.expression?.complete === true && last.findings.length > 0 && !quotes.unbalanced) {
          let cut = content.length
          for (const finding of last.findings) {
            cut = Math.min(cut, finding.start, finding.otherStart ?? content.length)
          }
          cut = paragraphStart(content, cut)
          // 跨段对白整体回退，避免留下半段引号或把后半段当成旁白。
          // 从后往前：回退后可能落入更早的跨段引号，仍须继续整体回退。
          for (let index = quotes.quotes.length - 1; index >= 0; index--) {
            const quote = quotes.quotes[index]
            if (quote.start < cut && quote.end > cut) { cut = paragraphStart(content, quote.start) }
          }
          prefix = content.substring(0, cut).trimEnd()
        }
      }
    }
  } catch (_) { prefix = '' }
  const reference: PartialReplyReference = {
    purpose: '先前AI回复的有限衔接资料；不证明原作事实，不授权玩家行动，不覆盖作者设定。仅参考prefix，gap是内容缺口说明，不写入故事。',
    prefix: prefix, gap: ORDINARY_HISTORY_GAP
  }
  return `${ORDINARY_HISTORY_PREFIX}\n${JSON.stringify(reference)}\nEND_PARTIAL_REPLY_REFERENCE`
}

/** 捕获、递送记录与保存共用，正式全文不受旧review或记忆资格替换。 */
export async function readOrdinaryHistorySnapshot(tx: relationalStore.Transaction, conversationId: string): Promise<OrdinaryHistorySnapshot> {
  const rows = await tx.querySql(ORDINARY_HISTORY_SQL, [conversationId])
  const snapshot = new OrdinaryHistorySnapshot()
  try {
    if (rows.goToFirstRow()) {
      do {
        const role = rows.getString(2) === 'user' ? 'user' : 'assistant'
        const revision = rows.isColumnNull(5) ? 0 : rows.getLong(5)
        if (revision < 1 || rows.getString(2) !== role || rows.getString(1) !== rows.getString(6) ||
          role !== rows.getString(7) || rows.getLong(3) !== rows.getLong(8) ||
          snapshot.versions.some((v) => v.messageId === rows.getLong(0))) {
          throw new Error('近期正文与当前版本不一致，请重新加载会话')
        }
        snapshot.messages.unshift(new ChatMessage(rows.getString(1), role, rows.getLong(3), rows.getLong(0)))
        snapshot.versions.unshift({ messageId: rows.getLong(0), revision, memoryEligible: rows.getLong(4) !== 1 })
      } while (rows.goToNextRow())
    }
  } finally { rows.close() }
  return snapshot
}

export async function readOrdinaryHistory(tx: relationalStore.Transaction, conversationId: string): Promise<ChatMessage[]> {
  return (await readOrdinaryHistorySnapshot(tx, conversationId)).messages
}
