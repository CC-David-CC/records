BEGIN;

-- Address delivery to an eligible active account. The receipt continues to
-- identify its immutable recipient and the submitted revision.
CREATE OR REPLACE FUNCTION webos_records.issue_documents(nonce uuid,address text,title text,book text[],edition text,documents jsonb) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $$
DECLARE who text:=webos_records.exchange_actor();
BEGIN
    PERFORM webos_records.exchange_book(who,edition);
    IF NOT webos_files.app_available_to('records',address) THEN
        RAISE EXCEPTION 'Records recipient unavailable' USING ERRCODE='42501';
    END IF;
    IF EXISTS(SELECT FROM jsonb_array_elements(documents) d WHERE (d->'path'->>-1) IS NULL
        OR lower(d->'path'->>-1) !~ '\.(csv|tsv|pdf|png|jpe?g|webp)$') THEN
        RAISE EXCEPTION 'Select a CSV, TSV, PDF or supported image' USING ERRCODE='22023'; END IF;
    RETURN webos_exchange.issue('records',nonce,address,title,book,edition,documents);
END;
$$;

CREATE OR REPLACE FUNCTION webos_records.issue_project_originals(nonce uuid,address text,title text,project_id uuid,edition text,selected text[])
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $$
DECLARE who text:=webos_files.require_app_project('records/1-json-1','read'); files jsonb;
BEGIN
    IF cardinality(selected) NOT BETWEEN 1 AND 16 OR selected IS NULL THEN
        RAISE EXCEPTION 'Choose between one and sixteen originals' USING ERRCODE='22023';
    END IF;
    IF NOT EXISTS (SELECT FROM webos_files.app_project
          WHERE (subject,id,codec)=(who,project_id,'records/1-json-1')) THEN
        RAISE EXCEPTION 'Project unavailable' USING ERRCODE='WF404';
    END IF;
    IF NOT webos_files.app_available_to('records',address) THEN
        RAISE EXCEPTION 'Records recipient unavailable' USING ERRCODE='42501';
    END IF;
    SELECT jsonb_agg(jsonb_build_object('key',p.key,'name',p.name,'digest',p.digest) ORDER BY selected.pos)
      INTO files FROM unnest(selected) WITH ORDINALITY selected(key,pos)
      JOIN webos_records.project_originals(who,project_id,edition) p USING(key);
    IF jsonb_array_length(files) IS DISTINCT FROM cardinality(selected) THEN
        RAISE EXCEPTION 'Selected original unavailable in this edition' USING ERRCODE='WF409';
    END IF;
    RETURN webos_exchange.issue_originals('records','records/1-json-1',nonce,address,title,project_id,edition,files);
END;
$$;

COMMIT;
