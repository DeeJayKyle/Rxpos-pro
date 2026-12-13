// What the Pharmacy Durable Object answers. The public API is in app.ts; these are internal calls from it.

import { PharmacyStore, Refused } from './store.ts';

const json = (body: unknown, status = 200) =>
  new Response(JSON.stringify(body), { status, headers: { 'content-type': 'application/json' } });

export async function handlePharmacy(store: PharmacyStore, request: Request): Promise<Response> {
  const url = new URL(request.url);
  const path = url.pathname;
  try {
    if (request.method === 'POST' && path === '/tills') {
      const body = (await request.json()) as { till?: unknown };
      return json({ till: body.till, token: await store.addTill(String(body.till ?? '')) });
    }
    if (request.method === 'DELETE' && path.startsWith('/tills/')) {
      store.revokeTill(decodeURIComponent(path.slice('/tills/'.length)));
      return json({ ok: true });
    }
    // Everything below is a till's own call, with its token.
    const till = await store.tillFor(request.headers.get('x-till-token'));
    if (request.method === 'POST' && path === '/auth') return json({ till });
    if (request.method === 'POST' && path === '/push') {
      const body = (await request.json()) as { records?: unknown };
      return json(store.push(till, body.records));
    }
    if (request.method === 'GET' && path === '/pull') {
      const after = Number(url.searchParams.get('after') ?? '0');
      const limit = Number(url.searchParams.get('limit') ?? '500');
      if (!Number.isFinite(after) || !Number.isFinite(limit)) throw new Refused(400, 'after and limit are numbers');
      return json(store.pull(till, after, limit));
    }
    if (request.method === 'GET' && path === '/status') return json({ till, ...store.status() });
    return json({ error: 'Not found' }, 404);
  } catch (e) {
    if (e instanceof Refused) return json({ error: e.message }, e.status);
    if (e instanceof SyntaxError) return json({ error: 'The body is not JSON' }, 400);
    throw e;
  }
}
