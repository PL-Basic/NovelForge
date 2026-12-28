import { relationalStore } from '@kit.ArkData'
import { WritingStyleProfile, WritingStyleComponent, validateWritingStyle,writingStyleCharacters } from '../model/WritingStyleProfile'
import { WritingStyleStudy,WritingStylePart,WritingStyleTextReader,WritingStyleSourceFile,validateWritingStyleStudy } from '../model/WritingStyleStudy'
import { util } from '@kit.ArkTS'
import { WritingStyleRange,mergeWritingStyleRanges } from '../model/WritingStyleOverview'
import { WritingStyleLibraryItem } from '../model/WritingStyleLibrary'

export async function ensureWritingStyleSchema(db: relationalStore.RdbStore): Promise<void> {
  const tx = await db.createTransaction({ transactionType: relationalStore.TransactionType.IMMEDIATE })
  try {
    await tx.execute(`CREATE TABLE IF NOT EXISTS conversation_writing_styles (
      conversation_id TEXT PRIMARY KEY, enabled INTEGER NOT NULL CHECK(enabled IN(0,1)),
      name TEXT NOT NULL, plan TEXT NOT NULL, sample TEXT NOT NULL)`)
    await tx.execute('CREATE TABLE IF NOT EXISTS writing_style_studies(conversation_id TEXT PRIMARY KEY,data_json TEXT NOT NULL)')
    await tx.execute(`CREATE TABLE IF NOT EXISTS writing_style_source_parts(conversation_id TEXT NOT NULL,sequence_no INTEGER NOT NULL,
      start_offset INTEGER NOT NULL,end_offset INTEGER NOT NULL,text TEXT NOT NULL,PRIMARY KEY(conversation_id,sequence_no))`)
    await tx.execute(`CREATE TRIGGER IF NOT EXISTS writing_study_remove AFTER DELETE ON conversations BEGIN
      DELETE FROM writing_style_studies WHERE conversation_id=OLD.id;
      DELETE FROM writing_style_source_parts WHERE conversation_id=OLD.id; END`)
    for (const action of ['INSERT', 'UPDATE']) {
      await tx.execute(`CREATE TRIGGER IF NOT EXISTS writing_style_guard_${action.toLowerCase()} BEFORE ${action} ON conversation_writing_styles BEGIN
        SELECT CASE WHEN NOT EXISTS(SELECT 1 FROM conversations WHERE id=NEW.conversation_id AND deleted_at=0)
          THEN RAISE(ABORT,'writing style owner unavailable') END; END`)
    }
    await tx.execute(`CREATE TRIGGER IF NOT EXISTS writing_style_remove AFTER DELETE ON conversations BEGIN
      DELETE FROM conversation_writing_styles WHERE conversation_id=OLD.id; END`)
    await tx.execute(`CREATE TABLE IF NOT EXISTS writing_style_library(id TEXT PRIMARY KEY,enabled INTEGER NOT NULL DEFAULT 0,
      name TEXT NOT NULL,plan TEXT NOT NULL,sample TEXT NOT NULL,created_at INTEGER NOT NULL,updated_at INTEGER NOT NULL)`)
    for(const table of ['conversation_writing_styles','writing_style_library']){
      const columns=await tx.querySql(`PRAGMA table_info(${table})`);let present=false
      try{if(columns.goToFirstRow()){do{if(columns.getString(1)==='components_json'){present=true}}while(columns.goToNextRow())}}finally{columns.close()}
      if(!present){await tx.execute(`ALTER TABLE ${table} ADD COLUMN components_json TEXT NOT NULL DEFAULT '[]'`)}
    }
    await tx.execute('CREATE TABLE IF NOT EXISTS writing_style_library_studies(style_id TEXT PRIMARY KEY,data_json TEXT NOT NULL)')
    await tx.execute(`CREATE TABLE IF NOT EXISTS writing_style_library_source_parts(style_id TEXT NOT NULL,sequence_no INTEGER NOT NULL,
      start_offset INTEGER NOT NULL,end_offset INTEGER NOT NULL,text TEXT NOT NULL,PRIMARY KEY(style_id,sequence_no))`)
    await tx.execute(`CREATE TRIGGER IF NOT EXISTS writing_library_remove AFTER DELETE ON writing_style_library BEGIN
      DELETE FROM writing_style_library_studies WHERE style_id=OLD.id;
      DELETE FROM writing_style_library_source_parts WHERE style_id=OLD.id; END`)
    await tx.commit()
  } catch (error) { await tx.rollback(); throw new Error(error instanceof Error ? error.message : String(error)) }
}

