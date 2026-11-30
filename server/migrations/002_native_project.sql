BEGIN;

-- Attribute bags here contain only scalar optional attributes of ONE entity.
-- Repeating children have keyed relations and independent ordering.
CREATE FUNCTION webos_records.flat_object(value jsonb) RETURNS boolean
LANGUAGE sql IMMUTABLE STRICT SET search_path=pg_catalog AS $$
    SELECT jsonb_typeof(value)='object' AND NOT jsonb_path_exists(value,'$.* ? (@.type() == "array" || @.type() == "object")')
$$;
CREATE TABLE webos_records.base (
    snapshot bigint PRIMARY KEY REFERENCES webos_records.snapshot,
    attributes jsonb NOT NULL CHECK(webos_records.flat_object(attributes) AND jsonb_typeof(attributes->'name')='string')
);
CREATE TABLE webos_records.data_table (
    tab bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    snapshot bigint NOT NULL REFERENCES webos_records.base, id text COLLATE "C" NOT NULL CHECK(id ~ '^tbl[0-9A-Za-z]{14}$'),
    pos integer NOT NULL CHECK(pos>0), primary_field text NOT NULL, attributes jsonb NOT NULL CHECK(webos_records.flat_object(attributes)),
    UNIQUE(snapshot,id), UNIQUE(snapshot,pos)
);
CREATE TABLE webos_records.field (
    tab bigint REFERENCES webos_records.data_table, id text COLLATE "C" CHECK(id ~ '^fld[0-9A-Za-z]{14}$'),
    pos integer NOT NULL CHECK(pos>0), kind text NOT NULL CHECK(kind IN ('text','longText','attachment','checkbox','multipleSelect',
        'singleSelect','date','phone','email','url','number','currency','percent','duration','rating','barcode','link','lookup',
        'rollup','count','formula','autonumber','createdTime','lastModifiedTime','createdBy','lastModifiedBy','button')),
    attributes jsonb NOT NULL CHECK(webos_records.flat_object(attributes)), options jsonb CHECK(webos_records.flat_object(options)),
    has_choices boolean NOT NULL, PRIMARY KEY(tab,id), UNIQUE(tab,pos)
);
ALTER TABLE webos_records.data_table ADD FOREIGN KEY(tab,primary_field) REFERENCES webos_records.field(tab,id) DEFERRABLE INITIALLY DEFERRED;
CREATE TABLE webos_records.link_field (
    tab bigint, field text, target_tab bigint NOT NULL REFERENCES webos_records.data_table, inverse_field text,
    PRIMARY KEY(tab,field), FOREIGN KEY(tab,field) REFERENCES webos_records.field,
    FOREIGN KEY(target_tab,inverse_field) REFERENCES webos_records.field
);
CREATE TABLE webos_records.choice (
    tab bigint, field text, id text COLLATE "C" CHECK(id ~ '^sel[0-9A-Za-z]{14}$'), pos integer NOT NULL CHECK(pos>0),
    attributes jsonb NOT NULL CHECK(webos_records.flat_object(attributes)),
    PRIMARY KEY(tab,field,id), UNIQUE(tab,field,pos), FOREIGN KEY(tab,field) REFERENCES webos_records.field
);
CREATE TABLE webos_records.saved_view (
    tab bigint REFERENCES webos_records.data_table, id text COLLATE "C" CHECK(id ~ '^viw[0-9A-Za-z]{14}$'),
    pos integer NOT NULL CHECK(pos>0), kind text NOT NULL CHECK(kind IN ('grid','gallery','kanban','form','list','timeline','calendar')),
    settings jsonb NOT NULL, PRIMARY KEY(tab,id), UNIQUE(tab,pos)
);
CREATE TABLE webos_records.data_row (
    row_key bigint GENERATED ALWAYS AS IDENTITY UNIQUE, tab bigint REFERENCES webos_records.data_table, id text COLLATE "C" CHECK(id ~ '^rec[0-9A-Za-z]{14}$'),
    pos integer NOT NULL CHECK(pos>0), manual_order numeric NOT NULL, attributes jsonb NOT NULL CHECK(webos_records.flat_object(attributes)),
    has_comments boolean NOT NULL, has_history boolean NOT NULL,
    PRIMARY KEY(tab,id), UNIQUE(tab,pos)
);
CREATE TABLE webos_records.comment (
    tab bigint, row_id text, id text COLLATE "C" CHECK(id ~ '^cmt[0-9A-Za-z]{14}$'), pos integer NOT NULL CHECK(pos>0),
    attributes jsonb NOT NULL CHECK(webos_records.flat_object(attributes)),
    PRIMARY KEY(tab,row_id,id), UNIQUE(tab,row_id,pos), FOREIGN KEY(tab,row_id) REFERENCES webos_records.data_row
);
CREATE TABLE webos_records.edit_history (
    tab bigint, row_id text, pos integer CHECK(pos>0), attributes jsonb NOT NULL CHECK(webos_records.flat_object(attributes)),
    PRIMARY KEY(tab,row_id,pos), FOREIGN KEY(tab,row_id) REFERENCES webos_records.data_row
);
CREATE TABLE webos_records.cell (
    cell bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY, tab bigint NOT NULL, row_id text NOT NULL, field text NOT NULL,
    -- SQL NULL means a structured value, JSON null means explicit native null. Absence means no cell row at all.
    scalar jsonb CHECK(jsonb_typeof(scalar) NOT IN ('array','object')),
    UNIQUE(tab,row_id,field), FOREIGN KEY(tab,row_id) REFERENCES webos_records.data_row, FOREIGN KEY(tab,field) REFERENCES webos_records.field
);
CREATE TABLE webos_records.selected_choice (
    tab bigint, row_id text, field text, choice text, pos integer NOT NULL CHECK(pos>0),
    PRIMARY KEY(tab,row_id,field,choice), UNIQUE(tab,row_id,field,pos),
    FOREIGN KEY(tab,row_id,field) REFERENCES webos_records.cell(tab,row_id,field), FOREIGN KEY(tab,field,choice) REFERENCES webos_records.choice
);
CREATE TABLE webos_records.attachment (
    descriptor bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    snapshot bigint NOT NULL, attachment_id text NOT NULL, filename text NOT NULL, preview text, attributes jsonb NOT NULL CHECK(webos_records.flat_object(attributes)),
    UNIQUE NULLS NOT DISTINCT(snapshot,attachment_id,filename,preview,attributes),
    FOREIGN KEY(snapshot,attachment_id,filename) REFERENCES webos_records.attachment_file,
    FOREIGN KEY(snapshot,attachment_id,preview) REFERENCES webos_records.attachment_file
);
CREATE TABLE webos_records.attached (
    cell bigint REFERENCES webos_records.cell, pos integer CHECK(pos>0), descriptor bigint NOT NULL REFERENCES webos_records.attachment,
    PRIMARY KEY(cell,pos)
);
CREATE TABLE webos_records.one_way_link (
    cell bigint REFERENCES webos_records.cell, target_row bigint REFERENCES webos_records.data_row(row_key), pos integer NOT NULL CHECK(pos>0),
    PRIMARY KEY(cell,target_row), UNIQUE(cell,pos)
);
-- Each reciprocal relationship has one membership and two independently ordered ends.
CREATE TABLE webos_records.reciprocal_link (
    first_cell bigint REFERENCES webos_records.cell, second_cell bigint REFERENCES webos_records.cell,
    first_pos integer NOT NULL CHECK(first_pos>0), second_pos integer NOT NULL CHECK(second_pos>0),
    PRIMARY KEY(first_cell,second_cell), CHECK(first_cell<=second_cell),
    UNIQUE(first_cell,first_pos), UNIQUE(second_cell,second_pos)
);
CREATE INDEX reciprocal_second ON webos_records.reciprocal_link(second_cell);
CREATE VIEW webos_records.link_value AS
    SELECT l.cell,l.pos,r.id AS target_id FROM webos_records.one_way_link l JOIN webos_records.data_row r ON r.row_key=l.target_row
    UNION ALL SELECT l.first_cell,l.first_pos,c.row_id FROM webos_records.reciprocal_link l JOIN webos_records.cell c ON c.cell=l.second_cell
    UNION ALL SELECT l.second_cell,l.second_pos,c.row_id FROM webos_records.reciprocal_link l JOIN webos_records.cell c ON c.cell=l.first_cell
        WHERE l.first_cell<>l.second_cell;
