// One pharmacy's records in the cloud. The Durable Object gives it SQLite storage and runs one request at a time,
// so pushes from several tills are applied in a single order. Tests run the same code on node:sqlite.

import { type ChangeRecord, problemWith, SHARED, TILL_CODE } from './records.ts';

export type Row = Record<string, unknown>;

export interface Sql {
  exec(query: string, ...bindings: unknown[]): { toArray(): Row[] };
  transaction<T>(fn: () => T): T;
}

export const MAX_BATCH = 500;

const MIGRATIONS = [
  `CREATE TABLE IF NOT EXISTS till (
    code        TEXT PRIMARY KEY,
    token_hash  TEXT NOT NULL UNIQUE,
    created_at  INTEGER NOT NULL,
    revoked_at  INTEGER,
    last_seen   INTEGER
  )`,
  `CREATE TABLE IF NOT EXISTS record (
    seq        INTEGER PRIMARY KEY AUTOINCREMENT,
    id         TEXT NOT NULL UNIQUE,
    till       TEXT NOT NULL,
    entity     TEXT NOT NULL,
    entity_id  TEXT NOT NULL,
    at         INTEGER NOT NULL,
    received   INTEGER NOT NULL,
    payload    TEXT NOT NULL
  )`,
  'CREATE INDEX IF NOT EXISTS record_till ON record (till, seq)',
  'CREATE INDEX IF NOT EXISTS record_entity ON record (entity, entity_id)',
  // A record id seen again with different contents is kept here for a person to look at; the first one stands.
  `CREATE TABLE IF NOT EXISTS conflict (
    id        TEXT NOT NULL,
    till      TEXT NOT NULL,
    received  INTEGER NOT NULL,
    payload   TEXT NOT NULL
  )`,
  `CREATE TRIGGER IF NOT EXISTS record_no_update BEFORE UPDATE ON record BEGIN SELECT RAISE(ABORT, 'records are never changed'); END`,
  `CREATE TRIGGER IF NOT EXISTS record_no_delete BEFORE DELETE ON record BEGIN SELECT RAISE(ABORT, 'records are never deleted'); END`,
];

export class Refused extends Error {
  readonly status: number;
  constructor(status: number, message: string) {
    super(message);
    this.status = status;
  }
}

export interface PushResult {
  accepted: string[]; // new records, now stored
  duplicates: string[]; // already stored, same contents
  conflicts: string[]; // already stored with other contents; the stored one stands
  seq: number; // the newest record number in this pharmacy
}

export interface PullResult {
  records: ChangeRecord[];
  last: number; // pass as `after` next time
  more: boolean;
}

export async function sha256(text: string): Promise<string> {
  const d = await crypto.subtle.digest('SHA-256', new TextEncoder().encode(text));
  return [...new Uint8Array(d)].map((b) => b.toString(16).padStart(2, '0')).join('');
}

export function newToken(): string {
  const b = crypto.getRandomValues(new Uint8Array(32));
  return btoa(String.fromCharCode(...b)).replaceAll('+', '-').replaceAll('/', '_').replace(/=+$/, '');
}

/** The same JSON for the same record, whatever order its keys came in. */
export function canonical(v: unknown): string {
  if (Array.isArray(v)) return `[${v.map(canonical).join(',')}]`;
  if (v && typeof v === 'object') {
    const o = v as Record<string, unknown>;
    return `{${Object.keys(o).sort().map((k) => `${JSON.stringify(k)}:${canonical(o[k])}`).join(',')}}`;
  }
  return JSON.stringify(v);
}

export class PharmacyStore {
  private readonly sql: Sql;
  private readonly now: () => number;

  constructor(sql: Sql, now: () => number = Date.now) {
    this.sql = sql;
    this.now = now;
    for (const m of MIGRATIONS) this.sql.exec(m);
  }

  /** Adds a till (or gives it a new token, which stops the old one) and returns the token, shown once. */
  async addTill(code: string): Promise<string> {
    if (!TILL_CODE.test(code)) throw new Refused(400, 'A till code is a capital letter and up to 3 letters or digits');
    const token = newToken();
    const hash = await sha256(token);
    this.sql.exec(
      `INSERT INTO till (code, token_hash, created_at) VALUES (?, ?, ?)
       ON CONFLICT (code) DO UPDATE SET token_hash = excluded.token_hash, created_at = excluded.created_at, revoked_at = NULL`,
      code, hash, this.now(),
    );
    return token;
  }

