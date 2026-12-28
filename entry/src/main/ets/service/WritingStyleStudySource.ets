import { fileIo,picker } from '@kit.CoreFileKit'
import { util } from '@kit.ArkTS'
import { WritingStyleTextReader } from '../model/WritingStyleStudy'
import { WritingStyleSourceInput } from '../model/WritingStyleSources'
import { WritingStyleProfile } from '../model/WritingStyleProfile'
import { parseWritingStyleDocument,exportWritingStyleDocument } from '../model/WritingStyleLibrary'

/** Bounded reads; the entire file is never mounted in a TextArea or one ArrayBuffer. */
export class WritingStyleFileReader implements WritingStyleTextReader {
  private offset:number=0
  private closed:boolean=false
  private readonly file:fileIo.File
  private readonly size:number
  constructor(file:fileIo.File,size:number){this.file=file;this.size=size}
  async next():Promise<string|undefined>{
    if(this.offset>=this.size){return undefined}
    const start=this.offset,nominalEnd=Math.min(this.size,start+65536),buffer=new ArrayBuffer(Math.min(65539,this.size-start))
    fileIo.lseek(this.file.fd,start,0)
    const read=await fileIo.read(this.file.fd,buffer),bytes=new Uint8Array(buffer,0,read)
    if(!read){throw new Error('参考文件读取中断，请重新导入')}
    let end=Math.min(nominalEnd-start,bytes.length)
    while(end<bytes.length&&bytes[end]>=0x80&&bytes[end]<=0xbf){end++}
    if(start===0&&bytes.length>=2&&((bytes[0]===0xff&&bytes[1]===0xfe)||(bytes[0]===0xfe&&bytes[1]===0xff))){throw new Error('请把文本另存为UTF-8后导入')}
    // Native decoders differ in how ignoreBOM handles a newly started chunk.
    // Strip only the actual file header and put an ASCII sentinel before each
    // chunk so an internal U+FEFF can never be mistaken for a new file header.
    const header=start===0&&end>=3&&bytes[0]===0xef&&bytes[1]===0xbb&&bytes[2]===0xbf?3:0
    const framed=new Uint8Array(end-header+1);framed[0]=0x20;framed.set(bytes.subarray(header,end),1)
    const decoder=new util.TextDecoder('utf-8',{fatal:true})
    const text=decoder.decodeToString(framed).substring(1);this.offset+=end;return text
  }
  async close():Promise<void>{if(!this.closed){this.closed=true;await fileIo.close(this.file)}}
}
export class WritingStyleSelectedSource {
  name:string='参考文章'
  reader:WritingStyleTextReader
  constructor(name:string,reader:WritingStyleTextReader){this.name=name;this.reader=reader}
}
function sourceName(uri:string):string{return decodeURIComponent(uri.split('/').pop()??'参考文章').split('?')[0]}
async function openSource(uri:string):Promise<WritingStyleTextReader>{
  const file=await fileIo.open(uri,fileIo.OpenMode.READ_ONLY)
  try{const stat=await fileIo.stat(file.fd);if(!stat.size){throw new Error('文件为空：'+sourceName(uri))};return new WritingStyleFileReader(file,stat.size)}
  catch(error){await fileIo.close(file);throw error as Error}
}
export async function selectWritingStyleSources(context:Context):Promise<WritingStyleSourceInput[]>{
  const options=new picker.DocumentSelectOptions();options.fileSuffixFilters=['小说或文章|.txt,.md']
  // SDK per-dialog limit only; another selection appends more files without a corpus limit.
  options.maxSelectNumber=500
  const uris=await new picker.DocumentViewPicker(context).select(options)
  return uris.map((uri)=>new WritingStyleSourceInput(uri,sourceName(uri),()=>openSource(uri)))
}
export async function importWritingStyleDocument(context:Context):Promise<WritingStyleProfile|undefined>{
  const options=new picker.DocumentSelectOptions();options.fileSuffixFilters=['文风方案|.json,.txt,.md'];options.maxSelectNumber=1
  const uris=await new picker.DocumentViewPicker(context).select(options);if(!uris.length){return undefined}
  const reader=await openSource(uris[0]),pieces:string[]=[]
  try{let text=await reader.next();while(text!==undefined){pieces.push(text);text=await reader.next()}}
  finally{await reader.close()}
  return parseWritingStyleDocument(pieces.join(''),sourceName(uris[0]).replace(/\.[^.]+$/,''))
}
export async function saveWritingStyleDocument(context:Context,profile:WritingStyleProfile):Promise<boolean>{
  const options=new picker.DocumentSaveOptions();options.newFileNames=[(profile.name||'文风方案').replace(/[\\/:*?"<>|]/g,'_')+'.json']
  const uris=await new picker.DocumentViewPicker(context).save(options);if(!uris.length){return false}
  const file=await fileIo.open(uris[0],fileIo.OpenMode.WRITE_ONLY|fileIo.OpenMode.CREATE|fileIo.OpenMode.TRUNC)
  try{const bytes=new util.TextEncoder().encodeInto(exportWritingStyleDocument(profile));let offset=0
    while(offset<bytes.length){const count=await fileIo.write(file.fd,bytes.slice(offset).buffer);if(count<=0){throw new Error('文件未完整保存，请重试')};offset+=count}
  }finally{await fileIo.close(file)};return true
}
export async function selectWritingStyleSource(context:Context):Promise<WritingStyleSelectedSource|undefined>{
  const options=new picker.DocumentSelectOptions();options.fileSuffixFilters=['小说或文章|.txt,.md'];options.maxSelectNumber=1
  const uris=await new picker.DocumentViewPicker(context).select(options)
  if(!uris.length){return undefined}
  const file=await fileIo.open(uris[0],fileIo.OpenMode.READ_ONLY)
  try{
    const stat=await fileIo.stat(file.fd)
    if(!stat.size){throw new Error('文件为空，请选择有内容的TXT或MD')}
    const name=decodeURIComponent(uris[0].split('/').pop()??'参考文章').split('?')[0]
    return new WritingStyleSelectedSource(name,new WritingStyleFileReader(file,stat.size))
  }catch(error){await fileIo.close(file);throw error as Error}
}