CREATE FUNCTION webos_records.check_one_way() RETURNS trigger LANGUAGE plpgsql SET search_path=pg_catalog AS $$
BEGIN
    IF NOT EXISTS (SELECT FROM webos_records.cell c JOIN webos_records.link_field f USING(tab,field)
        JOIN webos_records.data_row r ON r.tab=f.target_tab AND r.row_key=NEW.target_row
        WHERE c.cell=NEW.cell AND f.inverse_field IS NULL AND c.scalar IS NULL) THEN
        RAISE EXCEPTION 'Link target outside its configured table' USING ERRCODE='23514';
    END IF;
    RETURN NEW;
END;
$$;
CREATE TRIGGER valid_one_way BEFORE INSERT OR UPDATE ON webos_records.one_way_link FOR EACH ROW EXECUTE FUNCTION webos_records.check_one_way();
CREATE FUNCTION webos_records.check_reciprocal() RETURNS trigger LANGUAGE plpgsql SET search_path=pg_catalog AS $$
BEGIN
    IF NOT EXISTS (SELECT FROM webos_records.cell a JOIN webos_records.link_field l USING(tab,field)
        JOIN webos_records.cell b ON (b.tab,b.field)=(l.target_tab,l.inverse_field)
        JOIN webos_records.link_field r ON (r.tab,r.field,r.target_tab,r.inverse_field)=(b.tab,b.field,a.tab,a.field)
        WHERE a.cell=NEW.first_cell AND b.cell=NEW.second_cell AND a.scalar IS NULL AND b.scalar IS NULL) THEN
        RAISE EXCEPTION 'Reciprocal cells do not belong to paired fields' USING ERRCODE='23514';
    END IF;
    RETURN NEW;
