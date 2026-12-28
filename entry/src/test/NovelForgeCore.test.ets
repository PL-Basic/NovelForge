import { describe, it, expect } from '@ohos/hypium'
import { NovelChunkExtractor } from '../main/ets/service/NovelChunkExtractor'
import { canTransitionImportStatus, NovelImportTask } from '../main/ets/model/NovelImportTask'
import { buildRequestMessages, ChatCompletionMessage, DEFAULT_SYSTEM_PROMPT } from '../main/ets/service/AiClient'
import { formatStoryMemories } from '../main/ets/service/StoryContextBuilder'
import { StoryMemory } from '../main/ets/model/StoryMemory'

export default function novelForgeCoreTest() {
  describe('NovelForgeCore', () => {
    it('extracts labelled and narrative entities', 0, () => {
      const extraction = new NovelChunkExtractor().extract(
        '人物：林黛玉、贾宝玉\n地点：大观园\n发生木石前盟仪式。\n贾宝玉说道：你好。'
      )
      expect(extraction.characters).assertContain('林黛玉')
      expect(extraction.characters).assertContain('贾宝玉')
      expect(extraction.locations).assertContain('大观园')
      expect(extraction.events).assertContain('木石前盟仪式')
    })

    it('calculates bounded import progress', 0, () => {
      const task = new NovelImportTask('id', 'story', 'book.txt', '/tmp/book.txt', 'processing', 4, 3, 3, '', 0, 0)
      expect(task.progress).assertEqual(0.75)
      task.processedChunks = 8
      expect(task.progress).assertEqual(1)
    })

    it('enforces terminal-safe import status transitions', 0, () => {
      expect(canTransitionImportStatus('processing', 'paused')).assertTrue()
      expect(canTransitionImportStatus('queued', 'paused')).assertTrue()
      expect(canTransitionImportStatus('paused', 'queued')).assertTrue()
      expect(canTransitionImportStatus('failed', 'queued')).assertTrue()
      expect(canTransitionImportStatus('completed', 'paused')).assertFalse()
      expect(canTransitionImportStatus('processing', 'queued')).assertFalse()
    })

    it('injects a low-interference system message without changing conversation history', 0, () => {
      const history: ChatCompletionMessage[] = [
        new ChatCompletionMessage('user', '继续写这一幕')
      ]
      const requestMessages = buildRequestMessages(history)
      expect(requestMessages.length).assertEqual(2)
      expect(requestMessages[0].role).assertEqual('system')
      expect(requestMessages[0].content).assertEqual(DEFAULT_SYSTEM_PROMPT)
      expect(requestMessages[1].content).assertEqual('继续写这一幕')
      expect(requestMessages[1].role).assertEqual('user')
      expect(history.length).assertEqual(1)
      expect(history[0].role).assertEqual('user')
    })

    it('keeps supplied controls out of dialogue without mutating history', 0, () => {
      const history: ChatCompletionMessage[] = [
        new ChatCompletionMessage('assistant', '信已经寄出去了。'),
        new ChatCompletionMessage('system', '信还没有送到。'),
        new ChatCompletionMessage('user', '继续')
      ]
      const request = buildRequestMessages(history, '使用第三人称。')
      expect(request.length).assertEqual(3)
      expect(request[0].role).assertEqual('system')
      expect(request[0].content).assertContain('使用第三人称。')
      expect(request[0].content).assertContain('信还没有送到。')
      expect(request[1].role).assertEqual('assistant')
      expect(request[2].role).assertEqual('user')
      expect(history[1].role).assertEqual('system')
    })

    it('delimits story memories as reference data', 0, () => {
      const context = formatStoryMemories([
        new StoryMemory('character', '林黛玉', '住在大观园', 100, 1),
        new StoryMemory('location', '大观园', '故事当前地点', 90, 1)
      ])
      expect(context).assertContain('BEGIN_STORY_MEMORY')
      expect(context).assertContain('人物：林黛玉')
      expect(context).assertContain('地点：大观园')
      expect(context).assertContain('END_STORY_MEMORY')
    })
  })
}
