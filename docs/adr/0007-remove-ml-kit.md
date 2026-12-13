# ADR 0007: Remove Google ML Kit

Status: **Accepted** (12 Dec 2026, by the owner, option 1 of `docs/SDK_AUDIT.md`). Tasks M1 to M6 in `docs/PROGRESS.md`.

## Context

Card scan (photo text reading) and Android QR scan use Google ML Kit. Its Android and iPhone libraries carry Google's logging code, and Google says ML Kit sends device and usage diagnostics. Android has INTERNET since Phase 4, so nothing stops it. This contradicts "nothing leaves your phone" and would change the Play Data safety form and the Apple privacy label.

## Decision

1. **Remove `google_mlkit_text_recognition`, `google_mlkit_commons` and `mobile_scanner`.** No Google ML Kit code stays in either app.
2. **Card scan, iPhone and iPad:** read the card photo with Apple's Vision text recogniser through a small Swift channel, behind the existing `TextScanner` interface. On the phone, no Google code, no network.
3. **Card scan, Android:** the camera scan button is removed. Android adds cards by typing, and by NFC later (already planned). No replacement text reader is added.
4. **QR scan, both phones:** one reader built on ZXing (C++), no Google code, replacing `mobile_scanner` on iPhone and Android alike, so there is one code path. The package is chosen and its source read in task M3 before it is added.
5. The photo is still deleted at once and the full card number is still never kept.

## Consequences

- Android loses camera card scan until NFC is built. Typing still works.
- The privacy claim, data inventory, policy draft and store forms can say no analytics or telemetry SDK is included, once the release APK and the iPhone pods are checked for `mlkit`, `datatransport` and `firebase`.
- Pairing must be tried again on a real iPhone and the vivo after the reader changes.
- The Android manifest can keep removing ACCESS_NETWORK_STATE (harmless). The shrinking note in `build.gradle.kts` can be revisited later.
