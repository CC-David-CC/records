import {ID_RE} from '../src/lib/ids.js';
import {TYPES} from '../src/data/fields.js';
import {VIEW_TYPES} from '../src/data/views.js';

function requireValue(condition) {
  if (!condition) throw Error('Invalid Records project or attachment.');
}
const object = value => value !== null && typeof value === 'object' && !Array.isArray(value);
function ids(items, prefix) {
  requireValue(Array.isArray(items));
  const seen = new Set();
  for (const item of items) {
    requireValue(object(item) && typeof item.id === 'string' && ID_RE.test(item.id) &&
      item.id.startsWith(prefix) && !seen.has(item.id));
    seen.add(item.id);
  }
  return seen;
}

function attachmentPaths(doc, records) {
  const paths = new Set();
  for (const table of doc.tables) {
    for (const field of table.fields.filter(f => f.type === 'attachment')) {
      for (const record of records[table.id]) {
        const attachments = record.c[field.id] ?? [];
        requireValue(Array.isArray(attachments));
        for (const attachment of attachments) {
          requireValue(object(attachment) && typeof attachment.name === 'string' && ID_RE.test(attachment.id));
          for (const path of [attachment.path, ...(attachment.thumb ? [attachment.thumb] : [])]) {
            const prefix = 'bases/' + doc.id + '/files/' + attachment.id + '/';
            requireValue(typeof path === 'string' && path.startsWith(prefix) && /^[^/\\\x00-\x1f]+$/.test(path.slice(prefix.length)) && !['.','..'].includes(path.slice(prefix.length)));
            paths.add(path);
          }
        }
      }
    }
  }
  return paths;
}

export function decodeProject(bytes) {
  const data = JSON.parse(new TextDecoder('utf-8',{fatal:true}).decode(bytes));
  requireValue(data?.format === 'records-base' && data.version === 1 && data.doc?.v === 1 &&
    typeof data.doc.name === 'string' && object(data.records) && object(data.attachments));
  ids([data.doc],'app');
  const tables = ids(data.doc.tables,'tbl');
  requireValue(tables.size && Object.keys(data.records).length === tables.size);
  for (const table of data.doc.tables) {
    const fields = ids(table.fields,'fld');
    requireValue(typeof table.name === 'string' && fields.has(table.primaryFieldId) && ids(table.views,'viw').size);
    requireValue(table.fields.every(f => typeof f.name === 'string' && Object.hasOwn(TYPES,f.type)) &&
      table.views.every(v => typeof v.name === 'string' && Object.hasOwn(VIEW_TYPES,v.type)));
    const rows = data.records[table.id];
    ids(rows,'rec');
    requireValue(rows.every(r => object(r.c) && Number.isFinite(r.o)));
  }
  const paths = attachmentPaths(data.doc,data.records);
  requireValue(Object.keys(data.attachments).length === paths.size);
  const blobs = new Map();
  for (const path of paths) {
    const entry = data.attachments[path];
    requireValue(object(entry) && typeof entry.type === 'string' && typeof entry.base64 === 'string');
    const binary = atob(entry.base64);
    requireValue(btoa(binary) === entry.base64);
    blobs.set(path,new Blob([Uint8Array.from(binary,c => c.charCodeAt(0))],{type:entry.type}));
  }
  return {...data,blobs};
}

export async function encodeProject(base, store) {
  const doc = structuredClone(base.doc);
  const records = Object.fromEntries(base.tableList().map(t => [t.id,structuredClone([...t.records.values()])]));
  const attachments = {};
  for (const path of attachmentPaths(doc,records)) {
    const blob = await store.readFile(path);
    if (!blob) throw Error('An attachment is missing. Save stopped.');
    const bytes = new Uint8Array(await blob.arrayBuffer());
    let binary = '';
    for (let i = 0; i < bytes.length; i += 8192) binary += String.fromCharCode(...bytes.subarray(i,i+8192));
    attachments[path] = {type:blob.type,base64:btoa(binary)};
  }
  return new TextEncoder().encode(JSON.stringify({format:'records-base',version:1,doc,records,attachments}));
}
