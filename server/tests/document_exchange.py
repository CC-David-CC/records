"""Exercise addressed copies and their acknowledgements using the restricted Files role."""
from contextlib import contextmanager
import hashlib
import json
import secrets
import time
from uuid import uuid4

import psycopg


def rehearse(database, project, csv_bytes, pdf_bytes):
    if not database.startswith('webos_qa_'):
        raise ValueError('Disposable rehearsal database required')
    with psycopg.connect(dbname=database) as db:
        sql=db.execute
        subjects=[v[0] for v in sql("""SELECT h.subject FROM webos_files.home h JOIN webos_identity.account a USING(subject)
            WHERE NOT a.disabled AND h.enabled AND h.state='ready' ORDER BY h.subject LIMIT 3""")]
        sender, recipient, other=subjects
        epochs=sql('SELECT t.epoch::text,a.epoch::text FROM webos_files.tree_authority t CROSS JOIN webos_files.admission_authority a').fetchone()
        sessions={}
        for s in subjects:
            sid,x,y=str(uuid4()),secrets.token_urlsafe(32),secrets.token_urlsafe(32)
            sql("""INSERT INTO webos_identity.registered_session(token_digest,sid,subject,account_generation,deadline,key_x,key_y)
                SELECT %s,%s,subject,generation,%s,%s,%s FROM webos_identity.account WHERE subject=%s""",
                (secrets.token_urlsafe(32),sid,int(time.time())+600,x,y,s))
            sessions[s]=(sid,x,y)
            sql("INSERT INTO webos_files.app_preview VALUES ('records',%s) ON CONFLICT DO NOTHING",(s,))
        @contextmanager
        def actor(who):
            with db.transaction():
                sql('SET LOCAL ROLE webos_live_files')
                assert sql('SELECT rolsuper,rolbypassrls FROM pg_roles WHERE rolname=current_user').fetchone()==(False,False)
                for k,v in zip(('subject','session','key_x','key_y','tree_epoch','admission_epoch'),(who,*sessions[who],*epochs)):
                    sql('SELECT set_config(%s,%s,true)',('webos_files.'+k,v))
                yield
                sql('RESET ROLE')

        def denied(expected, action):
            try:
                with db.transaction(): action()
            except psycopg.Error as e:
                if e.sqlstate!=expected: raise
            else: raise AssertionError('Expected '+expected)
        def write(path,raw,old=None):
            return sql('SELECT * FROM webos_files.accept_file(%s,%s,%s,%s,%s)',
                (path,old[2] if old else None,raw,hashlib.sha256(raw).hexdigest(),token(old) if old else None)).fetchone()
        def token(r): return str(r[0])+'.'+str(r[1])
        def manifest(receipt): return (receipt['id'],receipt['manifestSHA256'])
        def receive(receipt,folder): return sql('SELECT webos_records.receive_documents(%s,%s,%s)',(*manifest(receipt),folder)).fetchone()[0]
        def confirm(receipt,names,r): return sql('SELECT webos_records.acknowledge_documents(%s,%s,%s,%s)',
                (*manifest(receipt),names,token(r))).fetchone()[0]
        def inbox(): return [o[0]['id'] for o in sql('SELECT * FROM webos_records.document_deliveries(NULL)')]
        stem='Exchange-'+uuid4().hex
        book=[stem+'.records']
        note=[stem+'-private.txt']
        csv=[stem+'.csv']
        pdf=[stem+'.pdf']
        nonce=uuid4()
        with actor(sender):
            base=write(book,project)
            note_rev=write(note,b'Private supplier notes')
            first=write(csv,csv_bytes)
            second=write(pdf,pdf_bytes)
            files=[{'path':csv,'revision':token(first)},{'path':pdf,'revision':token(second)}]
            def issue(items, address=recipient, label='WO-17', key=nonce):
                return sql('SELECT webos_records.issue_documents(%s,%s,%s,%s,%s,%s::jsonb)',
                    (key,address,label,book,token(base),json.dumps(items))).fetchone()[0]
            receipt=issue(files)
            assert [f['sha256'] for f in receipt['files']]==[hashlib.sha256(x).hexdigest() for x in (csv_bytes,pdf_bytes)]
            assert receipt['sender']==sender and receipt['recipient']==recipient and receipt['id'] in inbox()
            assert receipt['acceptedAt'] is None and receipt['confirmedAt'] is None
            assert issue(files)==receipt
            denied('WF409', lambda:issue(list(reversed(files))))
            denied('WF409', lambda:issue(files,address=other))
            denied('22023', lambda:issue([{'path':note,'revision':token(note_rev)}],key=uuid4()))
            write(csv,b'Changed after offering',first)
            assert issue(files)==receipt
            denied('WF409', lambda:issue(files,key=uuid4()))
            denied('42501',lambda:receive(receipt,[]))
        with actor(other):
            wrong_book=write(book,project)
            write(csv,b'Other WO-17')
            assert receipt['id'] not in inbox()
            denied('42501',lambda:receive(receipt,[]))
            denied('42501',lambda:confirm(receipt,book,wrong_book))
            denied('42501',lambda:sql('SELECT * FROM webos_exchange.file_revision'))
            denied('42501',lambda:sql('SELECT webos_exchange.receipt(%s)',(receipt['id'],)))
        with actor(recipient):
            dest=write(book,project)
            denied('WF409',lambda:confirm(receipt,book,dest))
            bad=dict(receipt,manifestSHA256='0'*64)
            denied('WF409',lambda:receive(bad,[]))
            write(pdf,b'Already occupied')
            denied('WF409',lambda:receive(receipt,[]))
            denied('WF404',lambda:sql('SELECT * FROM webos_files.file_info(%s)',(csv,)))
            assert receipt['id'] in inbox()
            sql('SELECT webos_files.make_directory(%s)',([stem],))
            accepted=receive(receipt,[stem])
            assert len(accepted['acceptedFiles'])==2 and accepted['confirmedAt'] is None
            for path,raw,entry in zip((csv,pdf),(csv_bytes,pdf_bytes),accepted['acceptedFiles']):
                f=sql('SELECT * FROM webos_files.file_info(%s)',([stem,*path],)).fetchone()
                read=sql('SELECT webos_files.read_piece(%s,%s,%s,0,%s)',([stem,*path],*f[:2],len(raw))).fetchone()[0]
                assert read==raw and entry['acceptedRevision']==token(f) and entry['sha256']==hashlib.sha256(raw).hexdigest()
            assert receive(receipt,[])==accepted
            edited=json.loads(project)
            edited['doc']['name']='Reviewed delivery'
            accepted_book=write(book,json.dumps(edited).encode(),dest)
            denied('WF409',lambda:confirm(receipt,book,dest))
            ack=confirm(receipt,book,accepted_book)
            assert ack['reviewRevision']==token(accepted_book) and ack['reviewSHA256']==accepted_book[2]
            write(book,project,accepted_book)
            assert confirm(receipt,book,accepted_book)==ack
            denied('WF409',lambda:confirm(receipt,book,dest))
            denied('WF404',lambda:sql('SELECT * FROM webos_files.file_info(%s)',(note,)))
        with actor(sender):
            assert issue(files)==ack
        counts=sql("""SELECT (SELECT count(*) FROM webos_exchange.payload WHERE offer=%s),
            (SELECT count(*) FROM webos_exchange.received_file WHERE offer=%s),
            (SELECT count(*) FROM webos_exchange.acceptance WHERE offer=%s),
            (SELECT count(*) FROM webos_exchange.acknowledgement WHERE offer=%s)""",(receipt['id'],)*4).fetchone()
        assert counts==(2,2,1,1)
        db.rollback()
        print('Three non-owner sessions. Two immutable file copies, one acceptance and one acknowledged project edition. Wrong landlord, sender acceptance, modified manifest, occupied destination, stale source and stale acknowledgement refused.')
