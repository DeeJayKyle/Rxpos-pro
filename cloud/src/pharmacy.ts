// The Durable Object for one pharmacy. It owns that pharmacy's SQLite storage and answers the Worker's internal calls.

import { DurableObject } from 'cloudflare:workers';
import { handlePharmacy } from './routes.ts';
import { PharmacyStore } from './store.ts';

export class Pharmacy extends DurableObject<Record<string, never>> {
  private readonly store: PharmacyStore;

  constructor(ctx: DurableObjectState, env: Record<string, never>) {
    super(ctx, env);
    const storage = ctx.storage;
    this.store = new PharmacyStore({
      exec: (q, ...b) => storage.sql.exec(q, ...(b as SqlStorageValue[])),
      transaction: (fn) => storage.transactionSync(fn),
    });
  }

  override fetch(request: Request): Promise<Response> {
    return handlePharmacy(this.store, request);
  }
}
