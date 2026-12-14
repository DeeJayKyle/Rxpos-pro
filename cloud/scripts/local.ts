// A local copy of the cloud, for trying tills against it on one computer: the same Worker code, with each pharmacy's
// storage and the backups kept in memory. Nothing leaves this computer and everything is gone when it stops.
// Usage: node --experimental-strip-types --no-warnings scripts/local.ts [port]   (npm run local)
// It prints one line, "listening http://127.0.0.1:<port> admin <token>", once it is ready.
import { randomBytes } from 'node:crypto';
import { createServer } from 'node:http';
import { app } from '../src/app.ts';
import { memoryEnv } from '../test/support.ts';

const port = Number(process.argv[2] ?? process.env.PORT ?? 8787);
const admin = process.env.ADMIN_TOKEN ?? randomBytes(24).toString('hex');
const env = memoryEnv(admin);

const server = createServer(async (req, res) => {
  try {
    const chunks: Buffer[] = [];
    for await (const c of req) chunks.push(c as Buffer);
    const headers = new Headers();
    for (const [k, v] of Object.entries(req.headers)) if (typeof v === 'string') headers.set(k, v);
    const hasBody = req.method !== 'GET' && req.method !== 'HEAD';
    const request = new Request(`http://127.0.0.1:${port}${req.url}`, {
      method: req.method,
      headers,
      body: hasBody ? Buffer.concat(chunks) : undefined,
    });
    const reply = await app.fetch(request, env);
    const out: Record<string, string> = {};
    reply.headers.forEach((v, k) => { out[k] = v; });
    res.writeHead(reply.status, out);
    res.end(Buffer.from(await reply.arrayBuffer()));
  } catch (e) {
    res.writeHead(500, { 'content-type': 'application/json' });
    res.end(JSON.stringify({ error: String(e) }));
  }
});

// Only this computer can reach it.
server.listen(port, '127.0.0.1', () => {
  const at = server.address();
  const p = typeof at === 'object' && at ? at.port : port;
  console.log(`listening http://127.0.0.1:${p} admin ${admin}`);
});
