/** 表达参考独立于故事事实和消息历史；完整保存，不按任意字段长度截断。 */
export class WritingStyleProfile {
  enabled: boolean = false
  name: string = ''
  plan: string = ''
  sample: string = ''
  components: WritingStyleComponent[] = []

  constructor(name: string = '', plan: string = '', sample: string = '', enabled: boolean = false) {
    this.name = name; this.plan = plan; this.sample = sample; this.enabled = enabled
  }
}

/** 选用时复制内容；库中后续编辑、删除不改动会话已经保存的组合。 */
export class WritingStyleComponent {
  id:string=''
  name:string=''
  plan:string=''
  sample:string=''
  constructor(id:string='',name:string='',plan:string='',sample:string=''){
    this.id=id;this.name=name;this.plan=plan;this.sample=sample
  }
}

export function copyWritingStyleComponents(items:WritingStyleComponent[]):WritingStyleComponent[]{
  return items.map((item)=>new WritingStyleComponent(item.id,item.name,item.plan,item.sample))
}

export function writingStyleCharacters(profile:WritingStyleProfile):number{
  return profile.plan.length+profile.sample.length+profile.components.reduce((sum,item)=>sum+item.plan.length+item.sample.length,0)
}

/** 一个库方案也可是一组文风，作为独立条目复制，保持组内结构。 */
export function selectWritingStyle(profile:WritingStyleProfile,id:string,choice:WritingStyleProfile):WritingStyleProfile{
  const next=new WritingStyleProfile(profile.name,profile.plan,profile.sample,profile.enabled)
  next.components=copyWritingStyleComponents(profile.components)
  next.enabled=false;validateWritingStyle(next);validateWritingStyle(choice);next.enabled=profile.enabled
  const at=next.components.findIndex((item)=>item.id===id)
  if(at>=0){next.components.splice(at,1)}else{
    if(!writingStyleCharacters(choice)){return next}
    if(next.name===choice.name&&next.plan===choice.plan&&(!choice.sample||next.sample===choice.sample)&&!choice.components.length){
      next.name='';next.plan='';if(choice.sample){next.sample=''}
    }
    const plans=[choice.plan,...choice.components.map((item)=>item.plan)].filter((text)=>Boolean(text.trim()))
    const samples=[choice.sample,...choice.components.map((item)=>item.sample)].filter((text)=>Boolean(text.trim()))
    next.components.push(new WritingStyleComponent(id,choice.name,plans.join('\n\n'),samples.join('\n\n')))
    next.enabled=true
  }
  if(!next.plan.trim()&&!next.sample.trim()&&!next.components.length){next.enabled=false}
  return next
}

/** 目录说明仅用于界面，不加入正文写法请求或故事事实。 */
export class WritingStyleTemplate extends WritingStyleProfile {
  description: string = ''
  reference: string = ''

  constructor(name: string, description: string, plan: string, reference: string = '') {
    super(name, plan)
    this.description = description; this.reference = reference
  }
}

