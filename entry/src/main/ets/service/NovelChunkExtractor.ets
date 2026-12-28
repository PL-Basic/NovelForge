import { StoryExtraction } from '../model/StoryExtraction'

/**
 * 纯文本实体提取器：不依赖数据库或页面，便于替换为端侧小模型，也便于单元测试。
 */
export class NovelChunkExtractor {
  extract(text: string): StoryExtraction {
    return new StoryExtraction(
      this.extractLines(text, ['人物', '角色'], [/([\u4e00-\u9fff]{2,4}?)(?:说道|说|道|问道|答道|笑道|喊道|叹道)/]),
      this.extractLines(text, ['地点', '场景'], [/(?:在|到|从|于|向)([\u4e00-\u9fff]{2,8}(?:城|村|镇|宫|殿|府|山|河|街|楼|院|谷|国|岛|湖|海|大陆))/]),
      this.extractLines(text, ['事件', '剧情'], [/(?:发生|爆发|开始|结束|迎来)([\u4e00-\u9fff]{1,16}?(?:战役|战争|会议|仪式|婚礼|袭击|行动|叛乱|事故|灾难|冲突))/])
    )
  }

  private extractLines(text: string, labels: string[], patterns: RegExp[]): string[] {
    const result: string[] = []
    const lines = text.split(/\r?\n/)
    for (let index = 0; index < lines.length; index++) {
      const line = lines[index].trim()
      let payload = ''
      for (let labelIndex = 0; labelIndex < labels.length; labelIndex++) {
        const prefixA = `${labels[labelIndex]}：`
        const prefixB = `${labels[labelIndex]}:`
        if (line.startsWith(prefixA)) {
          payload = line.substring(prefixA.length)
          break
        }
        if (line.startsWith(prefixB)) {
          payload = line.substring(prefixB.length)
          break
        }
      }
      if (payload.length > 0) {
        const names = payload.split(/[、,，；;|]/)
        for (let nameIndex = 0; nameIndex < names.length; nameIndex++) {
          this.addValue(result, names[nameIndex].trim(), 40)
        }
      }
      for (let patternIndex = 0; patternIndex < patterns.length; patternIndex++) {
        const matched = line.match(patterns[patternIndex])
        if (matched !== null && matched.length > 1) {
          this.addValue(result, matched[1].trim(), 40)
        }
      }
    }
    return result
  }

  private addValue(result: string[], value: string, maxLength: number): void {
    if (value.length === 0 || value.length > maxLength || this.isNoise(value)) {
      return
    }
    if (result.indexOf(value) < 0) {
      result.push(value)
    }
  }

  private isNoise(value: string): boolean {
    const noise = ['然后', '于是', '因为', '所以', '但是', '我们', '他们', '自己', '这个', '那个']
    return noise.indexOf(value) >= 0
  }
}
