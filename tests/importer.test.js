import { describe, it, expect } from 'vitest';
import { inferType, planFromRows, baseFromPlan, addTableFromPlan, appendPlan, previewKeyedImport, applyKeyedImport } from '../src/ui/importer.js';
import { parseCSV } from '../src/lib/csv.js';
import { Base } from '../src/data/base.js';

describe('import', () => {
  it('guesses field types', () => {
    expect(inferType(['1', '2.5', '-3']).type).toBe('number');
    expect(inferType(['$1.50', '$20']).type).toBe('currency');
    expect(inferType(['10%', '12.5%']).type).toBe('percent');
    expect(inferType(['yes', 'no', '']).type).toBe('checkbox');
    expect(inferType(['a@b.co', 'c@d.org']).type).toBe('email');
    expect(inferType(['https://a.com', 'http://b.org/x']).type).toBe('url');
    expect(inferType(['2026-01-02', '2026-03-04']).type).toBe('date');
    expect(inferType(['red', 'blue', 'red', 'blue', 'red', 'green']).type).toBe('singleSelect');
    expect(inferType(['Alice', 'Bob', 'Carol', 'Dan']).type).toBe('text');
  });

  it('reads commas only as thousands separators', () => {
    expect(inferType(['1,234', '5,678.5', '1,234,567']).type).toBe('number');
    expect(inferType(['1,5', '2,25', '10,75']).type).toBe('text');
  });

  it('keeps codes with leading zeros and long ids as text', () => {
    expect(inferType(['02134', '00501', '10001']).type).toBe('text');
    expect(inferType(['12345678901234567890', '1']).type).toBe('text');
    expect(inferType(['0', '0.5', '-0.25', '120']).type).toBe('number');
  });

  it('plans a file with 200,000 rows', () => {
    const rows = [['Name', 'Qty'], ...Array.from({ length: 200_000 }, (_, i) => [`Item ${i}`, String(i)])];
    const plan = planFromRows(rows);
    expect(plan.columns.map((c) => c.type)).toEqual(['text', 'number']);
    expect(plan.rows.length).toBe(200_000);
  });

  it('does not read times or durations as dates', () => {
    expect(inferType(['9:00', '14:30']).type).toBe('text');
    expect(inferType(['1:30', '0:45', '2:00']).type).toBe('text');
    expect(inferType(['2026-01-02 9:00', '1/3/2026 2:30pm', 'Jan 5, 2026']).type).toBe('date');
  });

  it('imports explicit offsets as UTC instants and keeps unlike currency symbols as text', () => {
    expect(inferType(['2026-11-01T08:00:00+09:00', '2026-10-31T16:00:00-07:00'])).toEqual({ type: 'date', options: { includeTime: true } });
    expect(inferType(['$10.50', '¥14500']).type).toBe('text');
    const plan = planFromRows(parseCSV('Name,Recorded\nTokyo,2026-11-01T08:00:00+09:00\nLA,2026-10-31T16:00:00-07:00'));
    const { doc, records } = baseFromPlan(plan, 'Regional');
    const table = new Base(doc, records).tableList()[0];
    expect(table.ordered().map((record) => record.c[table.fieldByName('Recorded').id])).toEqual([
      '2026-10-31T23:00:00.000Z', '2026-10-31T23:00:00.000Z',
    ]);
  });

  it('builds a base from a CSV file', () => {
    const csv = 'Name,Qty,Color,When\nWidget,3,red,2026-01-02\nGadget,5,blue,2026-02-03\nGizmo,,red,\nThing,1,blue,2026-04-05\n';
    const plan = planFromRows(parseCSV(csv), { name: 'Stock' });
    expect(plan.columns.map((c) => c.type)).toEqual(['text', 'number', 'singleSelect', 'date']);
    const { doc, records } = baseFromPlan(plan, 'Stock');
    const base = new Base(doc, records);
    const t = base.tableList()[0];
    expect(t.name).toBe('Stock');
    expect(t.records.size).toBe(4);
    const color = t.fieldByName('Color');
    expect(color.options.choices.map((c) => c.name)).toEqual(['red', 'blue']);
    const gizmo = t.ordered()[2];
    expect(gizmo.c[t.fieldByName('Qty').id]).toBeUndefined();
    expect(t.ordered()[0].c[t.fieldByName('When').id]).toBe('2026-01-02');
  });

  it('adds a table to an open base and appends rows to it', () => {
    const base = new Base({ v: 1, id: 'appX', name: 'X', tables: [] }, {});
    const tid = addTableFromPlan(base, planFromRows(parseCSV('Name,Size\nA,S\nB,M\nC,S\nD,L'), { name: 'Shirts' }));
    const t = base.table(tid);
    expect(t.records.size).toBe(4);
    const plan = planFromRows(parseCSV('Size,Name\nXL,E'));
    const n = appendPlan(base, tid, plan, [t.fieldByName('Size').id, t.fieldByName('Name').id]);
    expect(n).toBe(1);
    const e = t.ordered()[4];
    expect(e.c[t.primary.id]).toBe('E');
    expect(t.fieldByName('Size').options.choices.map((c) => c.name)).toContain('XL');
    base.undo();
    expect(t.records.size).toBe(4);
  });
  it('plans a composite-key refresh, preserves record identities and undoes it as one action', () => {
    const { doc, records } = baseFromPlan(planFromRows(parseCSV('Office,Code,Name,Qty,Notes\nTokyo,010,Driver,3,Keep this\nLA,010,Spanner,11,Existing')), 'Stock');
    const base = new Base(doc, records);
    const table = base.tableList()[0];
    const key = ['Office', 'Code'].map((name) => table.fieldByName(name).id);
    const mapping = table.fields.map((field) => field.id);
    const note = table.fieldByName('Notes').id;
    const qty = table.fieldByName('Qty').id;
    const [tokyo, la] = table.ordered();
    const plan = planFromRows(parseCSV('Office,Code,Name,Qty,Notes\nTokyo,010,Driver,5,\nLA,010,Spanner,11,\nParis,031,Tester,9,New'));
    expect(previewKeyedImport(base, table.id, plan, mapping, key).totals).toEqual({ add: 1, update: 1, unchanged: 1, blocked: 0 });
    expect(table.record(tokyo.id).c[qty]).toBe(3);
    applyKeyedImport(base, table.id, plan, mapping, key);
    expect(table.record(tokyo.id).c[qty]).toBe(5);
    expect(table.record(tokyo.id).c[note]).toBe('Keep this');
    expect(table.record(la.id).c[qty]).toBe(11);
    expect(applyKeyedImport(base, table.id, plan, mapping, key)).toEqual({ add: 0, update: 0, unchanged: 3, blocked: 0 });
    base.undo();
    expect(table.records.size).toBe(2);
    expect(table.record(tokyo.id).c[qty]).toBe(3);
  });

  it('matches a composite key with an office choice by name and preserves each choice id', () => {
    const initial = planFromRows(parseCSV('Name,Office,Code,Qty\nDriver,Tokyo,010,3\nSpanner,LA,010,11\nBolt,Tokyo,011,7\nPlate,LA,011,4'));
    const { doc, records } = baseFromPlan(initial, 'Stock');
    const base = new Base(doc, records);
    const table = base.tableList()[0];
    const office = table.fieldByName('Office');
    const code = table.fieldByName('Code');
    expect(office.type).toBe('singleSelect');
    const first = table.ordered()[0];
    const choice = first.c[office.id];
    const refresh = planFromRows(parseCSV('Office,Code,Qty\nTOKYO,010,5\nLA,010,11'));
    const mapping = [office.id, code.id, table.fieldByName('Qty').id];
    expect(applyKeyedImport(base, table.id, refresh, mapping, [office.id, code.id])).toEqual({ add: 0, update: 1, unchanged: 1, blocked: 0 });
    expect(table.record(first.id).c[office.id]).toBe(choice);
  });

  it('does not rewrite cleared checkboxes or accept an impossible timestamp on a refresh', () => {
    const source = planFromRows(parseCSV('Name,Complete,Recorded\nItem,yes,2026-02-27T08:00:00+09:00'));
    const { doc, records } = baseFromPlan(source, 'Stock');
    const base = new Base(doc, records);
    const table = base.tableList()[0];
    const mapping = table.fields.map((field) => field.id);
    const keys = [table.primary.id];
    const invalid = planFromRows(parseCSV('Name,Complete,Recorded\nItem,no,2026-02-30T08:00:00+09:00'));
    expect(previewKeyedImport(base, table.id, invalid, mapping, keys).outcomes[0].reason).toBe('Invalid value for Recorded');
    const refresh = planFromRows(parseCSV('Name,Complete,Recorded\nItem,no,2026-02-28T08:00:00+09:00'));
    expect(applyKeyedImport(base, table.id, refresh, mapping, keys).update).toBe(1);
    expect(applyKeyedImport(base, table.id, refresh, mapping, keys).unchanged).toBe(1);
  });

  it('blocks duplicates, missing keys and invalid typed cells before changing any record', () => {
    const { doc, records } = baseFromPlan(planFromRows(parseCSV('Code,Qty\n019,1\n019,2\n020,3')), 'Stock');
    const base = new Base(doc, records);
    const table = base.tableList()[0];
    const mapping = table.fields.map((field) => field.id);
    const plan = planFromRows(parseCSV('Code,Qty\n019,3\n023,1\n023,2\n,8\n020,no\n025,10'));
    const preview = previewKeyedImport(base, table.id, plan, mapping, [table.primary.id]);
    expect(preview.outcomes.map((row) => row.reason)).toEqual([
      'Duplicate key in table', 'Duplicate key in CSV', 'Duplicate key in CSV', 'Blank match key', 'Invalid value for Qty', '',
    ]);
    expect(() => applyKeyedImport(base, table.id, plan, mapping, [table.primary.id])).toThrow(/Resolve/);
    expect(table.records.size).toBe(3);
    expect(base.canUndo()).toBe(false);
  });

});
