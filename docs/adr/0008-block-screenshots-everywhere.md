# ADR 0008: Block screenshots and screen recording in the whole app

Status: **Accepted** (14 Dec 2026, by the owner: "whole app, both phones"). Tasks S1 to S4 in `docs/PROGRESS.md`.

## Context

Until now only the card, hidden-vault and pairing pages were protected, and only Android really blocked screenshots. The owner wants no screenshots anywhere in the app.

## Decision

1. **Android:** `FLAG_SECURE` is set in `MainActivity.onCreate` for every release build, so the whole app blocks screenshots and recordings and the app switcher card is blank. Debug builds stay open (store listing images). A page asking to turn protection off is ignored in release builds.
2. **iPhone and iPad:** Apple has no official way to block a screenshot. The app's window is hosted inside the layer of a hidden secure text field (a password box), which iOS leaves out of screenshots and recordings. Installed once at the first `didBecomeActive`, release builds only. A size check turns the shield off instead of showing the app in the wrong place.
3. The existing blur cover (app switcher, screen recording) is now always on in release builds, as a second layer.
4. `SecureScreen` and the Dart channel stay; they are harmless and keep the tests.

## Consequences

- Owner and testers cannot screenshot the real app. Errors are described in words (already the rule). Store listing images come from debug or emulator builds.
- The iPhone method is not documented by Apple and a later iOS could change it. If it breaks, screenshots are allowed again but the blur remains. Check after every major iOS update (the owner screenshots any screen: it must be blank).
- First version of the shield used a small centred field and pushed the app to the bottom right (found on the iPhone, 14 Dec). The field now fills the window and the size check guards it.
- Guard test `mobile/test/core/whole_app_protection_test.dart` fails if the native protection is removed.
