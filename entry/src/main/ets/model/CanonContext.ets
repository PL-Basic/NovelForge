/** These are retrieval hints, not edits to the saved archive or validation of model output. */
export const CANON_EMPTY_ALIASES:string[]=['无','暂无','无别名','无其他别名','未提及','未说明','不详','none','null','n/a','unknown','-','—']
export const CANON_CONTEXTUAL_ALIASES:string[]=['他','她','它','我','你','您','我们','你们','他们','她们','它们','众人','所有人','有人','大家','路人',
  '男子','女子','男人','女人','青年','老者','少年','少女','师父','师傅','师兄','师姐','师弟','师妹','哥哥','妹妹','弟弟','姐姐','兄长',
  '父亲','母亲','丫头','大哥','二哥','三弟','二弟','外面','里面','这里','那里','此地','当地','此人','那人','对方','主角','男主','女主',
  'i','me','you','he','she','it','we','they','him','her','them','brother','sister','master']
export function canonDistinctAlias(alias:string):boolean{
  const value=alias.trim().toLowerCase()
  return value.length>1&&!CANON_EMPTY_ALIASES.includes(value)&&!CANON_CONTEXTUAL_ALIASES.includes(value)
}

/** Generic record headings in prose do not request every historical record of that category. */
export function canonTopicMention(predicate:string,context:string,names:string[]):boolean {
  const value=predicate.trim().toLowerCase()
  if(['行为','动作','心理','心情','情绪','态度','处境','选择','立场','感受','情感','为人','性格','关系','经历','知情','能力','状态',
    'behavior','action','emotion','personality','relationship','experience','state','status','knowledge','ability'].includes(value)){return false}
  return value.length>1&&context.toLowerCase().includes(value)&&canonContextWithoutNames(value,names).replace(/\s/g,'').length>1
}

/** Strip identity vocabulary before comparing event/topic language. Never changes source text. */
export function canonContextWithoutNames(text:string,names:string[]):string{
  let value=text.toLowerCase()
  for(const name of Array.from(new Set<string>(names.map((n)=>n.trim().toLowerCase()))).filter((n)=>n.length>0).sort((a,b)=>b.length-a.length)){
    value=value.split(name).join(' ')
  }
  return value
}
export function canonContextTerms(text:string):string[]{
  const terms=new Set<string>()
  for(const word of text.toLowerCase().match(/[a-z0-9_]{2,}|[\u4e00-\u9fff]+/g)??[]){
    if(/^[a-z0-9_]+$/.test(word)){terms.add(word);continue}
    for(let n=0;n+1<word.length;n++){terms.add(word.substring(n,n+2))}
  }
  return Array.from(terms)
}
/** A whole name is not a signal that all events containing that name are being recalled. */
export function canonEventContextMatch(title:string,context:string,names:string[],frequency:Map<string,number>,total:number):boolean{
  if(title.trim()&&context.toLowerCase().includes(title.trim().toLowerCase())){return true}
  const signal=canonContextWithoutNames(title,names),source=canonContextWithoutNames(context,names)
  const wanted=canonContextTerms(signal),found=new Set<string>(canonContextTerms(source))
  if(wanted.length<2){return false}
  let full=0,matched=0,hits=0
  for(const term of wanted){const weight=Math.log2(1+(total+1)/((frequency.get(term)??0)+1));full+=weight
    if(found.has(term)){matched+=weight;hits++}}
  return hits>=2&&full>0&&matched/full>=0.7
}
