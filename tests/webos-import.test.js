import {beforeAll, beforeEach, expect, test, vi} from 'vitest';
import {decodeProject} from '../webos/project.js';
import {importFileDialog} from '../src/ui/importer.js';

let editor;
const bytes = text => new TextEncoder().encode(text);
const data = 'Name,Units\nOrchard,10\nGarden,20';
const snapshot = async () => decodeProject((await editor.project_snapshot()).bytes);
const dialog = () => document.querySelector('dialog[open]');
const apply = () => dialog().querySelector('.dialog-foot .primary').click();

beforeAll(async () => {
  document.body.innerHTML = '<div id="app"></div>';
  await import('../webos/editor.js');
  editor = window.webosProject;
  await editor.startSession({displayName:'QA'});
});
beforeEach(async () => {
  await editor.new_project();
  expect(editor.project_dirty()).toBe(false);
});

test('empty CSV and unreadable files report why no review opened', async () => {
  await expect(editor.import_file('empty.csv', bytes(''))).rejects.toThrow('That file has no rows.');
  const failing = vi.spyOn(File.prototype, 'arrayBuffer').mockRejectedValueOnce(Error('no bytes'));
  try {
    await expect(editor.import_file('bad.csv', bytes(data))).rejects.toThrow('Could not read that file.');
  } finally { failing.mockRestore(); }
  expect(dialog()).toBeNull();
  expect(editor.project_dirty()).toBe(false);
});

test.each(['Cancel', 'Escape', 'Close', 'host close'])('%s discards only the import preview', async how => {
  const review = await editor.import_file('example.csv', bytes(data));
  const result = review.reviewImport(() => {});
  expect(dialog()).toBeTruthy();
  expect(editor.project_dirty()).toBe(false);
  if (how === 'Escape') dialog().dispatchEvent(new Event('cancel', {cancelable:true}));
  if (how === 'Cancel') dialog().querySelector('.dialog-foot button').click();
  if (how === 'Close') dialog().querySelector('button[aria-label="Close"]').click();
  if (how === 'host close') review.cancelImport();
  expect(await result).toBe(false);
  expect(dialog()).toBeNull();
  expect(editor.project_dirty()).toBe(false);
});

test('the user must confirm before adding a table or appending rows', async () => {
  const before = await snapshot();
  const review = await editor.import_file('example.csv', bytes(data));
  const checked = vi.fn();
  const result = review.reviewImport(checked);
  expect(dialog().textContent).toContain('Orchard');
  expect(editor.project_dirty()).toBe(false);
  expect(checked).not.toHaveBeenCalled();
  apply();
  expect(await result).toBe(true);
  expect(checked).toHaveBeenCalledOnce();
  expect(editor.project_dirty()).toBe(true);
  const inserted = await snapshot();
  expect(inserted.doc.tables.length).toBe(before.doc.tables.length+1);
  const added = inserted.doc.tables.find(t => t.name==='example');
  expect(inserted.records[added.id]).toHaveLength(2);
  const append = await editor.import_file('extra.tsv', bytes('Name\tUnits\nLibrary\t30'));
  const outcome = append.reviewImport(() => {});
  const target = dialog().querySelector('select[aria-label="Import destination"]');
  target.value = added.id;
  target.dispatchEvent(new Event('change'));
  apply();
  expect(await outcome).toBe(true);
  const after = await snapshot();
  expect(after.doc.tables.length).toBe(inserted.doc.tables.length);
  expect(after.records[added.id]).toHaveLength(3);
  expect(JSON.stringify(after.records[added.id])).toContain('Library');
});

test('stale session prevents mutation and does not resolve as success', async () => {
  const review = await editor.import_file('example.csv', bytes(data));
  const result = review.reviewImport(() => { throw Error('Session changed'); });
  apply();
  expect(dialog().querySelector('[role=alert]').textContent).toContain('did not finish');
  expect(editor.project_dirty()).toBe(false);
  review.cancelImport();
  expect(await result).toBe(false);
});

test('a failed callback keeps the preview for correction before retry', async () => {
  const done = vi.fn().mockRejectedValueOnce(Error('retry')).mockResolvedValueOnce(undefined);
  const close = vi.fn();
  await importFileDialog({file:new File([data], 'example.csv'), mode:'table', onDone:done, onClose:close});
  apply();
  await vi.waitFor(() => expect(dialog().querySelector('[role=alert]').hidden).toBe(false));
  expect(close).not.toHaveBeenCalled();
  apply();
  await vi.waitFor(() => expect(dialog()).toBeNull());
  expect(done).toHaveBeenCalledTimes(2);
  expect(close).toHaveBeenCalledExactlyOnceWith(true);
});
