"""Native Records projects and addressed documents over the signed WebOS Files gateway."""
import base64
import json
import re
from datetime import date
from uuid import UUID

from aiohttp import web
import psycopg

from webos_storage.team_projects import TEAM_CATALOG_FIELDS, TEAM_FIELDS, dispatch_project
from webos_storage.policy import Denied, exact, integer, parts

MAX_PROJECT_BYTES = 32 * 1024 * 1024
PROJECT_FIELDS = {
    'project-list': ('after',),
    'project-open': ('project','expectedRevision'),
    'project-save': ('project','title','expectedRevision','data'),
}
EXCHANGE_FIELDS = {
    'deliveries': ('after',),
    'offer-documents': ('requestId','recipient','label','path','revision','files'),
    'receive-documents': ('offer','manifestSHA256','folder'),
    'acknowledge-documents': ('offer','manifestSHA256','path','revision'),
    'project-originals': ('project','revision','after'),
    'offer-project-originals': ('requestId','recipient','label','project','revision','originals'),
    'accept-project-originals': ('offer','manifestSHA256'),
    'read-project-original': ('offer','manifestSHA256','position'),
    'acknowledge-project-documents': ('offer','manifestSHA256','project','revision'),
}
PROGRAM_FIELDS = {
    'aid-list': (), 'aid-open': ('program',), 'aid-tasks': ('kind',),
    'aid-source-options': ('business','kind','project','revision'),
    'aid-publish': ('target','business','kind','title','day','capacity','instructions','project','revision','first','second'),
    'aid-request-service': ('target','program','participant','quantity','details'),
    'aid-decide': ('request','target','approved','reason'), 'aid-allocation-options': ('request',),
    'aid-allocate': ('request','target','shift','student'), 'aid-cancel': ('request','target','reason'),
    'aid-confirm': ('request','target','kind','findings'),
}
PROGRAM_READS = ('aid-list','aid-open','aid-tasks','aid-source-options','aid-allocation-options')
PROGRAM_TEXT = {'title':160,'instructions':1000,'participant':120,'details':500,'reason':500,'findings':500}
PROGRAM_ERRORS = {'CP403':web.HTTPForbidden,'CP409':web.HTTPConflict,'CP422':web.HTTPUnprocessableEntity}
CREDENTIAL_FIELDS = {
    'credential-list': ('after',),
    'credential-submit': ('target', 'business', 'scope', 'kind', 'issuer', 'issued', 'expires', 'prior', 'path', 'proof'),
    'credential-original': ('credential',),
    'credential-contracts': ('credential', 'book', 'bookRevision'),
    'credential-decide': ('credential', 'target', 'proof', 'approved', 'note', 'book', 'bookRevision', 'agreement'),
}
CREDENTIAL_WRITES = ('credential-submit', 'credential-decide')


def read_native_project(db, names, item, ordinal):
    model, = db.execute('SELECT webos_records.open_native(%s,%s,%s)', (names, item, ordinal)).fetchone()
    return model


def identifier(value):
    if not isinstance(value,str) or str(UUID(value)) != value:
        raise Denied('Invalid delivery identifier')
    return value


def revision(value):
    if not isinstance(value,str) or not re.fullmatch(r'[0-9a-f-]{36}\.[1-9][0-9]{0,18}',value):
        raise Denied('Expected an accepted Records revision')
    identifier(value.split('.',1)[0])
    return value


def original_key(value):
    if not isinstance(value,str) or not re.fullmatch(r'att[A-Za-z0-9]{14}/[^/\\\x00-\x1f\x7f]{1,255}',value):
        raise Denied('Choose an original attachment')
    return value


def accepted_project(request, field='revision'):
    item = identifier(request['project'])
    edition = revision(request[field])
    if not edition.startswith(item + '.'):
        raise Denied('The revision must identify the selected project')
    return item, edition


def project_receipt(row):
    item,title,edition,digest,size = row[:5]
    return {'id':str(item),'title':title,'acceptedRevision':edition,'sha256':digest,'bytes':size}


def program_value(request, field):
    value = request[field]
    if field in ('target','business','program','project','request','shift'):
        try:
            return UUID(identifier(value))
        except ValueError:
            raise Denied('Choose a program record') from None
    if field == 'revision':
        return accepted_project(request)[1]
    if field == 'kind' and value in ('care','supplies'):
        return value
    if field == 'day' and isinstance(value,str) and re.fullmatch(r'[0-9]{4}-[0-9]{2}-[0-9]{2}',value):
        try:
            return date.fromisoformat(value)
        except ValueError:
            raise Denied('Choose a valid service date') from None
    if field in ('capacity','quantity','approved'):
        return integer(value,0 if field == 'approved' else 1,10_000)
    if field == 'student' and value is None:
        return None
    if field in ('first','second','student') and isinstance(value,str) and (
            re.fullmatch(r'[A-Za-z0-9_-]{1,128}',value) or field == 'first' and value == '@primary'):
        return value
    if field in PROGRAM_TEXT and isinstance(value,str) and len(value) <= PROGRAM_TEXT[field] and '\x00' not in value:
        cleaned = value.strip()
        if cleaned or field == 'details':
            return cleaned
    raise Denied('Check the community program form')