END;
$$;
CREATE TRIGGER valid_reciprocal BEFORE INSERT OR UPDATE ON webos_records.reciprocal_link FOR EACH ROW EXECUTE FUNCTION webos_records.check_reciprocal();

CREATE FUNCTION webos_records.export_cell(c webos_records.cell, kind text) RETURNS jsonb
LANGUAGE sql STABLE SET search_path=pg_catalog AS $$
    SELECT CASE WHEN c.scalar IS NOT NULL THEN c.scalar
        WHEN kind='link' THEN (SELECT coalesce(jsonb_agg(v.target_id ORDER BY v.pos),'[]') FROM webos_records.link_value v WHERE v.cell=c.cell)
        WHEN kind='singleSelect' THEN (SELECT to_jsonb(v.choice) FROM webos_records.selected_choice v
            WHERE (v.tab,v.row_id,v.field)=(c.tab,c.row_id,c.field))
        WHEN kind='multipleSelect' THEN (SELECT coalesce(jsonb_agg(v.choice ORDER BY v.pos),'[]') FROM webos_records.selected_choice v
            WHERE (v.tab,v.row_id,v.field)=(c.tab,c.row_id,c.field))
        WHEN kind='attachment' THEN (SELECT coalesce(jsonb_agg(a.attributes||jsonb_build_object('id',a.attachment_id,'path',p.path||a.filename,
            'size',octet_length(bytes.bytes),'type',file.media_type)||CASE WHEN a.preview IS NULL THEN '{}'::jsonb
            ELSE jsonb_build_object('thumb',p.path||a.preview) END ORDER BY v.pos),'[]')
            FROM webos_records.attached v JOIN webos_records.attachment a USING(descriptor)
            JOIN webos_records.snapshot b USING(snapshot) JOIN webos_records.attachment_file file USING(snapshot,attachment_id,filename)
            JOIN webos_files.content bytes ON bytes.digest=file.digest,
            LATERAL (SELECT 'bases/'||b.base_id||'/files/'||a.attachment_id||'/' AS path) p WHERE v.cell=c.cell)
    END
