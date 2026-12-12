# Roadmap

Android first, then Windows, then the web (a separate repository). Each step ends with tests passing in CI.

## Android

1. [x] New repository from the retired Flutter app (screens, Drift SQLite on the device, sync protocol 2 with the
       same cloud).
2. [x] Direct receipt printing and the cash drawer (Bluetooth, USB, network ESC/POS), with a test print.
3. [x] CI green: analyze, 647 tests, tests against the real cloud code, Android APK (12 Dec 2026). The app was retired on 25 Nov and the
       React app and cloud have moved on since, so expect some fixes here.
4. [ ] Try the APK on a real till: sign in, first download, a cash sale with the receipt printed and the drawer
       opened, a sale offline then synced, a barcode scan with the camera and with a USB scanner.
5. [ ] Catch up with what the React app added after 25 Nov (RxPOS 1.40 to 1.43 and later) and keep `test/shared/`
       in step with it.
6. [ ] Release signing (the repository's Android signing secrets) and a decision on the app id: its own
       (`io.github.rxpos.flutter`) or replacing the retired pilot (`io.github.rxpos.rxpos`).
7. [ ] Its own update channel, then turn `selfUpdate` back on.

## Windows

8. [ ] Windows build in CI (the `windows/` folder is already here), and direct printing to a Windows printer.
9. [ ] Installer and updates.

## Web

10. [ ] Plan the web version in its own repository.