def program_request(store, principal, request):
    operation = request['operation']
    fields = PROGRAM_FIELDS[operation]
    exact(request, ('resource','operation',*fields))
    args = tuple(program_value(request,field) for field in fields)
    command = operation.replace('-', '_')
    placeholders = ','.join('%s' for _ in fields)
    transaction = store.tree if operation in PROGRAM_READS else store.mutation
    try:
        with transaction(principal) as db:
            result, = db.execute(f'SELECT webos_records.{command}({placeholders})',args).fetchone()
    except psycopg.Error as error:
        response = PROGRAM_ERRORS.get(error.sqlstate)
        if response is None:
            raise
        raise response(text=error.diag.message_primary) from error
    return result


def credential_value(request, field):
    value = request[field]
    if field in ('after','prior','book','bookRevision','agreement') and value is None:
        return None
    if field in ('after','target','business','scope','prior','credential','book'):
        return UUID(identifier(value))
    if field in ('proof','bookRevision'):
        edition = revision(value)
        if field == 'bookRevision' and not edition.startswith(identifier(request['book']) + '.'):
            raise Denied('Choose the accepted Contracts edition')
        return edition
    if field in ('issued','expires') and isinstance(value,str) and re.fullmatch(r'\d{4}-\d{2}-\d{2}',value):
        return date.fromisoformat(value)
    if field == 'approved' and type(value) is bool:
        return value
    if field == 'path':
        return list(parts(value))
    if field == 'kind' and isinstance(value,str):
        value = value.strip().lower()
        if re.fullmatch(r'[a-z0-9][a-z0-9 -]{0,79}',value):
            return value
    if field == 'agreement' and isinstance(value,str) and re.fullmatch(r'[A-Za-z0-9_-]{1,64}',value):
        return value
    if field in ('issuer','note') and isinstance(value,str) and '\x00' not in value:
        cleaned = value.strip()
        if 1 <= len(cleaned) <= (120 if field == 'issuer' else 500):
            return cleaned
    raise Denied('Review the credential form')


def credential_request(store, principal, request):
    operation = request['operation']
    fields = CREDENTIAL_FIELDS[operation]
    exact(request, ('resource','operation',*fields))
    args = tuple(credential_value(request,field) for field in fields)
    statement = 'SELECT webos_records.' + operation.replace('-','_') + '(' + ','.join('%s' for _ in fields) + ')'
    transaction = store.mutation if operation in CREDENTIAL_WRITES else store.tree
    try:
        with transaction(principal) as db:
            result, = db.execute(statement,args).fetchone()
    except psycopg.Error as error:
        if error.sqlstate == 'WC422':
            raise web.HTTPUnprocessableEntity(text=error.diag.message_primary) from error
        raise
    return result


