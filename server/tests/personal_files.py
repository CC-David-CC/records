"""Exercise the normal private Files SQL entry points under the gateway's non-owner role."""
import hashlib
import json
import secrets
import time
from contextlib import contextmanager
from copy import deepcopy
from uuid import uuid4

import psycopg


def run(database, raw):
    if not database.startswith('webos_qa_'):
        raise ValueError('Disposable rehearsal database required')
    with psycopg.connect(dbname=database) as db:
        sql = db.execute
        subjects = [r[0] for r in sql("""SELECT h.subject FROM webos_files.home h JOIN webos_identity.account a USING(subject)
            WHERE NOT a.disabled AND h.enabled AND h.state='ready' ORDER BY h.subject LIMIT 2""")]
        assert len(subjects) == 2
        owner, stranger = subjects
        sessions = {}
        for subject in subjects:
            sid, x, y = str(uuid4()), secrets.token_urlsafe(32), secrets.token_urlsafe(32)
            sql("""INSERT INTO webos_identity.registered_session(token_digest,sid,subject,account_generation,deadline,key_x,key_y)
                SELECT %s,%s,subject,generation,%s,%s,%s FROM webos_identity.account WHERE subject=%s""",
                (secrets.token_urlsafe(32), sid, int(time.time())+600, x, y, subject))
            sessions[subject] = (sid, x, y)
        epochs = sql('SELECT t.epoch::text,a.epoch::text FROM webos_files.tree_authority t CROSS JOIN webos_files.admission_authority a').fetchone()
        sql("INSERT INTO webos_files.app_preview VALUES('records',%s) ON CONFLICT DO NOTHING",(owner,))
        sql("DELETE FROM webos_files.app_preview WHERE (app,subject)=('records',%s)",(stranger,))

        @contextmanager
        def session(subject):
            with db.transaction():
                sql('SET LOCAL ROLE webos_live_files')
                assert sql('SELECT rolsuper,rolbypassrls FROM pg_roles WHERE rolname=current_user').fetchone() == (False,False)
                for key, value in zip(('subject','session','key_x','key_y','tree_epoch','admission_epoch'),(subject,*sessions[subject],*epochs)):
                    sql('SELECT set_config(%s,%s,true)',('webos_files.'+key,value))
                yield
                sql('RESET ROLE')

        def denied(state, operation):
            try:
                with db.transaction():
                    operation()
            except psycopg.Error as e:
                if e.sqlstate != state:
                    raise
            else:
                raise AssertionError('Expected '+state)
        def save(path, data, prev=None, ordinal=True):
            return sql('SELECT * FROM webos_files.accept_file(%s,%s,%s,%s,%s)',
                (path,prev[2] if prev else None,data,hashlib.sha256(data).hexdigest(),
                 f'{prev[0]}.{prev[1]}' if prev and ordinal else None)).fetchone()
        def open_book(path, rev):
            return json.loads(sql('SELECT webos_records.open_native(%s,%s,%s)',(path,*rev[:2])).fetchone()[0])
        def move(path, dest, rev):
            sql('SELECT webos_files.change_location(%s,%s,%s,%s)',(path, rev[2],dest,f'{rev[0]}.{rev[1]}'))
        doc = json.loads(raw)
        edit = deepcopy(doc)
        edit['doc']['name'] += ' (reviewed)'
        updated = json.dumps(edit).encode()
        path = ['Rehearsal-'+uuid4().hex+'.records']
        moved = ['Renamed-'+uuid4().hex+'.records']
        with session(owner):
            first = save(path,raw)
            assert first[1] == 1 and open_book(path,first) == doc
            denied('WF409',lambda:save(path,updated,first,False))
            denied('22023',lambda:save(path,b'{"format":"wrong"}',first))
            assert open_book(path,first)==doc
            second = save(path,updated,first)
            third = save(path,raw,second)
            assert third[1]==3 and third[2]==first[2]
            denied('WF409',lambda:save(path,updated,first))
            denied('WF409',lambda:open_book(path,first))
            move(path,moved,third)
            assert open_book(moved,third)==doc
            denied('WF404',lambda:open_book(path,third))
            rescued = save(path,updated)
            assert rescued[0]!=third[0] and open_book(path,rescued)==edit
            denied('42501',lambda:sql('SELECT * FROM webos_records.cell'))
            denied('42501',lambda:sql('SELECT webos_records.export_native(1)'))
        with session(stranger):
            denied('42501',lambda:save(moved,raw))
            denied('42501',lambda:open_book(moved,third))
        sql("INSERT INTO webos_files.app_preview VALUES('records',%s) ON CONFLICT DO NOTHING",(stranger,))
        with session(stranger):
            denied('WF404',lambda:open_book(moved,third))
            other = save(moved,updated)
            assert other[0]!=third[0] and open_book(moved,other)==edit
            denied('WF409',lambda:open_book(moved,third))
            generic = ['Generic-'+uuid4().hex+'.txt']
            dest = ['Adopted-'+uuid4().hex+'.records']
            r = save(generic,b'plain text')
            denied('22023',lambda:move(generic,dest,r))
            valid = save(generic,raw,r)
            move(generic,dest,valid)
            assert open_book(dest,valid)==doc
        sql("DELETE FROM webos_files.app_preview WHERE app='records' AND subject=%s",(owner,))
        with session(owner):
            denied('42501',lambda:open_book(moved,third))
            denied('42501',lambda:save(moved,updated,third))
        assert sql('SELECT count(*) FROM webos_records.base b JOIN webos_records.snapshot s USING(snapshot) WHERE owner_subject=%s AND item=%s',
                   (owner,third[0])).fetchone()==(3,)
        db.rollback()
        print('Two synthetic sessions under the restricted Files role. Private open, accept, rename, Save as, revocation, same-digest stale edition, malformed input, wrong owner, enrollment and direct table/function denial passed.')
