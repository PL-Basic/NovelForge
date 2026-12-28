export class RetrievalBudget {
  maxObjects: number = 8
  maxRelations: number = 8
  maxEvidenceChars: number = 2400
  maxTerms: number = 12
}

export class NarrativeRetrievalHit {
  objectId: number = 0
  objectType: string = ''
  canonicalName: string = ''
  aliases: string = ''
  summary: string = ''
  score: number = 0
  reason: string = ''
  relationFrom: number | null = null
  evidence: string = ''
}

export class NarrativeRetrievalResult {
  hits: NarrativeRetrievalHit[] = []
  ambiguousTerms: string[] = []
  evidenceChars: number = 0
  truncated: boolean = false
}

export class ReferenceResolution {
  status: 'resolved' | 'ambiguous' | 'unknown' = 'unknown'
  objectId: number | null = null
  candidates: number[] = []
  term: string = ''
}
