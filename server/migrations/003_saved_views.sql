BEGIN;
-- A section records presence, including empty collections. Widths, sorts, form
-- fields, collapse paths and predicate operands have independent determinants.
CREATE TABLE webos_records.view_section (
    tab bigint, view_id text, slot text CHECK(slot IN ('order','hidden','sorts','groups','collapsed','widths','summaries',
        'color','color.rules','form','form.fields')), attributes jsonb NOT NULL CHECK(webos_records.flat_object(attributes)),
    PRIMARY KEY(tab,view_id,slot), FOREIGN KEY(tab,view_id) REFERENCES webos_records.saved_view
);
CREATE TABLE webos_records.view_field_list (
    tab bigint, view_id text, slot text CHECK(slot IN ('order','hidden','sorts','groups','form.fields')),
    field text, pos integer NOT NULL CHECK(pos>0), attributes jsonb NOT NULL CHECK(webos_records.flat_object(attributes)),
    PRIMARY KEY(tab,view_id,slot,field), UNIQUE(tab,view_id,slot,pos),
    FOREIGN KEY(tab,view_id,slot) REFERENCES webos_records.view_section, FOREIGN KEY(tab,field) REFERENCES webos_records.field
);
CREATE TABLE webos_records.view_field_setting (
    tab bigint, view_id text, slot text CHECK(slot IN ('widths','summaries')), field text, value jsonb NOT NULL,
    CHECK ((slot='widths' AND jsonb_typeof(value)='number') OR (slot='summaries' AND jsonb_typeof(value)='string')),
    PRIMARY KEY(tab,view_id,slot,field), FOREIGN KEY(tab,view_id,slot) REFERENCES webos_records.view_section,
    FOREIGN KEY(tab,field) REFERENCES webos_records.field
);
CREATE TABLE webos_records.collapsed_group (
    tab bigint, view_id text, group_path text, pos integer NOT NULL CHECK(pos>0),
    PRIMARY KEY(tab,view_id,group_path), UNIQUE(tab,view_id,pos), FOREIGN KEY(tab,view_id) REFERENCES webos_records.saved_view
);
CREATE TABLE webos_records.color_rule (
    tab bigint, view_id text, id text CHECK(id ~ '^flt[0-9A-Za-z]{14}$'), pos integer NOT NULL CHECK(pos>0),
    attributes jsonb NOT NULL CHECK(webos_records.flat_object(attributes)), PRIMARY KEY(tab,view_id,id),
    UNIQUE(tab,view_id,pos), FOREIGN KEY(tab,view_id) REFERENCES webos_records.saved_view
);
CREATE TABLE webos_records.filter_tree (
    tree bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY, tab bigint NOT NULL, view_id text NOT NULL, rule_id text,
    UNIQUE NULLS NOT DISTINCT(tab,view_id,rule_id), FOREIGN KEY(tab,view_id) REFERENCES webos_records.saved_view,
    FOREIGN KEY(tab,view_id,rule_id) REFERENCES webos_records.color_rule
);
CREATE TABLE webos_records.filter_node (
    tree bigint REFERENCES webos_records.filter_tree, path integer[],
    parent integer[] GENERATED ALWAYS AS (CASE WHEN cardinality(path)>0 THEN path[:cardinality(path)-1] END) STORED,
    is_group boolean NOT NULL, attributes jsonb NOT NULL CHECK(webos_records.flat_object(attributes)),
    operand_object jsonb CHECK(webos_records.flat_object(operand_object)), operand_list boolean NOT NULL,
    PRIMARY KEY(tree,path), FOREIGN KEY(tree,parent) REFERENCES webos_records.filter_node
);
CREATE TABLE webos_records.filter_operand (
    tree bigint, path integer[], pos integer CHECK(pos>0), value jsonb NOT NULL CHECK(jsonb_typeof(value) NOT IN ('array','object')),
    PRIMARY KEY(tree,path,pos), FOREIGN KEY(tree,path) REFERENCES webos_records.filter_node
);
CREATE FUNCTION webos_records.import_filter(tab_id bigint,view_key text,rule_key text,doc jsonb) RETURNS void
LANGUAGE plpgsql SET search_path=pg_catalog AS $$
DECLARE root_id bigint; bad boolean;
BEGIN
    INSERT INTO webos_records.filter_tree(tab,view_id,rule_id) VALUES(tab_id,view_key,rule_key) RETURNING tree INTO root_id;
    WITH RECURSIVE nodes(path,node) AS (
        SELECT '{}'::integer[],doc UNION ALL SELECT n.path||x.pos::integer,x.v FROM nodes n,
            jsonb_array_elements(n.node->'conditions') WITH ORDINALITY x(v,pos)
    ), saved AS (
        INSERT INTO webos_records.filter_node(tree,path,is_group,attributes,operand_object,operand_list)
        SELECT root_id,path,node ? 'conditions',(node-'conditions')-
            CASE WHEN jsonb_typeof(node->'value') IN ('object','array') THEN ARRAY['value'] ELSE '{}'::text[] END,
            CASE WHEN jsonb_typeof(node->'value')='object' THEN node->'value' END,coalesce(jsonb_typeof(node->'value')='array',false)
        FROM nodes
    ), operands AS (
        INSERT INTO webos_records.filter_operand SELECT root_id,n.path,x.pos,x.v FROM nodes n,
            jsonb_array_elements(CASE WHEN jsonb_typeof(n.node->'value')='array' THEN n.node->'value' ELSE '[]' END) WITH ORDINALITY x(v,pos)
    ) SELECT EXISTS(SELECT FROM nodes n WHERE jsonb_typeof(n.node) IS DISTINCT FROM 'object' OR
        CASE WHEN n.node ? 'conditions' THEN (n.node->>'conjunction') IS NULL OR (n.node->>'conjunction') NOT IN ('and','or')
        ELSE NOT EXISTS (SELECT FROM webos_records.field f WHERE (f.tab,f.id)=(tab_id,n.node->>'fieldId')) END) INTO bad;
    IF bad THEN RAISE EXCEPTION 'Invalid Records filter group or field' USING ERRCODE='22023'; END IF;
