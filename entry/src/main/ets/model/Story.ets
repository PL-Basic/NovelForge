export class Story {
  id: string
  title: string
  createdAt: number
  updatedAt: number
  conversationCount: number
  deletedAt: number
  isLibrary: boolean
  archivedAt: number
  coverUri: string

  constructor(id: string, title: string, createdAt: number, updatedAt: number, conversationCount: number, deletedAt: number = 0, isLibrary: boolean = false, archivedAt: number = 0, coverUri: string = '') {
    this.id = id
    this.title = title
    this.createdAt = createdAt
    this.updatedAt = updatedAt
    this.conversationCount = conversationCount
    this.deletedAt = deletedAt
    this.isLibrary = isLibrary
    this.archivedAt = archivedAt
    this.coverUri = coverUri
  }
}
