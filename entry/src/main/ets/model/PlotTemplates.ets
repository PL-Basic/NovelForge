/** Original event structures reviewed against separated parts of the three reference novels. */
export type PlotEventKind = '机缘' | '危机' | '目标' | '日常'

export class PlotPattern {
  readonly kind: PlotEventKind
  readonly opening: string
  readonly development: string

  constructor(kind: PlotEventKind, opening: string, development: string) {
    this.kind = kind
    this.opening = opening
    this.development = development
  }
}

// Existing database pattern numbers are array indices. Append new entries only.
export const PLOT_PATTERNS: PlotPattern[] = [
  new PlotPattern('机缘', '从已有物件、承诺或人脉留下可追查的线索', '揭示获得机会的条件或代价'),
  new PlotPattern('机缘', '让角色过去的一项技艺或投入在当下有了新的用途', '通过尝试发现机会的边界'),
  new PlotPattern('机缘', '让一个已有关系自然带来新的交换或合作机会', '照双方的目的展开协商或试探'),
  new PlotPattern('危机', '让尚未处理的矛盾显出一个可观察的预兆', '让预兆实际影响原有计划'),
  new PlotPattern('危机', '让已知环境或资源的变化威胁正在做的事', '交代限制带来的取舍和已有的应对办法'),
  new PlotPattern('危机', '让一个现有承诺与现场局势发生冲突', '写冲突双方的行动怎样改变现场'),
  new PlotPattern('目标', '由正在做的事发现缺少一项可取得的条件', '通过行动找到一个具体的下一步'),
  new PlotPattern('目标', '把原有计划推进到一个可检验的里程碑', '呈现实际进展和遇到的阻碍'),
  new PlotPattern('目标', '让现有同伴或对手明确提出一件有动机的事', '让不同利益影响完成它的路径'),
  new PlotPattern('日常', '在既有行程的间隙安排自然的准备、休息或交接', '让小事显出人物习惯、关系或准备的变化'),
  new PlotPattern('日常', '借现场的普通工作让当前人物自然交谈', '让细节体现人物对同一件事的不同看法'),
  new PlotPattern('日常', '沿已有活动写一段符合当地生活的具体小事', '让这段经历对后续有一个具体影响'),
  // Giantfish: the environment, supply routes and ordinary maintenance affect each other.
  new PlotPattern('机缘', '从习惯、痕迹或传来的信号发现一处可利用的窗口', '实际检验信号的含义，以及窗口什么时候会消失'),
  new PlotPattern('危机', '让环境变化打断一条已依赖的路线或补给', '让绕道和继续等待各出现不同的现实代价'),
  new PlotPattern('目标', '从一项刚解决的生计问题发现下一处供应瓶颈', '从已有交换或工具入手，找出能维持多久'),
  new PlotPattern('日常', '让检修、分配或验货暴露平时被忽视的小偏差', '把这次发现留成后续有意义的准备或观察'),
  // Foben Shidao: old obligations, access, alliances and second-order consequences.
  new PlotPattern('机缘', '让两个各有盘算的人在一个具体条件上出现交易机会', '随着对方行动揭示担保、用途和不愿让步的地方'),
  new PlotPattern('危机', '让曾经压下去的旧账被另一个利益相关者重新提出', '让原先的受益者采取符合自身目的的行动'),
  new PlotPattern('目标', '从一项小事查出真正能调动人手或资源的是谁', '通过现场的承诺、观望或回绝辨明各方实际立场'),
  new PlotPattern('日常', '从拜访、礼物或交接规矩观察关系的轻微变化', '让一项具体回礼或推辞影响此后的合作'),
  // Wudi Tiandi: skill, contest rules, loyalties and consequences at a wider scale.
  new PlotPattern('机缘', '让原本闲置的技艺或线索碰上一项确有用处的考验', '通过一次有限尝试暴露可用之处及不足'),
  new PlotPattern('危机', '让一次公开结果改变别人对角色能力或所处位置的判断', '给对方有动机的下一步，也交代原来支持者的反应'),
  new PlotPattern('目标', '让原计划遭遇一个可验证的门槛或公开规则', '由人物采用自己的办法争取资格或找出另一条路'),
  new PlotPattern('日常', '让训练、照顾同伴或返乡交代过去选择带来的余波', '留下一个具体的习惯、积欠或关系变化')
]

export class PlotArc {
  readonly stages: PlotPattern[]

  constructor(stages: PlotPattern[]) { this.stages = stages }
}

// Append only once used by saved conversations. Every stage has an entry and a way to develop it.
export const PLOT_ARCS: PlotArc[] = [
  new PlotArc([
    new PlotPattern('目标', '从现有行程找出一项关系到长期生计的缺口', '用调查、试探或交换确认缺口及可行的短期办法'),
    new PlotPattern('危机', '让上一阶段找出的办法遇到新的实际限制', '让取舍改变供给、路线或与他人的依赖关系'),
    new PlotPattern('目标', '处理先前取舍留下的长期供应问题', '呈现现有办法能否稳住，以及由谁承担余下的问题')
  ]),
  new PlotArc([
    new PlotPattern('机缘', '从现场一项反常的信号找到能查证的机会', '通过有限试探确定信号与环境的联系'),
    new PlotPattern('危机', '让同一信号揭示影响原目标的变化', '让已知的窗口、准备和行程之间形成取舍'),
    new PlotPattern('目标', '回到原目标，处理试探和取舍留下的结果', '让实际遭遇改变今后能走的路线或可用的办法')
  ]),
  new PlotArc([
    new PlotPattern('目标', '从现有人物的一项承诺或受托之事找出要处理的具体问题', '逐步看出许诺者、受益者和执行者各自的动机'),
    new PlotPattern('危机', '让上件事的处置给另一方带去可见的得失', '让对方自己采取行动，让信任和代价改变可行路径'),
    new PlotPattern('目标', '处理累积下来的承诺、利益和争议', '写出当前安排对原当事人与相关势力各产生什么后果')
  ]),
  new PlotArc([
    new PlotPattern('机缘', '从现有关系里出现一项可验证条件的合作', '揭示各人为何愿意出手、各自留下什么余地'),
    new PlotPattern('危机', '让合作的结果碰到第三方的实际利益', '让站队或维持独立各有代价，人物按自己的立场行动'),
    new PlotPattern('目标', '解决合作到此处留下的责任和关系变化', '按此前真实行动写出合作延续、松动或分开后的局面')
  ]),
  new PlotArc([
    new PlotPattern('目标', '让角色当前想做的事遇到具体能力或资格门槛', '让既有积累经过一次可检验的尝试，留下实在结果'),
    new PlotPattern('危机', '让这个结果改变相关人对其能力或利益的判断', '从规则、资源或承诺上写出相关人的下一步反应'),
    new PlotPattern('目标', '让角色处理自己的选择给同伴和原目标留下的后果', '写清取得、改道或放手后改变了什么')
  ]),
  new PlotArc([
    new PlotPattern('机缘', '从已有线索辨出一项与角色现有难题有关的办法', '先通过小范围验证找出它真正能解决的部分'),
    new PlotPattern('目标', '让验证带来的新能力或新信息遭遇一次现实检验', '让能力、代价和人物关系共同决定能如何继续'),
    new PlotPattern('目标', '把行动的结果兑现到最初的难题上', '交代问题解决了多少，谁因此受影响、又留下什么')
  ])
]
