// Connects a till to the cloud and prints its token once, to paste into the till's Settings > Cloud and backups.
// Usage: ADMIN_TOKEN=... node scripts/connect-till.mjs https://<worker-address> <pharmacy-id> <till-code>
// Running it again for the same till gives it a new token and stops the old one.
const [base, pharmacy, till] = process.argv.slice(2);
const admin = process.env.ADMIN_TOKEN;
if (!base || !pharmacy || !till || !admin) {
  console.error('Usage: ADMIN_TOKEN=... node scripts/connect-till.mjs https://<worker-address> <pharmacy-id> <till-code>');
  process.exit(2);
}
const r = await fetch(new URL(`/v1/admin/pharmacies/${encodeURIComponent(pharmacy)}/tills`, base), {
  method: 'POST',
  headers: { authorization: `Bearer ${admin}`, 'content-type': 'application/json' },
  body: JSON.stringify({ till }),
});
const body = await r.json();
if (!r.ok) {
  console.error(`Refused (${r.status}): ${body.error}`);
  process.exit(1);
}
console.log(`Till ${body.till} of ${pharmacy} is connected. Its token, shown only now:\n\n${body.token}\n`);
