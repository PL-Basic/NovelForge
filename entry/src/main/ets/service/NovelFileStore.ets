import { fileIo, fileUri } from '@kit.CoreFileKit'

/** 将文档选择器返回的文件复制到应用私有目录，避免导入任务依赖临时 URI 授权。 */
export class NovelFileStore {
  private readonly context: Context

  constructor(context: Context) {
    this.context = context
  }

  async copyToPrivateStorage(sourceUri: string, fileName: string): Promise<string> {
    const directory = `${this.context.filesDir}/novel-imports`
    await this.ensureDirectory(directory)

    const safeName = this.safeFileName(fileName)
    const destination = `${directory}/${Date.now()}-${safeName}`
    // fs.copy 接受 URI；应用私有目录通常是普通路径，需要显式转换为 file:// URI。
    await fileIo.copy(sourceUri, fileUri.getUriFromPath(destination))
    return destination
  }

  private async ensureDirectory(directory: string): Promise<void> {
    try {
      await fileIo.stat(directory)
    } catch (_) {
      await fileIo.mkdir(directory)
    }
  }

  private safeFileName(fileName: string): string {
    const normalized = fileName.trim().replace(/[^a-zA-Z0-9._-]/g, '_')
    if (normalized.length === 0) {
      return 'novel.txt'
    }
    return normalized.endsWith('.txt') ? normalized : `${normalized}.txt`
  }
}
