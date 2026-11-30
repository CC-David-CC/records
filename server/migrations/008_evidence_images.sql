BEGIN;
CREATE OR REPLACE FUNCTION webos_records.issue_documents(nonce uuid,address text,title text,book text[],edition text,documents jsonb) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $$
DECLARE who text:=webos_records.exchange_actor();
BEGIN
    PERFORM webos_records.exchange_book(who,edition);
    PERFORM FROM webos_files.app_preview WHERE subject=address AND app='records' FOR SHARE;
    IF NOT FOUND THEN RAISE EXCEPTION 'Records recipient unavailable' USING ERRCODE='42501'; END IF;
    IF EXISTS(SELECT FROM jsonb_array_elements(documents) d WHERE (d->'path'->>-1) IS NULL
        OR lower(d->'path'->>-1) !~ '\.(csv|tsv|pdf|png|jpe?g|webp)$') THEN
        RAISE EXCEPTION 'Select a CSV, TSV, PDF or supported image' USING ERRCODE='22023'; END IF;
    RETURN webos_exchange.issue('records',nonce,address,title,book,edition,documents);
END;
$$;
COMMIT;
