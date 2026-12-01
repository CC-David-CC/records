"""Exercise delegated Records work through production-role functions in a disposable PostgreSQL clone."""
import base64
import copy
import hashlib
import json
import os
import re
import secrets
import sys
import time
import uuid
import psycopg


def verify(database, opening, *, generated=False, catalog=False):
    fixture = 'catalog' if catalog else 'generated' if generated else 'team_'
    assert re.fullmatch(r'webos_qa_records_'+fixture+r'\d{2}', database) or (
        generated and re.fullmatch(r'webos_qa_records_catalog\d{2}',database))
    db=psycopg.connect(dbname=database)
    sql=db.execute
    checks=[]
    def actor():
        subject='user:'+str(uuid.uuid4())
        sid=str(uuid.uuid4())
        keys=[secrets.token_urlsafe(32) for _ in range(2)]
        sql('INSERT INTO webos_identity.account(subject,username,password_hash,created) VALUES(%s,%s,%s,1)',
            (subject,'qateam'+uuid.uuid4().hex[:12],'unusable'))
        sql('INSERT INTO webos_identity.registered_session VALUES(%s,%s,%s,0,%s,%s,%s)',
            (secrets.token_urlsafe(32),sid,subject,int(time.time())+600,*keys))
        sql('INSERT INTO webos_teams.enrolled VALUES(%s)',(subject,))
        sql("INSERT INTO webos_files.app_preview VALUES('records',%s)",(subject,))
        return (subject,sid,*keys)
    def signin(person):
        sql('RESET ROLE');sql('SET LOCAL ROLE webos_live_files')
        assert sql('SELECT rolsuper,rolbypassrls FROM pg_roles WHERE rolname=current_user').fetchone()==(False,False)
        for name,v in zip(('subject','session','key_x','key_y','tree_epoch','admission_epoch'),(*person,*epochs),strict=True):
            sql('SELECT set_config(%s,%s,true)',('webos_files.'+name,v))
        if sql('SELECT webos_files.open_home()').fetchone()==('pending',):sql("SELECT webos_files.finish_tree_home(ARRAY['Documents'])")
    def reject(label,code,func):
        try:
            with db.transaction():func()
        except psycopg.Error as e:assert e.sqlstate==code,(label,e.sqlstate,str(e))
        else:raise AssertionError(label)
        checks.append(label)
    def one(statement,*params):
        return sql(statement,params).fetchone()[0]
    def file_state(path):
        return sql('SELECT * FROM webos_files.file_info(%s)',([path],)).fetchone()
    def rev(row):return str(row[0])+'.'+str(row[1])
    def save(name,document,old=None):
        body=json.dumps(document,indent=2).encode()
        return sql('SELECT * FROM webos_files.accept_file(%s,%s,%s,%s,%s)',
            ([name],old[2] if old else None,body,hashlib.sha256(body).hexdigest(),rev(old) if old else None)).fetchone()
    def share(level,version=None,subject=None):
        return one("SELECT webos_teams.share_document('records',%s,%s,%s,%s,%s)",team,[name],version or rev(file_state(name)),subject or worker[0],level)
    def take(project,filename,key):return one("SELECT webos_teams.take_document('records',%s,%s,%s,%s)",team,project,filename,key)
    def submit(project,filename,local,base):return one("SELECT webos_teams.submit_document('records',%s,%s,%s,%s,%s)",team,project,[filename],local,base)
    try:
        manager,worker,other=actor(),actor(),actor()
        epochs=sql('SELECT t.epoch::text,a.epoch::text FROM webos_files.tree_authority t CROSS JOIN webos_files.admission_authority a').fetchone()
        if catalog:
            verify_catalog(sql,one,signin,reject,checks,opening,manager,worker,other)
            return checks
        team=uuid.uuid4(); name='Vale.records'; personal='Worker.records'
        signin(manager)
        one('SELECT webos_teams.create_business(%s,%s)',team,'Vale Homes')
        home=save(name,opening)
        private=save('Private.records',opening)
        reject('grant needs current membership','42501',lambda:share('read'))
        one('SELECT webos_teams.set_worker(%s,%s,true)',team,worker[0])
        target=share('read')
        assert share('read')==target
        assert one("SELECT count(*) FROM webos_teams.document_grants('records',%s,%s)",team,[name])==1
        signin(other)
        assert sql("SELECT * FROM webos_teams.documents('records')").fetchall()==[]
        reject('separate subject cannot collect the shared project','42501',lambda:take(target,personal,uuid.uuid4()))
        signin(worker)
        assert sql("SELECT name,permission FROM webos_teams.documents('records')").fetchall()==[(name,'read')]
        reject('worker cannot inspect manager grants','42501',lambda:one("SELECT count(*) FROM webos_teams.document_grants('records',%s,%s)",team,[name]))
        reject('ordinary runtime cannot read working-copy tables','42501',lambda:sql('TABLE webos_teams.working_copy'))
        request=uuid.uuid4()
        item=take(target,personal,request)
        assert take(target,personal,request)==item
        reject('changed copy request refused','WF409',lambda:take(target,'Another.records',request))
        reject('filename collision preserves working copy','WF409',lambda:take(target,personal,uuid.uuid4()))
        original=file_state(personal)
        assert original[0]==item and original[2]==home[2]
        assert json.loads(one('SELECT webos_records.open_native(%s,%s,%s)',[personal],item,1))==opening
        reject('worker cannot open a private manager base','WF404',lambda:one('SELECT webos_records.open_native(%s,%s,%s)',['Private.records'],private[0],1))
        edited=copy.deepcopy(opening);edited['doc']['name']='Worker amendment'
        change=save(personal,edited,original)
        reject('reader cannot submit their saved edit','42501',lambda:submit(target,personal,rev(change),rev(home)))
        signin(manager);share('edit')
        signin(worker)
        accepted=submit(target,personal,rev(change),rev(home))
        assert accepted==str(home[0])+'.2'
        assert submit(target,personal,rev(change),rev(home))==accepted
        # The accepted manager revision already contains these bytes.
        assert submit(target,personal,rev(change),accepted)==accepted
        assert submit(target,personal,rev(change),accepted)==accepted
        checks.append('unchanged-byte submission returns the current edition on retry')
        own=save('Ordinary copy.records',edited)
        reject('an unlinked personal copy cannot update the shared file','42501',lambda:submit(target,'Ordinary copy.records',rev(own),accepted))
        signin(manager)
        after=file_state(name)
        assert rev(after)==accepted and after[2]==change[2]
        sql('SELECT webos_files.change_location(%s,%s,%s,%s)',([name],after[2],['Documents','Renamed.records'],accepted))
        signin(worker)
        assert sql("SELECT name FROM webos_teams.documents('records')").fetchall()==[('Renamed.records',)]
        signin(manager)
        sql('SELECT webos_files.change_location(%s,%s,%s,%s)',(['Documents','Renamed.records'],after[2],[name],accepted))
        checks.append('project grants follow a move and rename')
        newer=copy.deepcopy(edited);newer['doc']['name']='Manager correction'
        now=save(name,newer,after)
        signin(worker)
        assert submit(target,personal,rev(change),rev(home))==accepted
        pending=copy.deepcopy(edited);pending['doc']['name']='Unsubmitted worker edit'
        draft=save(personal,pending,change)
        reject('concurrent manager change preserves draft','WF409',lambda:submit(target,personal,rev(draft),accepted))
        assert json.loads(one('SELECT webos_records.open_native(%s,%s,%s)',[personal],item,draft[1]))==pending
        assert submit(target,personal,rev(change),rev(home))==accepted
        checks.append('original submission receipt survives later local and manager edits')
        recovered=take(target,'Latest.records',uuid.uuid4())
        assert json.loads(one('SELECT webos_records.open_native(%s,%s,1)',['Latest.records'],recovered))==newer
        checks.append('latest shared edition and separate unsent worker edit both recoverable')
        sql('RESET ROLE')
        sql("DELETE FROM webos_files.app_preview WHERE app='records' AND subject=%s",(manager[0],))
        signin(worker)
        assert not sql("SELECT * FROM webos_teams.documents('records')").fetchall()
        reject('withdrawn owner enrollment stops copies','42501',lambda:take(target,'Withdrawn.records',uuid.uuid4()))
        sql('RESET ROLE')
        sql("INSERT INTO webos_files.app_preview VALUES('records',%s)",(manager[0],))
        signin(manager);share('none');signin(worker)
        assert sql("SELECT * FROM webos_teams.documents('records')").fetchall()==[]
        reject('revocation stops new copies','42501',lambda:take(target,'Blocked.records',uuid.uuid4()))
        reject('revocation stops updates and retries','42501',lambda:submit(target,personal,rev(draft),accepted))
        assert json.loads(one('SELECT webos_records.open_native(%s,%s,%s)',[personal],item,draft[1]))==pending
        signin(manager);share('edit')
        fresh=copy.deepcopy(newer)
        old_prefix=f"bases/{fresh['doc']['id']}/files/"
        fresh['doc']['id']='app123456789ABCDE'
        new_prefix=f"bases/{fresh['doc']['id']}/files/"
        fresh['attachments']={new_prefix+path.removeprefix(old_prefix):data for path,data in fresh['attachments'].items()}
        for table in fresh['doc']['tables']:
            for field in (f for f in table['fields'] if f['type']=='attachment'):
                for row in fresh['records'][table['id']]:
                    for attachment in row['c'].get(field['id']) or []:
                        for attr in ('path','thumb'):
                            if attachment.get(attr):
                                attachment[attr]=new_prefix+attachment[attr].removeprefix(old_prefix)
        replaced=save(name,fresh,now)
        signin(worker)
        assert not sql("SELECT * FROM webos_teams.documents('records')").fetchall()
        reject('different project identity cannot inherit a grant','42501',lambda:take(target,'Replaced.records',uuid.uuid4()))
        signin(manager);save(name,newer,replaced)
        one('SELECT webos_teams.set_worker(%s,%s,false)',team,worker[0])
        one('SELECT webos_teams.set_worker(%s,%s,true)',team,worker[0])
        signin(worker);assert not sql("SELECT * FROM webos_teams.documents('records')").fetchall()
        checks.append('removing and readding a worker does not restore grants')
        sql('RESET ROLE')
        receipts=sql("""SELECT base.ordinal,accepted.ordinal,r.actor,submitted.ordinal,r.digest FROM webos_teams.submission c
            JOIN webos_exchange.file_revision base ON c.base=base.revision
            JOIN webos_exchange.file_revision accepted ON c.accepted=accepted.revision
            JOIN webos_exchange.file_revision submitted ON c.proposed=submitted.revision
            JOIN webos_files.revision r ON (r.subject,r.id,r.ordinal)=(accepted.owner_subject,accepted.item,accepted.ordinal)
            WHERE base.owner_subject=%s AND submitted.owner_subject=%s ORDER BY base.ordinal""",(manager[0],worker[0])).fetchall()
        assert receipts==[(1,2,worker[0],2,change[2]),(2,2,worker[0],2,change[2])]
        checks.append('one changed revision, one no-change decision and the actual worker as revision actor')
        if generated:
            missing=copy.deepcopy(opening)
            missing['attachments'].pop(next(iter(missing['attachments'])))
            malformed=copy.deepcopy(opening)
            malformed['doc']['unclassifiedList']=[]
            signin(manager)
            reject('Missing attachment rolls back the generated edition','22023',lambda:save('Invalid attachment.records',missing))
            reject('Nested metadata requires its own relation','22023',lambda:save('Invalid metadata.records',malformed))
            sql('RESET ROLE')
            assert one('''SELECT count(*) FROM webos_files.revision r WHERE (r.subject,r.id,r.ordinal)=(%s,%s,2)
                AND r.codec='records/1-json-1' AND r.opaque_digest IS NULL AND NOT EXISTS
                (SELECT FROM webos_files.content b WHERE b.digest=r.digest)''',manager[0],home[0])==1
            checks.append('Generated manager revision has no serialized project blob')

            # Seed two accepted opaque Files editions through the old API path.
            # Closing the transaction restores the codec and removes test data.
            sql("DELETE FROM webos_files.project_extension WHERE extension='.records'")
            legacy_name='Predating owner.records'
            legacy_draft='Predating worker.records'
            signin(manager)
            old=save(legacy_name,opening)
            legacy_target=one("SELECT webos_teams.share_document('records',%s,%s,%s,%s,'edit')",
                              team,[legacy_name],rev(old),worker[0])
            signin(worker)
            draft_item=take(legacy_target,legacy_draft,uuid.uuid4())
            local=file_state(legacy_draft)
            assert local[0]==draft_item and local[2]==old[2]
            proposal=copy.deepcopy(opening)
            proposal['doc']['name']='Earlier inspection draft'
            draft=save(legacy_draft,proposal,local)
            sql('RESET ROLE')
            sql("INSERT INTO webos_files.project_extension VALUES('.records','records/1-json-1')")
            signin(worker)
            converted=submit(legacy_target,legacy_draft,rev(draft),rev(old))
            assert converted==f'{old[0]}.2'
            assert submit(legacy_target,legacy_draft,rev(draft),rev(old))==converted
            assert submit(legacy_target,legacy_draft,rev(draft),converted)==converted
            assert file_state(legacy_draft)==draft
            checks.append('An earlier working copy publishes once and stays byte-identical in the worker’s Files')
            signin(manager)
            accepted=file_state(legacy_name)
            body=one('SELECT webos_files.open_generated(%s,%s,%s)',[legacy_name],*accepted[:2])
            assert rev(accepted)==converted and accepted[2]==hashlib.sha256(body).hexdigest()!=draft[2]
            assert json.loads(body)==proposal
            sql('RESET ROLE')
            assert one('''SELECT count(*) FROM webos_files.revision r WHERE (r.subject,r.id,r.ordinal,r.actor)=(%s,%s,2,%s)
                AND r.codec='records/1-json-1' AND r.opaque_digest IS NULL AND NOT EXISTS
                (SELECT FROM webos_files.content b WHERE b.digest=r.digest)''',manager[0],old[0],worker[0])==1
            assert one('SELECT webos_files.revision_bytes(%s,%s,1)',manager[0],old[0])==json.dumps(opening,indent=2).encode()
            assert one('SELECT webos_files.revision_bytes(%s,%s,2)',worker[0],draft[0])==json.dumps(proposal,indent=2).encode()
            checks.append('Earlier owner bytes still match and accepted semantic conversion keeps the worker actor')
            sql('SET CONSTRAINTS ALL IMMEDIATE')
        return checks
    finally:
        db.rollback();db.close()


