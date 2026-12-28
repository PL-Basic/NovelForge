import { NarrativeBranchToken } from './NarrativeFact'
import { ChatMessage } from './ChatMessage'
import { ConversationPersonaType } from './Conversation'
import { TimelineFrame } from './NarrativeTimeline'
import { AutoMemoryFrame } from './AutomaticNarrativeMemory'
import { OrdinaryHistoryVersion } from './OrdinaryHistory'
import { WorldbookTurn, WorldHistoryTask } from './WorldbookTurn'
import { RagPassage } from '../service/RagStore'
import { AiDataReference } from './AiCallRecord'

/** 原文UTF16坐标，不是故事发生时间，也不代表角色已知。 */
export class NovelSection {
  start: number = 0
  end: number = 0
  title: string = ''
}

export class NovelSource {
  id: string = ''
  length: number = 0
}

export class LibrarySource extends NovelSource {
  storyId: string = ''
  name: string = ''
  ready: boolean = false
  canRepair: boolean = false
}


export class NovelProgress extends NovelSection {
  wholeBook: boolean = false
  id: number = 0
  conversationId: string = ''
  storyId: string = ''
  sourceId: string = ''
}

export class OrdinaryContextPacket {
  selectedPassages:RagPassage[]=[]
  references:AiDataReference[]=[]
  backgroundRecords: string = ''
  token: NarrativeBranchToken = new NarrativeBranchToken()
  progress: NovelProgress | undefined
  context: string = ''
  runId: number = 0
  inputMessageId: number = 0
  inputRevision: number = 0
  history: ChatMessage[] = []
  historyVersions: OrdinaryHistoryVersion[] = []
  setup: string = ''
  opening: string = ''
  perspective: 'first' | 'second' | 'third' = 'third'
  personaType: ConversationPersonaType = 'god'
  personaName: string = ''
  timeline: TimelineFrame | null = null
  automatic: AutoMemoryFrame | null = null
  memoryQuery: string = ''
  castContext: string = ''
  directorEpoch: number = 0
  worldTurn: WorldbookTurn | null = null
  previousWorldTurn: WorldbookTurn | null = null
  previousWorldSourceAnchor: RagPassage | undefined
  worldTasks: WorldHistoryTask[] = []
}