  revokeTill(code: string): void {
    this.sql.exec('UPDATE till SET revoked_at = ? WHERE code = ?', this.now(), code);
  }

  /** The till a token belongs to, or a 401. */
  async tillFor(token: string | null | undefined): Promise<string> {
    if (!token) throw new Refused(401, 'This till is not connected');
    const rows = this.sql.exec('SELECT code, revoked_at FROM till WHERE token_hash = ?', await sha256(token)).toArray();
    if (rows.length === 0 || rows[0].revoked_at != null) throw new Refused(401, 'This till is not connected');
    const code = rows[0].code as string;
    this.sql.exec('UPDATE till SET last_seen = ? WHERE code = ?', this.now(), code);
    return code;
  }

  push(till: string, records: unknown): PushResult {
    if (!Array.isArray(records)) throw new Refused(400, 'records must be a list');
    if (records.length > MAX_BATCH) throw new Refused(413, `Send at most ${MAX_BATCH} records at a time`);
    records.forEach((r, i) => {
      const p = problemWith(r);
      if (p) throw new Refused(400, `Record ${i + 1}: ${p}`);
      if ((r as ChangeRecord).till !== till) throw new Refused(403, `Record ${i + 1} belongs to till ${(r as ChangeRecord).till}`);
    });
    const out: PushResult = { accepted: [], duplicates: [], conflicts: [], seq: 0 };
    const received = this.now();
    this.sql.transaction(() => {
      for (const r of records as ChangeRecord[]) {
        const payload = canonical(r);
        const had = this.sql.exec('SELECT payload FROM record WHERE id = ?', r.id).toArray();
        if (had.length > 0) {
          if (had[0].payload === payload) {
            out.duplicates.push(r.id);
          } else {
            this.sql.exec('INSERT INTO conflict (id, till, received, payload) VALUES (?, ?, ?, ?)', r.id, till, received, payload);
            out.conflicts.push(r.id);
          }
          continue;
        }
        this.sql.exec(
          'INSERT INTO record (id, till, entity, entity_id, at, received, payload) VALUES (?, ?, ?, ?, ?, ?, ?)',
          r.id, till, r.entity, r.entityId, r.at, received, payload,
        );
        out.accepted.push(r.id);
      }
    });
    out.seq = this.lastSeq();
    return out;
  }

  /** Shared records (medicines, customers, staff, settings) saved by the other tills since [after]. */
  pull(till: string, after: number, limit = 500): PullResult {
    const n = Math.max(1, Math.min(MAX_BATCH, Math.floor(limit)));
    const marks = SHARED.map(() => '?').join(', ');
    const rows = this.sql.exec(
      `SELECT seq, payload FROM record WHERE seq > ? AND till <> ? AND entity IN (${marks}) ORDER BY seq LIMIT ?`,
      Math.max(0, Math.floor(after)), till, ...SHARED, n + 1,
    ).toArray();
    const more = rows.length > n;
    const page = rows.slice(0, n);
    return {
      records: page.map((r) => JSON.parse(r.payload as string) as ChangeRecord),
      last: page.length > 0 ? (page[page.length - 1].seq as number) : Math.max(0, Math.floor(after)),
      more,
    };
  }

  lastSeq(): number {
    return (this.sql.exec('SELECT COALESCE(MAX(seq), 0) AS s FROM record').toArray()[0].s as number) ?? 0;
  }

  status(): { records: number; tills: { code: string; lastSeen: number | null; records: number; connected: boolean }[] } {
    const tills = this.sql.exec(
      `SELECT t.code, t.last_seen, t.revoked_at, (SELECT COUNT(*) FROM record r WHERE r.till = t.code) AS n FROM till t ORDER BY t.code`,
    ).toArray();
    return {
      records: this.sql.exec('SELECT COUNT(*) AS n FROM record').toArray()[0].n as number,
      tills: tills.map((t) => ({
        code: t.code as string,
        lastSeen: (t.last_seen as number | null) ?? null,
        records: t.n as number,
        connected: t.revoked_at == null,
      })),
    };
  }
}
