# RxPos Pro

RxPos Pro, a pharmacy point of sale built fresh to run alongside RxPOS as its own product: Windows first, then Android and the web portal, all from this one repository. The
current RxPOS app and its repository are not touched by anything here.

| Folder | What it holds |
| --- | --- |
| `apps/till` | The till app (Flutter): Windows now, Android later from the same code |
| `packages/schema` | The database tables and the change-record format, shared by every app and the cloud |
| `packages/test-cases` | Money and stock cases every app must pass |
| `docs` | The data model and stock ledger rules |
| `cloud` | The cloud service each till sends its records and backups to (Cloudflare Worker) |
| `apps/web` | Later phases |

Each push runs `.github/workflows/till.yml`: analysis, tests, pictures of the main screens, and the Windows app with
its installer as downloadable artifacts. Nothing is released from here.

The earlier ported code is in this repository's history (commit 71a02b4) and on the `windows` and `catch-up-143`
branches.
