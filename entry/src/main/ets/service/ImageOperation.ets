/** A single image job owns its requests. Cancellation never starts another paid request. */
export class ImageOperation {
  private cancelled: boolean = false
  private pendingCancel: (() => void) | undefined
  cancel(): void { this.cancelled = true; this.pendingCancel?.() }
  check(): void { if (this.cancelled) { throw new Error('生图已取消') } }
  async wait<T>(pending: Promise<T>): Promise<T> {
    this.check()
    const cancelled = new Promise<T>((_resolve, reject) => { this.pendingCancel = () => reject(new Error('生图已取消')) })
    try { const result = await Promise.race([pending, cancelled]); this.check(); return result }
    finally { this.pendingCancel = undefined }
  }
}