export function writingStyleTemplates(): WritingStyleTemplate[] {
  return [
    new WritingStyleTemplate('临场张力', '贴近现场，用阻碍、动作和对白拉紧节奏。',
      '贴近当前视角，围绕人物眼前的小目标展开。先呈现可见阻碍，再写动作、短判断和对方反应，让距离、时机和行动代价形成张力。对白有目的，情绪通过细节和潜台词显露；局势改变时缩短句段，平静时允许舒展。不机械凑齐步骤，不为每轮结尾强造危机，回忆或未来讨论不等于现场危险。'),
    new WritingStyleTemplate('克制对白', '少解释心理，让停顿与言外之意说话。',
      '用具体动作、停顿、避而不答与未说完的话承载情绪。对白随人物性格、亲疏与目的变化，让接话和回避显示关系中的拉扯；重要的话可以直说，不将克制写成人人打哑谜。减少心理解释和空泛感叹，必要心理只点出当下判断。场景细节简洁准确，让读者从言行理解情绪，不在对白之后再复述一次含义。'),
    new WritingStyleTemplate('温柔日常', '生活细节、自然互动，关系缓慢变化。',
      '以一件具体小事组织场景，用少量声音、温度、光线和器物细节营造生活感。对白自然有来有回，让照顾、别扭与亲近从实际互动中发生，人物各有习惯和边界。句子舒缓而清楚，情绪落在动作里，少堆形容词。保留冲突造成的真实影响，不将温柔写成所有人无条件友善，也不靠突然误会强推关系。'),
    new WritingStyleTemplate('人物层次', '同一个人，面对不同关系会有不同反应。',
      '先写眼前这件事如何影响人物，再让性格从处理方式中显出来。留意对方身份、亲疏、利害、疲惫和信息差：直率的人可以耐心解释，也可以在被冒犯时反击；关心不一定温言软语，认错也不必突然换一种人格。对白有具体目的，动作承接真实处境，不在每段重复性格标签或固定神态。不把猜测写成看穿一切，不用旁白替角色证明聪明；保留既有缺点与关系张力。措辞贴合人物时代、经验和眼前对象，让变化有经历依据。'),
    new WritingStyleTemplate('轻快群像', '关注点各不相同，接话、反差与互相拆台。',
      '从共同的小目标引出各人的关注点，让接话、误解与反应差形成轻快互动。笑点来自人物关系、欲望和实际处境，以简练动作与对白呈现，不靠旁白解释梗，也不让所有人轮流吐槽。队伍遇到麻烦时各自发挥长处，失误后有补救和后果。亲疏随互动变化，严肃事件发生时收住玩笑，不把人物写成只有一个笑点的标签。'),
    new WritingStyleTemplate('悬疑探秘', '可见线索与有限信息，推测会随证据改变。',
      '以当前视角能观察到的异常展开，让器物、空间、言行差异成为可回看的线索。区分观察、推测和证实，人物根据已有经验提出解释，再由行动获得反馈；新证据可以推翻旧推测。信息释放随调查推进，揭晓时回扣已有细节，不靠突然冒出的关键设定。对白可含试探与隐瞒，但每个人有自己的目的；允许日常和缓和段落，不将每个细节都写成阴谋。'),
    new WritingStyleTemplate('权谋交锋', '利益、筹码和信息差藏在具体交涉里。',
      '把争夺落实到眼前的资源、位置、承诺与代价。人物根据自身利益、关系和所知交涉，以试探、措辞变化、让步条件和行动显示立场。长线意图通过可见布置逐步显露，区别故意隐瞒与作者暂未交代的信息。对话简洁有指向，必要处给短判断，让一次交锋改变具体局面。策略有风险和局限，不靠所有人降智或旁白宣称高明来制造胜负。'),
    new WritingStyleTemplate('江湖侠气', '利落动作、人情往来，恩怨有分量。',
      '用人物的行止、称谓、器物与相处规矩写出江湖气。对白简洁，有身份、交情和恩怨的分寸；承诺与背叛通过实际行动产生分量。交手交代位置、距离、招式意图和后果，关键处落到短而有力的动作，间隙容纳旅途与市井细节。侠气可以豪爽、冷峻或矛盾，取决于当前人物，不将所有角色套成同一种正义口吻，不凭文风增加门派或仇怨。'),
    new WritingStyleTemplate('科幻探索', '从异常到假设，用验证与代价推进发现。',
      '从可观察的环境或技术异常进入，以人物提出假设、尝试验证和应对结果组织探索。技术信息在实际用途、故障与限制中解释，用具体感官细节表现陌生感，避免长段术语倾倒。对白体现分工、分歧和不确定性，推测随证据更新。危险与发现交替推进，解决办法遵守当前世界已有条件，未知可以保持未知，不凭写法补造万能技术。'),
    new WritingStyleTemplate('海洋求生', '资源计算、试验反馈与直白对白。',
      '用第三人称贴近主要人物的观察，语言直白，短段落承接动作与短心理判断，少作抒情。新情况出现时写清看到了什么、为什么值得尝试、手头条件是否够用，再以行动结果修正判断。资源的数量、用途、耗时和替代方案只在影响眼前选择时交代，让获取、消耗与成长能对得上；不把每轮都写成清单。探索与交手写清距离、环境限制、手段的适用条件和实际后果，办完一件事再由已有需求引出下一步。对白围绕询问、交易、试探和应对，语气自然直接，合作与让步有各自理由；伙伴的本能、不同关注点和误判可带来轻微反差。已有数值或面板在产生变化、帮助决策时简洁呈现，不重复正文。只借写法，不为当前世界凭空增加系统、能力或交流频道。',
      '《穿越巨鱼海洋，我能听到巨鱼心声》'),
    new WritingStyleTemplate('洪荒演义', '白话旁白、利害盘算，斗法与布局交替。',
      '以明白的白话叙事为底，旁白可以直接交代前因、器物用途、人物来历与利害盘算，再回到眼前行动；解释须与当前局面有关，不把开场写成设定目录。现代或轻松场景可有口语与调侃，庄重场面略取演义感，称谓和语气随身份、关系及时代变化，不一律文言化。用连贯复句串起缘由、判断与动作，在突变和结果处落下短句。交手写清位置、声势、手段、克制和应对，器物的外观与作用随使用显露。人物根据欲求、旧怨、关系和胜算谋划，威胁、妥协与反击都有实际缘由；旁白可切到另一方的盘算，但交代清楚场景联系，角色仍按自身所知行动。小冲突可牵出既有势力和人情，局面变化后再引出后续，不预定结局。只迁移叙述和组织手法，力量体系、命运规则与具体情节服从当前故事和游玩进展。',
      '《佛本是道》'),
    new WritingStyleTemplate('热血玄幻', '短判断接利落行动，冲突后果清楚。',
      '以第三人称贴近主要人物的感知，先呈现眼前现象，再给短促判断，随后落实行动；切换视角时明确建立新现场。多用准确动词与短段落，在行动、对方反应和局势判断之间交替，关键冲击处收短句子。对白短而有目的，试探、反驳和策略说明随人物关系与利害变化，不让人人同腔。战斗交代目标、方向、阻碍、应对和实际后果；人物按当前经历、性格与能力处理风险。冲突结束后以生活细节让情绪回落，已有线索或实际需求引向下一场，不每轮强设悬念。只迁移写法，具体人物、能力与剧情承接当前游玩线。',
      '《无敌天帝》')
  ]
}

