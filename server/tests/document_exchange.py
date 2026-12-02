"""Exercise addressed copies and their acknowledgements using the restricted Files role."""
from base64 import b64encode
from contextlib import contextmanager
import hashlib
import json
import secrets
import time
from uuid import uuid4

import psycopg


def rehearse(database, project, csv_bytes, pdf_bytes, *, image=None, registered=False, retirement=False):
    if not database.startswith('webos_qa_'):
        raise ValueError('Disposable rehearsal database required')
    if retirement and (not registered or database != 'webos_qa_retired_business01'):
        raise ValueError('Use the isolated retirement restore with registered fixtures')
    with psycopg.connect(dbname=database) as db:
        sql=db.execute
        if registered:
            subjects = ['user:' + str(uuid4()) for _ in range(3)]
            for subject in subjects:
                sql('INSERT INTO webos_identity.account(subject,username,password_hash,created) VALUES(%s,%s,%s,1)',
                    (subject, 'qarecords' + uuid4().hex[:12], 'unusable'))
        else:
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
            if not registered:
                sql("INSERT INTO webos_files.app_preview VALUES ('records',%s) ON CONFLICT DO NOTHING",(s,))
        @contextmanager
        def actor(who, ready=True):
            with db.transaction():
                sql('SET LOCAL ROLE webos_live_files')
                assert sql('SELECT rolsuper,rolbypassrls FROM pg_roles WHERE rolname=current_user').fetchone()==(False,False)
                for k,v in zip(('subject','session','key_x','key_y','tree_epoch','admission_epoch'),(who,*sessions[who],*epochs)):
                    sql('SELECT set_config(%s,%s,true)',('webos_files.'+k,v))
                if ready and registered and sql('SELECT webos_files.open_home()').fetchone() == ('pending',):
                    sql("SELECT webos_files.finish_tree_home(ARRAY['Documents'])")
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

        def retire(subject):
            charge = str(uuid4())
            sql('SELECT webos_credit.finish_signup(%s)', (subject,))
            sql("SELECT webos_ledger.reserve_charge(%s,%s,9801,'Synthetic prior service')", (charge, subject))
            sql("SELECT webos_ledger.finish_charge(%s,%s,'posted')", (charge, subject))
            due, = sql('UPDATE webos_credit.account_lifetime SET paid_through='
                       'floor(extract(epoch FROM clock_timestamp()))-60 WHERE subject=%s RETURNING paid_through',
                       (subject,)).fetchone()
            with db.transaction():
                sql('SET LOCAL ROLE webos_live_renewal')
                assert sql('SELECT rolsuper,rolbypassrls FROM pg_roles WHERE rolname=current_user').fetchone()==(False,False)
                assert sql('SELECT webos_credit.process_due(%s,%s)', (subject, due)).fetchone() == ('retiring',)
                assert sql('SELECT webos_credit.process_due(%s,%s)', (subject, due)).fetchone() == ('skipped',)
                sql('RESET ROLE')

        if registered:
            with actor(sender):
                denied('42501', inbox)
            sql("INSERT INTO webos_files.released_app VALUES ('records')")
        if image is not None:
            rehearse_catalog(sql,actor,denied,inbox,subjects,project,csv_bytes,pdf_bytes,image,retire if retirement else None)
            db.rollback()
            return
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
        if retirement:
            retire(sender)
            sql('DELETE FROM webos_files.location WHERE subject=%s AND id=ANY(%s)',
                (sender,[entry[0] for entry in (base,note_rev,first,second)]))
            with actor(sender, ready=False):
                denied('42501', inbox)
            with actor(recipient):
                assert receive(receipt,[])==ack
                assert confirm(receipt,book,accepted_book)==ack
            with actor(other):
                assert receipt['id'] not in inbox()
                denied('42501',lambda:receive(receipt,[]))
            print('Named exchange retirement passed. Addressed copies and acknowledgement survived removal of the sender’s Files locations.')
        db.rollback()
        print('Three non-owner sessions. Two immutable file copies, one acceptance and one acknowledged project edition. Wrong landlord, sender acceptance, modified manifest, occupied destination, stale source and stale acknowledgement refused.')


