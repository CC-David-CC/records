BEGIN;
CREATE SCHEMA webos_records;

CREATE TABLE webos_records.snapshot (
    snapshot bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    owner_subject text NOT NULL, item uuid NOT NULL, ordinal bigint NOT NULL,
    base_id text COLLATE "C" NOT NULL CHECK (base_id ~ '^app[0-9A-Za-z]{14}$'),
    UNIQUE (owner_subject,item,ordinal),
    FOREIGN KEY (owner_subject,item,ordinal) REFERENCES webos_files.revision
);

-- MIME belongs to a named file. Identical content can have many names and owners.
CREATE TABLE webos_records.attachment_file (
    snapshot bigint REFERENCES webos_records.snapshot,
    attachment_id text COLLATE "C" CHECK (attachment_id ~ '^att[0-9A-Za-z]{14}$'),
    filename text COLLATE "C" CHECK (filename <> '' AND filename NOT IN ('.','..')
        AND filename !~ '[[:cntrl:]/]' AND strpos(filename,chr(92))=0),
    media_type text NOT NULL, digest text NOT NULL REFERENCES webos_files.content,
    PRIMARY KEY (snapshot,attachment_id,filename)
);
ALTER TABLE webos_records.snapshot ENABLE ROW LEVEL SECURITY;
ALTER TABLE webos_records.attachment_file ENABLE ROW LEVEL SECURITY;

CREATE FUNCTION webos_records.export_attachment_files(s bigint) RETURNS jsonb
LANGUAGE sql STABLE SET search_path=pg_catalog AS $$
    SELECT coalesce(jsonb_object_agg(
        'bases/'||b.base_id||'/files/'||a.attachment_id||'/'||a.filename,
        jsonb_build_object('type',a.media_type,'base64',replace(encode(c.bytes,'base64'),chr(10),''))),'{}')
    FROM webos_records.snapshot b JOIN webos_records.attachment_file a USING(snapshot)
    JOIN webos_files.content c USING(digest) WHERE b.snapshot=s;
$$;

-- Called only inside a trusted importer. Inputs are the immutable Files revision,
-- never a digest, a path or bytes supplied separately from that accepted revision.
CREATE FUNCTION webos_records.import_attachment_files(owner_id text, file_id uuid, edition bigint)
RETURNS bigint LANGUAGE plpgsql SET search_path=pg_catalog AS $$
DECLARE
    doc jsonb; manifest jsonb; base text; s bigint; entry record; pieces text[];
    payload bytea; content_id text; invalid_reference boolean;
BEGIN
    SELECT snapshot INTO s FROM webos_records.snapshot
    WHERE (owner_subject,item,ordinal)=(owner_id,file_id,edition);
    IF FOUND THEN RETURN s; END IF;
    SELECT convert_from(c.bytes,'UTF8')::jsonb INTO STRICT doc FROM webos_files.revision r
    JOIN webos_files.content c USING(digest) WHERE (r.subject,r.id,r.ordinal)=(owner_id,file_id,edition);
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
REVOKE ALL ON SCHEMA webos_records FROM PUBLIC;
REVOKE ALL ON ALL FUNCTIONS IN SCHEMA webos_records FROM PUBLIC;
COMMIT;
