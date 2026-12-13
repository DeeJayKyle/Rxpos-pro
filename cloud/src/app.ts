// The public API every till talks to. Each pharmacy is one Durable Object (its own storage, one request at a time);
// backups go to R2. Nothing here holds a pharmacy's data outside that pharmacy's own object and backup folder.

import { Hono } from 'hono';
import { PHARMACY_ID, TILL_CODE } from './records.ts';

export interface Env {
  PHARMACY: { idFromName(name: string): unknown; get(id: unknown): { fetch(request: Request): Promise<Response> } };
  BACKUPS: R2BucketLike;
  ADMIN_TOKEN?: string;
}

/** The part of an R2 bucket the backups use, so tests can stand in for it. */
export interface R2BucketLike {
  put(key: string, value: ReadableStream | ArrayBuffer | Uint8Array, options?: { customMetadata?: Record<string, string> }): Promise<unknown>;
  get(key: string): Promise<{ body: ReadableStream; size: number } | null>;
  delete(keys: string | string[]): Promise<void>;
  list(options: { prefix: string; cursor?: string; limit?: number }): Promise<{
    objects: { key: string; size: number; uploaded: Date }[];
    truncated: boolean;
    cursor?: string;
  }>;
}

export const VERSION = '0.3.0';
export const MAX_BACKUP_BYTES = 200 * 1024 * 1024;
export const KEEP_BACKUPS = 30;
const MAX_PUSH_BYTES = 8 * 1024 * 1024;

type App = { Bindings: Env };
export const app = new Hono<App>();

function pharmacy(env: Env, pid: string) {
  return env.PHARMACY.get(env.PHARMACY.idFromName(pid));
}

function bearer(header: string | undefined): string | null {
  const m = /^Bearer (.+)$/.exec(header ?? '');
  return m ? m[1].trim() : null;
}

/** Same-length compare, so the admin token can't be guessed a character at a time from timing. */
function sameSecret(a: string, b: string): boolean {
  const x = new TextEncoder().encode(a);
  const y = new TextEncoder().encode(b);
  let diff = x.length ^ y.length;
  for (let i = 0; i < Math.max(x.length, y.length); i++) diff |= (x[i] ?? 0) ^ (y[i] ?? 0);
  return diff === 0;
}

function internal(path: string, init: RequestInit & { token?: string | null } = {}): Request {
  const headers = new Headers(init.headers);
  if (init.token) headers.set('x-till-token', init.token);
  return new Request(`https://pharmacy${path}`, { ...init, headers });
}

app.get('/v1/health', (c) => c.json({ ok: true, version: VERSION }));

// Every pharmacy route checks the pharmacy id first.
app.use('/v1/p/:pid/*', async (c, next) => {
  if (!PHARMACY_ID.test(c.req.param('pid') ?? '')) return c.json({ error: 'Unknown pharmacy' }, 404);
  await next();
});
app.use('/v1/admin/*', async (c, next) => {
  const want = c.env.ADMIN_TOKEN;
  const got = bearer(c.req.header('authorization'));
  if (!want || !got || !sameSecret(got, want)) return c.json({ error: 'Not allowed' }, 401);
  await next();
});

// Owner tools: connect a till (its token is shown once) or disconnect it.
app.post('/v1/admin/pharmacies/:pid/tills', async (c) => {
  const pid = c.req.param('pid');
  if (!PHARMACY_ID.test(pid)) return c.json({ error: 'A pharmacy id is 3 to 40 small letters, digits or dashes' }, 400);
  const body = await c.req.json<{ till?: string }>().catch(() => ({}) as { till?: string });
  return pharmacy(c.env, pid).fetch(internal('/tills', { method: 'POST', body: JSON.stringify({ till: body.till }) }));
});
app.delete('/v1/admin/pharmacies/:pid/tills/:till', async (c) => {
  const pid = c.req.param('pid');
  if (!PHARMACY_ID.test(pid)) return c.json({ error: 'Unknown pharmacy' }, 404);
  return pharmacy(c.env, pid).fetch(internal(`/tills/${encodeURIComponent(c.req.param('till'))}`, { method: 'DELETE' }));
});

