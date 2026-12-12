# RxPos Pro (Android first, then Windows)

RxPos Pro: the RxPOS pharmacy point of sale as a Flutter app, in its own repository. It is built **Android first, then Windows**,
from one set of code; the web version is a separate step later.

It started from the Flutter rebuild that was retired on 25 Nov 2026 (`archive/rxpos_flutter` in
[DeeJayKyle/rxpos](https://github.com/DeeJayKyle/rxpos) at RxPOS 1.43.0, commit `091bf1c`), which already had every
screen of the React app (see `PARITY.md`). The current RxPOS app, its cloud and the installed tills are not changed by
anything here.

It talks to the **same RxPOS cloud and sync protocol 2** as the React apps (`docs/ARCHITECTURE.md` in the RxPOS
repository), so pharmacies' data is never migrated: this app and the React app can run side by side.

## What changed from the retired app

- **Direct receipt printing on Android** (`lib/core/printer/`, `android/.../ReceiptPrinter.kt`): ESC/POS straight to a
  Bluetooth, USB (OTG) or network (port 9100) thermal printer, the cash drawer opened through the printer after a cash
  sale, a test print and an Open drawer button (This device → Receipt printer). Same bytes as the React app's
  `src/escpos.ts`; if a direct print fails, the print dialog opens, so a receipt is never lost.
- **Its own Android id** (`io.github.rxpos.flutter`, shown as "RxPos Pro"), so it installs next to the current app
  and the retired pilot while it is tested.
- **Self-update is off** (`selfUpdate` in `lib/core/update/app_updates.dart`): the cloud's update files still name the
  retired pilot builds. It comes back with this repository's own release step.
- The React app's shared test cases are copied into `test/shared/` (they were read from `../tests` before).
- CI: `.github/workflows/android.yml` (analyze, tests, tests against the real cloud code run locally, Android APK as a
  downloadable artifact). Nothing is published.

## Architecture

- **Feature first**: `lib/features/<feature>/{data,domain,presentation}`; shared code in `lib/core/`.
- **State**: Riverpod with code generation (`@riverpod`).
- **Device database**: Drift (SQLite). Records are kept as JSON documents keyed by table + id, the cloud's own shape,
  with the durable `outbox`, `tombstones`, refused changes and a `kv` table. A sale and its outbox entries are one
  transaction. Lookups by barcode and a medicine's batches and movements use indexes.
- **Network**: Dio with interceptors: the device token, retries with backoff for calls that are safe to repeat (sync),
  and plain-language failures.
- **Routing**: go_router, with the same paths as the React app.
- **Printing**: a Kotlin method channel (`rxpos/printer`) for direct ESC/POS printing; PDF and the print dialog
  (`printing`) otherwise.

## Working on it

```
flutter pub get
dart run build_runner build --delete-conflicting-outputs   # after changing @riverpod, @freezed or Drift tables
flutter analyze && flutter test
flutter run -d <android-id>   # on an Android phone or tablet
```

Tests against the real cloud code: run the RxPOS cloud (`worker/index.js` in the RxPOS repository) locally with
wrangler, as `.github/workflows/android.yml` does, then

```
RXPOS_CLOUD=http://127.0.0.1:8791 RXPOS_OWNER_KEY=<the local owner key> flutter test test/cloud
```

The plan, step by step, is in `ROADMAP.md`. The retired app's own build plan is kept in `PLAN.md`.
