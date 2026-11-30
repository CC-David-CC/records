"""Native-format fixtures derived from the signed browser's linked workshop."""
import copy
import json
from pathlib import Path


def cases():
    root = Path(__file__).resolve().parents[2]
    source = json.loads((root / 'tests/fixtures/linked-workshop.records').read_bytes())
    yield 'browser export', True, source
    doc = copy.deepcopy(source)
    vendors, parts = doc['doc']['tables']
    vendor, = doc['records'][vendors['id']]
    gasket, washer = doc['records'][parts['id']]
    reverse = next(f for f in vendors['fields'] if f['type'] == 'link')['id']
    link = next(f for f in parts['fields'] if f['type'] == 'link')['id']
    att = next(f for f in parts['fields'] if f['type'] == 'attachment')['id']
    opts = next(f for f in vendors['fields'] if f['type'] == 'singleSelect')
    alt = copy.deepcopy(vendor)
    alt['id'] = 'rec00000000000002'
    # A displayed record order can differ from its native array position.
    alt['o'] = 0.125
    doc['records'][vendors['id']].append(alt)
    vendor['c'][reverse] = [washer['id'], gasket['id']]
    alt['c'][reverse] = [gasket['id'], washer['id']]
    gasket['c'][link] = [alt['id'], vendor['id']]
    washer['c'][link] = [vendor['id'], alt['id']]
    washer['c'][att] = copy.deepcopy(gasket['c'][att])
    vendor['c'][opts['id']] = opts['options']['choices'][1]['id']
    def field(kind, index):
        f = {'id': 'fld' + str(index).zfill(14), 'name': kind, 'type': kind, 'options': {}}
        parts['fields'].append(f)
        return f
    multi = field('multipleSelect', 1)
    multi['options']['choices'] = copy.deepcopy(opts['options']['choices'])
    gasket['c'][multi['id']] = [c['id'] for c in reversed(multi['options']['choices'])]
    washer['c'][multi['id']] = []
    own = field('link', 2)
    own['options'] = {'tableId': parts['id'], 'inverseId': None, 'single': True}
    washer['c'][own['id']] = [washer['id']]
    gasket['c'][own['id']] = None
    for i, (kind, value) in enumerate([('currency', -1234.56), ('date', '2028-02-29'), ('checkbox', False)], start=3):
        f = field(kind, i)
        gasket['c'][f['id']] = value
    gasket['cm'] = [{'id': 'cmt00000000000001', 'by': 'Fictional operator', 'at': 1234567, 'text': 'Inspect again'}]
    gasket['h'].append({'f': 'fld00000000000099', 'by': 'Fictional operator', 't': 1234568, 'from': 'Open', 'to': 'Closed'})
    washer['cm'] = []
    washer['h'] = []
    yield 'two-sided order', True, doc

    rich = copy.deepcopy(doc)
    table = rich['doc']['tables'][1]
    primary_id = table['primaryFieldId']
    grid = table['views'][0]
    def predicate(i, **data):
        return {'id': 'flt' + str(i).zfill(14), **data}
    group = {'conjunction': 'or', 'conditions': [
        predicate(1, fieldId=multi['id'], op='hasAny', value=[multi['options']['choices'][1]['id']]),
        predicate(2, conjunction='and', conditions=[
            predicate(3, fieldId='fld00000000000004', op='is', value={'mode':'exact', 'date':'2028-02-29'})])]}
    grid.update(order=[multi['id'],primary_id], hidden=[att], widths={primary_id:256},
                summaries={primary_id:'count'}, collapsed=['West / Open','East / Done'],
                sorts=[{'fieldId':primary_id,'dir':'desc'}], groups=[{'fieldId':multi['id'],'dir':'asc'}],
                filters=group, color={'type':'conditions','rules':[predicate(4,color='red',filter=copy.deepcopy(group))]})
    for n, kind in enumerate(['form','gallery','kanban','calendar','timeline','list'], start=1):
        view = {'id':'viw' + str(n).zfill(14), 'name':kind.title(), 'type':kind}
        if kind == 'form':
            view['form'] = {'title':'Inspection','fields':[{'id':primary_id,'required':True,'label':'Part','help':'Use stock name'},
                {'id':att,'required':False,'label':'Images','help':''}], 'submitLabel':'Save'}
        if kind == 'gallery': view.update(coverFieldId=att,coverFit='cover')
        if kind == 'kanban': view.update(stackFieldId='fld00000000000005',hideEmptyStacks=True)
        if kind in ('calendar','timeline'): view.update(dateFieldId='fld00000000000004',endFieldId=None)
        table['views'].append(view)
    yield 'all seven views', True, rich
    for label,change in [
        ('unknown sorted field',lambda g:g['sorts'][0].update(fieldId='fld00000000009999')),
        ('width in wrong table',lambda g:g['widths'].update({vendors['primaryFieldId']:300})),
        ('dangling filter field',lambda g:g['filters']['conditions'][0].update(fieldId='fld00000000009999')),
        ('duplicate hidden field',lambda g:g['hidden'].append(att)),
        ('invalid nested conjunction',lambda g:g['filters']['conditions'][1].update(conjunction='invalid'))]:
        invalid=copy.deepcopy(rich)
        change(invalid['doc']['tables'][1]['views'][0])
        yield label,False,invalid

    def fail(name, change):
        invalid = copy.deepcopy(doc)
        table = invalid['doc']['tables'][1]
        rows = invalid['records'][table['id']]
        change(invalid, table, rows)
        return name, False, invalid
    yield fail('reverse membership missing', lambda d,t,r: r[1]['c'][link].pop())
    yield fail('unknown target row', lambda d,t,r: r[0]['c'][link].append('rec00000000009999'))
    yield fail('duplicate selected choice', lambda d,t,r: r[0]['c'][multi['id']].append(r[0]['c'][multi['id']][0]))
    yield fail('unknown selected choice', lambda d,t,r: r[0]['c'][multi['id']].append('sel00000000009999'))
    yield fail('duplicate link member', lambda d,t,r: r[1]['c'][link].append(r[1]['c'][link][0]))
    yield fail('two targets in a single link', lambda d,t,r: r[1]['c'][own['id']].append(r[0]['id']))
    yield fail('undeclared cell field', lambda d,t,r: r[1]['c'].update({'fld00000000009999': 5}))
    yield fail('duplicate row', lambda d,t,r: r.append(copy.deepcopy(r[0])))
    yield fail('dangling primary', lambda d,t,r: t.update(primaryFieldId='fld00000000009999'))
    yield fail('invalid one-way domain', lambda d,t,r: r[1]['c'].update({own['id']: [vendor['id']]}))
    yield fail('wrong field value type', lambda d,t,r: r[0]['c'].update({'fld00000000000003': 'dollars'}))
    yield fail('extra table records', lambda d,t,r: d['records'].update({'tbl00000000009999': []}))
    yield fail('false inverse declaration', lambda d,t,r: t['fields'][2]['options'].update(inverseId=vendors['primaryFieldId']))
    yield fail('duplicate field', lambda d,t,r: t['fields'].append(copy.deepcopy(t['fields'][0])))
    yield fail('duplicate view', lambda d,t,r: t['views'].append(copy.deepcopy(t['views'][0])))
    yield fail('no views', lambda d,t,r: t.update(views=[]))
    yield fail('unknown field type', lambda d,t,r: t['fields'][0].update(type='unknown'))
    yield fail('overwritten attachment', lambda d,t,r: r[0]['c'][att][1].update(thumb=r[0]['c'][att][1]['path']))


def insert_case(name, valid, doc):
    # All data is sent as hex, including labels, so fixtures can contain arbitrary text.
    payload = json.dumps(doc, ensure_ascii=False).encode('utf-8').hex()
    return f"INSERT INTO native_cases VALUES(convert_from(decode('{name.encode().hex()}','hex'),'UTF8'),{str(valid).lower()},decode('{payload}','hex'));\n"

if __name__ == '__main__':
    print('BEGIN; CREATE TEMP TABLE native_cases(name text PRIMARY KEY,valid boolean NOT NULL,payload bytea NOT NULL);')
    for case in cases():
        print(insert_case(*case), end='')
    print(Path(__file__).with_name('native_project.psql').read_text())
    print('ROLLBACK;')