$$;
CREATE FUNCTION webos_records.export_row(r webos_records.data_row) RETURNS jsonb
LANGUAGE sql STABLE SET search_path=pg_catalog AS $$
    SELECT r.attributes||jsonb_build_object('id',r.id,'o',r.manual_order,'c',(SELECT coalesce(jsonb_object_agg(c.field,
        webos_records.export_cell(c,f.kind)),'{}') FROM webos_records.cell c JOIN webos_records.field f ON (f.tab,f.id)=(c.tab,c.field)
        WHERE (c.tab,c.row_id)=(r.tab,r.id)))||
        CASE WHEN r.has_comments THEN jsonb_build_object('cm',(SELECT coalesce(jsonb_agg(x.attributes||jsonb_build_object('id',x.id) ORDER BY x.pos),'[]')
            FROM webos_records.comment x WHERE (x.tab,x.row_id)=(r.tab,r.id))) ELSE '{}' END||
        CASE WHEN r.has_history THEN jsonb_build_object('h',(SELECT coalesce(jsonb_agg(x.attributes ORDER BY x.pos),'[]')
            FROM webos_records.edit_history x WHERE (x.tab,x.row_id)=(r.tab,r.id))) ELSE '{}' END
$$;
CREATE FUNCTION webos_records.export_field(f webos_records.field) RETURNS jsonb
LANGUAGE sql STABLE SET search_path=pg_catalog AS $$
    SELECT f.attributes||jsonb_build_object('id',f.id,'type',f.kind)||
        CASE WHEN f.options IS NULL THEN '{}'::jsonb ELSE jsonb_build_object('options',f.options||
        coalesce((SELECT jsonb_strip_nulls(jsonb_build_object('tableId',t.id,'inverseId',l.inverse_field))
            FROM webos_records.link_field l JOIN webos_records.data_table t ON t.tab=l.target_tab WHERE (l.tab,l.field)=(f.tab,f.id)),'{}')||
        CASE WHEN f.has_choices THEN jsonb_build_object('choices',(SELECT coalesce(jsonb_agg(x.attributes||jsonb_build_object('id',x.id) ORDER BY x.pos),'[]')
            FROM webos_records.choice x WHERE (x.tab,x.field)=(f.tab,f.id))) ELSE '{}' END) END
$$;
CREATE FUNCTION webos_records.export_view(v webos_records.saved_view) RETURNS jsonb
LANGUAGE sql STABLE SET search_path=pg_catalog AS $$
    SELECT v.settings||jsonb_build_object('id',v.id,'type',v.kind)
$$;
CREATE FUNCTION webos_records.import_view(t bigint,doc jsonb,n integer) RETURNS void
LANGUAGE sql SET search_path=pg_catalog AS $$
    INSERT INTO webos_records.saved_view VALUES(t,doc->>'id',n,doc->>'type',doc-ARRAY['id','type'])
