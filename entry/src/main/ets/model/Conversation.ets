export type ConversationPersonaType = 'character' | 'custom' | 'god'

export class Conversation {
  id: string;
  storyId: string;
  title: string;
  createdAt: number;
  updatedAt: number;
  messageCount: number;
  deletedAt: number;
  setup: string;
  perspective: 'first' | 'second' | 'third';
  opening: string;
  personaType: ConversationPersonaType;
  personaCharacterId: number;
  personaName: string;
  directChat: boolean;

  constructor(id: string, storyId: string, title: string, createdAt: number, updatedAt: number, messageCount: number, deletedAt: number = 0, setup: string = '', perspective: 'first' | 'second' | 'third' = 'third', opening: string = '', personaType: ConversationPersonaType = 'god', personaCharacterId: number = 0, personaName: string = '', directChat: boolean = false) {
    this.id = id;
    this.storyId = storyId;
    this.title = title;
    this.createdAt = createdAt;
    this.updatedAt = updatedAt;
    this.messageCount = messageCount;
    this.deletedAt = deletedAt;
    this.setup = setup;
    this.perspective = perspective;
    this.opening = opening;
    this.personaType = personaType;
    this.personaCharacterId = personaCharacterId;
    this.personaName = personaName;
    this.directChat = directChat;
  }
}