app.post('/v1/p/:pid/push', async (c) => {
  const size = Number(c.req.header('content-length') ?? '0');
  if (size > MAX_PUSH_BYTES) return c.json({ error: 'Send fewer records at a time' }, 413);
  const body = await c.req.text();
  if (body.length > MAX_PUSH_BYTES) return c.json({ error: 'Send fewer records at a time' }, 413);
  return pharmacy(c.env, c.req.param('pid')).fetch(
    internal('/push', { method: 'POST', body, token: bearer(c.req.header('authorization')), headers: { 'content-type': 'application/json' } }),
  );
});

app.get('/v1/p/:pid/pull', (c) => {
  const q = new URLSearchParams({ after: c.req.query('after') ?? '0', limit: c.req.query('limit') ?? '500' });
  return pharmacy(c.env, c.req.param('pid')).fetch(internal(`/pull?${q}`, { token: bearer(c.req.header('authorization')) }));
});

app.get('/v1/p/:pid/status', (c) =>
  pharmacy(c.env, c.req.param('pid')).fetch(internal('/status', { token: bearer(c.req.header('authorization')) })));

/** The till code for this request's token, or the refusal to send back. */
async function tillOf(env: Env, pid: string, auth: string | undefined): Promise<string | Response> {
  const r = await pharmacy(env, pid).fetch(internal('/auth', { method: 'POST', token: bearer(auth) }));
  if (!r.ok) return r;
  return ((await r.json()) as { till: string }).till;
}

// Backups: a till uploads a compressed copy of its database; the newest 30 per till are kept.
app.put('/v1/p/:pid/backups', async (c) => {
  const pid = c.req.param('pid');
  const till = await tillOf(c.env, pid, c.req.header('authorization'));
  if (till instanceof Response) return till;
  const size = Number(c.req.header('content-length') ?? '0');
  if (!size) return c.json({ error: 'Send the backup with its length' }, 411);
  if (size > MAX_BACKUP_BYTES) return c.json({ error: 'The backup is too large' }, 413);
  const body = c.req.raw.body;
  if (!body) return c.json({ error: 'The backup is empty' }, 400);
  const stamp = new Date().toISOString().replaceAll(':', '-').replace(/\.\d+Z$/, 'Z');
  const key = `${pid}/${till}/${stamp}.sqlite.gz`;
  await c.env.BACKUPS.put(key, body, { customMetadata: { till, schema: c.req.header('x-schema-version') ?? '' } });
  // Keep the newest few for this till.
  const mine = await listAll(c.env.BACKUPS, `${pid}/${till}/`);
  const old = mine.sort((a, b) => b.key.localeCompare(a.key)).slice(KEEP_BACKUPS).map((o) => o.key);
  if (old.length > 0) await c.env.BACKUPS.delete(old);
  return c.json({ key: key.slice(pid.length + 1), size });
});

app.get('/v1/p/:pid/backups', async (c) => {
  const pid = c.req.param('pid');
  const till = await tillOf(c.env, pid, c.req.header('authorization'));
  if (till instanceof Response) return till;
  const all = await listAll(c.env.BACKUPS, `${pid}/`);
  return c.json({
    backups: all
      .sort((a, b) => b.key.localeCompare(a.key))
      .map((o) => ({ key: o.key.slice(pid.length + 1), size: o.size, uploaded: o.uploaded.toISOString() })),
  });
});

app.get('/v1/p/:pid/backups/:till/:name', async (c) => {
  const pid = c.req.param('pid');
  const till = await tillOf(c.env, pid, c.req.header('authorization'));
  if (till instanceof Response) return till;
  const name = c.req.param('name');
  if (!TILL_CODE.test(c.req.param('till')) || !/^[0-9TZ-]+\.sqlite\.gz$/.test(name)) return c.json({ error: 'Not found' }, 404);
  const obj = await c.env.BACKUPS.get(`${pid}/${c.req.param('till')}/${name}`);
  if (!obj) return c.json({ error: 'Not found' }, 404);
  return new Response(obj.body, { headers: { 'content-type': 'application/gzip', 'content-length': String(obj.size) } });
});

app.notFound((c) => c.json({ error: 'Not found' }, 404));

async function listAll(bucket: R2BucketLike, prefix: string) {
  const out: { key: string; size: number; uploaded: Date }[] = [];
  let cursor: string | undefined;
  do {
    const page = await bucket.list({ prefix, cursor, limit: 1000 });
    out.push(...page.objects);
    cursor = page.truncated ? page.cursor : undefined;
  } while (cursor);
  return out;
}
