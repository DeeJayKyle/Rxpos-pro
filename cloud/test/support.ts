// Stand-ins for the Durable Object storage and R2, so the Worker's code runs under node --test.
import { DatabaseSync } from 'node:sqlite';
import type { Env, R2BucketLike } from '../src/app.ts';
import { handlePharmacy } from '../src/routes.ts';
import { PharmacyStore, type Sql } from '../src/store.ts';

export function memorySql(): Sql {
  const db = new DatabaseSync(':memory:');
  let depth = 0;
  return {
    exec(query, ...bindings) {
      const st = db.prepare(query);
      const isRead = /^\s*(SELECT|WITH)/i.test(query) || /RETURNING/i.test(query);
      if (isRead) return { toArray: () => st.all(...(bindings as never[])) as Record<string, unknown>[] };
      st.run(...(bindings as never[]));
      return { toArray: () => [] };
    },
    transaction(fn) {
      // Like storage.transactionSync: all or nothing.
      const name = `sp${depth++}`;
      db.exec(`SAVEPOINT ${name}`);
      try {
        const out = fn();
        db.exec(`RELEASE ${name}`);
        return out;
      } catch (e) {
        db.exec(`ROLLBACK TO ${name}`);
        db.exec(`RELEASE ${name}`);
        throw e;
      } finally {
        depth--;
      }
    },
  };
}

export class MemoryBucket implements R2BucketLike {
  readonly items = new Map<string, { bytes: Uint8Array; uploaded: Date }>();
  private clock = 0;
  async put(key: string, value: ReadableStream | ArrayBuffer | Uint8Array) {
    const bytes = value instanceof Uint8Array ? value
      : value instanceof ArrayBuffer ? new Uint8Array(value)
      : new Uint8Array(await new Response(value).arrayBuffer());
    this.items.set(key, { bytes, uploaded: new Date(Date.UTC(2026, 11, 13) + this.clock++ * 1000) });
  }
  async get(key: string) {
    const o = this.items.get(key);
    return o ? { body: new Response(o.bytes).body!, size: o.bytes.length } : null;
  }
  async delete(keys: string | string[]) {
    for (const k of Array.isArray(keys) ? keys : [keys]) this.items.delete(k);
  }
  async list({ prefix }: { prefix: string }) {
    const objects = [...this.items.entries()]
      .filter(([k]) => k.startsWith(prefix))
      .map(([key, o]) => ({ key, size: o.bytes.length, uploaded: o.uploaded }));
    return { objects, truncated: false };
  }
}

/** An environment with one store per pharmacy name, as the Durable Object namespace gives. */
export function memoryEnv(adminToken = 'admin-secret-for-tests'): Env & { stores: Map<string, PharmacyStore> } {
  const stores = new Map<string, PharmacyStore>();
  return {
    ADMIN_TOKEN: adminToken,
    BACKUPS: new MemoryBucket(),
    stores,
    PHARMACY: {
      idFromName: (name: string) => name,
      get: (id: unknown) => {
        const name = id as string;
        if (!stores.has(name)) stores.set(name, new PharmacyStore(memorySql()));
        return { fetch: (r: Request) => handlePharmacy(stores.get(name)!, r) };
      },
    },
  };
}

let n = 0;
/** A valid change record for [till], with a fresh UUIDv7. */
export function record(till: string, entity = 'sale', data: Record<string, unknown> = { total: 1000 }) {
  const ms = (Date.UTC(2026, 11, 13) + n++).toString(16).padStart(12, '0');
  const rand = (n * 7919).toString(16).padStart(15, '0').slice(-15);
  const id = `${ms.slice(0, 8)}-${ms.slice(8, 12)}-7${rand.slice(0, 3)}-8${rand.slice(3, 6)}-${rand.slice(6, 15).padEnd(12, '0')}`;
  return { id, at: Date.UTC(2026, 11, 13, 9), till, entity, entityId: `doc-${n}`, schemaVersion: 1, data };
}
