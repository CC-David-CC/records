BEGIN;

-- A generated project's facts can be written before its Files revision. The
-- foreign key still requires the accepted revision in the same transaction.
ALTER TABLE webos_records.snapshot ALTER CONSTRAINT snapshot_owner_subject_item_ordinal_fkey
    DEFERRABLE INITIALLY DEFERRED;

-- Strict traversal keeps array-valued metadata from being unwrapped before
-- the type check. Repeated facts belong in their existing child relations.
CREATE OR REPLACE FUNCTION webos_records.flat_object(value jsonb) RETURNS boolean
LANGUAGE sql IMMUTABLE STRICT SET search_path=pg_catalog AS $$
    SELECT CASE WHEN jsonb_typeof(value)='object' THEN
        NOT jsonb_path_exists(value,'strict $.* ? (@.type() == "array" || @.type() == "object")')
        ELSE false END
$$;
DO $$
DECLARE invalid boolean;
BEGIN
    SELECT EXISTS(SELECT FROM (
        SELECT attributes AS bag FROM webos_records.base UNION ALL SELECT attributes FROM webos_records.data_table
        UNION ALL SELECT attributes FROM webos_records.field UNION ALL SELECT options FROM webos_records.field
        UNION ALL SELECT attributes FROM webos_records.choice UNION ALL SELECT settings FROM webos_records.saved_view
        UNION ALL SELECT attributes FROM webos_records.data_row UNION ALL SELECT attributes FROM webos_records.comment
        UNION ALL SELECT attributes FROM webos_records.edit_history UNION ALL SELECT attributes FROM webos_records.attachment
        UNION ALL SELECT attributes FROM webos_records.view_section UNION ALL SELECT attributes FROM webos_records.view_field_list
        UNION ALL SELECT attributes FROM webos_records.color_rule UNION ALL SELECT attributes FROM webos_records.filter_node
        UNION ALL SELECT operand_object FROM webos_records.filter_node
    ) fields WHERE NOT webos_records.flat_object(bag)) INTO invalid;
    IF invalid THEN RAISE EXCEPTION 'Expected only scalar attributes on prior Records entities' USING ERRCODE='22023'; END IF;
END;
$$;

CREATE FUNCTION webos_records.load_attachment_files(owner_id text,file_id uuid,edition bigint,doc jsonb)
RETURNS bigint LANGUAGE plpgsql SET search_path=pg_catalog AS $$
DECLARE
    manifest jsonb; base text; s bigint; entry record; pieces text[];
    payload bytea; content_id text; invalid_reference boolean;
