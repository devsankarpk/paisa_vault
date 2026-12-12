# Decision log

Status values: **Confirmed** (you said so), **Proposed** (my default, change if you disagree), **Open** (decided by a test), **Phase 0** (decide in that phase, deadline given).

## Product decisions

| # | Decision | Status | Phase |
|---|---|---|---|
| D1 | Banks to support first: HDFC, SBI, ICICI, Axis, Yes Bank. **Scored in tests (20 Nov):** HDFC, SBI, Yes, RBL, Indian Bank, the owner's real banks; ICICI and Axis stay supported but unscored; the owner's ICICI is a FASTag account (keep as an extra test case) | Confirmed | 0 |
| D2 | Team: one developer, a real Android phone and a real iPhone | Confirmed | all |
| D3 | Budget period: calendar month. Salary-date cycle later. | Proposed | 1B |
| D4 | Default categories: Food, Groceries, Shopping, Bills, Travel, Health, Entertainment, Other, plus Income and Transfer | Proposed | 1B |
| D5 | App name: "Paisa Vault" as the working name | Proposed | 5 |
| D6 | UI style: soft-blue prototype design supersedes the white and grey guideline in CLAUDE.md 3.11 | Confirmed | 0 |
| D7 | Local LLM: Gemma 3 1B vs Qwen3 1.7B, chosen by the Phase 0 scorecard. **The only open technical decision.** | Open | 0 |

## Design decisions from the gap review

| # | Gap in the spec | Decision | Status | Phase |
|---|---|---|---|---|
| G1 | Hidden dedupe needs vault.db, which is locked during background SMS processing | Keep a keyed hash (HMAC) of the fingerprint in main.db. Matches go to a vault queue and are stored on next unlock. vault.db keeps the authoritative copy. | Confirmed | 1A reserve, 2 build |
| G2 | No PIN recovery without a server | Biometrics can unlock if enrolled; otherwise wipe and restore from the passphrase backup. Stated plainly in setup. | Confirmed | 1A, 1B |
| G3 | Prototype shows balance, earning, savings, daily limit, which the spec does not define | Derive earning, spend, savings from categorised transactions. Drop available balance. Daily limit becomes an optional budget. | Confirmed | 1B |
| G4 | Backup and restore on a new phone: device keys cannot be exported | Backup uses its own passphrase-derived key. Raw messages excluded from backups (proposed). | Proposed | 1A design, 1B build |
| G5 | Income credits have no category rule | Credits map to Income or are asked; never to expense categories. | Proposed | 1B |
| G6 | "Totals still add up correctly, with no gaps" is ambiguous (CLAUDE.md 3.6) | Hidden transactions are removed from every total, including household totals; the true-budget view in the vault adds them back for the owner only. | Proposed | 2 |
| G7 | iPhone processes SMS only when the app opens, so "What was this?" cannot fire instantly | The question appears on next open and is explained in onboarding. | Proposed | 1B |
| G8 | CLAUDE.md section 7 implies no network permission, but Android needs INTERNET for local sockets | Builds before Phase 4 have no INTERNET; Phase 4 adds it with a LAN-only network test. | Proposed | 4 |
| G9 | NFC may read few Indian cards | Manual and camera entry first-class; NFC gated on the Phase 0 matrix. | Proposed | 0, 2 |

## Schema additions beyond CLAUDE.md section 6

| Addition | Why | Phase |
|---|---|---|
| `banks.sender_ids` | Map sender header to bank (T2) | 1A |
| `raw_messages.sim_subscription_id` | Dual SIM (T2) | 1A |
| `transactions.model_id`, `transactions.prompt_version` | Re-check after model updates (T6) | 1A |
| `pipeline_log` | Local diagnostics (T5) | 1A |
| `hidden_hash` | Hidden dedupe while the vault is locked (G1) | 1A reserve, 2 use |

## Model and extraction approach (working decision, 12 Nov 2026)

Status: working choice, not final. ADR 0001 is accepted only after the open checks below.

