export class StoryExtraction {
  characters: string[]
  locations: string[]
  events: string[]

  constructor(characters: string[] = [], locations: string[] = [], events: string[] = []) {
    this.characters = characters
    this.locations = locations
    this.events = events
  }
}