BEGIN
    SELECT snapshot INTO s FROM webos_records.snapshot
    WHERE (owner_subject,item,ordinal)=(owner_id,file_id,edition);
    IF FOUND THEN RETURN s; END IF;
    base:=doc#>>'{doc,id}';
    manifest:=doc->'attachments';
    IF doc->'format' IS DISTINCT FROM '"records-base"' OR doc->'version' IS DISTINCT FROM '1'
        OR doc#>'{doc,v}' IS DISTINCT FROM '1' OR jsonb_typeof(doc#>'{doc,tables}') IS DISTINCT FROM 'array'
        OR jsonb_typeof(doc->'records') IS DISTINCT FROM 'object'
        OR jsonb_typeof(manifest) IS DISTINCT FROM 'object' THEN
        RAISE EXCEPTION 'Expected a native Records project' USING ERRCODE='22023';
    END IF;
    INSERT INTO webos_records.snapshot(owner_subject,item,ordinal,base_id)
    VALUES(owner_id,file_id,edition,base) ON CONFLICT (owner_subject,item,ordinal) DO NOTHING
    RETURNING snapshot INTO s;
    IF NOT FOUND THEN
        SELECT snapshot INTO STRICT s FROM webos_records.snapshot
        WHERE (owner_subject,item,ordinal)=(owner_id,file_id,edition);
        RETURN s;
    END IF;
    FOR entry IN SELECT key,value FROM jsonb_each(manifest) LOOP
        pieces:=string_to_array(entry.key,'/');
        IF cardinality(pieces)<>5 OR pieces[1]<>'bases' OR pieces[2]<>base OR pieces[3]<>'files'
            OR jsonb_typeof(entry.value->'type') IS DISTINCT FROM 'string'
            OR jsonb_typeof(entry.value->'base64') IS DISTINCT FROM 'string' THEN
            RAISE EXCEPTION 'Invalid Records attachment entry' USING ERRCODE='22023';
        END IF;
        payload:=decode(entry.value->>'base64','base64');
        content_id:=encode(sha256(payload),'hex');
        INSERT INTO webos_files.content(bytes) VALUES(payload) ON CONFLICT (digest) DO NOTHING;
        INSERT INTO webos_records.attachment_file VALUES(s,pieces[4],pieces[5],entry.value->>'type',content_id);
    END LOOP;

    WITH attachments AS MATERIALIZED (
        SELECT cell.att,cell.att->>'path' AS source_path,cell.att->>'thumb' AS preview_path
        FROM jsonb_array_elements(doc#>'{doc,tables}') t,
            jsonb_array_elements(t->'fields') f, jsonb_array_elements(doc->'records'->(t->>'id')) r,
            jsonb_array_elements(CASE WHEN f->>'type'='attachment'
                THEN coalesce(nullif(r->'c'->(f->>'id'),'null'),'[]') ELSE '[]' END) cell(att)
    ), referenced AS (
        SELECT source_path FROM attachments UNION SELECT preview_path FROM attachments
    ), files AS (
        SELECT a.attachment_id,a.filename,octet_length(c.bytes) AS size
        FROM webos_records.attachment_file a JOIN webos_files.content c USING(digest) WHERE a.snapshot=s
    )
    SELECT EXISTS (
        SELECT FROM attachments LEFT JOIN files ON files.attachment_id=att->>'id'
            AND files.filename=split_part(source_path,'/',5)
        WHERE jsonb_typeof(att->'id') IS DISTINCT FROM 'string'
            OR jsonb_typeof(att->'name') IS DISTINCT FROM 'string'
            OR jsonb_typeof(att->'type') IS DISTINCT FROM 'string'
            OR jsonb_typeof(att->'size') IS DISTINCT FROM 'number'
            OR source_path IS NULL OR NOT manifest ? source_path
            OR split_part(source_path,'/',4)<>att->>'id'
            OR manifest->source_path->'type' IS DISTINCT FROM att->'type'
            OR (att->>'size')::numeric IS DISTINCT FROM files.size
            OR (preview_path IS NOT NULL AND (preview_path=source_path OR NOT manifest ? preview_path
                OR split_part(preview_path,'/',4)<>att->>'id'))
    ) OR EXISTS (
        SELECT FROM jsonb_object_keys(manifest) p
        WHERE NOT EXISTS (SELECT FROM referenced WHERE source_path=p)
    ) INTO invalid_reference;
    IF invalid_reference OR webos_records.export_attachment_files(s) IS DISTINCT FROM manifest THEN
        RAISE EXCEPTION 'Records attachment manifest does not reconstruct' USING ERRCODE='22023';
    END IF;
    RETURN s;
END;
$$;

CREATE FUNCTION webos_records.load_native(owner_id text,file_id uuid,edition bigint,doc jsonb) RETURNS bigint
LANGUAGE plpgsql SET search_path=pg_catalog SET jit=off AS $$
DECLARE s bigint; tbl record; rows jsonb; bad boolean;
BEGIN
    s:=webos_records.load_attachment_files(owner_id,file_id,edition,doc);
    IF EXISTS(SELECT FROM webos_records.base WHERE snapshot=s) THEN RETURN s; END IF;
    IF jsonb_typeof(doc#>'{doc,name}') IS DISTINCT FROM 'string' OR jsonb_array_length(doc#>'{doc,tables}')=0 THEN
        RAISE EXCEPTION 'Expected named Records base and tables' USING ERRCODE='22023';
    END IF;
    INSERT INTO webos_records.base VALUES(s,(doc->'doc')-ARRAY['id','v','tables'])
        ON CONFLICT DO NOTHING;
    IF NOT FOUND THEN RETURN s; END IF;
    FOR tbl IN SELECT t,n FROM jsonb_array_elements(doc#>'{doc,tables}') WITH ORDINALITY v(t,n) LOOP
        IF jsonb_typeof(tbl.t->'name') IS DISTINCT FROM 'string' OR jsonb_typeof(tbl.t->'fields') IS DISTINCT FROM 'array'
            OR jsonb_typeof(tbl.t->'views') IS DISTINCT FROM 'array' OR jsonb_array_length(tbl.t->'views')=0 THEN
            RAISE EXCEPTION 'Expected named table with fields and views' USING ERRCODE='22023';
        END IF;
        INSERT INTO webos_records.data_table(snapshot,id,pos,primary_field,attributes)
        VALUES(s,tbl.t->>'id',tbl.n,tbl.t->>'primaryFieldId',tbl.t-ARRAY['id','primaryFieldId','fields','views']);
    END LOOP;

    INSERT INTO webos_records.field(tab,id,pos,kind,attributes,options,has_choices)
    SELECT w.tab,w.id,w.pos,w.f->>'type',w.f-ARRAY['id','type','options'],(w.f->'options')-
        CASE WHEN w.f->>'type'='link' THEN array_remove(ARRAY[
            CASE WHEN w.f#>>'{options,tableId}' IS NOT NULL THEN 'tableId' END,
            CASE WHEN w.f#>>'{options,inverseId}' IS NOT NULL THEN 'inverseId' END],NULL)
        WHEN w.f->>'type' IN ('singleSelect','multipleSelect') THEN ARRAY['choices'] ELSE '{}'::text[] END,
        w.f->>'type' IN ('singleSelect','multipleSelect') AND coalesce(w.f->'options' ? 'choices',false)
    FROM webos_records.wire_fields(s,doc) w;

    INSERT INTO webos_records.choice(tab,field,id,pos,attributes)
    SELECT w.tab,w.id,x.v->>'id',x.pos,x.v-'id' FROM webos_records.wire_fields(s,doc) w,
        jsonb_array_elements(w.f#>'{options,choices}') WITH ORDINALITY x(v,pos)
    WHERE w.f->>'type' IN ('singleSelect','multipleSelect');

    INSERT INTO webos_records.link_field(tab,field,target_tab,inverse_field)
    SELECT w.tab,w.id,target.tab,w.f#>>'{options,inverseId}' FROM webos_records.wire_fields(s,doc) w
        LEFT JOIN webos_records.data_table target ON target.snapshot=s AND target.id=w.f#>>'{options,tableId}'
        WHERE w.f->>'type'='link' AND (w.f#>>'{options,tableId}' IS NOT NULL OR w.f#>>'{options,inverseId}' IS NOT NULL);
    IF EXISTS(SELECT FROM webos_records.data_table t JOIN webos_records.link_field l USING(tab)
        WHERE t.snapshot=s AND l.inverse_field IS NOT NULL AND NOT EXISTS(SELECT FROM webos_records.link_field r
            WHERE (r.tab,r.field,r.target_tab,r.inverse_field)=(l.target_tab,l.inverse_field,l.tab,l.field))) THEN
        RAISE EXCEPTION 'Link fields must be reciprocal' USING ERRCODE='22023';
    END IF;
    FOR tbl IN SELECT t.tab,t.id,j.v FROM webos_records.data_table t JOIN jsonb_array_elements(doc#>'{doc,tables}') j(v)
        ON t.id=j.v->>'id' WHERE t.snapshot=s LOOP
        rows:=doc->'records'->tbl.id;
        IF jsonb_typeof(rows) IS DISTINCT FROM 'array' OR EXISTS(SELECT FROM jsonb_array_elements(rows) r
            WHERE jsonb_typeof(r->'c') IS DISTINCT FROM 'object' OR jsonb_typeof(r->'o') IS DISTINCT FROM 'number')
            OR EXISTS(SELECT FROM jsonb_array_elements(tbl.v->'fields') f WHERE jsonb_typeof(f->'name') IS DISTINCT FROM 'string')
            OR EXISTS(SELECT FROM jsonb_array_elements(tbl.v->'views') v WHERE jsonb_typeof(v->'name') IS DISTINCT FROM 'string')
            OR NOT EXISTS(SELECT FROM webos_records.field f WHERE (f.tab,f.id)=(tbl.tab,tbl.v->>'primaryFieldId')) THEN
            RAISE EXCEPTION 'Invalid Records rows, primary field or view' USING ERRCODE='22023';
        END IF;
        PERFORM webos_records.import_view(tbl.tab,v,n::integer)
            FROM jsonb_array_elements(tbl.v->'views') WITH ORDINALITY x(v,n);
        INSERT INTO webos_records.data_row(tab,id,pos,manual_order,attributes,has_comments,has_history)
            SELECT tbl.tab,r->>'id',n,(r->>'o')::numeric,r-ARRAY['id','c','o','cm','h'],r ? 'cm',r ? 'h'
            FROM jsonb_array_elements(rows) WITH ORDINALITY x(r,n);
        INSERT INTO webos_records.comment SELECT tbl.tab,r->>'id',v->>'id',n,v-'id'
            FROM jsonb_array_elements(rows) r,jsonb_array_elements(r->'cm') WITH ORDINALITY x(v,n);
        INSERT INTO webos_records.edit_history SELECT tbl.tab,r->>'id',n,v
            FROM jsonb_array_elements(rows) r,jsonb_array_elements(r->'h') WITH ORDINALITY x(v,n);
    END LOOP;

    INSERT INTO webos_records.cell(tab,row_id,field,scalar)
    SELECT w.tab,w.row_id,w.field,CASE WHEN f.kind IN ('link','attachment','singleSelect','multipleSelect') AND w.value<>'null'
        THEN NULL ELSE w.value END FROM webos_records.wire_cells(s,doc) w LEFT JOIN webos_records.field f ON (f.tab,f.id)=(w.tab,w.field);

    IF EXISTS(SELECT FROM webos_records.cell c JOIN webos_records.data_table t USING(tab)
        JOIN webos_records.field f ON (f.tab,f.id)=(c.tab,c.field) WHERE t.snapshot=s AND c.scalar<>'null' AND
        CASE WHEN f.kind IN ('number','currency','percent','duration','rating','autonumber') THEN jsonb_typeof(c.scalar)<>'number'
             WHEN f.kind='checkbox' THEN jsonb_typeof(c.scalar)<>'boolean'
             WHEN f.kind IN ('text','longText','phone','email','url','barcode','date') THEN jsonb_typeof(c.scalar)<>'string'
             ELSE false END) THEN
        RAISE EXCEPTION 'Records field value has the wrong type' USING ERRCODE='22023';
    END IF;

    INSERT INTO webos_records.selected_choice SELECT w.tab,w.row_id,w.field,x.id,x.pos
    FROM webos_records.wire_cells(s,doc) w JOIN webos_records.field f ON (f.tab,f.id)=(w.tab,w.field),
        jsonb_array_elements_text(CASE WHEN f.kind='singleSelect' AND w.value<>'null' THEN jsonb_build_array(w.value)
            WHEN f.kind='multipleSelect' AND w.value<>'null' THEN w.value ELSE '[]' END) WITH ORDINALITY x(id,pos);

    WITH entries AS MATERIALIZED (
        SELECT c.cell,x.pos,s AS snapshot,x.a->>'id' AS attachment_id,split_part(x.a->>'path','/',5) AS filename,
            split_part(x.a->>'thumb','/',5) AS preview,(x.a-ARRAY['id','path','size','type'])-
                CASE WHEN x.a->>'thumb' IS NOT NULL THEN ARRAY['thumb'] ELSE '{}'::text[] END AS attributes
        FROM webos_records.wire_cells(s,doc) w JOIN webos_records.cell c USING(tab,row_id,field)
        JOIN webos_records.field f ON (f.tab,f.id)=(w.tab,w.field),
        jsonb_array_elements(CASE WHEN f.kind='attachment' AND w.value<>'null' THEN w.value ELSE '[]' END) WITH ORDINALITY x(a,pos)
    ), descriptors AS (
        INSERT INTO webos_records.attachment(snapshot,attachment_id,filename,preview,attributes)
        SELECT DISTINCT snapshot,attachment_id,filename,preview,attributes FROM entries RETURNING *
    ) INSERT INTO webos_records.attached
        SELECT e.cell,e.pos,a.descriptor FROM entries e JOIN descriptors a USING(snapshot,attachment_id,filename,attributes)
        WHERE e.preview IS NOT DISTINCT FROM a.preview;

    WITH edges AS MATERIALIZED (
        SELECT c.cell,c.row_id,c.tab,c.field,x.id AS target_id,x.pos,l.target_tab,l.inverse_field
        FROM webos_records.wire_cells(s,doc) w JOIN webos_records.cell c USING(tab,row_id,field)
        JOIN webos_records.field f ON (f.tab,f.id)=(w.tab,w.field)
        LEFT JOIN webos_records.link_field l ON (l.tab,l.field)=(w.tab,w.field),
        jsonb_array_elements_text(CASE WHEN f.kind='link' AND w.value<>'null' THEN w.value ELSE '[]' END) WITH ORDINALITY x(id,pos)
    ), singles AS (
        INSERT INTO webos_records.one_way_link SELECT e.cell,r.row_key,e.pos FROM edges e LEFT JOIN webos_records.data_row r
            ON (r.tab,r.id)=(e.target_tab,e.target_id) WHERE e.inverse_field IS NULL
    ) INSERT INTO webos_records.reciprocal_link
        SELECT e.cell,rev.cell,e.pos,rev.pos FROM edges e JOIN edges rev
            ON (rev.tab,rev.field,rev.row_id,rev.target_id)=(e.target_tab,e.inverse_field,e.target_id,e.row_id)
            WHERE e.cell<=rev.cell;

    SELECT EXISTS(SELECT FROM webos_records.wire_cells(s,doc) w JOIN webos_records.field f ON (f.tab,f.id)=(w.tab,w.field)
        WHERE f.kind='link' AND f.options->'single'='true' AND
        CASE WHEN jsonb_typeof(w.value)='array' THEN jsonb_array_length(w.value)>1 ELSE false END) INTO bad;
    IF bad OR webos_records.export_native(s) IS DISTINCT FROM doc THEN
        RAISE EXCEPTION 'Records facts do not reconstruct the submitted native project' USING ERRCODE='22023';
    END IF;
    RETURN s;
END;
$$;

-- Legacy Files hooks keep the existing byte and accepted-revision contract.
CREATE OR REPLACE FUNCTION webos_records.import_attachment_files(owner_id text,file_id uuid,edition bigint) RETURNS bigint
LANGUAGE plpgsql SET search_path=pg_catalog AS $$
DECLARE s bigint;
BEGIN
    SELECT snapshot INTO s FROM webos_records.snapshot WHERE (owner_subject,item,ordinal)=(owner_id,file_id,edition);
    IF FOUND THEN RETURN s; END IF;
    RETURN webos_records.load_attachment_files(owner_id,file_id,edition,
        convert_from(webos_files.revision_bytes(owner_id,file_id,edition),'UTF8')::jsonb);
END;
$$;

CREATE OR REPLACE FUNCTION webos_records.import_native(owner_id text,file_id uuid,edition bigint) RETURNS bigint
LANGUAGE plpgsql SET search_path=pg_catalog SET jit=off AS $$
DECLARE s bigint; raw text;
BEGIN
    SELECT b.snapshot INTO s FROM webos_records.snapshot k JOIN webos_records.base b USING(snapshot)
        WHERE (k.owner_subject,k.item,k.ordinal)=(owner_id,file_id,edition);
    IF FOUND THEN RETURN s; END IF;
    raw:=convert_from(webos_files.revision_bytes(owner_id,file_id,edition),'UTF8');
    IF NOT (raw IS JSON OBJECT WITH UNIQUE KEYS) THEN RAISE EXCEPTION 'Ambiguous Records JSON' USING ERRCODE='22023'; END IF;
    RETURN webos_records.load_native(owner_id,file_id,edition,raw::jsonb);
END;
$$;

-- Files admits the owner for personal saves and the team layer admits the
-- authorized worker for a manager's accepted submission.
CREATE FUNCTION webos_records.write_edition(owner_id text,file_id uuid,edition bigint,doc jsonb) RETURNS void
LANGUAGE plpgsql SET search_path=pg_catalog SET jit=off AS $$
BEGIN
    PERFORM webos_records.load_native(owner_id,file_id,edition,doc);
EXCEPTION WHEN data_exception OR integrity_constraint_violation THEN
    RAISE EXCEPTION 'Invalid Records project' USING ERRCODE='22023';
END;
$$;

CREATE FUNCTION webos_records.read_edition(owner_id text,file_id uuid,edition bigint) RETURNS jsonb
LANGUAGE sql STABLE SET search_path=pg_catalog SET jit=off AS $$
    SELECT webos_records.export_native(b.snapshot) FROM webos_records.snapshot s JOIN webos_records.base b USING(snapshot)
    WHERE (s.owner_subject,s.item,s.ordinal)=(owner_id,file_id,edition)
$$;

CREATE OR REPLACE FUNCTION webos_records.capture_revision() RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $$
BEGIN
    IF NEW.codec='records/1-json-1' THEN RETURN NEW; END IF;
    IF EXISTS (SELECT FROM webos_files.location WHERE subject=NEW.subject AND id=NEW.id AND lower(name) LIKE '%.records')
        OR EXISTS (SELECT FROM webos_records.snapshot k JOIN webos_records.base USING(snapshot) WHERE k.owner_subject=NEW.subject AND k.item=NEW.id)
    THEN
        IF NEW.codec IS NOT NULL THEN RAISE EXCEPTION 'File belongs to another app' USING ERRCODE='22023'; END IF;
        IF NEW.actor=NEW.subject THEN
            PERFORM webos_records.admit_personal(NEW.subject);
        ELSIF webos_teams.submitted_revision('records',NEW.subject,NEW.id,NEW.ordinal,NEW.actor,NEW.digest) IS DISTINCT FROM true THEN
            RAISE EXCEPTION 'An accepted Records contribution is required' USING ERRCODE='42501';
        END IF;
        PERFORM webos_records.accept_personal(NEW.subject,NEW.id,NEW.ordinal);
    END IF;
    RETURN NEW;
END;
$$;

INSERT INTO webos_files.project_codec(codec,app,function_schema,writer,reader)
    VALUES('records/1-json-1','records','webos_records','write_edition','read_edition');
INSERT INTO webos_files.project_extension VALUES('.records','records/1-json-1');
REVOKE ALL ON FUNCTION webos_records.load_attachment_files(text,uuid,bigint,jsonb),
    webos_records.load_native(text,uuid,bigint,jsonb),webos_records.write_edition(text,uuid,bigint,jsonb),
    webos_records.read_edition(text,uuid,bigint) FROM PUBLIC;
COMMIT;
