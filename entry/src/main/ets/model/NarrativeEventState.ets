import { TimelineEvidence } from './NarrativeTimeline'

/** 明确确认的世界状态，不是角色信念或原作阅读权限。 */
export class NarrativeEventStateDraft {
  requestKey: string = ''
  axisId: number = 0
  objectId: number = 0
  attribute: string = ''
  value: string = ''
  startEventId: number = 0
  endEventId: number | null = null
  evidence: TimelineEvidence = new TimelineEvidence()
}

export class NarrativeEventStateRecord extends NarrativeEventStateDraft {
  id: number = 0
  status: string = 'active'
}