export class WritingStyleStore {
  private readonly db: relationalStore.RdbStore
  private readonly library:boolean
  private readonly profiles:string
  private readonly profileKey:string
  private readonly studies:string
  private readonly parts:string
  private readonly ownerKey:string
  constructor(db: relationalStore.RdbStore,library:boolean=false) {
    this.db=db;this.library=library
    this.profiles=library?'writing_style_library':'conversation_writing_styles';this.profileKey=library?'id':'conversation_id'
    this.studies=library?'writing_style_library_studies':'writing_style_studies'
    this.parts=library?'writing_style_library_source_parts':'writing_style_source_parts';this.ownerKey=library?'style_id':'conversation_id'
  }

  private async checkOwner(tx: relationalStore.Transaction, id: string): Promise<void> {
    const rs = await tx.querySql(this.library?'SELECT id FROM writing_style_library WHERE id=?':'SELECT id FROM conversations WHERE id=? AND deleted_at=0', [id])
    try { if (!rs.goToFirstRow()) { throw new Error(this.library?'这份全局文风不存在或已删除':'会话不存在或已删除') } } finally { rs.close() }
  }

  async get(conversationId: string): Promise<WritingStyleProfile> {
    const tx = await this.db.createTransaction({ transactionType: relationalStore.TransactionType.IMMEDIATE })
    try {
      await this.checkOwner(tx, conversationId)
      const rs = await tx.querySql(`SELECT name,plan,sample,enabled,components_json FROM ${this.profiles} WHERE ${this.profileKey}=?`, [conversationId])
      let profile = new WritingStyleProfile()
      try { if (rs.goToFirstRow()) { profile = new WritingStyleProfile(rs.getString(0),rs.getString(1),rs.getString(2),rs.getLong(3) === 1);profile.components=JSON.parse(rs.getString(4)) as WritingStyleComponent[] } } finally { rs.close() }
      validateWritingStyle(profile)
      await tx.commit(); return profile
    } catch (error) { await tx.rollback(); throw new Error(error instanceof Error ? error.message : String(error)) }
  }

  async save(conversationId: string, profile: WritingStyleProfile): Promise<void> {
    validateWritingStyle(profile)
    // 先复制，避免await期间调用方修改对象而绕过校验。
    const values: relationalStore.ValueType[] = [conversationId,profile.enabled ? 1 : 0,profile.name,profile.plan,profile.sample,JSON.stringify(profile.components)]
    const tx = await this.db.createTransaction({ transactionType: relationalStore.TransactionType.IMMEDIATE })
    try {
      await this.checkOwner(tx, conversationId)
      if(this.library){await tx.execute('UPDATE writing_style_library SET enabled=?,name=?,plan=?,sample=?,components_json=?,updated_at=? WHERE id=?',
        [values[1],String(values[2]).trim()||'未命名文风',values[3],values[4],values[5],Date.now(),conversationId])}
      else{await tx.execute('INSERT OR REPLACE INTO conversation_writing_styles(conversation_id,enabled,name,plan,sample,components_json) VALUES(?,?,?,?,?,?)',values)}
      await tx.commit()
    } catch (error) { await tx.rollback(); throw new Error(error instanceof Error ? error.message : String(error)) }
  }

  async clear(conversationId:string):Promise<void>{
    const tx=await this.db.createTransaction({transactionType:relationalStore.TransactionType.IMMEDIATE})
    try{await this.checkOwner(tx,conversationId)
      if(this.library){await tx.execute("UPDATE writing_style_library SET enabled=0,plan='',sample='',components_json='[]',updated_at=? WHERE id=?",[Date.now(),conversationId])}
      else{await tx.execute('DELETE FROM conversation_writing_styles WHERE conversation_id=?',[conversationId])};await tx.commit()}
    catch(error){await tx.rollback();throw error as Error}
  }

