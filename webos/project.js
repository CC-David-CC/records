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
  const paths = new Map();
  for (const table of doc.tables) {
    for (const field of table.fields.filter(f => f.type === 'attachment')) {
      for (const record of records[table.id]) {
        const attachments = record.c[field.id] ?? [];
        requireValue(Array.isArray(attachments));
        for (const attachment of attachments) {
          requireValue(object(attachment) && typeof attachment.name === 'string' && typeof attachment.type === 'string' &&
            Number.isSafeInteger(attachment.size) && attachment.size >= 0 && typeof attachment.id === 'string' &&
            attachment.id.startsWith('att') && ID_RE.test(attachment.id) && attachment.path !== attachment.thumb);
          for (const path of [attachment.path, ...(attachment.thumb ? [attachment.thumb] : [])]) {
            const prefix = 'bases/' + doc.id + '/files/' + attachment.id + '/';
            requireValue(typeof path === 'string' && path.startsWith(prefix) && /^[^/\\\x00-\x1f]+$/.test(path.slice(prefix.length)) && !['.','..'].includes(path.slice(prefix.length)));
            if (path === attachment.path) {
              const prior = paths.get(path);
              requireValue(!prior || (prior.size === attachment.size && prior.type === attachment.type));
              paths.set(path, attachment);
            } else if (!paths.has(path)) paths.set(path, null);
          }
        }
      }
    }
  }
  return paths;
}

function validateLinks(doc, records) {
  const rowsByTable = new Map(doc.tables.map((table) => [
    table.id, new Set(records[table.id].map((row) => row.id)),
  ]));
  const fieldsByTable = new Map(doc.tables.map((table) => [
    table.id, new Map(table.fields.map((field) => [field.id, field])),
  ]));
  const adjacency = new Map();
  for (const table of doc.tables) {
    const links = table.fields.filter((field) => field.type === 'link');
    if (!links.length) continue;
    const tableLinks = new Map();
    adjacency.set(table.id, tableLinks);
    for (const field of links) {
      const { tableId, inverseId, single } = field.options || {};
      const targets = rowsByTable.get(tableId);
      if (tableId != null) requireValue(targets);
      if (inverseId != null) {
        const inverse = fieldsByTable.get(tableId)?.get(inverseId);
        requireValue(inverse?.type === 'link' && inverse.options?.tableId === table.id && inverse.options?.inverseId === field.id);
      }
      const byRow = new Map();
      tableLinks.set(field.id, byRow);
      for (const row of records[table.id]) {
        const value = row.c[field.id];
        if (value == null || (Array.isArray(value) && value.length === 0)) continue;
        requireValue(Array.isArray(value) && targets && (!single || value.length <= 1));
        const ids = new Set(value);
        requireValue(ids.size === value.length && value.every((id) => targets.has(id)));
        if (inverseId != null) byRow.set(row.id, ids);
      }
    }
  }
  for (const [tableId, links] of adjacency) {
    for (const [fieldId, rows] of links) {
      if (!rows.size) continue;
      const { tableId: targetId, inverseId } = fieldsByTable.get(tableId).get(fieldId).options;
      const inverse = adjacency.get(targetId).get(inverseId);
      for (const [rowId, targets] of rows) {
        for (const target of targets) requireValue(inverse.get(target)?.has(rowId));
      }
    }
  }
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
    const choices = new Map();
    for (const field of table.fields.filter(f => ['singleSelect','multipleSelect'].includes(f.type))) {
      choices.set(field.id, ids(field.options?.choices ?? [], 'sel'));
    }
    for (const row of rows) {
      requireValue(object(row.c) && Number.isFinite(row.o));
      for (const [fid,value] of Object.entries(row.c)) {
        requireValue(fields.has(fid));
        if (value == null || !choices.has(fid)) continue;
        const field = table.fields.find(f => f.id === fid);
        const selected = field.type === 'singleSelect' ? [value] : value;
        requireValue(Array.isArray(selected) && new Set(selected).size === selected.length &&
          selected.every(id => choices.get(fid).has(id)));
      }
    }
  }
  validateLinks(data.doc, data.records);
  const paths = attachmentPaths(data.doc,data.records);
  requireValue(Object.keys(data.attachments).length === paths.size);
  const blobs = new Map();
  for (const [path, original] of paths) {
    const entry = data.attachments[path];
    requireValue(object(entry) && typeof entry.type === 'string' && typeof entry.base64 === 'string');
    const binary = atob(entry.base64);
    requireValue(btoa(binary) === entry.base64 && (!original || (original.size === binary.length && original.type === entry.type)));
    blobs.set(path,new Blob([Uint8Array.from(binary,c => c.charCodeAt(0))],{type:entry.type}));
  }
  return {...data,blobs};
}

export async function encodeProject(base, store) {
  const doc = structuredClone(base.doc);
  const records = Object.fromEntries(base.tableList().map(t => [t.id,structuredClone([...t.records.values()])]));
  const attachments = {};
  for (const [path, original] of attachmentPaths(doc,records)) {
    const blob = await store.readFile(path);
    if (!blob || (original && (original.size !== blob.size || original.type !== blob.type))) throw Error('An attachment is missing or differs from its record. Save stopped.');
    const bytes = new Uint8Array(await blob.arrayBuffer());
    let binary = '';
    for (let i = 0; i < bytes.length; i += 8192) binary += String.fromCharCode(...bytes.subarray(i,i+8192));
    attachments[path] = {type:blob.type,base64:btoa(binary)};
  }
  return new TextEncoder().encode(JSON.stringify({format:'records-base',version:1,doc,records,attachments}));
}