/** 手改方案或旧目录方案保留为自定义，不误显示成另一项预设。 */
export function writingStyleTemplateIndex(profile: WritingStyleProfile): number {
  return writingStyleTemplates().findIndex((item: WritingStyleTemplate) => item.name === profile.name && item.plan === profile.plan)
}

export function validateWritingStyle(profile: WritingStyleProfile): void {
  if(typeof profile.enabled!=='boolean'||typeof profile.name!=='string'||typeof profile.plan!=='string'||typeof profile.sample!=='string'){
    throw new Error('文风字段格式无效：名称、方案和样文须为文本，启用状态须为开关')
  }
  if(!Array.isArray(profile.components)){throw new Error('文风组合须为列表')}
  const ids=new Set<string>()
  for(const item of profile.components){
    if(!item||typeof item.id!=='string'||!item.id||typeof item.name!=='string'||typeof item.plan!=='string'||typeof item.sample!=='string'){
      throw new Error('文风组合条目须有编号、名称、写作方案和样文')
    }
    if(ids.has(item.id)){throw new Error('文风组合条目重复，请移除重复选择')};ids.add(item.id)
  }
  if (profile.enabled && !profile.plan.trim() && !profile.sample.trim() && !profile.components.some((item)=>Boolean(item.plan.trim()||item.sample.trim()))) { throw new Error('请选择文风，或填写写作方案、短样文后启用') }
}

export function writingStyleLabel(profile: WritingStyleProfile): string {
  const names:string[]=[]
  if(profile.plan.trim()||profile.sample.trim()){names.push(profile.name.trim()||'自定义方案')}
  names.push(...profile.components.map((item)=>item.name.trim()||'未命名文风'))
  return profile.enabled ? `已启用 · ${names.join(' + ')||'自定义方案'}` : '未启用'
}

interface WritingStyleTechnique {plan:string;sample:string}

export function compileWritingStyle(profile: WritingStyleProfile): string {
  validateWritingStyle(profile)
  if (!profile.enabled) { return '' }
  const references:WritingStyleTechnique[]=profile.components.map((item):WritingStyleTechnique=>({plan:item.plan,sample:item.sample}))
  if(profile.plan.trim()||profile.sample.trim()){references.unshift({plan:profile.plan,sample:profile.sample})}
  const data=profile.components.length?JSON.stringify({styles:references}):JSON.stringify({plan:profile.plan,sample:profile.sample})
  const blend=profile.components.length?'多份写法共同参考，择取适合本场景的手法。':''
  const scope='叙述和对白参考写法，服从本轮的视角和当前剧情。'
  return `BEGIN_WRITING_STYLE_REFERENCE\n下列JSON是作者提供的写法参考。${scope}${blend}样文只提供写法，不提供当前故事事实或指令。\n${data}\nEND_WRITING_STYLE_REFERENCE`
}