def verify_catalog(sql,one,signin,reject,checks,opening,manager,worker,other):
    team,owner_item=uuid.uuid4(),uuid.uuid4()
    def save(item,title,doc,expected=None):
        return sql('SELECT * FROM webos_records.save_project(%s,%s,%s,%s)',
                   (item,title,expected,json.dumps(doc).encode())).fetchone()
    def share(level,expected):
        return one("SELECT webos_teams.share_app_document('records',%s,%s,%s,%s,%s)",
                   team,owner_item,expected,worker[0],level)
    def collect(name='Vale working copy',request=None):
        return one("SELECT webos_teams.take_app_document('records',%s,%s,%s,%s)",
                   team,target,name,request or uuid.uuid4())
    def submit(item,local,base):
        return one("SELECT webos_teams.submit_app_document('records',%s,%s,%s,%s,%s)",team,target,item,local,base)
    def read(item,revision=None):
        return sql('SELECT * FROM webos_records.open_project(%s,%s)',(item,revision)).fetchone()

    signin(manager)
    one('SELECT webos_teams.create_business(%s,%s)',team,'Vale Homes')
    base=save(owner_item,'Vale Records',opening)
    reject('current membership is required','42501',lambda:share('read',base[2]))
    one('SELECT webos_teams.set_worker(%s,%s,true)',team,worker[0])
    target=share('read',base[2])
    assert share('read',base[2])==target
    assert sql("SELECT * FROM webos_teams.app_document_grants('records',%s,%s)",(team,owner_item)).fetchall()==[(worker[0],'read')]
    signin(other)
    assert not sql("SELECT * FROM webos_teams.document_sources('records')").fetchall()
    reject('unrelated account cannot collect a known team project','42501',collect)
    reject('unrelated account cannot open the catalog ID','WF404',lambda:read(owner_item))
    signin(worker)
    assert sql("SELECT name,permission,catalog FROM webos_teams.document_sources('records')").fetchall()==[('Vale Records','read',True)]
    request=uuid.uuid4()
    item=collect(request=request)
    assert item==collect(request=request)
    reject('working copy retry cannot change its title','WF409',lambda:collect('Other title',request))
    worker_copy=read(item)
    assert worker_copy[3]==base[3] and json.loads(worker_copy[5])==opening
    assert sql("SELECT project,base_revision,permission FROM webos_teams.app_document_copy('records',%s)",(item,)).fetchone()==(target,base[2],'read')
    edited=copy.deepcopy(opening);edited['doc']['name']='Assigned worker amendment'
    draft=save(item,'Vale working copy',edited,worker_copy[2])
    reject('read grant cannot submit a changed copy','42501',lambda:submit(item,draft[2],base[2]))
    signin(manager);share('edit',base[2]);signin(worker)
    accepted=submit(item,draft[2],base[2])
    assert accepted==f'{owner_item}.2' and submit(item,draft[2],base[2])==accepted
    assert submit(item,draft[2],accepted)==accepted
    other_copy=save(uuid.uuid4(),'Unrelated personal copy',edited)
    reject('unrelated personal copy cannot submit','42501',lambda:submit(other_copy[0],other_copy[2],accepted))
    signin(manager)
    received=read(owner_item,accepted)
    assert received[3]==draft[3] and json.loads(received[5])==edited
    newer=copy.deepcopy(edited);newer['doc']['name']='Accepted manager correction'
    current=save(owner_item,'Vale Records renamed',newer,accepted)
    signin(worker)
    assert sql("SELECT name,permission FROM webos_teams.document_sources('records')").fetchall()==[('Vale Records renamed','edit')]
    pending=copy.deepcopy(edited);pending['doc']['name']='Local worker edit'
    latest=save(item,'Vale working copy',pending,draft[2])
    reject('stale base preserves newer project and local draft','WF409',lambda:submit(item,latest[2],accepted))
    assert json.loads(read(item)[5])==pending and json.loads(read(collect('Fresh'))[5])==newer
    signin(manager);share('none',current[2]);signin(worker)
    assert not sql("SELECT * FROM webos_teams.document_sources('records')").fetchall()
    reject('revoked grant rejects new copies','42501',collect)
    reject('revoked grant rejects an accepted retry','42501',lambda:submit(item,draft[2],base[2]))
    assert json.loads(read(item)[5])==pending
    signin(manager);share('edit',current[2])
    one('SELECT webos_teams.set_worker(%s,%s,false)',team,worker[0])
    one('SELECT webos_teams.set_worker(%s,%s,true)',team,worker[0])
    signin(worker)
    assert not sql("SELECT * FROM webos_teams.document_sources('records')").fetchall()
    sql('RESET ROLE')
    assert one('''SELECT count(*) FROM webos_files.revision WHERE (subject,id,ordinal,actor)=(%s,%s,2,%s)
                  AND opaque_digest IS NULL AND codec='records/1-json-1' ''',manager[0],owner_item,worker[0])==1
    assert not one('SELECT EXISTS(SELECT FROM webos_files.location WHERE id=ANY(%s))',[owner_item,item])
    checks.extend(['Catalog working copy and accepted edit share the same canonical bytes',
                   'Approval and retry retained exact actor and revision',
                   'Catalog titles can change while grants stay with the project',
                   'Withdrawal and re-enrollment require an explicit new grant'])

if __name__=='__main__':
    results=verify(sys.argv[1],json.loads(base64.b64decode(os.environ['WEBOS_TEAM_RECORDS'])))
    print(json.dumps({'passed':len(results),'checks':results},indent=2))
