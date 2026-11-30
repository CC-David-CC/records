"""Native Records projects and addressed documents over the signed WebOS Files gateway."""
import json
import re
from uuid import UUID

from webos_storage.team_projects import TEAM_FIELDS, dispatch_project
from webos_storage.policy import Denied, exact, parts


def read_native_project(db, names, item, ordinal):
    model, = db.execute('SELECT webos_records.open_native(%s,%s,%s)', (names, item, ordinal)).fetchone()
    return model


def identifier(value):
    if not isinstance(value,str) or str(UUID(value)) != value:
        raise Denied('Invalid delivery identifier')
    return value


def revision(value):
    if not isinstance(value,str) or not re.fullmatch(r'[0-9a-f-]{36}\.[1-9][0-9]{0,18}',value):
        raise Denied('Expected an accepted Files revision')
    identifier(value.split('.',1)[0])
    return value


def dispatch(store, principal, request):
    operation = request.get('operation')
    if isinstance(operation,str) and operation in TEAM_FIELDS:
        return dispatch_project(store,principal,request,app='records')
    fields = {'deliveries': ('after',), 'offer-documents': ('requestId','recipient','label','path','revision','files'),
              'receive-documents': ('offer','manifestSHA256','folder'),
              'acknowledge-documents': ('offer','manifestSHA256','path','revision')}
    if request.get('resource') != 'records' or not isinstance(operation,str) or operation not in fields:
        raise Denied('Unknown Records command')
    exact(request, ('operation','resource',*fields[operation]))
    with store.tree(principal) as db:
        if operation == 'deliveries':
            after = request['after']
            rows = db.execute('SELECT * FROM webos_records.document_deliveries(%s)',
                              (None if after is None else identifier(after),)).fetchall()
            return {'deliveries':[r[0] for r in rows[:50]], 'after':rows[49][0]['id'] if len(rows)>50 else None}
        if operation == 'offer-documents':
            recipient = request['recipient']
            if not isinstance(recipient,str) or not recipient.startswith('user:'):
                raise Denied('An immutable recipient account is required')
            identifier(recipient[5:])
            label = request['label']
            if not isinstance(label,str) or not 1<=len(label)<=160 or label!=label.strip():
                raise Denied('Enter a delivery title')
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
            else:
                result, = db.execute('SELECT webos_records.acknowledge_documents(%s,%s,%s,%s)',
                    (offer,digest,list(parts(request['path'])),revision(request['revision']))).fetchone()
        return {'delivery':result}
