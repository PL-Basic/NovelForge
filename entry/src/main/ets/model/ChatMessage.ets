export class ChatMessage {
  id: number;
  content: string;
  role: 'user' | 'assistant';
  timestamp: number;
  isError: boolean;
  reasoning: string;
  agentSlot: number = -1;
  agentName: string = '';
  agentAvatar: string = '';
  agentColor: string = '';
  agentModel: string = '';
  collaborationId: string = '';
  collaborationRound: number = 0;
  pendingWorldbook: boolean = false;
  legacyGenerated: boolean = false;
  pendingReason: string = '';
  pendingId: number = 0;
  private static nextId: number = 0;

  constructor(content: string, role: 'user' | 'assistant', timestamp: number, id?: number, isError: boolean = false, reasoning: string = '') {
    this.id = id === undefined ? ChatMessage.nextId++ : id;
    if (this.id >= ChatMessage.nextId) {
      ChatMessage.nextId = this.id + 1;
    }
    this.content = content;
    this.role = role;
    this.timestamp = timestamp;
    this.isError = isError;
    this.reasoning = reasoning;
  }
}
