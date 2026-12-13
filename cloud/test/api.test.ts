import assert from 'node:assert/strict';
import { test } from 'node:test';
import { app, KEEP_BACKUPS } from '../src/app.ts';
import { MemoryBucket, memoryEnv, record } from './support.ts';

const call = (env: ReturnType<typeof memoryEnv>, path: string, init: RequestInit = {}) =>
  app.request(`https://cloud.example${path}`, init, env);

async function connect(env: ReturnType<typeof memoryEnv>, pid: string, till: string): Promise<string> {
  const r = await call(env, `/v1/admin/pharmacies/${pid}/tills`, {
    method: 'POST',
    headers: { authorization: 'Bearer admin-secret-for-tests', 'content-type': 'application/json' },
    body: JSON.stringify({ till }),
  });
  assert.equal(r.status, 200);
  return ((await r.json()) as { token: string }).token;
}

test('health answers without a token', async () => {
  const r = await call(memoryEnv(), '/v1/health');
  assert.equal(r.status, 200);
  assert.equal(((await r.json()) as { ok: boolean }).ok, true);
});

test('only the admin token connects a till', async () => {
  const env = memoryEnv();
  for (const auth of [undefined, 'Bearer wrong', 'Bearer admin-secret-for-test']) {
    const r = await call(env, '/v1/admin/pharmacies/kampala-road/tills', {
      method: 'POST', headers: auth ? { authorization: auth } : {}, body: JSON.stringify({ till: 'W1' }),
    });
    assert.equal(r.status, 401);
  }
  const noAdmin = memoryEnv('');
  const r = await call(noAdmin, '/v1/admin/pharmacies/kampala-road/tills', {
    method: 'POST', headers: { authorization: 'Bearer ' }, body: '{}',
  });
  assert.equal(r.status, 401);
});

test('a till pushes, pulls and reads its status; pharmacies never see each other', async () => {
  const env = memoryEnv();
  const w1 = await connect(env, 'kampala-road', 'W1');
  const w2 = await connect(env, 'kampala-road', 'W2');
  const other = await connect(env, 'entebbe', 'W1');
  const recs = [record('W1', 'product', { name: 'Paracetamol' }), record('W1', 'sale')];
  const push = await call(env, '/v1/p/kampala-road/push', {
    method: 'POST', headers: { authorization: `Bearer ${w1}`, 'content-type': 'application/json' }, body: JSON.stringify({ records: recs }),
  });
  assert.equal(push.status, 200);
  assert.deepEqual(((await push.json()) as { accepted: string[] }).accepted, recs.map((r) => r.id));

  const pull = await call(env, '/v1/p/kampala-road/pull?after=0', { headers: { authorization: `Bearer ${w2}` } });
  const got = (await pull.json()) as { records: { entity: string }[] };
  assert.deepEqual(got.records.map((r) => r.entity), ['product']);

  // The other pharmacy's token does not open this pharmacy, and its own store is empty.
  const cross = await call(env, '/v1/p/kampala-road/pull?after=0', { headers: { authorization: `Bearer ${other}` } });
  assert.equal(cross.status, 401);
  const status = await call(env, '/v1/p/entebbe/status', { headers: { authorization: `Bearer ${other}` } });
  assert.equal(((await status.json()) as { records: number }).records, 0);

  const bad = await call(env, '/v1/p/kampala-road/push', { method: 'POST', headers: { authorization: `Bearer ${w1}` }, body: 'not json' });
  assert.equal(bad.status, 400);
  const noToken = await call(env, '/v1/p/kampala-road/push', { method: 'POST', body: '{"records":[]}' });
  assert.equal(noToken.status, 401);
  const badId = await call(env, '/v1/p/Kampala_Road/status', { headers: { authorization: `Bearer ${w1}` } });
  assert.equal(badId.status, 404);
});

test('backups: a till uploads, lists and downloads; only the newest are kept', async () => {
  const env = memoryEnv();
  const w1 = await connect(env, 'kampala-road', 'W1');
  const bytes = new Uint8Array([31, 139, 8, 0, 1, 2, 3]);
  const up = await call(env, '/v1/p/kampala-road/backups', {
    method: 'PUT', headers: { authorization: `Bearer ${w1}`, 'content-length': String(bytes.length) }, body: bytes,
  });
  assert.equal(up.status, 200);
  const { key } = (await up.json()) as { key: string };
  assert.match(key, /^W1\/\d{4}-\d{2}-\d{2}T\d{2}-\d{2}-\d{2}Z\.sqlite\.gz$/);
  const list = (await (await call(env, '/v1/p/kampala-road/backups', { headers: { authorization: `Bearer ${w1}` } })).json()) as {
    backups: { key: string; size: number }[];
  };
  assert.deepEqual(list.backups.map((b) => b.key), [key]);
  const down = await call(env, `/v1/p/kampala-road/backups/${key}`, { headers: { authorization: `Bearer ${w1}` } });
  assert.deepEqual(new Uint8Array(await down.arrayBuffer()), bytes);
  const none = await call(env, '/v1/p/kampala-road/backups', { method: 'PUT', body: bytes, headers: { 'content-length': '7' } });
  assert.equal(none.status, 401);
  const sneaky = await call(env, '/v1/p/kampala-road/backups/W1/..%2F..%2Fentebbe.sqlite.gz', { headers: { authorization: `Bearer ${w1}` } });
  assert.equal(sneaky.status, 404);

  // Old ones go once there are more than the number kept.
  const bucket = env.BACKUPS as MemoryBucket;
  for (let i = 0; i < KEEP_BACKUPS + 5; i++) bucket.items.set(`kampala-road/W1/2026-01-${String(i + 1).padStart(2, '0')}T00-00-00Z.sqlite.gz`, { bytes, uploaded: new Date() });
  await call(env, '/v1/p/kampala-road/backups', {
    method: 'PUT', headers: { authorization: `Bearer ${w1}`, 'content-length': String(bytes.length) }, body: bytes,
  });
  assert.equal([...bucket.items.keys()].filter((k) => k.startsWith('kampala-road/W1/')).length, KEEP_BACKUPS);
});
