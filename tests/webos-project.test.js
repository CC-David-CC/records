import {expect,test} from 'vitest';
import {Base,makeBaseDoc} from '../src/data/base.js';
import {decodeProject,encodeProject} from '../webos/project.js';

test('rejects a different schema, duplicate table, missing data or unreferenced attachment', async () => {
  const base = new Base(makeBaseDoc());
  const bytes = await encodeProject(base,{});
  for (const modify of [
    p => {p.version = 2;}, p => {p.doc.tables.push(p.doc.tables[0]);},
    p => {delete p.records[p.doc.tables[0].id];},
    p => {p.attachments['unrelated'] = {type:'text/plain',base64:''};},
  ]) {
    const data = JSON.parse(new TextDecoder().decode(bytes));modify(data);
    expect(()=>decodeProject(new TextEncoder().encode(JSON.stringify(data)))).toThrow();
  }
  expect(decodeProject(bytes).doc).toEqual(base.doc);
});


test('round trips reciprocal links and rejects missing targets or missing reverse links', async () => {
  const base = new Base(makeBaseDoc());
  const main = base.tableList()[0];
  const other = base.addTable('Suppliers');
  const source = base.createRecords(main.id, [{ [main.primary.id]: 'Gasket' }])[0];
  const target = base.createRecords(other, [{}])[0];
  const link = base.addField(main.id, { name: 'Supplier', type: 'link', options: { tableId: other } });
  base.setCell(main.id, source, link, [target]);
  const bytes = await encodeProject(base, {});
  const original = decodeProject(bytes);
  const inverse = main.field(link).options.inverseId;
  expect(original.records[other].find((row) => row.id === target).c[inverse]).toEqual([source]);
  for (const change of [
    (data) => { data.records[other] = []; },
    (data) => { delete data.records[other].find((row) => row.id === target).c[inverse]; },
  ]) {
    const invalid = JSON.parse(new TextDecoder().decode(bytes));
    change(invalid);
    expect(() => decodeProject(new TextEncoder().encode(JSON.stringify(invalid)))).toThrow(/Invalid Records project/);
  }
});

test('a source named thumb.webp and its preview retain their own bytes through Save and Open', async () => {
  const {Store} = await import('../src/data/store.js');
  const {memoryBackend} = await import('../src/data/backend.js');
  const base = new Base(makeBaseDoc());
  const table = base.tableList()[0];
  const store = new Store({backend:memoryBackend()});
  const original = new File(['fictional source image'], 'thumb.webp', {type:'image/webp'});
  const preview = new Blob(['preview'], {type:'image/webp'});
  const a = await store.putFile(base.id, original, {thumb:{blob:preview,width:40,height:30}});
  expect(a.path).not.toBe(a.thumb);
  const field = base.addField(table.id,{name:'Job evidence',type:'attachment'});
  base.createRecords(table.id,[{[field]:[a]}]);
  const bytes = await encodeProject(base,store), project = decodeProject(bytes);
  expect(await project.blobs.get(a.path).text()).toBe('fictional source image');
  expect(await project.blobs.get(a.thumb).text()).toBe('preview');
  const wrong = JSON.parse(new TextDecoder().decode(bytes));
  wrong.attachments[a.path] = wrong.attachments[a.thumb];
  expect(() => decodeProject(new TextEncoder().encode(JSON.stringify(wrong)))).toThrow();
});

test('a cell belongs to a declared field and selected options belong to that field', async () => {
  const base = new Base(makeBaseDoc()), table = base.tableList()[0];
  const status = table.fields.find(f => f.type === 'singleSelect');
  const [row] = base.createRecords(table.id,[{[status.id]:status.options.choices[0].id}]);
  const bytes = await encodeProject(base,{});
  for (const [field,value] of [['fld00000000000000','orphan'],[status.id,'sel00000000000000']]) {
    const doc = JSON.parse(new TextDecoder().decode(bytes));
    doc.records[table.id].find(r=>r.id===row).c[field] = value;
    expect(() => decodeProject(new TextEncoder().encode(JSON.stringify(doc)))).toThrow();
  }
});
