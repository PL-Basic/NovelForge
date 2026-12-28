import { fileUri } from '@kit.CoreFileKit'

/** Keep RDB paths usable by file APIs; ArkUI needs a file URI for sandbox images. */
export function imageDisplaySource(source: string): string {
  return source.startsWith('/') ? fileUri.getUriFromPath(source) : source
}
