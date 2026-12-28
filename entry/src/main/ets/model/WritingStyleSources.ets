import { WritingStyleTextReader,WritingStyleSourceFile } from './WritingStyleStudy'

/** Selected descriptors have no open handles. Open only the file currently being read. */
export class WritingStyleSourceInput {
  id:string
  name:string
  private readonly openReader:()=>Promise<WritingStyleTextReader>
  constructor(id:string,name:string,open:()=>Promise<WritingStyleTextReader>){this.id=id;this.name=name;this.openReader=open}
  async open():Promise<WritingStyleTextReader>{return await this.openReader()}
}
export class WritingStyleSourceSequence implements WritingStyleTextReader {
  sourceFiles:WritingStyleSourceFile[]=[]
  private readonly inputs:WritingStyleSourceInput[]
  private index:number=0
  private position:number=0
  private start:number=0
  private reader:WritingStyleTextReader|undefined
  private closed:boolean=false
  constructor(inputs:WritingStyleSourceInput[]){this.inputs=inputs.slice()}
  async next():Promise<string|undefined>{
    if(this.closed||this.index>=this.inputs.length){return undefined}
    if(!this.reader){this.start=this.position;this.reader=await this.inputs[this.index].open()}
    const text=await this.reader.next()
    if(text!==undefined){this.position+=text.length;return text}
    await this.reader.close();this.reader=undefined
    if(this.position===this.start){throw new Error('文件“'+this.inputs[this.index].name+'”没有内容，请移除或更换后重试')}
    this.sourceFiles.push(new WritingStyleSourceFile(this.inputs[this.index].name,this.start,this.position));this.index++
    if(this.index<this.inputs.length){this.position+=2;return '\n\n'}
    return undefined
  }
  async close():Promise<void>{if(!this.closed){this.closed=true;const reader=this.reader;this.reader=undefined;await reader?.close()}}
}
