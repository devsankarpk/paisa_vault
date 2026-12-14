# Security review: Phase 2 (29 Nov 2026)

Checked against section 7 of the plan (CLAUDE.md). Read the code, ran the tests, built release builds. Not an outside audit.

## Section 7, line by line

| Requirement | Result | Evidence |
|---|---|---|
| Main database encrypted, key in Keystore or Keychain, opens in the background | Met | `encrypted_executor.dart`, `key_store.dart` |
| Vault database has its own key, needs PIN, fingerprint or Face ID every time | Met, with a known limit | `vault_key_service.dart`, ADR 0003. The biometric copy is guarded by the app's biometric check, not a hardware-bound key |
| Card number and PIN encrypted field by field (AES-256-GCM) | Met | `card_secret_store.dart`; tests show ciphertext, binding to the card, no readable digits in the file |
| App lock on open and after inactivity | Met | `lock_gate.dart`, `lock_controller.dart`; tests for idle timeout and leaving the app |
| Screenshots blocked in the whole app, blurred in the app switcher | Met on iPhone (owner checked 14 Dec); Android to check on the vivo | Android: secure flag for the whole app in release builds. iPhone and iPad: window hosted in a secure text field (not documented by Apple, ADR 0008) plus the blur cover. Check after each major iOS update |
| Phone cloud backups excluded | Met after this review | Android `allowBackup=false`. iPhone: the app folder is now marked excluded from iCloud and iTunes backups (was missing, see F1) |
| No network | Met | Release APK has no INTERNET and no READ_SMS (checked with aapt2, 29 Nov) |
| CVV never stored | Met | No column anywhere; test scans the schema; no CVV field in any form |
| PIN storage opt-in with warning | Met | Off by default, warning dialog, test |

## Findings and what was done

| # | Finding | Severity | Action |
|---|---|---|---|
| F1 | iPhone: the app folder (database, vault file, model) was not excluded from iCloud and iTunes backups. Data is encrypted and the keys stay on the phone, but the plan says backups are excluded | Medium | Fixed: folder marked excluded at every start |
| F2 | Erase everything left scheduled bill reminders, which would still fire after the cards were gone | Low | Fixed: reminders are cancelled before erasing; test |
| F3 | Revealed card number and card PIN were selectable, so they could be copied to the clipboard | Medium | Fixed: plain text, not selectable; test |
| F4 | The vault key list handed to the session was not overwritten after opening, only the session's copy was | Low | Fixed: the caller's list is overwritten too. Copies made inside the database library cannot be reached |
| F5 | iPhone screen recording or mirroring while a card or vault screen was open showed the content | Medium | Fixed: the blur cover shows while the screen is captured |
| F6 | Keyboards could learn or suggest from the card number and PIN fields | Low | Fixed: suggestions, autocorrect and personalised learning off on both fields |
| F7 | Backup file does not include cards or their bill settings, so a restore loses them. Not a leak: card secrets stay out on purpose | Functional | Fixed 29 Nov: cards and bill settings are always in the backup. Full numbers and saved PINs go in only if the owner switches it on, confirms a warning and unlocks the vault; passphrase then needs 12+ characters. CVV never. Hidden transactions never |
| F8 | Biometric copy of the vault key is not hardware-bound | Medium | Built 29 Nov (ADR 0003): Android Keystore RSA key needing a strong biometric per use, iPhone Keychain item with biometry access control; invalidated when biometrics change. Not yet tried on a phone |
| F9 | The hash key for repeat-SMS detection is not behind the PIN (it must work in the background) | Low | Accepted, written in ADR 0003 |
| F10 | PIN is 4 digits, so 10,000 values. Protection is the attempt limit and lockouts | Accepted | Documented in ADR 0003; longer PIN could be offered later |
| F11 | Memory: Dart cannot guarantee that copies of keys are wiped. A memory dump of an unlocked, running app could expose keys | Accepted | Standard for the platform; keys are closed and overwritten on every lock |

## Not checked

- No test against a rooted or jailbroken phone, a memory dump, or a malicious app with accessibility access.
- iPhone whole-app screenshot block seen working on 14 Dec (blank screenshot). The Android block and the iPad are still to see on a phone.
- Household sync (Phase 4) is not built; it needs its own review.

## Phone checks to run

1. iPhone: start a screen recording, open a card. Expect the blur over the app. Stop recording: the card shows again.
2. iPhone: reveal a card number, press and hold it. Nothing should be selectable.
3. iPhone and vivo: Erase everything with a credit card reminder set; confirm no reminder arrives afterwards.
