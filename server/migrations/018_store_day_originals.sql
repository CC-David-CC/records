BEGIN;

CREATE OR REPLACE FUNCTION webos_records.exchange_filename(filename text) RETURNS boolean
LANGUAGE sql IMMUTABLE SET search_path=pg_catalog AS $$
    SELECT coalesce(filename ~* '\.(csv|tsv|txt|pdf|png|jpe?g|webp|accountingbook|posregister|stockroom)$',false)
$$;

CREATE OR REPLACE FUNCTION webos_records.issue_documents(nonce uuid,address text,title text,book text[],edition text,documents jsonb) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $$
DECLARE who text:=webos_records.exchange_actor();
BEGIN
    PERFORM webos_records.exchange_book(who,edition);
    IF NOT webos_files.app_available_to('records',address) THEN
        RAISE EXCEPTION 'Records recipient unavailable' USING ERRCODE='42501';
    END IF;
    IF EXISTS(SELECT FROM jsonb_array_elements(documents) d WHERE NOT webos_records.exchange_filename(d->'path'->>-1)) THEN
        RAISE EXCEPTION 'Choose a supported document, image or native project' USING ERRCODE='22023';
    END IF;
    RETURN webos_exchange.issue('records',nonce,address,title,book,edition,documents);
END;
$$;

COMMIT;
