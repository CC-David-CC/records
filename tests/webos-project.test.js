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
