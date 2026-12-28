import { StoryObjectType } from './StoryObject'

export type CandidateBasis = 'label' | 'pattern'

/** 一次原文出现，不是已经解析完成的人物身份；偏移为原文 UTF-16 半开区间。 */
export class ObjectCandidate {
  objectType: StoryObjectType
  name: string
  startOffset: number
  endOffset: number
  basis: CandidateBasis

  constructor(objectType: StoryObjectType, name: string, startOffset: number,
    endOffset: number, basis: CandidateBasis) {
    this.objectType = objectType
    this.name = name
    this.startOffset = startOffset
    this.endOffset = endOffset
    this.basis = basis
  }
}