- **Extraction split (changes CLAUDE.md 3.2).** Rules read amount, last 4 digits, direction, bank, date, reference and UPI channel from the SMS. The on-device model is asked only for merchant, category and channel, in a short JSON reply, and its merchant is used only when no rule matches. The amount safety check stays. Reason: asking the model for all 11 fields took 12 to 60 s per SMS on the vivo and 5 s on the iPhone; the split cut this to 4.7 to 6.8 s on the vivo and 1.7 to 2.4 s on the iPhone 15 (release build).
- **Working model: Qwen3 1.7B (GGUF, int4, 1.36 GB) via `llamadart`.** Fallback: Gemma 3 1B (806 MB). Same run, 24 synthetic SMS, split design:

| | iPhone 15 Gemma | iPhone 15 Qwen3 | vivo V2303 Gemma | vivo V2303 Qwen3 |
|---|---|---|---|---|
| Average per SMS | 1.7 s | 2.4 s | 4.7 s | 6.8 s |
| Merchant | 87.5% | 93.8% | 68.8% | 81.3% |
| Amount, bank, last 4 | 100% | 100% | 100% | 100% |

- Why Qwen3: only it passes the 90% merchant threshold on the iPhone, and its licence is expected to be simpler (Apache 2.0, to verify).
- **Open checks before ADR 0001 is accepted:**
  1. Rerun both models on the vivo with the latest build (the Qwen3 vivo run did not include the UPI-handle fix).
  2. Rerun on real SMS once the corpus has more transaction alerts (only about 6 so far; the 24-message set is synthetic and the rules were tuned on it).
  3. ~~Licence review for Gemma and Qwen3 for store redistribution (T3).~~ Done 12 Nov 2026, see `docs/spikes/model-licences.md`: both can be shipped; Qwen3 (Apache 2.0) has no use restrictions, Gemma needs a notice file, pass-through of its use policy and can be terminated by Google. Still to do: note the exact GGUF source and hash, add an open source licences screen.
  4. ~~Play install-time asset pack size limit against the 1.36 GB file.~~ Checked 12 Nov 2026 (Play Console help, "maximum size limits"): one asset pack may be 1.5 GB compressed, all install-time packs together 4 GB, base module 500 MB. Qwen3 at 1.36 GB fits in one pack, Gemma at 806 MB fits easily. A GGUF is already quantised so compression saves little. Install-time packs need about twice their size in free space during install (about 2.8 GB for Qwen3), and they count towards the size shown on the Play listing. Still to check: the real size of the Play upload (Phase 0 bundling check) and the iOS App Store download warning for a large app.
  5. ~~`llamadart` native binaries and INTERNET permission.~~ Checked 12 Nov 2026 on the benchmark release APK: no INTERNET permission (the only permission is androidx's own internal one). `llamadart` 0.19.5 and its companion are pinned exactly in `pubspec.yaml` and `pubspec.lock`; its build hook downloads prebuilt libraries from the maintainer's GitHub releases and compares them with SHA-256 digests (read from the package source, not tested). Still to do for the real app: keep exact versions, commit `pubspec.lock`, re-read the hook when upgrading, and consider vendoring the libraries before the store release.
- Neither model reaches under 3 s per SMS on the vivo. Accepted for now because processing runs in the background; revisit if real use feels slow.

## Model delivery changed to a download (5 Dec 2026)

Decision 7 ("shipped inside the app, no separate download step") is replaced. The app installs without the model; on first open it explains why it needs one and the user chooses to download it (about 1.4 GB, once, from a GitHub release of our public repository, checked by size and SHA-256). "Not now" is allowed: the app works without it, with less accurate merchant and category, and the model can be downloaded later from the list banner or Settings. iPad (manual entry only) never needs it. See [ADR 0005](adr/0005-model-download.md). Still to do: create the release and set the file's address, a real download test on both phones, an explainer video.

## Technical decisions to take in Phase 0 (deadline 18 Nov 2026)

State management approach, minimum Android and iOS versions, bundle and package ids, Flutter folder layout, logging approach, PDF package, share-to-app in version 1 (yes or no), Google Play and Apple developer account set-up.

Taken so far (4 Nov 2026):
- Flutter app lives in `mobile/` (the HTML prototype stays in `app/`).
- Bundle and package id prefix `com.paisavault` (placeholder; confirm before store accounts are created, because the id cannot change after publishing).
- Release builds must not request INTERNET until Phase 4. CI checks the main Android manifest (debug and profile manifests add it for Flutter tooling, which is expected).

### Taken 14 Nov 2026 (recommended defaults, accepted by the owner)

| Topic | Decision | Reason |
|---|---|---|
| State management | **Riverpod** (`flutter_riverpod`), with plain Dart classes for services behind interfaces | Testable without widgets, works in background code with no `BuildContext`, fits the app-level interfaces in CLAUDE.md section 5 |
| Minimum Android | **Android 8 (API 26)** as the target, arm64 only. Check against `llamadart` and the NFC and biometric packages in the first Phase 1A build and raise if needed | Covers almost all active phones; the vivo test phone runs Android 15 |
| Minimum iOS | **iOS 16.4**, because `llamadart` needs it (the Phase 0 bench already builds for it). `mobile/` is still at 15.0 and must be raised when the model package is added | App Intents and Face ID are fine on this version |
| Bundle and package ids | **Confirmed 17 Nov 2026:** `com.paisavault.paisa_vault` (Android) and `com.paisavault.paisaVault` (iOS; Apple does not allow underscores in bundle ids) | Cannot change after publishing |
| Folder layout | Feature folders under `mobile/lib/`: `core/` (database, crypto, lock, logging), `features/<name>/` (data, domain, ui), `services/` (SMS, model, notifications behind interfaces), `app.dart`, `main.dart` | Keeps one feature per folder and platform code behind interfaces |
| Logging | The `logging` package, in-memory ring buffer plus an optional local file the user can export. **Never log message text, card numbers or amounts with merchants.** No network crash reporting (T5) | Matches the privacy promises |
| PDF export | `pdf` package (pure Dart, no network); CSV by hand | Used in Phase 3 |
| Share to Paisa Vault from other apps | **No in version 1.** iPhone uses the Shortcut route and manual entry; revisit if the Shortcut proves unreliable | Less to build and to review |
| Store accounts | Open both **now**: Apple Developer Program and Google Play Console (identity checks can take days) | Lead time, not effort |
| Database | `drift` with `sqlite3` and SQLCipher-compatible build (CLAUDE.md section 5) | Already decided |

Still open: confirm the bundle ids with the owner before the first store account is created.

**Add card (16 Nov 2026, provisional).** Lead with manual entry and camera scan; NFC is an optional "tap card" shortcut. Camera scan works on both test phones (`docs/spikes/camera-scan.md`); NFC is untested because the vivo has no NFC (`docs/spikes/nfc-matrix.md`). A deliberate change to CLAUDE.md decision 9 only if the NFC matrix later shows fewer than half the cards read.

## Changes to CLAUDE.md

- 3.11: note that the prototype style supersedes the white and grey guideline (done).
- 10: record the confirmed and proposed open items (done).
- 3.2 (what the LLM extracts) and 2, decision 6 (AI model): rules take most fields, model returns merchant, category and channel; working model Qwen3 1.7B (see Model and extraction approach). Update CLAUDE.md when ADR 0001 is accepted.
- 2, decision 9 (card capture): may change after the Phase 0 NFC matrix (T7).

## Voice entry (9 Dec 2026)

Add a transaction by voice. Speech is recognised by the phone's built-in recogniser in on-device mode only (no cloud fallback), the result pre-fills the Add form and the user taps Save, English only, rules first with the downloaded model refining merchant and category when present. See [ADR 0006](adr/0006-voice-entry.md).

## Remove Google ML Kit (12 Dec 2026)

Owner chose option 1 of `docs/SDK_AUDIT.md`: remove ML Kit. iPhone and iPad card scan uses Apple Vision (Swift channel); Android has no camera card scan (it types, or uses NFC); QR scan on both phones uses `lightweight_barcode_scanner` (ZXing) in place of `mobile_scanner`. See ADR 0007 and tasks M1 to M6 in `docs/PROGRESS.md`. CI blocks ML Kit, Firebase and analytics packages.