$$;
CREATE FUNCTION webos_records.export_table(t webos_records.data_table) RETURNS jsonb
LANGUAGE sql STABLE SET search_path=pg_catalog AS $$
    SELECT t.attributes||jsonb_build_object('id',t.id,'primaryFieldId',t.primary_field,
        'fields',(SELECT jsonb_agg(webos_records.export_field(f) ORDER BY f.pos) FROM webos_records.field f WHERE f.tab=t.tab),
        'views',(SELECT jsonb_agg(webos_records.export_view(v) ORDER BY v.pos) FROM webos_records.saved_view v WHERE v.tab=t.tab))
$$;
CREATE FUNCTION webos_records.export_native(s bigint) RETURNS jsonb
LANGUAGE sql STABLE SET search_path=pg_catalog SET jit=off AS $$
    SELECT jsonb_build_object('format','records-base','version',1,
        'doc',b.attributes||jsonb_build_object('v',1,'id',k.base_id,'tables',(SELECT jsonb_agg(webos_records.export_table(t) ORDER BY t.pos)
            FROM webos_records.data_table t WHERE t.snapshot=s)),
        'records',(SELECT jsonb_object_agg(t.id,(SELECT coalesce(jsonb_agg(webos_records.export_row(r) ORDER BY r.pos),'[]')
            FROM webos_records.data_row r WHERE r.tab=t.tab)) FROM webos_records.data_table t WHERE t.snapshot=s),
        'attachments',webos_records.export_attachment_files(s))
    FROM webos_records.snapshot k JOIN webos_records.base b USING(snapshot) WHERE k.snapshot=s
$$;

CREATE FUNCTION webos_records.wire_fields(s bigint, doc jsonb) RETURNS TABLE(tab bigint,id text,f jsonb,pos bigint)
LANGUAGE sql STABLE SET search_path=pg_catalog AS $$
    SELECT t.tab,x.f->>'id',x.f,x.pos FROM jsonb_array_elements(doc#>'{doc,tables}') item
        JOIN webos_records.data_table t ON t.snapshot=s AND t.id=item->>'id',
        jsonb_array_elements(item->'fields') WITH ORDINALITY x(f,pos)
$$;
CREATE FUNCTION webos_records.wire_cells(s bigint, doc jsonb) RETURNS TABLE(tab bigint,row_id text,field text,value jsonb)
LANGUAGE sql STABLE SET search_path=pg_catalog AS $$
    SELECT t.tab,r->>'id',c.key,c.value FROM webos_records.data_table t,
        jsonb_array_elements(doc->'records'->t.id) r,jsonb_each(r->'c') c WHERE t.snapshot=s
$$;
CREATE FUNCTION webos_records.import_native(owner_id text,file_id uuid,edition bigint) RETURNS bigint
LANGUAGE plpgsql SET search_path=pg_catalog SET jit=off AS $$
DECLARE s bigint; doc jsonb; raw text; tbl record; rows jsonb; bad boolean;
BEGIN
    s:=webos_records.import_attachment_files(owner_id,file_id,edition);
    IF EXISTS(SELECT FROM webos_records.base WHERE snapshot=s) THEN RETURN s; END IF;
    SELECT convert_from(c.bytes,'UTF8') INTO STRICT raw FROM webos_files.revision r JOIN webos_files.content c USING(digest)
        WHERE (r.subject,r.id,r.ordinal)=(owner_id,file_id,edition);
    IF NOT (raw IS JSON OBJECT WITH UNIQUE KEYS) THEN RAISE EXCEPTION 'Ambiguous Records JSON' USING ERRCODE='22023'; END IF;
    doc:=raw::jsonb;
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

DO $$
DECLARE rel regclass;
BEGIN
    FOR rel IN SELECT c.oid::regclass FROM pg_class c WHERE c.relnamespace='webos_records'::regnamespace
        AND c.relkind='r' AND NOT c.relrowsecurity LOOP EXECUTE format('ALTER TABLE %s ENABLE ROW LEVEL SECURITY',rel); END LOOP;
END;
$$;
REVOKE ALL ON ALL FUNCTIONS IN SCHEMA webos_records FROM PUBLIC;
COMMIT;
