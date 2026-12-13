# SDK audit (30 Nov 2026)

Rule from `docs/privacy/data-inventory.md`: no third-party SDK may send data off the phone. Checked the direct dependencies in `pubspec.yaml`, the iPhone pods in `Podfile.lock`, and the release APK built on 30 Nov (permissions with aapt2, classes with a string search). Not a network capture: nothing here proves what is or is not sent at run time.

## Result: one SDK family fails the rule, or cannot be shown to pass

| Dependency | What it is | Network or telemetry | Verdict |
|---|---|---|---|
| ~~google_mlkit_text_recognition~~ (card scan) | Removed 12 Dec 2026 (ADR 0007). Card scan on iPhone and iPad now uses Apple's Vision framework through a small Swift channel; Android has no camera scan | None. Release APK and iPhone build checked: no `mlkit`, `firebase` or `datatransport` files or code | **Pass (removed)** |
| ~~mobile_scanner~~ replaced by lightweight_barcode_scanner 0.4.1 (QR scan) | ZXing-C++ decoding inside CameraX (Android) and AVFoundation (iPhone). Source read 12 Dec: no ML runtime, no Play services, no network code, only the CAMERA permission, empty Apple privacy manifest | None | **Pass** (pinned; re-read the source on every upgrade) |
| llamadart and its runtime | llama.cpp, local | None | Pass |
| drift, sqlite3 | Database | None | Pass |
| cryptography, cryptography_flutter, crypto | Crypto | None | Pass |
| flutter_secure_storage, local_auth | Keystore, Keychain, biometrics | None | Pass |
| flutter_local_notifications, timezone | Local notifications | None | Pass |
| nsd | Local mDNS | Local network only | Pass |
| pdf, qr_flutter | Pure Dart drawing | None | Pass |
| file_picker, share_plus, image_picker, path_provider | System pickers and share sheet. Share sends only where the user sends it | None | Pass |
| flutter_riverpod, path, logging | Pure Dart | None | Pass |

The release APK permissions are: RECEIVE_SMS, USE_BIOMETRIC, USE_FINGERPRINT, POST_NOTIFICATIONS, RECEIVE_BOOT_COMPLETED, VIBRATE, CAMERA, INTERNET, ACCESS_WIFI_STATE, CHANGE_WIFI_MULTICAST_STATE. No analytics, ads or crash-report SDK is a direct dependency.

## Status (12 Dec 2026): resolved, option 1 chosen
Google ML Kit is removed from both apps (ADR 0007, tasks M1 to M4). A CI step fails if `pubspec.lock` gains an ML Kit, Firebase, analytics or crash-report package. A traffic capture on the real phones is still worth doing in M6 as a final proof.

The notes below are the original finding, kept for the record.

## Why it matters
- From Phase 4 the Android app has INTERNET (needed for the household server). Before that, ML Kit's logging could not send anything. Now nothing in the permissions stops it. A "no traffic outside the home network" claim and the Phase 4 exit gate check "no traffic outside the LAN" will fail if ML Kit uploads.
- Google's disclosure says device information, not the text or images being scanned. So the card number is not what is claimed to be sent, but a device identifier and usage events still leave the phone, and our policy text says "data never leaves your device".
- Play's Data Safety form and Apple's privacy label would have to declare it.
- There is no supported setting to turn this logging off (searched 30 Nov; only an unofficial reflection hack was found, which is fragile and not recommended).

## Options (needs a decision)
1. **Remove ML Kit.** Card scan: iPhone could read card text with Apple's Vision (on-device, no Google code); Android already has NFC for cards, so camera scan could be iPhone only. QR: Android needs another reader (for example a pure Dart or ZXing based one) or typed pairing codes only. Cleanest for the privacy claim. Most work.
2. **Keep ML Kit, prove it.** Run the app with a packet capture (or router log) while scanning a card and a QR, and see whether anything leaves. If it does, choose 1 or 3. Cheap, but the result can change with SDK updates.
3. **Keep ML Kit and disclose it.** State in the privacy policy, the Data Safety form and the privacy label that Google ML Kit sends device and usage diagnostics. Easiest, but it contradicts "nothing leaves your phone" and weakens the main selling point.

Recommendation: do option 2 first (an hour with two phones), then 1 for whatever leaks. Option 3 only if the owner accepts the wording.

## Also found
- `docs/privacy/data-inventory.md` line 6 and `docs/privacy/privacy-policy-draft.md` line 38 say nothing leaves the phone and there is no analytics SDK. Not true until this is resolved. Left unchanged so the wording is decided together with the option.
- The Phase 2 security review table says "No network: release APK has no INTERNET". That was true on 29 Nov; Phase 4 changed it on purpose (see `docs/SECURITY_REVIEW_PHASE4.md`).

## Planned: speech recognition plugin (ADR 0006)
- Voice entry will use a plugin over the system recogniser (`speech_to_text`). By default the system recogniser may send audio to Google or Apple. The app must force on-device mode and refuse to listen if the phone cannot do it offline.
- Before release: read the plugin source and its Android and iOS manifests for extra permissions or services, then prove with airplane mode and a network capture that no audio leaves the phone. Result to be recorded here (task V7).
