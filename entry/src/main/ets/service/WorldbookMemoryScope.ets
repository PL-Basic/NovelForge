/** Generated reference answers remain chat history, never gameplay evidence.
 * Bind purpose to the exact original reply version; an explicitly edited reply
 * is new evidence. Aliases are source constants, never user input.
 */
export function worldbookReferenceReplySql(alias:'m'|'t'|'nt'|'bt'|'origin'|'focus'):string{
  const id=alias==='m'?`${alias}.id`:`${alias}.message_id`
  const revision=alias==='m'?'1':`${alias}.revision`
  return `EXISTS(SELECT 1 FROM ordinary_context_runs ref_run JOIN narrative_message_versions ref_version
    ON ref_version.message_id=ref_run.reply_message_id AND ref_version.conversation_id=ref_run.conversation_id
    AND ref_version.is_current=1 AND ref_version.revision=1 AND ref_version.role='assistant'
    WHERE ref_run.conversation_id=${alias}.conversation_id AND ref_run.reply_message_id=${id}
    AND ref_version.revision=${revision} AND CASE WHEN json_valid(ref_run.turn_plan_json)
      THEN json_extract(ref_run.turn_plan_json,'$.version')='worldbook-select-v1'
        AND json_extract(ref_run.turn_plan_json,'$.task') IN('answer','hypothesis') ELSE 0 END)`
}

/** Reference questions, like their replies, are not facts that occurred in play.
 * Check the exact input revision even after it leaves the recent task window.
 */
export function worldbookReferenceInputSql():string{
  return `EXISTS(SELECT 1 FROM ordinary_context_runs input_run JOIN narrative_message_versions input_version
    ON input_version.message_id=input_run.input_message_id AND input_version.conversation_id=input_run.conversation_id
    AND input_version.is_current=1 AND input_version.revision=input_run.input_revision AND input_version.role='user'
    WHERE input_run.conversation_id=m.conversation_id AND input_run.input_message_id=m.id
    AND CASE WHEN json_valid(input_run.turn_plan_json) THEN json_extract(input_run.turn_plan_json,'$.version')='worldbook-select-v1'
      AND json_extract(input_run.turn_plan_json,'$.task') IN('answer','hypothesis') ELSE 0 END)`
}
