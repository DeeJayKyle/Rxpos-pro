// The change record format, as packages/schema/change-record.schema.json describes it. Checked by hand so the Worker
// carries no schema library.

export const ENTITIES = [
  'sale', 'sale_void', 'return', 'quote', 'shift', 'cash_movement', 'day_close', 'day_reopen', 'purchase', 'purchase_correction', 'purchase_order', 'stock_transfer', 'transfer_receipt', 'supplier_payment', 'supplier_return', 'missed_sale', 'stock_adjust', 'product_merge',
  'stock_count', 'expense', 'customer_payment', 'insurer_payment', 'prescription', 'product', 'customer', 'supplier', 'insurer', 'user', 'setting', 'voucher',
  'expense_category', 'money_account', 'bank_move', 'loan', 'loan_payment', 'staff_member', 'attendance', 'salary_advance', 'payroll_run',
  'customer_reminder', 'storage_reading', 'calendar_event', 'note_page', 'quiz_result',
  'unit_change', 'opening_stock', 'sale_edit', 'rx_pending', 'rx_status', 'shift_recount',
] as const;
export type Entity = (typeof ENTITIES)[number];

/** Records every till applies from the others: the shared lists rather than one till's own documents. */
export const SHARED: readonly Entity[] = ['product', 'customer', 'supplier', 'insurer', 'user', 'setting', 'voucher', 'expense_category', 'money_account', 'calendar_event', 'note_page'];

export interface ChangeRecord {
  id: string;
  at: number;
  till: string;
  entity: Entity;
  entityId: string;
  schemaVersion: 1;
  data: Record<string, unknown>;
}

const UUID7 = /^[0-9a-f]{8}-[0-9a-f]{4}-7[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/;
const TILL = /^[A-Z][0-9A-Z]{0,3}$/;
const KEYS = new Set(['id', 'at', 'till', 'entity', 'entityId', 'schemaVersion', 'data']);

/** Null when [r] is a valid change record, otherwise what is wrong with it. */
export function problemWith(r: unknown): string | null {
  if (typeof r !== 'object' || r === null || Array.isArray(r)) return 'not an object';
  const o = r as Record<string, unknown>;
  for (const k of Object.keys(o)) if (!KEYS.has(k)) return `unknown field ${k}`;
  if (typeof o.id !== 'string' || !UUID7.test(o.id)) return 'id is not a UUIDv7';
  if (typeof o.at !== 'number' || !Number.isInteger(o.at) || o.at < 0) return 'at is not a time';
  if (typeof o.till !== 'string' || !TILL.test(o.till)) return 'till is not a till code';
  if (typeof o.entity !== 'string' || !(ENTITIES as readonly string[]).includes(o.entity)) return 'unknown entity';
  if (typeof o.entityId !== 'string' || o.entityId.length === 0 || o.entityId.length > 100) return 'entityId is missing';
  if (o.schemaVersion !== 1) return 'schemaVersion must be 1';
  if (typeof o.data !== 'object' || o.data === null || Array.isArray(o.data)) return 'data is not an object';
  return null;
}

export const TILL_CODE = TILL;
export const PHARMACY_ID = /^[a-z0-9][a-z0-9-]{2,39}$/;