END;
$$;
CREATE FUNCTION webos_records.export_filter(tree_id bigint,p integer[]) RETURNS jsonb
LANGUAGE plpgsql STABLE SET search_path=pg_catalog AS $$
DECLARE n webos_records.filter_node%ROWTYPE; value jsonb;
BEGIN
    SELECT * INTO STRICT n FROM webos_records.filter_node WHERE (tree,path)=(tree_id,p);
    value:=n.attributes;
    IF n.is_group THEN value:=value||jsonb_build_object('conditions',(SELECT coalesce(jsonb_agg(webos_records.export_filter(tree_id,c.path)
        ORDER BY c.path),'[]') FROM webos_records.filter_node c WHERE c.tree=tree_id AND c.parent=p)); END IF;
    IF n.operand_object IS NOT NULL THEN value:=value||jsonb_build_object('value',n.operand_object);
    ELSIF n.operand_list THEN value:=value||jsonb_build_object('value',(SELECT coalesce(jsonb_agg(o.value ORDER BY o.pos),'[]')
        FROM webos_records.filter_operand o WHERE (o.tree,o.path)=(tree_id,p))); END IF;
    RETURN value;
END;
$$;
CREATE INDEX filter_children ON webos_records.filter_node(tree,parent);
CREATE FUNCTION webos_records.import_view_settings(t bigint,v text,settings jsonb) RETURNS void
LANGUAGE plpgsql SET search_path=pg_catalog AS $$
DECLARE k text; val jsonb; attrs jsonb; key_field text; head jsonb:=settings; rule record;
BEGIN
    FOREACH k IN ARRAY ARRAY['order','hidden','sorts','groups','widths','summaries','collapsed','color','form','color.rules','form.fields'] LOOP
        val:=settings#>string_to_array(k,'.');
        IF val IS NULL OR val='null' THEN CONTINUE; END IF;
        attrs:=CASE WHEN k='color' THEN val-CASE WHEN jsonb_typeof(val->'rules')='array' THEN ARRAY['rules'] ELSE '{}'::text[] END
            WHEN k='form' THEN val-CASE WHEN jsonb_typeof(val->'fields')='array' THEN ARRAY['fields'] ELSE '{}'::text[] END
            ELSE '{}'::jsonb END;
        INSERT INTO webos_records.view_section VALUES(t,v,k,attrs);
        head:=head-k;
        IF k IN ('order','hidden','sorts','groups','form.fields') THEN
            key_field:=CASE WHEN k IN ('sorts','groups') THEN 'fieldId' WHEN k='form.fields' THEN 'id' END;
            INSERT INTO webos_records.view_field_list SELECT t,v,k,CASE WHEN key_field IS NULL THEN x.a#>>'{}' ELSE x.a->>key_field END,
                x.n,CASE WHEN key_field IS NULL THEN '{}'::jsonb ELSE x.a-key_field END FROM jsonb_array_elements(val) WITH ORDINALITY x(a,n);
        ELSIF k IN ('widths','summaries') THEN
            INSERT INTO webos_records.view_field_setting SELECT t,v,k,key,value FROM jsonb_each(val);
        ELSIF k='collapsed' THEN
            INSERT INTO webos_records.collapsed_group SELECT t,v,a,n FROM jsonb_array_elements_text(val) WITH ORDINALITY x(a,n);
        ELSIF k='color.rules' THEN
            FOR rule IN SELECT a,n FROM jsonb_array_elements(val) WITH ORDINALITY x(a,n) LOOP
                INSERT INTO webos_records.color_rule VALUES(t,v,rule.a->>'id',rule.n,rule.a-'id'-
                    CASE WHEN jsonb_typeof(rule.a->'filter')='object' THEN ARRAY['filter'] ELSE '{}'::text[] END);
                IF jsonb_typeof(rule.a->'filter')='object' THEN PERFORM webos_records.import_filter(t,v,rule.a->>'id',rule.a->'filter'); END IF;
            END LOOP;
        END IF;
    END LOOP;
    IF jsonb_typeof(settings->'filters')='object' THEN
        PERFORM webos_records.import_filter(t,v,NULL,settings->'filters');
        head:=head-'filters';
    END IF;
    IF EXISTS(SELECT FROM unnest(ARRAY[head->>'stackFieldId',head->>'coverFieldId',head->>'dateFieldId',head->>'endFieldId',
        settings#>>'{color,fieldId}']) ref WHERE ref IS NOT NULL AND NOT EXISTS(SELECT FROM webos_records.field f WHERE (f.tab,f.id)=(t,ref))) THEN
        RAISE EXCEPTION 'View references an unknown field' USING ERRCODE='22023';
    END IF;
    UPDATE webos_records.saved_view SET settings=head WHERE (tab,id)=(t,v);
END;
$$;
CREATE OR REPLACE FUNCTION webos_records.import_view(t bigint,doc jsonb,n integer) RETURNS void
LANGUAGE plpgsql SET search_path=pg_catalog AS $$
BEGIN
    INSERT INTO webos_records.saved_view VALUES(t,doc->>'id',n,doc->>'type','{}');
    PERFORM webos_records.import_view_settings(t,doc->>'id',doc-ARRAY['id','type']);
END;
$$;
CREATE OR REPLACE FUNCTION webos_records.export_view(v webos_records.saved_view) RETURNS jsonb
LANGUAGE plpgsql STABLE SET search_path=pg_catalog AS $$
DECLARE result jsonb:=v.settings||jsonb_build_object('id',v.id,'type',v.kind); section record; val jsonb; tree_id bigint;
BEGIN
    FOR section IN SELECT slot,attributes FROM webos_records.view_section WHERE (tab,view_id)=(v.tab,v.id) ORDER BY length(slot),slot LOOP
        IF section.slot IN ('order','hidden','sorts','groups','form.fields') THEN
            SELECT coalesce(jsonb_agg(CASE WHEN section.slot IN ('order','hidden') THEN to_jsonb(x.field)
                ELSE x.attributes||jsonb_build_object(CASE WHEN section.slot='form.fields' THEN 'id' ELSE 'fieldId' END,x.field) END ORDER BY x.pos),'[]')
                INTO val FROM webos_records.view_field_list x WHERE (x.tab,x.view_id,x.slot)=(v.tab,v.id,section.slot);
        ELSIF section.slot IN ('widths','summaries') THEN
            SELECT coalesce(jsonb_object_agg(x.field,x.value),'{}') INTO val FROM webos_records.view_field_setting x
                WHERE (x.tab,x.view_id,x.slot)=(v.tab,v.id,section.slot);
        ELSIF section.slot='collapsed' THEN
            SELECT coalesce(jsonb_agg(x.group_path ORDER BY x.pos),'[]') INTO val FROM webos_records.collapsed_group x WHERE (x.tab,x.view_id)=(v.tab,v.id);
        ELSIF section.slot='color.rules' THEN
            SELECT coalesce(jsonb_agg(r.attributes||jsonb_build_object('id',r.id)||CASE WHEN f.tree IS NOT NULL THEN
                jsonb_build_object('filter',webos_records.export_filter(f.tree,'{}')) ELSE '{}'::jsonb END ORDER BY r.pos),'[]')
                INTO val FROM webos_records.color_rule r LEFT JOIN webos_records.filter_tree f
                ON (f.tab,f.view_id,f.rule_id)=(r.tab,r.view_id,r.id) WHERE (r.tab,r.view_id)=(v.tab,v.id);
        ELSE val:=section.attributes;
        END IF;
        result:=jsonb_set(result,string_to_array(section.slot,'.'),val);
    END LOOP;
    SELECT tree INTO tree_id FROM webos_records.filter_tree WHERE (tab,view_id)=(v.tab,v.id) AND rule_id IS NULL;
    IF FOUND THEN result:=result||jsonb_build_object('filters',webos_records.export_filter(tree_id,'{}')); END IF;
    RETURN result;
END;
$$;

DO $$
DECLARE v record; rel regclass;
BEGIN
    FOR v IN SELECT * FROM webos_records.saved_view LOOP
        PERFORM webos_records.import_view_settings(v.tab,v.id,v.settings);
        IF (SELECT webos_records.export_view(w) FROM webos_records.saved_view w WHERE (w.tab,w.id)=(v.tab,v.id))
            IS DISTINCT FROM v.settings||jsonb_build_object('id',v.id,'type',v.kind) THEN
            RAISE EXCEPTION 'Stored view failed reconstruction' USING ERRCODE='22023';
        END IF;
    END LOOP;
    FOR rel IN SELECT c.oid::regclass FROM pg_class c WHERE c.relnamespace='webos_records'::regnamespace
        AND c.relkind='r' AND NOT c.relrowsecurity LOOP EXECUTE format('ALTER TABLE %s ENABLE ROW LEVEL SECURITY',rel); END LOOP;
END;
$$;
ALTER TABLE webos_records.saved_view ADD CHECK(webos_records.flat_object(settings));
REVOKE ALL ON ALL FUNCTIONS IN SCHEMA webos_records FROM PUBLIC;
COMMIT;
