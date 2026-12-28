export type ImageLibrarySection = 'generated' | 'image' | 'text'

export class ImageLibraryItem {
  id: number = 0
  title: string = ''
  uri: string = ''
  prompt: string = ''
  notes: string = ''
  model: string = ''
  generated: boolean = false
  sample: boolean = false
  createdAt: number = 0
  categoryId: number = 0
  categoryName: string = '未分类'
  sourceJob: string = ''
  generationMetadata: string = ''
}

export class ImageSampleCategory {
  id: number = 0
  title: string = ''
}
