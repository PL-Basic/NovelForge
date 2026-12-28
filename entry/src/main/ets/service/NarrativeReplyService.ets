import { AiClient, AiCompletionResult, ChatCompletionMessage } from './AiClient'
import { buildNarrativeRequestMessages } from './NarrativeRequestMessages'
import { NarrativeContextPacket } from '../model/NarrativeScene'
import { NarrativeOutputReview, NarrativeOutputVerifier, NarrativeOutputVerifierOptions } from '../model/NarrativeOutputReview'

export interface NarrativeReplyProvider {
  complete(messages: ChatCompletionMessage[]): Promise<AiCompletionResult>
}

/** ArkTS requires an explicitly implemented contract at the production assembly point. */
export class AiNarrativeReplyProvider implements NarrativeReplyProvider {
  private readonly client: AiClient
  constructor(client: AiClient) { this.client = client }
  complete(messages: ChatCompletionMessage[]): Promise<AiCompletionResult> {
    return this.client.complete(messages)
  }
}

export class NarrativeReplyResult {
  completion: AiCompletionResult
  review: NarrativeOutputReview
  constructor(completion: AiCompletionResult, review: NarrativeOutputReview) {
    this.completion = completion; this.review = review
  }
}

/** UI and acceptance share the same bounded pipeline. Storage still validates packet.token.
 * Scoped guards check grounded user actions and presence; they do not certify all semantics.
 */
export class NarrativeReplyService {
  private readonly provider: NarrativeReplyProvider
  constructor(provider: NarrativeReplyProvider) { this.provider = provider }

  async complete(packet: NarrativeContextPacket, input: string,
    options: NarrativeOutputVerifierOptions = new NarrativeOutputVerifierOptions(),
    onRevision?: () => void): Promise<NarrativeReplyResult> {
    const messages = buildNarrativeRequestMessages(packet, input)
    if (packet.inputEvidence !== null && packet.inputEvidence.text !== input) {
      throw new Error('本轮输入与版本绑定原文不一致，请重新编译场景')
    }
    let completion = await this.provider.complete(messages)
    let review = NarrativeOutputVerifier.verify(packet, completion.content, options)
    if (!review.accepted) {
      if (onRevision !== undefined) { onRevision() }
      try {
        // 核验是系统级生成约束，最新user仍是玩家本轮原文；长度重写不能把核验说明当成用户任务。
        const repaired = await this.provider.complete([
          new ChatCompletionMessage('system', NarrativeOutputVerifier.revisionPrompt(review, completion.content)), ...messages])
        repaired.requestCount += completion.requestCount
        repaired.replyDrafts = [...completion.replyDrafts, ...repaired.replyDrafts]
        const repairedReview = NarrativeOutputVerifier.verify(packet, repaired.content, options)
        repairedReview.revisionCount = 1
        repairedReview.attempts = [...review.attempts, ...repairedReview.attempts]
        completion = repaired; review = repairedReview
      } catch (_) {
        // Preserve the original draft and issues; never present a repair failure as success.
        // Only completed revisions count towards revisionCount/attempts in the storage contract.
        completion.requestCount++
        review.warning = '回复核验修订请求失败，原始回复保留待核对'
      }
    }
    review.requestCount = completion.requestCount
    if (!review.accepted && review.warning.length === 0) {
      review.warning = '回复经一次修订后仍需核对：' + review.violations.join('、')
    }
    return new NarrativeReplyResult(completion, review)
  }
}
