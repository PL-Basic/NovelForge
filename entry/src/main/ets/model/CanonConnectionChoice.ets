import { AiConnectionDocument,AiConnectionProfile } from '../service/AiConnectionProfiles'

/** A saved organizer choice wins; otherwise prefer an existing DeepSeek account without changing prose. */
export function canonConnectionChoice(doc:AiConnectionDocument,selected:string=''):AiConnectionProfile|undefined {
  if(selected){return doc.profiles.find((profile)=>profile.id===selected)}
  return doc.profiles.find((profile)=>profile.provider==='deepseek'&&/^deepseek/i.test(profile.model))??
    doc.profiles.find((profile)=>/^deepseek/i.test(profile.model))??doc.profiles.find((profile)=>profile.id===doc.activeId)
}
