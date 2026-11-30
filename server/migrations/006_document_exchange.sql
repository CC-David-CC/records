BEGIN;
CREATE FUNCTION webos_records.exchange_actor() RETURNS text
LANGUAGE plpgsql SET search_path=pg_catalog AS $$
DECLARE who text:=webos_files.actor_for('read');
BEGIN
    PERFORM webos_records.admit_personal(who);
    RETURN who;
END;
$$;
CREATE FUNCTION webos_records.exchange_book(who text,edition text) RETURNS void
LANGUAGE plpgsql SET search_path=pg_catalog AS $$
DECLARE item_id uuid; version_number bigint;
BEGIN
    IF edition IS NULL OR edition !~ '^[0-9a-f-]{36}\.[1-9][0-9]{0,18}$' THEN
        RAISE EXCEPTION 'Expected a saved Records project' USING ERRCODE='22023'; END IF;
    item_id:=split_part(edition,'.',1)::uuid;
    version_number:=split_part(edition,'.',2)::bigint;
    IF NOT EXISTS(SELECT FROM webos_records.snapshot s JOIN webos_records.base b USING(snapshot)
        WHERE (s.owner_subject,s.item,s.ordinal)=(who,item_id,version_number)) THEN
        RAISE EXCEPTION 'Expected a saved Records project' USING ERRCODE='42501'; END IF;
END;
$$;
CREATE FUNCTION webos_records.issue_documents(nonce uuid,address text,title text,book text[],edition text,documents jsonb) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $$
DECLARE who text:=webos_records.exchange_actor();
BEGIN
    PERFORM webos_records.exchange_book(who,edition);
    PERFORM FROM webos_files.app_preview WHERE subject=address AND app='records' FOR SHARE;
    IF NOT FOUND THEN RAISE EXCEPTION 'Records recipient unavailable' USING ERRCODE='42501'; END IF;
    IF EXISTS(SELECT FROM jsonb_array_elements(documents) d WHERE (d->'path'->>-1) IS NULL
        OR lower(d->'path'->>-1) !~ '\.(csv|tsv|pdf)$') THEN
        RAISE EXCEPTION 'Select CSV, TSV or PDF files' USING ERRCODE='22023'; END IF;
    RETURN webos_exchange.issue('records',nonce,address,title,book,edition,documents);
END;
$$;
CREATE FUNCTION webos_records.receive_documents(target uuid,manifest text,folder text[]) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $$
BEGIN
    PERFORM webos_records.exchange_actor();
    RETURN webos_exchange.receive('records',target,manifest,folder);
END;
$$;
CREATE FUNCTION webos_records.acknowledge_documents(target uuid,manifest text,book text[],edition text) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $$
DECLARE who text:=webos_records.exchange_actor();
BEGIN
    PERFORM webos_records.exchange_book(who,edition);
    RETURN webos_exchange.confirm('records',target,manifest,book,edition);
END;
$$;
CREATE FUNCTION webos_records.document_deliveries(after_id uuid) RETURNS SETOF jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $$
BEGIN
    PERFORM webos_records.exchange_actor();
    RETURN QUERY SELECT * FROM webos_exchange.list_receipts('records',after_id);
END;
$$;
REVOKE ALL ON FUNCTION webos_records.exchange_actor(),webos_records.exchange_book(text,text),
    webos_records.issue_documents(uuid,text,text,text[],text,jsonb),webos_records.receive_documents(uuid,text,text[]),
    webos_records.acknowledge_documents(uuid,text,text[],text),webos_records.document_deliveries(uuid) FROM PUBLIC;
COMMIT;
