# RxPos Pro cloud

A Cloudflare Worker. Each pharmacy is one Durable Object with its own SQLite storage, which takes one request at a
time, so records from several tills are stored in one order. Backups go to an R2 bucket.

| Call | Who | What |
| --- | --- | --- |
| `GET /v1/health` | anyone | `{ ok, version }` |
| `POST /v1/admin/pharmacies/:pid/tills` `{ till }` | owner (admin token) | connects a till; returns its token once |
| `DELETE /v1/admin/pharmacies/:pid/tills/:till` | owner | disconnects a till |
| `POST /v1/p/:pid/push` `{ records }` | a till | stores up to 500 change records, each once by id |
| `GET /v1/p/:pid/pull?after=&limit=` | a till | shared records (medicines, customers, staff, settings) from the other tills |
| `GET /v1/p/:pid/status` | a till | records and tills seen |
| `PUT /v1/p/:pid/backups` | a till | a compressed copy of its database; the newest 30 per till are kept |
| `GET /v1/p/:pid/backups`, `GET /v1/p/:pid/backups/:till/:name` | a till | list and download, for restoring onto a new PC |

Rules the tests hold it to: a record is stored once and never changed or removed; sending it again is harmless; a
different record under an id already stored is kept aside and the first one stands; a push is all or nothing; a till
can only push its own records; one pharmacy's token never opens another pharmacy.

`npm test` runs everything on Node's SQLite. `npm run build` bundles the Worker without deploying.

To go live (needs the owner's Cloudflare account; not done yet): create the R2 bucket `rxpos-pro-backups`,
`wrangler secret put ADMIN_TOKEN`, `wrangler deploy`, then `node scripts/connect-till.mjs` for each till.