def rehearse_catalog(sql,actor,denied,inbox,subjects,project,csv_bytes,pdf_bytes,image,retire=None):
    sender,recipient,other=subjects
    names=('WP-17.csv','WP-17.pdf','House04-leak.png')
    originals=tuple(zip(names,('text/csv','application/pdf','image/png'),(csv_bytes,pdf_bytes,image)))
    origin,destination=uuid4(),uuid4()
    tag=uuid4().hex
    nonce=uuid4()
    edited=json.loads(project)
    table=edited['doc']['tables'][0]
    attachment_field='fld99999999999997'
    table['fields'].append({'id':attachment_field,'name':'Original documents','type':'attachment','options':{}})
    rows=edited['records'][table['id']]
    entries=[]
    keys=[]
    for index,(name,media,body) in enumerate(originals,1):
        attachment=f'att{index:014d}'
        key=attachment+'/'+name
        path='bases/'+edited['doc']['id']+'/files/'+key
        keys.append(key)
        entries.append(dict(id=attachment,name=name,type=media,size=len(body),path=path))
        edited['attachments'][path]={'type':media,'base64':b64encode(body).decode()}
    rows[0]['c'][attachment_field]=entries
    digest=lambda body:hashlib.sha256(body).hexdigest()

    def save(item,doc,expected=None):
        raw=json.dumps(doc).encode() if isinstance(doc,dict) else doc
        return sql('SELECT * FROM webos_records.save_project(%s,%s,%s,%s)',
                   (item,'Records '+tag,expected,raw)).fetchone()

    def issue(selected=keys,edition=None,request=nonce):
        return sql('SELECT webos_records.issue_project_originals(%s,%s,%s,%s,%s,%s)',
                   (request,recipient,'House 04 · WO-17 · WP-17',origin,edition or base[2],selected)).fetchone()[0]

    def accept(offer,digest=None):
        return sql('SELECT webos_records.accept_project_originals(%s,%s)',
                   (offer['id'],digest or offer['manifestSHA256'])).fetchone()[0]

    def read(offer,pos):
        return sql('SELECT * FROM webos_records.read_project_original(%s,%s,%s)',
                   (offer['id'],offer['manifestSHA256'],pos)).fetchone()

    def acknowledge(offer,edition):
        return sql('SELECT webos_records.acknowledge_project_documents(%s,%s,%s,%s)',
                   (offer['id'],offer['manifestSHA256'],destination,edition)).fetchone()[0]

    with actor(sender):
        base=save(origin,edited)
        assert save(origin,edited)==base
        assert json.loads(sql('SELECT body FROM webos_records.open_project(%s,%s)',(origin,base[2])).fetchone()[0])==edited
        assert [row[0] for row in sql('SELECT * FROM webos_records.list_project_originals(%s,%s,%s)',
                                      (origin,base[2],keys[0]))]==keys[1:]
        denied('WF409',lambda:issue(['att00000000000009/unknown.pdf']))
        receipt=issue()
        assert receipt['originRevision']==base[2] and receipt['id'] in inbox()
        assert [(r['attachmentKey'],r['name'],r['sha256']) for r in receipt['files']]==[
            (key,name,digest(body)) for key,(name,_,body) in zip(keys,originals,strict=True)]
        assert issue()==receipt
        denied('WF409',lambda:issue(list(reversed(keys))))
        denied('42501',lambda:accept(receipt))
        denied('42501',lambda:read(receipt,1))
        assert 'acceptedAt' in receipt and receipt['acceptedAt'] is None
        edited['doc']['name']='Changed after offering'
        current=save(origin,edited,base[2])
        assert current[2]!=base[2] and issue()==receipt
        denied('WF409',lambda:issue(request=uuid4()))
        named=issue(edition=current[2],request=uuid4())
        if retire is not None:
            pending=issue(edition=current[2],request=uuid4())
        denied('WF409',lambda:save(origin,edited,base[2]))
    with actor(other):
        collision=save(uuid4(),project)
        assert 'Records '+tag==collision[1] and receipt['id'] not in inbox()
        denied('WF404',lambda:sql('SELECT * FROM webos_records.open_project(%s,NULL)',(origin,)))
        denied('42501',lambda:accept(receipt))
        denied('42501',lambda:read(receipt,1))
        denied('42501',lambda:sql('SELECT * FROM webos_exchange.original'))
        denied('42501',lambda:sql('SELECT * FROM webos_exchange.payload_info'))
    with actor(recipient):
        dest=save(destination,project)
        assert receipt['id'] in inbox()
        denied('WF409',lambda:acknowledge(receipt,dest[2]))
        denied('WF409',lambda:read(receipt,1))
        denied('WF409',lambda:accept(receipt,'0'*64))
        accepted=accept(receipt)
        assert accept(receipt)==accepted and accepted['acceptedAt'] and accepted['acceptedFiles']==[]
        for position,(name,_,body) in enumerate(originals,1):
            assert read(receipt,position)==(name,digest(body),body)
            denied('WF404',lambda:sql('SELECT * FROM webos_files.file_info(%s)',([name],)))
        denied('WF404',lambda:read(receipt,4))
        review=json.loads(project)
        review['doc']['name']='Reviewed catalog receipt'
        changed=dict(review,doc=dict(review['doc'],id='app00000000000009'))
        denied('22023',lambda:save(destination,changed,dest[2]))
        saved=save(destination,review,dest[2])
        denied('WF409',lambda:acknowledge(receipt,dest[2]))
        ack=acknowledge(receipt,saved[2])
        assert (ack['reviewRevision'],ack['reviewSHA256'])==(saved[2],saved[3])
        save(destination,project,saved[2])
        assert acknowledge(receipt,saved[2])==ack
        denied('WF409',lambda:acknowledge(receipt,dest[2]))
        folder=['Catalog transfer '+tag]
        sql('SELECT webos_files.make_directory(%s)',(folder,))
        optional,=sql('SELECT webos_records.receive_documents(%s,%s,%s)',
                       (named['id'],named['manifestSHA256'],folder)).fetchone()
        for (name,_,body),entry in zip(originals,optional['acceptedFiles'],strict=True):
            assert entry['name']==name and entry['sha256']==digest(body)
    with actor(sender):
        assert issue()==ack
    assert sql('''SELECT count(*) FROM webos_exchange.original o
                  JOIN webos_exchange.file_revision r ON r.revision=o.source
                  WHERE (r.owner_subject,r.item)=(%s,%s) AND o.digest=ANY(%s)''',
               (sender, origin, [digest(body) for _,_,body in originals])).fetchone()==(6,)
    assert sql('SELECT count(*) FROM webos_exchange.received_file WHERE offer=%s',(receipt['id'],)).fetchone()==(0,)
    if retire is not None:
        retire(sender)
        sql('DELETE FROM webos_files.app_project WHERE (subject,id)=(%s,%s)', (sender,origin))
        # Model issuance of the same login name to a new immutable subject.
        sender_name, = sql('SELECT username FROM webos_identity.account WHERE subject=%s', (sender,)).fetchone()
        sql('UPDATE webos_identity.account SET username=%s WHERE subject=%s',
            ('retired'+uuid4().hex[:12], sender))
        sql('UPDATE webos_identity.account SET username=%s WHERE subject=%s',
            (sender_name, other))
        with actor(sender, ready=False):
            denied('42501', inbox)
        with actor(recipient):
            assert receipt['id'] in inbox() and pending['id'] in inbox()
            assert acknowledge(receipt,saved[2]) == ack
            for position,(name,_,body) in enumerate(originals,1):
                assert read(receipt,position) == (name,digest(body),body)
            assert accept(pending)['originRevision'] == current[2]
            assert read(pending,1) == (names[0],digest(csv_bytes),csv_bytes)
        with actor(other):
            assert receipt['id'] not in inbox() and pending['id'] not in inbox()
            denied('42501', lambda: read(receipt,1))
            denied('42501', lambda: accept(pending))
        print('Catalog exchange retirement passed. Accepted and pending deliveries remained addressed by subject after sender expiry and simulated name reuse.')
    print('Catalog exchange passed. Three exact originals, one acceptance, an immutable review receipt, stale and unrelated account denials, and an optional My Files copy.')