  private async studyIn(tx:relationalStore.Transaction,id:string):Promise<WritingStyleStudy>{
    await this.checkOwner(tx,id)
    const rows=await tx.querySql(`SELECT data_json FROM ${this.studies} WHERE ${this.ownerKey}=?`,[id])
    try{
      if(!rows.goToFirstRow()){return new WritingStyleStudy()}
      const state=JSON.parse(rows.getString(0)) as WritingStyleStudy
      // Earlier releases recorded a sequential cursor; keep its meaning when migrating.
      if(state.mode===undefined){state.mode='sequential'}
      state.sourceFiles=state.sourceFiles??[]
      state.pendingAnalysis=state.pendingAnalysis??'';state.pendingAnalysisRanges=state.pendingAnalysisRanges??[]
      state.overviewCharacters=state.overviewCharacters??24000;state.overviewPass=state.overviewPass??0;state.overviewRanges=state.overviewRanges??[];state.pendingOverviewRanges=state.pendingOverviewRanges??[];return state
    }finally{rows.close()}
  }
  async study(id:string):Promise<WritingStyleStudy>{
    const tx=await this.db.createTransaction({transactionType:relationalStore.TransactionType.IMMEDIATE})
    try{const state=await this.studyIn(tx,id);await tx.commit();return state}catch(error){await tx.rollback();throw error as Error}
  }
  async saveStudyOptions(id:string,options:WritingStyleStudy):Promise<WritingStyleStudy>{
    validateWritingStyleStudy(options)
    const profileId=options.profileId,tokens=options.outputTokens,characters=options.chunkCharacters,requests=options.maxRequests,mode=options.mode,overview=options.overviewCharacters
    const tx=await this.db.createTransaction({transactionType:relationalStore.TransactionType.IMMEDIATE})
    try{
      const state=await this.studyIn(tx,id);state.profileId=profileId;state.outputTokens=tokens;state.chunkCharacters=characters;state.maxRequests=requests
      state.mode=mode;state.overviewCharacters=overview
      await this.writeStudy(tx,id,state);await tx.commit();return state
    }catch(error){await tx.rollback();throw error as Error}
  }
  private async writeStudy(tx:relationalStore.Transaction,id:string,state:WritingStyleStudy):Promise<void>{
    await tx.execute(`INSERT OR REPLACE INTO ${this.studies}(${this.ownerKey},data_json) VALUES(?,?)`,[id,JSON.stringify(state)])
  }
  async importStudySource(id:string,name:string,reader:WritingStyleTextReader,onRead?:(characters:number)=>void):Promise<WritingStyleStudy>{
    let readerClosed=false
    const tx=await this.db.createTransaction({transactionType:relationalStore.TransactionType.IMMEDIATE})
    try{
      const previous=await this.studyIn(tx,id),state=new WritingStyleStudy()
      state.profileId=previous.profileId;state.outputTokens=previous.outputTokens;state.chunkCharacters=previous.chunkCharacters;state.maxRequests=previous.maxRequests
      state.mode=previous.mode;state.overviewCharacters=previous.overviewCharacters
      state.sourceId=util.generateRandomUUID();state.sourceName=name.trim()||'参考文章'
      await tx.execute(`DELETE FROM ${this.parts} WHERE ${this.ownerKey}=?`,[id])
      let text=await reader.next(),sequence=0
      while(text!==undefined){
        if(typeof text!=='string'){throw new Error('参考文章读取失败')}
        for(let start=0;start<text.length;){
          let end=Math.min(text.length,start+8192)
          if(end<text.length&&/[\uD800-\uDBFF]/.test(text.charAt(end-1))){end++}
          const piece=text.substring(start,end),from=state.totalCharacters;state.totalCharacters+=piece.length
          await tx.execute(`INSERT INTO ${this.parts}(${this.ownerKey},sequence_no,start_offset,end_offset,text) VALUES(?,?,?,?,?)`,
            [id,sequence++,from,state.totalCharacters,piece]);start=end
        }
        onRead?.(state.totalCharacters);text=await reader.next()
      }
      if(!state.totalCharacters){throw new Error('参考文章为空，请重新选择或粘贴')}
      state.sourceFiles=reader.sourceFiles?.map((file)=>new WritingStyleSourceFile(file.name,file.start,file.end))??[]
      readerClosed=true;await reader.close()
      await this.writeStudy(tx,id,state);await tx.commit();return state
    }catch(error){await tx.rollback();throw error as Error}finally{if(!readerClosed){await reader.close()}}
  }
  async studyPart(id:string,snapshot:WritingStyleStudy):Promise<WritingStylePart>{
    const tx=await this.db.createTransaction({transactionType:relationalStore.TransactionType.IMMEDIATE})
    try{
      const current=await this.studyIn(tx,id);this.sameStudy(current,snapshot)
      const part=new WritingStylePart();part.start=current.progress;part.end=part.start
      if(part.start<current.totalCharacters){
        const end=Math.min(current.totalCharacters,part.start+current.chunkCharacters)
        const rows=await tx.querySql(`SELECT start_offset,end_offset,text FROM ${this.parts}
          WHERE ${this.ownerKey}=? AND end_offset>? AND start_offset<? ORDER BY sequence_no`,[id,part.start,Math.min(current.totalCharacters,end+1)])
        const pieces:string[]=[];let expected=part.start
        try{if(rows.goToFirstRow()){do{
          const from=rows.getLong(0),to=rows.getLong(1)
          if(from>expected){throw new Error('参考文章缺少一段，请重新导入；已有方案仍保留')}
          const text=rows.getString(2),slice=text.substring(Math.max(expected,from)-from,Math.min(to,end+1)-from)
          pieces.push(slice);expected+=slice.length
        }while(rows.goToNextRow())}}finally{rows.close()}
        const buffer=pieces.join('');let count=Math.min(current.chunkCharacters,buffer.length)
        if(count<buffer.length&&/[\uD800-\uDBFF]/.test(buffer.charAt(count-1))){count++}
        part.text=buffer.substring(0,count);part.end=part.start+part.text.length
        if(part.end<end){throw new Error('参考文章缺少一段，请重新导入；已有方案仍保留')}
      }
      await tx.commit();return part
    }catch(error){await tx.rollback();throw error as Error}
  }
  private sameStudy(current:WritingStyleStudy,snapshot:WritingStyleStudy):void{
    if(current.sourceId!==snapshot.sourceId||current.progress!==snapshot.progress||current.report!==snapshot.report||current.pendingAnalysis!==snapshot.pendingAnalysis||current.mode!==snapshot.mode||
      current.overviewPass!==snapshot.overviewPass||current.overviewCharacters!==snapshot.overviewCharacters){throw new Error('参考文章或分析进度已变化，请刷新后继续')}
  }
  async studyRange(id:string,snapshot:WritingStyleStudy,range:WritingStyleRange):Promise<WritingStylePart>{
    const tx=await this.db.createTransaction({transactionType:relationalStore.TransactionType.IMMEDIATE})
    try{
      const current=await this.studyIn(tx,id);this.sameStudy(current,snapshot)
      if(!Number.isSafeInteger(range.start)||!Number.isSafeInteger(range.end)||range.start<0||range.end<=range.start||range.end>current.totalCharacters){throw new Error('参考取样范围无效，请刷新后重试')}
      const begin=Math.max(0,range.start-1),limit=Math.min(current.totalCharacters,range.end+1)
      const rows=await tx.querySql(`SELECT start_offset,end_offset,text FROM ${this.parts} WHERE ${this.ownerKey}=? AND end_offset>? AND start_offset<? ORDER BY sequence_no`,[id,begin,limit])
      let expected=begin;const pieces:string[]=[]
      try{if(rows.goToFirstRow()){do{
        const from=rows.getLong(0),to=rows.getLong(1);if(from>expected){throw new Error('参考文章缺少一段，请重新导入；已有方案仍保留')}
        const piece=rows.getString(2).substring(Math.max(expected,from)-from,Math.min(to,limit)-from);pieces.push(piece);expected+=piece.length
      }while(rows.goToNextRow())}}finally{rows.close()}
      if(expected!==limit){throw new Error('参考文章缺少一段，请重新导入；已有方案仍保留')}
      const text=pieces.join('');let left=range.start-begin,right=range.end-begin
      if(left>0&&/[\uDC00-\uDFFF]/.test(text.charAt(left))&&/[\uD800-\uDBFF]/.test(text.charAt(left-1))){left--}
      if(right<text.length&&/[\uD800-\uDBFF]/.test(text.charAt(right-1))&&/[\uDC00-\uDFFF]/.test(text.charAt(right))){right++}
      const part=new WritingStylePart();part.start=begin+left;part.end=begin+right;part.text=text.substring(left,right)
      await tx.commit();return part
    }catch(error){await tx.rollback();throw error as Error}
  }
  async overviewResult(id:string,snapshot:WritingStyleStudy,parts:WritingStylePart[],raw:string,complete:boolean,warning:string=''):Promise<WritingStyleStudy>{
    const tx=await this.db.createTransaction({transactionType:relationalStore.TransactionType.IMMEDIATE})
    try{
      const current=await this.studyIn(tx,id);this.sameStudy(current,snapshot)
      if(current.mode!=='overview'||!parts.length||parts.some((p)=>p.start<0||p.end<=p.start||p.end>current.totalCharacters||p.text.length!==p.end-p.start)){throw new Error('全书取样范围已变化，请刷新后重试')}
      current.rawResponse=raw;current.warning=warning
      const delivered=parts.map((p)=>new WritingStyleRange(p.start,p.end))
      if(complete){
        if(current.report.trim()){current.pendingAnalysis=raw;current.pendingAnalysisRanges=delivered}else{current.report=raw}
        current.overviewPass++;current.overviewRanges=mergeWritingStyleRanges([...current.overviewRanges,...delivered]);current.pendingOverviewRanges=[]
      }
      else{current.pendingOverviewRanges=delivered}
      await this.writeStudy(tx,id,current);await tx.commit();return current
    }catch(error){await tx.rollback();throw error as Error}
  }
  async studyResult(id:string,snapshot:WritingStyleStudy,part:WritingStylePart,report:string,raw:string,complete:boolean,warning:string=''):Promise<WritingStyleStudy>{
    const tx=await this.db.createTransaction({transactionType:relationalStore.TransactionType.IMMEDIATE})
    try{
      const current=await this.studyIn(tx,id);this.sameStudy(current,snapshot)
      if(part.start!==current.progress||part.end<=part.start||part.end>current.totalCharacters){throw new Error('分析范围已变化，请刷新后继续')}
      current.rawResponse=raw;current.warning=warning
      if(complete){current.progress=part.end
        if(current.report.trim()){current.pendingAnalysis=report;current.pendingAnalysisRanges=[new WritingStyleRange(part.start,part.end)]}else{current.report=report}
      }
      await this.writeStudy(tx,id,current);await tx.commit();return current
    }catch(error){await tx.rollback();throw error as Error}
  }
  async synthesisResult(id:string,snapshot:WritingStyleStudy,raw:string,complete:boolean,warning:string=''):Promise<WritingStyleStudy>{
    const tx=await this.db.createTransaction({transactionType:relationalStore.TransactionType.IMMEDIATE})
    try{
      const current=await this.studyIn(tx,id);this.sameStudy(current,snapshot)
      if(!current.pendingAnalysis.trim()){throw new Error('没有待归纳的分析，请刷新后继续')}
      current.rawResponse=raw;current.warning=warning
      if(complete){current.report=raw;current.pendingAnalysis='';current.pendingAnalysisRanges=[]}
      await this.writeStudy(tx,id,current);await tx.commit();return current
    }catch(error){await tx.rollback();throw error as Error}
  }
  async applyStudy(id:string,sourceId:string,report:string):Promise<void>{
    const tx=await this.db.createTransaction({transactionType:relationalStore.TransactionType.IMMEDIATE})
    try{
      const current=await this.studyIn(tx,id)
      if(current.sourceId!==sourceId||!report.trim()){throw new Error('请先完成至少一段分析，或填写可用方案')}
      current.report=report
      // Explicit adoption also accepts the saved, incomplete analysis after editing.
      // Remember its actual input so the next supplement does not buy it again.
      if(current.mode==='overview'&&current.pendingOverviewRanges.length){
        current.overviewRanges=mergeWritingStyleRanges([...current.overviewRanges,...current.pendingOverviewRanges]);current.overviewPass++;current.pendingOverviewRanges=[];current.warning=''
      }
      await this.writeStudy(tx,id,current)
      if(this.library){await tx.execute("UPDATE writing_style_library SET plan=?,sample='',components_json='[]',updated_at=? WHERE id=?",[report,Date.now(),id])}
      else{await tx.execute('INSERT OR REPLACE INTO conversation_writing_styles(conversation_id,enabled,name,plan,sample) VALUES(?,1,?,?,?)',
        [id,current.sourceName||'AI提炼方案',report,''])}
      await tx.commit()
    }catch(error){await tx.rollback();throw error as Error}
  }
  async listLibrary():Promise<WritingStyleLibraryItem[]>{
    const rows=await this.db.querySql('SELECT id,name,plan,sample,updated_at,components_json FROM writing_style_library ORDER BY updated_at DESC,id')
    const out:WritingStyleLibraryItem[]=[]
    try{if(rows.goToFirstRow()){do{const item=new WritingStyleLibraryItem();item.id=rows.getString(0);item.name=rows.getString(1)
      const profile=new WritingStyleProfile(item.name,rows.getString(2),rows.getString(3));profile.components=JSON.parse(rows.getString(5)) as WritingStyleComponent[];validateWritingStyle(profile)
      item.characters=writingStyleCharacters(profile);item.ready=item.characters>0;item.updatedAt=rows.getLong(4);out.push(item)}while(rows.goToNextRow())}}finally{rows.close()};return out
  }
  async createLibrary(profile:WritingStyleProfile=new WritingStyleProfile('未命名文风')):Promise<string>{
    validateWritingStyle(profile);const id='style-'+util.generateRandomUUID(),now=Date.now()
    await this.db.executeSql('INSERT INTO writing_style_library(id,enabled,name,plan,sample,created_at,updated_at,components_json) VALUES(?,0,?,?,?,?,?,?)',
      [id,profile.name.trim()||'未命名文风',profile.plan,profile.sample,now,now,JSON.stringify(profile.components)]);return id
  }
  async deleteLibrary(id:string):Promise<void>{await this.db.executeSql('DELETE FROM writing_style_library WHERE id=?',[id])}
  async promoteToLibrary(conversationId:string,profile:WritingStyleProfile):Promise<string>{
    if(this.library){throw new Error('请从会话文风保存到全局库')};validateWritingStyle(profile)
    const tx=await this.db.createTransaction({transactionType:relationalStore.TransactionType.IMMEDIATE})
    try{
      await this.checkOwner(tx,conversationId);const id='style-'+util.generateRandomUUID(),now=Date.now()
      await tx.execute('INSERT INTO writing_style_library(id,enabled,name,plan,sample,created_at,updated_at,components_json) VALUES(?,0,?,?,?,?,?,?)',
        [id,profile.name.trim()||'我的文风',profile.plan,profile.sample,now,now,JSON.stringify(profile.components)])
      await tx.execute('INSERT INTO writing_style_library_studies(style_id,data_json) SELECT ?,data_json FROM writing_style_studies WHERE conversation_id=?',[id,conversationId])
      await tx.execute(`INSERT INTO writing_style_library_source_parts(style_id,sequence_no,start_offset,end_offset,text)
        SELECT ?,sequence_no,start_offset,end_offset,text FROM writing_style_source_parts WHERE conversation_id=?`,[id,conversationId])
      await tx.commit();return id
    }catch(error){await tx.rollback();throw error as Error}
  }
}
