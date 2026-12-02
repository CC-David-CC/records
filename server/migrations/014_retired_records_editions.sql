BEGIN;

-- Earlier named Records projects had normalized facts but no app tag on
-- their opaque Files revisions. The tag follows the existing Files item.
INSERT INTO webos_files.preview_item(subject,id,app)
SELECT DISTINCT s.owner_subject,s.item,'records'
FROM webos_records.snapshot s
JOIN webos_files.versioned_item v ON (v.subject,v.id)=(s.owner_subject,s.item)
JOIN webos_files.revision r ON (r.subject,r.id,r.ordinal)=(s.owner_subject,s.item,s.ordinal)
WHERE r.codec IS NULL
ON CONFLICT DO NOTHING;

CREATE OR REPLACE FUNCTION webos_records.accept_personal(who text,item_id uuid,edition bigint) RETURNS void
LANGUAGE plpgsql SET search_path=pg_catalog AS $$
BEGIN
    PERFORM webos_records.import_native(who,item_id,edition);
    INSERT INTO webos_files.versioned_item VALUES(who,item_id) ON CONFLICT DO NOTHING;
    INSERT INTO webos_files.preview_item VALUES(who,item_id,'records') ON CONFLICT DO NOTHING;
EXCEPTION WHEN data_exception OR integrity_constraint_violation THEN
    RAISE EXCEPTION 'Invalid Records project' USING ERRCODE='22023';
END;
$$;

CREATE FUNCTION webos_records.purge_editions(editions bigint[]) RETURNS text[]
LANGUAGE plpgsql SET search_path=pg_catalog AS $$
DECLARE tabs bigint[]; trees bigint[]; digests text[];
BEGIN
    SELECT array_agg(tab) INTO tabs FROM webos_records.data_table WHERE snapshot=ANY(editions);
    SELECT array_agg(tree) INTO trees FROM webos_records.filter_tree WHERE tab=ANY(tabs);
    SELECT array_agg(DISTINCT digest) INTO digests FROM webos_records.attachment_file WHERE snapshot=ANY(editions);

    DELETE FROM webos_records.filter_operand WHERE tree=ANY(trees);
    DELETE FROM webos_records.filter_node WHERE tree=ANY(trees);
    DELETE FROM webos_records.filter_tree WHERE tree=ANY(trees);
    DELETE FROM webos_records.color_rule WHERE tab=ANY(tabs);
    DELETE FROM webos_records.collapsed_group WHERE tab=ANY(tabs);
    DELETE FROM webos_records.view_field_setting WHERE tab=ANY(tabs);
    DELETE FROM webos_records.view_field_list WHERE tab=ANY(tabs);
    DELETE FROM webos_records.view_section WHERE tab=ANY(tabs);
    DELETE FROM webos_records.saved_view WHERE tab=ANY(tabs);

    DELETE FROM webos_records.reciprocal_link l USING webos_records.cell a,webos_records.cell b
    WHERE (a.cell,b.cell)=(l.first_cell,l.second_cell) AND a.tab=ANY(tabs) AND b.tab=ANY(tabs);
    DELETE FROM webos_records.one_way_link l USING webos_records.cell c,webos_records.data_row r
    WHERE (c.cell,r.row_key)=(l.cell,l.target_row) AND c.tab=ANY(tabs) AND r.tab=ANY(tabs);
    DELETE FROM webos_records.attached a USING webos_records.cell c,webos_records.attachment d
    WHERE (c.cell,d.descriptor)=(a.cell,a.descriptor) AND c.tab=ANY(tabs) AND d.snapshot=ANY(editions);
    DELETE FROM webos_records.selected_choice WHERE tab=ANY(tabs);
    DELETE FROM webos_records.cell WHERE tab=ANY(tabs);
    DELETE FROM webos_records.comment WHERE tab=ANY(tabs);
    DELETE FROM webos_records.edit_history WHERE tab=ANY(tabs);
    DELETE FROM webos_records.data_row WHERE tab=ANY(tabs);
    DELETE FROM webos_records.link_field WHERE tab=ANY(tabs) AND target_tab=ANY(tabs);
    DELETE FROM webos_records.choice WHERE tab=ANY(tabs);
    DELETE FROM webos_records.field WHERE tab=ANY(tabs);
    DELETE FROM webos_records.data_table WHERE tab=ANY(tabs);
    DELETE FROM webos_records.base WHERE snapshot=ANY(editions);
    DELETE FROM webos_records.attachment WHERE snapshot=ANY(editions);
    DELETE FROM webos_records.attachment_file WHERE snapshot=ANY(editions);
    DELETE FROM webos_records.snapshot WHERE snapshot=ANY(editions);
    RETURN digests;
END;
$$;

CREATE FUNCTION webos_records.purge_private_project(who text,file_id uuid) RETURNS text[]
LANGUAGE sql SET search_path=pg_catalog AS $$
    SELECT webos_records.purge_editions(array_agg(snapshot))
    FROM webos_records.snapshot WHERE (owner_subject,item)=(who,file_id);
$$;

-- Exchange origins, signed contributions and explicitly shared archives
-- supply protected ordinals through Files. A named item can also have older
-- opaque revisions from before it was imported into Records.
CREATE FUNCTION webos_records.purge_unreferenced_editions(who text,file_id uuid,protected bigint[])
RETURNS TABLE(ordinals bigint[],attachments text[],pending boolean)
LANGUAGE plpgsql SET search_path=pg_catalog AS $$
DECLARE editions bigint[];
BEGIN
    SELECT array_agg(r.ordinal) FILTER (WHERE s.snapshot IS NOT NULL OR r.codec IS NULL),
           array_agg(s.snapshot) FILTER (WHERE s.snapshot IS NOT NULL),
           coalesce(bool_or(r.codec IS NOT NULL AND s.snapshot IS NULL),false)
    INTO ordinals,editions,pending
    FROM webos_files.revision r
    LEFT JOIN webos_records.snapshot s ON (s.owner_subject,s.item,s.ordinal)=(r.subject,r.id,r.ordinal)
    WHERE (r.subject,r.id)=(who,file_id) AND NOT r.ordinal=ANY(protected);
    attachments:=webos_records.purge_editions(editions);
    RETURN NEXT;
END;
$$;

REVOKE ALL ON FUNCTION webos_records.purge_editions(bigint[]),webos_records.purge_private_project(text,uuid),
    webos_records.purge_unreferenced_editions(text,uuid,bigint[]) FROM PUBLIC;
INSERT INTO webos_files.private_project_cleanup(app,function_schema,function_name,edition_function,capture_full_project)
VALUES('records','webos_records','purge_private_project','purge_unreferenced_editions',false);

COMMIT;
