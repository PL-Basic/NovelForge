import { WritingStyleProfile,WritingStyleComponent,validateWritingStyle,writingStyleCharacters,copyWritingStyleComponents } from './WritingStyleProfile'

export class WritingStyleLibraryItem {
  id:string=''
  name:string=''
  characters:number=0
  updatedAt:number=0
  ready:boolean=false
}

interface StyleDocument {name?:string;title?:string;plan?:string;instructions?:string;content?:string;sample?:string;components?:WritingStyleComponent[]}
/** A style document is plain writing guidance; it never imports a connection or story. */
export function parseWritingStyleDocument(text:string,fallback:string='导入的文风'):WritingStyleProfile{
  let name=fallback,plan=text,sample=''
  let parsed:StyleDocument|undefined
  try{
    parsed=JSON.parse(text) as StyleDocument
  }catch(_){/* Plain text and Markdown are accepted as complete guidance. */}
    if(parsed&&typeof parsed==='object'){
      const guidance=typeof parsed.plan==='string'?parsed.plan:typeof parsed.instructions==='string'?parsed.instructions:parsed.content
      if(typeof guidance==='string'||typeof parsed.sample==='string'||parsed.components!==undefined){
        name=typeof parsed.name==='string'?parsed.name:typeof parsed.title==='string'?parsed.title:name
        plan=typeof guidance==='string'?guidance:'';sample=typeof parsed.sample==='string'?parsed.sample:''
      }
    }
  const profile=new WritingStyleProfile(name.trim()||fallback,plan,sample,false)
  if(parsed?.components!==undefined){
    profile.components=parsed.components;validateWritingStyle(profile)
    profile.components=copyWritingStyleComponents(profile.components)
  }
  if(!writingStyleCharacters(profile)){throw new Error('文件里没有写作方案，请选择有内容的JSON、TXT或MD')}
  return profile
}
export function exportWritingStyleDocument(profile:WritingStyleProfile):string{
  validateWritingStyle(profile)
  return JSON.stringify({type:'novelforge-writing-style',name:profile.name,plan:profile.plan,sample:profile.sample,components:copyWritingStyleComponents(profile.components)},null,2)
}
