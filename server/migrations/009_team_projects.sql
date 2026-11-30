BEGIN;
CREATE VIEW webos_records.team_edition AS
    SELECT s.owner_subject,s.item,s.ordinal,s.base_id AS document_key FROM webos_records.snapshot s JOIN webos_records.base USING(snapshot);
INSERT INTO webos_teams.document_format VALUES('records','.records','webos_records.team_edition'::regclass);
INSERT INTO webos_teams.command VALUES ('records','records.read-project'),('records','records.edit-project');

CREATE OR REPLACE FUNCTION webos_records.capture_revision() RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $$
BEGIN
    IF EXISTS (SELECT FROM webos_files.location WHERE subject=NEW.subject AND id=NEW.id AND lower(name) LIKE '%.records')
        OR EXISTS (SELECT FROM webos_records.snapshot k JOIN webos_records.base USING(snapshot) WHERE k.owner_subject=NEW.subject AND k.item=NEW.id)
    THEN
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
COMMIT;
