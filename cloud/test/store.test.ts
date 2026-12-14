import assert from 'node:assert/strict';
import { test } from 'node:test';
import { readFileSync } from 'node:fs';
import { ENTITIES, problemWith } from '../src/records.ts';
import { canonical, PharmacyStore, Refused } from '../src/store.ts';
import { memorySql, record } from './support.ts';

test('a valid record passes and every broken field is named', () => {
  const r = record('W1');
  assert.equal(problemWith(r), null);
  assert.equal(problemWith({ ...r, id: 'abc' }), 'id is not a UUIDv7');
  assert.equal(problemWith({ ...r, till: 'w1' }), 'till is not a till code');
  assert.equal(problemWith({ ...r, entity: 'invoice' }), 'unknown entity');
  assert.equal(problemWith({ ...r, schemaVersion: 2 }), 'schemaVersion must be 1');
  assert.equal(problemWith({ ...r, data: [] }), 'data is not an object');
  assert.equal(problemWith({ ...r, extra: 1 }), 'unknown field extra');
  assert.equal(problemWith({ ...r, at: 1.5 }), 'at is not a time');
});

test('the cloud knows every kind of record the schema lists, so no till record is refused as unknown', () => {
  const schema = JSON.parse(readFileSync(new URL('../../packages/schema/change-record.schema.json', import.meta.url), 'utf8'));
  assert.deepEqual([...ENTITIES].sort(), [...schema.properties.entity.enum].sort());
});

test('tokens: only the newest token of a till works, and a disconnected till is refused', async () => {
  const s = new PharmacyStore(memorySql());
  const t1 = await s.addTill('W1');
  assert.equal(await s.tillFor(t1), 'W1');
  const t2 = await s.addTill('W1');
  await assert.rejects(s.tillFor(t1), (e: Refused) => e.status === 401);
  assert.equal(await s.tillFor(t2), 'W1');
  s.revokeTill('W1');
  await assert.rejects(s.tillFor(t2), (e: Refused) => e.status === 401);
  await assert.rejects(s.tillFor(''), (e: Refused) => e.status === 401);
  await assert.rejects(s.addTill('w 1'), (e: Refused) => e.status === 400);
  assert.ok(t1.length >= 43);
});

test('a push stores each record once; sending again is harmless; other contents under the same id are kept aside', () => {
  const s = new PharmacyStore(memorySql());
  const a = record('W1');
  const b = record('W1');
  const first = s.push('W1', [a, b]);
  assert.deepEqual(first.accepted, [a.id, b.id]);
  assert.equal(first.seq, 2);
  // Same records again, keys in another order: duplicates, nothing new.
  const again = s.push('W1', [Object.fromEntries(Object.entries(a).reverse()), b]);
  assert.deepEqual(again.accepted, []);
  assert.deepEqual(again.duplicates, [a.id, b.id]);
  assert.equal(again.seq, 2);
  const changed = s.push('W1', [{ ...a, data: { total: 999 } }]);
  assert.deepEqual(changed.conflicts, [a.id]);
  assert.equal(s.status().records, 2);
});

test('a push is all or nothing, and a till cannot push for another till', () => {
  const s = new PharmacyStore(memorySql());
  assert.throws(() => s.push('W1', [record('W1'), { bad: true }]), (e: Refused) => e.status === 400 && /Record 2/.test(e.message));
  assert.throws(() => s.push('W1', [record('W2')]), (e: Refused) => e.status === 403);
  assert.throws(() => s.push('W1', Array.from({ length: 501 }, () => record('W1'))), (e: Refused) => e.status === 413);
  assert.throws(() => s.push('W1', 'x'), (e: Refused) => e.status === 400);
  assert.equal(s.status().records, 0);
});

test('stored records can never be changed or removed', () => {
  const sql = memorySql();
  const s = new PharmacyStore(sql);
  s.push('W1', [record('W1')]);
  assert.throws(() => sql.exec("UPDATE record SET payload = '{}'"));
  assert.throws(() => sql.exec('DELETE FROM record'));
});

test('pull hands each till the shared records of the other tills, in order, page by page', () => {
  const s = new PharmacyStore(memorySql());
  const w1 = [record('W1', 'product', { name: 'A' }), record('W1', 'sale'), record('W1', 'customer', { name: 'B' })];
  s.push('W1', w1);
  s.push('W2', [record('W2', 'setting', { key: 'x' })]);
  const page1 = s.pull('W2', 0, 1);
  assert.deepEqual(page1.records.map((r) => r.entity), ['product']);
  assert.equal(page1.more, true);
  const page2 = s.pull('W2', page1.last, 10);
  assert.deepEqual(page2.records.map((r) => r.entity), ['customer']); // its own sales are not shared
  assert.equal(page2.more, false);
  assert.deepEqual(s.pull('W2', page2.last).records, []);
  assert.equal(s.pull('W2', page2.last).last, page2.last);
  assert.deepEqual(s.pull('W1', 0).records.map((r) => r.entity), ['setting']); // never its own
});

test('canonical JSON does not depend on key order', () => {
  assert.equal(canonical({ b: 1, a: [{ d: 1, c: 2 }] }), canonical({ a: [{ c: 2, d: 1 }], b: 1 }));
  assert.equal(canonical({ a: null, b: 'x' }), '{"a":null,"b":"x"}');
});
