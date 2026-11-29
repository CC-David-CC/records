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
