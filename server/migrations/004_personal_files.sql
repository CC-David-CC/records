BEGIN;
CREATE FUNCTION webos_records.admit_personal(owner_id text) RETURNS void
LANGUAGE plpgsql SET search_path=pg_catalog AS $$
BEGIN
    IF webos_files.active_subject() IS DISTINCT FROM owner_id OR NOT webos_files.preview_available('records') THEN
        RAISE EXCEPTION 'Records preview unavailable' USING ERRCODE='42501';
    END IF;
END;
$$;
CREATE FUNCTION webos_records.accept_personal(who text,item_id uuid,edition bigint) RETURNS void
LANGUAGE plpgsql SET search_path=pg_catalog AS $$
BEGIN
    PERFORM webos_records.import_native(who,item_id,edition);
    INSERT INTO webos_files.versioned_item VALUES(who,item_id) ON CONFLICT DO NOTHING;
EXCEPTION WHEN data_exception OR integrity_constraint_violation THEN
    RAISE EXCEPTION 'Invalid Records project' USING ERRCODE='22023';
END;
$$;
CREATE FUNCTION webos_records.capture_revision() RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $$
BEGIN
    IF EXISTS (SELECT FROM webos_files.location WHERE subject=NEW.subject AND id=NEW.id AND lower(name) LIKE '%.records')
        OR EXISTS (SELECT FROM webos_records.snapshot k JOIN webos_records.base USING(snapshot) WHERE k.owner_subject=NEW.subject AND k.item=NEW.id)
    THEN
        PERFORM webos_records.admit_personal(NEW.subject);
        PERFORM webos_records.accept_personal(NEW.subject,NEW.id,NEW.ordinal);
    END IF;
    RETURN NEW;
END;
$$;
CREATE TRIGGER records_native_revision AFTER INSERT ON webos_files.revision FOR EACH ROW EXECUTE FUNCTION webos_records.capture_revision();
CREATE FUNCTION webos_records.adopt_location() RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $$
DECLARE edition bigint;
BEGIN
    IF lower(NEW.name) NOT LIKE '%.records' OR EXISTS (SELECT FROM webos_files.item WHERE subject=NEW.subject AND id=NEW.id AND directory)
        THEN RETURN NEW; END IF;
    PERFORM webos_records.admit_personal(NEW.subject);
    SELECT max(ordinal) INTO edition FROM webos_files.revision WHERE subject=NEW.subject AND id=NEW.id;
    IF edition IS NOT NULL THEN PERFORM webos_records.accept_personal(NEW.subject,NEW.id,edition); END IF;
    RETURN NEW;
END;
$$;
CREATE TRIGGER records_native_location AFTER INSERT OR UPDATE OF name,parent ON webos_files.location
    FOR EACH ROW EXECUTE FUNCTION webos_records.adopt_location();
CREATE FUNCTION webos_records.open_native(names text[],file_id uuid,wanted bigint) RETURNS text
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $$
DECLARE who text:=webos_files.actor_for('read'); s bigint; entry record;
BEGIN
    SELECT b.snapshot INTO s FROM webos_records.snapshot k JOIN webos_records.base b USING(snapshot)
        WHERE (k.owner_subject,k.item,k.ordinal)=(who,file_id,wanted);
    IF s IS NULL AND lower(names[cardinality(names)]) NOT LIKE '%.records' THEN RETURN NULL; END IF;
    PERFORM webos_records.admit_personal(who);
    SELECT * INTO STRICT entry FROM webos_files.file_info(names);
    IF (entry.id,entry.ordinal) IS DISTINCT FROM (file_id,wanted) THEN RAISE EXCEPTION 'File revision changed' USING ERRCODE='WF409'; END IF;
    IF s IS NULL THEN RAISE EXCEPTION 'Records revision has not been imported' USING ERRCODE='22023'; END IF;
    RETURN webos_records.export_native(s)::text;
END;
$$;
-- Adopt existing current editions before enabling the native reader, including
-- a user's earlier portable Files upload. No change to ownership or enrollment.
DO $$
DECLARE e record;
BEGIN
    FOR e IN SELECT subject,id,ordinal FROM webos_files.current_entry WHERE NOT directory AND lower(name) LIKE '%.records' LOOP
        PERFORM webos_records.accept_personal(e.subject,e.id,e.ordinal);
    END LOOP;
END;
$$;
REVOKE ALL ON ALL FUNCTIONS IN SCHEMA webos_records FROM PUBLIC;
COMMIT;
