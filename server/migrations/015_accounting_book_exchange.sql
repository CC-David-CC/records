BEGIN;

CREATE FUNCTION webos_records.exchange_filename(filename text) RETURNS boolean
LANGUAGE sql IMMUTABLE SET search_path=pg_catalog AS $$
    SELECT coalesce(filename ~* '\.(csv|tsv|pdf|png|jpe?g|webp|accountingbook)$',false)
$$;
REVOKE ALL ON FUNCTION webos_records.exchange_filename(text) FROM PUBLIC;

CREATE OR REPLACE FUNCTION webos_records.issue_documents(nonce uuid,address text,title text,book text[],edition text,documents jsonb) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $$
DECLARE who text:=webos_records.exchange_actor();
BEGIN
    PERFORM webos_records.exchange_book(who,edition);
    IF NOT webos_files.app_available_to('records',address) THEN
        RAISE EXCEPTION 'Records recipient unavailable' USING ERRCODE='42501';
    END IF;
    IF EXISTS(SELECT FROM jsonb_array_elements(documents) d WHERE NOT webos_records.exchange_filename(d->'path'->>-1)) THEN
        RAISE EXCEPTION 'Select a CSV, TSV, PDF, Accounting book or supported image' USING ERRCODE='22023'; END IF;
    RETURN webos_exchange.issue('records',nonce,address,title,book,edition,documents);
END;
$$;

CREATE OR REPLACE FUNCTION webos_records.project_originals(owner_id text,project_id uuid,expected text)
RETURNS TABLE(key text,name text,digest text,size integer)
LANGUAGE sql STABLE SET search_path=pg_catalog AS $$
    SELECT f.attachment_id||'/'||f.filename,f.filename,f.digest,octet_length(c.bytes)
    FROM webos_records.snapshot s JOIN webos_records.attachment_file f USING(snapshot)
    JOIN webos_files.content c USING(digest)
    WHERE (s.owner_subject,s.item,s.item::text||'.'||s.ordinal)=(owner_id,project_id,expected)
      AND EXISTS(SELECT FROM webos_records.attachment a
                 WHERE (a.snapshot,a.attachment_id,a.filename)=(f.snapshot,f.attachment_id,f.filename))
      AND webos_records.exchange_filename(f.filename)
      AND octet_length(f.filename) BETWEEN 1 AND 255 AND left(f.filename,1)<>'.' AND f.filename !~ '[%?#]'
      AND octet_length(c.bytes) BETWEEN 1 AND 16777216;
$$;

COMMIT;
