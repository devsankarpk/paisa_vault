# ADR 0003: How vault.db is locked

Status: **Accepted** (28 Nov 2026). Built in Phase 2, Week 2. The biometric copy became hardware-bound on 29 Nov 2026 (see "Hardware-bound biometric copy"); not yet tried on a phone.

## Context

CLAUDE.md sections 3.6 and 7 want hidden transactions and card secrets in a separate encrypted database that opens only after PIN, fingerprint or Face ID, every time. main.db is different: its key sits in the Keystore or Keychain so new SMS can be saved in the background.

## Decision

1. **vault.db has its own random 256-bit key.** It is a separate file, opened with the same SQLCipher-compatible settings as main.db.
2. **The key is never stored as it is.** It is wrapped with AES-256-GCM under a key made from the PIN (PBKDF2-HMAC-SHA256, 200,000 rounds, random 16-byte salt). Only a correct PIN unwraps it.
3. **The PIN's attempt limit applies first.** Opening the vault calls the same PIN check as the lock screen, so guessing is slowed the same way. A locked-out PIN cannot open the vault even when correct.
4. **Face ID and fingerprint use a second copy** of the key kept in the Keystore or Keychain. The app reads it only after a successful biometric check, and only if the user turned biometrics on. It is created the first time the vault is opened with the PIN while biometrics are on.
5. **The key is first created on the first PIN opening of the vault**, not at setup, so older installs need no migration.
6. **Locking closes vault.db and drops the key from memory.** This happens whenever the app locks (auto-lock, leaving the app). The vault object throws if used while closed, so no code can reach it by accident.
7. **Every opening is logged** in the vault (time and method: pin or biometric).
8. **"Erase everything"** deletes vault.db and both stored keys.

## Known limit (fixed 29 Nov, see below)

The biometric copy (point 4) is protected by the app's own biometric check, not by a key bound to the phone's secure hardware. Someone who can read the app's Keychain or Keystore entries on an unlocked or rooted phone could read that copy. The PIN copy has no such weakness: it is useless without the PIN. Anyone who needs that stronger guarantee can leave biometrics off for the vault.

**Planned hardening:** a hardware-bound, biometric-gated key (Android Keystore with `setUserAuthenticationRequired`, iOS Keychain access control `biometryCurrentSet`) through a small native plugin. It is left for the security review at the end of Phase 2.

## Why not the alternatives

- *Key only in the Keychain or Keystore, no PIN:* nothing then ties the vault to the owner. Anyone who opens the app could read it.
- *Key from the PIN only, no biometric copy:* safe, but the owner would type the PIN every time, and the plan asks for biometric opening.
- *A 4-digit PIN as the sole secret on a stolen file:* the PIN has only 10,000 values, so the wrapped key alone does not stop an offline guess. It is kept in the Keystore or Keychain, which gives device protection and the attempt limit above.

## Checks

Tested (`test/vault/vault_test.dart`): closed until opened; wrong PIN refused and counted; lockout stops even the right PIN; wrong key cannot read the file and the file has no readable text; audit rows; biometric needs the copy, a passing check and a sensor; lock is safe to repeat; key stored wrapped; no CVV column; erase forgets the keys.

Still to do: the hardware-bound biometric key, and a check on both phones once the vault screens exist.

## Repeat SMS while the vault is locked (29 Nov 2026)

The vault key is behind the PIN, so a background SMS cannot open vault.db. main.db therefore keeps keyed hashes (HMAC-SHA256) of a hidden transaction's fingerprint and of its SMS, in `hidden_hash`. The hash key is a separate random key in the Keystore or Keychain (`pv_hidden_guard_key`), so it works in the background. A matching message is not stored as a transaction: its fields are encrypted (AES-256-GCM, key derived from the same root) into `hidden_queue` and move into vault.db at the next unlock.

Known limit: the key is not behind the PIN, so it has the same protection as main.db's own key. Someone who could read both could test guesses of a fingerprint (bank, last 4, amount, reference, day). The hashes never reveal a merchant or message text.

The fingerprint only counts when the message has a bank reference number, the same rule as ordinary duplicates. The SMS hash always counts.

## Hardware-bound biometric copy (29 Nov 2026)

The biometric copy no longer sits in the general Keystore or Keychain behind the app's own check.

- **iPhone:** a Keychain item with access control `biometryCurrentSet` and "when passcode set, this device only". Reading it makes iOS ask for Face ID or fingerprint; the Secure Enclave releases the key only after that. Adding a face or fingerprint makes the item unusable. It is not in backups and not on other phones.
- **Android:** an RSA-2048 key pair in the Keystore that needs a strong biometric for every use and is invalidated when a fingerprint or face is enrolled. The vault key is encrypted to the public key (no prompt to save). Opening decrypts with the private key through a BiometricPrompt, so the Keystore only lets it happen after the biometric.
- **The app asks once.** The phone's prompt is the check; the app's own prompt is skipped for this store.
- **No biometrics, or biometrics changed:** no copy is made, or the copy is deleted. The PIN always works, and the next PIN opening with biometrics on makes a new copy.
- **Old copies:** any earlier copy in the general secret store is deleted at the next PIN opening of the vault.
- **Erase everything** deletes the hardware copy too.
- Code: `lib/features/vault/biometric_key_store.dart`, `android/.../BioKey.kt`, `BioKey` in `ios/Runner/AppDelegate.swift`.
- Tested on the Dart side with a fake hardware store (once-only prompt, refusal, changed biometrics, old copy removed, erase). The native code is **not yet tried on a phone**.
- Still true: the PIN copy is the only copy that works without biometrics, and a 4-digit PIN relies on the attempt limit.
