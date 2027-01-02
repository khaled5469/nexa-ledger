# NexaLedger Build 39 — one-off iOS port

Frozen Android-source commit: `c44c37a032059f63b5722d676c185f8318163f30`.
Flutter 3.50.4, version 0.1.19+20, bundle ID `com.nexaledger.nexaledger`, deployment target iOS 15.0. The iOS port is separate from the ongoing Android release series. No Apple account or paid membership is required for the automated unsigned build or Mac simulator.

The old Build 39 ledger/database/UI behavior is retained. The only Dart changes supply a native share popover anchor (required on iPad) for invoices, purchase records, company backups and isolated demo exports. Existing SQLite plugin, file importer, PDF generator, local password gate, offline storage and demo workspace remain unchanged. The database and credential files live in the iOS app's sandbox; they are not exposed via Files app sharing. The lock is an app UI gate, **not encrypted SQLite storage**. iOS system backups may include local app files under device settings. Import/export is an explicit user action; no cloud sync has been added.

The app icon follows Build 39's existing blue (#01579b) white N. brand mark; glyphs use the already included DejaVu Sans Bold and its existing font license at assets/fonts/LICENSE-DejaVu.txt. iOS applies its own icon corners.

## CI artifacts

- **Mac iOS Simulator ONLY.zip**: unzip and install the simulator app on a Mac with Xcode (e.g. boot an iPhone simulator, then `xcrun simctl install booted Runner.app`). It cannot be installed on a physical iPhone.
- **iPhone UNSIGNED NOT INSTALLABLE.ipa**: device binary package only, without Apple development/distribution signing or mobile provisioning. It cannot be installed normally on an iPhone as supplied.
- **Simulator launch PNG**: screenshot from the smoke test, which checks the fresh local SQLite schema, empty company, integrity and live process, not a claim that every plugin works on a physical iPhone.

## Free personal-device build

On a Mac with compatible Xcode and an Apple ID, use the exact frozen iOS branch, install Flutter 3.50.4, then `flutter pub get`. Open `ios/Runner.xcworkspace` in Xcode after Flutter has generated the config and plugin setup (if needed run `flutter build ios --debug --no-codesign`). Select Runner, Signing & Capabilities, your Personal Team, and a connected iPhone; accept any Xcode/device Developer Mode prompts and Run. If the bundle ID is unavailable for your Personal Team, Xcode may require a unique identifier. A different bundle identifier means an independent app sandbox. Free personal provisioning is temporary and may require periodic re-signing; distribution via TestFlight/App Store normally needs an eligible Apple Developer Program account. No signing credentials are bundled.

Physical-device acceptance still needed: install/safety of existing backup import, real-company vs demo isolation, PDF share/Save to Files, reset guard, app lock/background/resume, and offline operation. Export existing backups before moving data between platforms. Don't uninstall the original app before verifying a successful restore.