def project_request(store,principal,request):
    op = request['operation']
    exact(request, ('operation','resource',*PROJECT_FIELDS[op]))
    if op == 'project-list':
        after = request['after']
        with store.tree(principal) as db:
            rows = db.execute('SELECT * FROM webos_records.list_projects(%s)',
                              (None if after is None else identifier(after),)).fetchall()
        return {'projects':[project_receipt(r) for r in rows[:64]],'next':str(rows[63][0]) if len(rows)>64 else None}
    item, expected = identifier(request['project']), request['expectedRevision']
    if expected is not None:
        item, expected = accepted_project(request, 'expectedRevision')
    if op == 'project-open':
        with store.tree(principal) as db:
            row = db.execute('SELECT * FROM webos_records.open_project(%s,%s)',(item,expected)).fetchone()
        return {**project_receipt(row),'data':base64.b64encode(row[5]).decode('ascii')}
    title, encoded = request['title'], request['data']
    if not isinstance(title,str) or not 1<=len(title)<=120 or title!=title.strip():
        raise Denied('Enter a Records project name')
    if not isinstance(encoded,str) or not 0<len(encoded)<=4*((MAX_PROJECT_BYTES+2)//3):
        raise Denied('Expected a bounded Records project')
    try:
        data = base64.b64decode(encoded,validate=True)
    except ValueError:
        raise Denied('Invalid Records project encoding') from None
    with store.mutation(principal) as db:
        row = db.execute('SELECT * FROM webos_records.save_project(%s,%s,%s,%s)',(item,title,expected,data)).fetchone()
    return project_receipt(row)


def dispatch(store, principal, request):
    operation = request.get('operation')
    if request.get('resource') != 'records' or not isinstance(operation,str):
        raise Denied('Unknown Records command')
    if operation in TEAM_FIELDS or operation in TEAM_CATALOG_FIELDS:
        return dispatch_project(store,principal,request,app='records',catalog_projects=True)
    if operation in PROJECT_FIELDS:
        return project_request(store,principal,request)
    if operation in PROGRAM_FIELDS:
        return program_request(store,principal,request)
    if operation in CREDENTIAL_FIELDS:
        return credential_request(store,principal,request)
    if operation not in EXCHANGE_FIELDS:
        raise Denied('Unknown Records command')
    exact(request, ('operation','resource',*EXCHANGE_FIELDS[operation]))
    with store.tree(principal) as db:
        if operation == 'deliveries':
            after = request['after']
            rows = db.execute('SELECT * FROM webos_records.document_deliveries(%s)',
                              (None if after is None else identifier(after),)).fetchall()
            return {'deliveries':[r[0] for r in rows[:50]], 'after':rows[49][0]['id'] if len(rows)>50 else None}
        if operation == 'project-originals':
            item,edition = accepted_project(request)
            after = request['after']
            rows = db.execute('SELECT * FROM webos_records.list_project_originals(%s,%s,%s)',
                              (item,edition,None if after is None else original_key(after))).fetchall()
            return {'originals':[dict(key=k,name=n,sha256=d,size=s) for k,n,d,s in rows[:64]],
                    'after':rows[63][0] if len(rows)>64 else None}
        if operation in ('offer-documents','offer-project-originals'):
            recipient = request['recipient']
            if not isinstance(recipient,str) or not recipient.startswith('user:'):
                raise Denied('An immutable recipient account is required')
            identifier(recipient[5:])
            label = request['label']
            if not isinstance(label,str) or not 1<=len(label)<=160 or label!=label.strip():
                raise Denied('Enter a delivery title')
            if operation == 'offer-project-originals':
                item,edition = accepted_project(request)
                originals = request['originals']
                if not isinstance(originals,list) or not 1<=len(originals)<=16:
                    raise Denied('Choose between one and sixteen originals')
                keys = [original_key(value) for value in originals]
                if len(set(keys))!=len(keys):
                    raise Denied('Choose distinct originals')
                result, = db.execute('SELECT webos_records.issue_project_originals(%s,%s,%s,%s,%s,%s)',
                    (identifier(request['requestId']),recipient,label,item,edition,keys)).fetchone()
                return {'delivery':result}
            items = request['files']
            if not isinstance(items,list) or not 1<=len(items)<=16:
                raise Denied('Choose between one and sixteen documents')
            documents=[]
            for item in items:
                exact(item,('path','revision'))
                documents.append({'path':list(parts(item['path'])),'revision':revision(item['revision'])})
            result, = db.execute('SELECT webos_records.issue_documents(%s,%s,%s,%s,%s,%s::jsonb)',
                (identifier(request['requestId']),recipient,label,list(parts(request['path'])),revision(request['revision']),
                 json.dumps(documents))).fetchone()
        else:
            offer = identifier(request['offer'])
            digest = request['manifestSHA256']
            if not isinstance(digest,str) or not re.fullmatch('[0-9a-f]{64}',digest):
                raise Denied('Expected a delivery manifest digest')
            if operation == 'receive-documents':
                result, = db.execute('SELECT webos_records.receive_documents(%s,%s,%s)',
                                     (offer,digest,list(parts(request['folder'])))).fetchone()
            elif operation == 'accept-project-originals':
                result, = db.execute('SELECT webos_records.accept_project_originals(%s,%s)',(offer,digest)).fetchone()
            elif operation == 'read-project-original':
                position = request['position']
                if type(position) is not int or not 1<=position<=16:
                    raise Denied('Choose an original from the delivery')
                filename,checksum,data = db.execute('SELECT * FROM webos_records.read_project_original(%s,%s,%s)',
                                                     (offer,digest,position)).fetchone()
                return {'name':filename,'sha256':checksum,'data':base64.b64encode(data).decode('ascii')}
            elif operation == 'acknowledge-project-documents':
                result, = db.execute('SELECT webos_records.acknowledge_project_documents(%s,%s,%s,%s)',
                    (offer,digest,*accepted_project(request))).fetchone()
            else:
                result, = db.execute('SELECT webos_records.acknowledge_documents(%s,%s,%s,%s)',
                    (offer,digest,list(parts(request['path'])),revision(request['revision']))).fetchone()
        return {'delivery':result}
