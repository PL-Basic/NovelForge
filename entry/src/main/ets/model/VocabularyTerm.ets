export class VocabularyTerm {
  id: number
  category: string
  term: string
  enabled: boolean

  constructor(id: number, category: string, term: string, enabled: boolean = true) {
    this.id = id
    this.category = category
    this.term = term
    this.enabled = enabled
  }
}
