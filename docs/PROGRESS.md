# Progress tracker

The single place to see what is done and what is not. Tasks mirror the phase files; details live there. Update this file in the same commit as the work.

**Last updated:** 14 Dec 2026

## Current focus

The app is built through Phase 4 and runs on the iPhone, the vivo and (manual entry only) an iPad. What is left is mostly proof on real phones and real data, not code:

1. **Phase 4 exit gate:** the two-phone household test (iPhone and vivo).
2. **Real bank SMS** from the five banks, then the model accuracy check and ADR 0001 acceptance.
3. **A week of real use** (dogfood), then a month of real data for the reports.
4. **Phase 5 work** that does not need the above: store paperwork (after ML Kit is removed, tasks M1 to M6), accessibility walkthrough on phones, performance and battery on a mid-range Android.

## Blocked on you

Checked 8 Dec 2026. Needs you, in this order:

- [x] Two-phone household test: pairing and sync worked (8 Dec). Still to see on the phones: duplicate SMS showing once, hidden never leaving the phone, no traffic outside the home Wi-Fi, the file fallback
- [ ] **Real bank SMS** (20 or more per scored bank) through the anonymiser, then read `testdata/review.txt` before anything is committed
- [ ] **Model download on the vivo**, the first-open intro on a fresh install, and the notification tap on a real phone
- [ ] **Reinstall on the iPhone and iPad about every 7 days** (free Apple signing): both reinstalled 13 to 14 Dec, next due about 21 Dec 2026, Xcode must stay signed in
- [ ] **Tell me what kind of message** sbi-003, other-027 and other-013 are
- [ ] Decision: the Google Play and Apple developer accounts (Google ML Kit: decided 12 Dec, remove it, ADR 0007, tasks M1 to M6)

Earlier setup items (done):

- [x] `adb` on your PATH (verified 2 Nov 2026: a new shell finds it, version 1.0.41)
- [x] iPhone connected (cable, Trust, Developer Mode)
- [x] Android phone connected (verified 2 Nov 2026: model V2303, Android 15, API 35)
- [x] Free Apple ID added in Xcode for signing (needed to run apps on the iPhone)
- [x] Phone models and OS versions (recorded in [TESTING.md](TESTING.md)); a mid-range Android is still not available beyond the vivo V29e

## Phase status

| Phase                                  | Dates                 | Status                                                      |
| -------------------------------------- | --------------------- | ----------------------------------------------------------- |
| Planning                               | to 29 Oct 2026        | Done                                                        |
| 0 Groundwork and design lock           | 29 Oct to 18 Nov 2026 | In progress (real SMS corpus, ADR 0001, NFC phone)          |
| 1A Foundation, SMS and AI              | 19 Nov to 16 Dec      | Built; real-SMS exit gate open                              |
| 1B Categorise, search, budgets, backup | 17 Dec to 13 Jan 2027 | Built; dogfood week open                                    |
| 2 Cards and privacy                    | 14 Jan to 10 Feb      | Built; phone checks and NFC open                            |
| 3 Reports and self transfers           | 11 Feb to 3 Mar       | Built; one month of real data open                          |
| 4 Household sharing                    | 4 Mar to 31 Mar       | Built; two-phone test open                                  |
| Buffer                                 | 1 Apr to 28 Apr       | Not started                                                 |
| 5 Release and polish                   | 29 Apr to 19 May      | In progress (accessibility, model download, icon)           |

The work ran ahead of the dates above, so the dates are only the original plan.

Status values: Not started, In progress, Blocked, Done.

---

## Planning (done)

- [x] Product and technical spec ([CLAUDE.md](../CLAUDE.md))
- [x] Clickable prototype, 24 screens, screenshots
- [x] README with screen gallery and phase table
- [x] Phase plan index and seven phase files
- [x] Platform and compliance notes (T1 to T7), decision log, testing strategy, risk register
- [x] Decisions confirmed: banks, team, LLM left open, hidden dedupe, PIN recovery, dashboard scope

## Phase 0: Groundwork and design lock

[Details](phases/phase-0-groundwork.md)

**Tooling**

- [x] Flutter upgraded to 3.47.8 stable
- [x] Flutter pointed at JDK 17 (Android Studio bundled)
- [x] Intel Mac risk recorded (R19)
- [x] Android licences accepted, SDK 36 and build-tools 28.0.3 installed
- [x] CocoaPods updated to 1.16.2
- [x] `adb` on PATH
- [x] Both phones connected and recognised by `flutter devices` (Android V2303 on Android 15, iPhone on iOS 26.7.1)
- [x] Phone models and OS versions recorded in [TESTING.md](TESTING.md)
- [ ] Google Play and Apple developer accounts set up (or decision to defer) (owner is creating both, 17 Nov 2026; bundle ids to be confirmed first)

**Week 1: data and Android basics**

- [ ] Collect SMS, 20 or more per scored bank (HDFC, SBI, Yes, RBL, Indian Bank: the owner's real banks, decided 20 Nov), all message types. ICICI and Axis stay supported but unscored. Owner's banks (20 Nov): iPhone SIM has HDFC, SBI, Yes Bank accounts and RBL, HDFC, SBI credit cards; Indian Bank (INDBNK) is on the vivo; ICICI is a FASTag account only (toll SMS, a special format); Axis not used. HDFC, SBI, Yes, RBL and Indian Bank are the scored banks. iPhone inbox pulled 17 Nov: 35 lines, 26 unique (HDFC 21, SBI 1, Indian 1, RBL 1, 2 unmatched); `tools/sms_corpus/pull_iphone_inbox.sh` repeats it. Other Indian banks are optional bonus samples
- [x] Anonymisation script ([tools/sms_corpus/](../tools/sms_corpus/), 9 tests passing)
- [ ] Anonymised corpus `testdata/sms_samples.json`
- [ ] Labels `testdata/sms_labels.json`
- [ ] Sender ID table `testdata/sender_ids.json` (T2): draft with the known codes created; fill in what your phones actually receive, SMS or RCS, and SIM
- [x] `testdata/` raw data in `.gitignore`
- [x] Flutter project skeleton in `mobile/`, lint and test pass locally; CI workflow added (confirm it is green after the first push)
- [ ] Android SMS receiver spike on the real phone (receiver works on the emulator: sender and SIM id logged, no message text; real vivo: plain SMS and a real bank alert (INDBNK) received, sender and SIM id logged; app swiped away was 2 to 4 minutes late on default settings, 0.6 s after setting battery to unrestricted (14 Nov); restart, dual SIM and RCS still to test, see docs/spikes/android-sms-receiver.md)

**Week 2: spikes and LLM bake-off**

- [ ] iOS Shortcut to App Intent spike (SMS and RCS/iMessage): SMS path works on iPhone 15 (a few seconds, banner shows, duplicates when several keywords match); closed-app (unlocked) works as of 14 Nov; locked-then-unlocked works; SMS arriving while still locked, iMessage and RCS still open. See docs/spikes/ios-shortcut.md
- [ ] NFC spike and card matrix (T7) (spike app built and tested in the parser; no NFC phone available yet, matrix deferred, see `docs/spikes/nfc-matrix.md`)
- [x] Camera card scan spike (works on iPhone 15 and vivo after parser fixes, see `docs/spikes/camera-scan.md`)
- [ ] LLM Stage A: prompt and schema tuning on the Mac (first pass done on 24 synthetic SMS: Qwen3 1.7B 2 misses, Gemma 3 1B 11 misses; needs the real corpus to confirm)
- [x] LLM Stage B: benchmark app run on both phones (iPhone 15 release: Gemma 1.7 s, Qwen3 2.4 s per SMS; vivo: 4.7 s and 6.8 s; working choice Qwen3 1.7B, see DECISIONS.md). Reruns on real SMS and the latest vivo build still open.
- [x] Scorecard and ADR 0001 draft (`docs/adr/0001-on-device-model.md`, status Proposed; open checks listed there)
- [x] Wi-Fi sync spike (T1) (iPhone and vivo found each other by mDNS on home Wi-Fi, encrypted message each way, same code on both; isolated network untested, see `docs/spikes/wifi-sync.md`)

**Week 3: bundling, design, decisions**

- [ ] Bundling check: model size, install-time pack, iOS app size (sizes measured; model fits in one Play pack; install-time packs give no file path so first-run copy is needed; real Play and TestFlight upload still to do, see `docs/spikes/bundling.md`)
- [x] Design lock: prototype updated and every screen signed off (owner approved the screenshots on 17 Nov 2026; changes later are allowed)
- [x] Technical decisions logged in [DECISIONS.md](DECISIONS.md) (state management, min OS versions, ids, folder layout, logging, PDF package, share-to-app)
- [x] Privacy groundwork: data inventory, draft policy, Play SMS declaration draft (T4) (`docs/privacy/`; legal review and hosting still to do in Phase 5)
- [x] Model licence review (T3): both models can be shipped; Qwen3 is simpler (Apache 2.0). See docs/spikes/model-licences.md
- [ ] Phase review and demo

**Exit gate**

- [ ] ADR 0001 accepted (model chosen, thresholds met, licence checked)
- [x] Android SMS receiver works on the real phone
- [x] iOS Shortcut route saves SMS in the background, or fallback chosen (app closed works; app must deduplicate the double save)
- [ ] NFC decision made (provisional: optional, manual entry and camera first; owner will test NFC later with a borrowed phone)
- [ ] Wi-Fi sync works, fallback decided (works on home Wi-Fi; fallbacks kept; isolated network still to test)
- [x] Screens signed off and technical decisions logged

---

## Phase 1A: Foundation, SMS and AI

[Details](phases/phase-1a-foundation-sms-ai.md)

- [x] Interfaces and fakes (SmsSource, LlmEngine, CardReader, TextScanner, Clock, Logger) in mobile/lib, Riverpod wired, 3 tests
- [x] Encrypted main.db with keys in Keystore or Keychain (drift + SQLite3 Multiple Ciphers in SQLCipher mode; wrong key refused, refuses to open if encryption missing; 4 tests; checked on iPhone 15 and vivo V29e; background open still to test with SMS)
- [x] Schema v1 and migrations (7 tables, paise + currency, indexes, foreign keys on, schema dump saved in mobile/drift_schemas for v2 migration tests; 6 tests)
- [x] App lock: PIN, biometrics, auto-lock, create-PIN with recovery note (built 17 Nov, 27 tests pass, 4-digit PIN with lockout; iPhone 15 checked 18 Nov: Face ID, auto-lock, blank app switcher, lockout; vivo V29e passed all 9 checks on 18 Nov: PIN, fingerprint, auto-lock, blank recent-apps card, lockout)
- [x] Android SMS disclosure and receiver plugin (done 19 Nov: Keystore-encrypted stage, drain into raw_messages, disclosure screen, RECEIVE_SMS only, 37 Dart + 7 Kotlin tests; real INDBNK alerts saved on vivo with the app open and with it closed)
- [x] iPhone App Intent and Shortcut guide (done 21 Nov: Log Bank Message action in the real app, encrypted per-message stage, Shortcut guide screen, drain into raw_messages, repeats merged; a real HDFC alert on the iPhone fired the Rs automation, was staged encrypted and saved after unlock; keep the Message field on the Shortcut Input variable, never "Ask Each Time"; free signing expires after 7 days)
- [ ] OTP and promo filter, sender normalisation (built 21 Nov: rule classifier with 34 tests, OTP and promo dropped and never stored, reminders and declines stored as ignored; run on 31 real messages: 25 transaction, 4 other, 2 promo; 3 messages to review with the owner; sender normalisation done in the SMS tool only, not yet in the app)
- [x] Encrypted raw_messages with purge job (done 25 Nov: whole database encrypted; original message text deleted 60 days after it arrived, transactions stay; unprocessed messages never deleted; tested)
- [x] LlmEngine for the chosen model, manifest, model delivery (changed 5 Dec: the model is not bundled, it is downloaded after install, see the next item and ADR 0005)
- [x] Model download after install (built 5 Dec: four explanation pages on first open, Download now or Not now, progress, resume, size and SHA-256 check, list banner and Settings screen, iPad skips it; 36 tests with a stand-in server. Hosted as GitHub release `model-qwen3-1.7b-q4-v1` on 5 Dec, address set, GitHub reports the pinned size and SHA-256. A real download ran on the iPhone on 5 Dec (about 3 minutes); the logout during it was fixed 6 Dec: the idle lock now pauses and the screen stays on. Open items are in the next line)
- [ ] Model download: same download on the vivo (Android keep-awake code never run on a device), first-open intro on a fresh install, a network capture showing only GitHub, an explainer video for the intro
- [x] Extraction prompt and strict JSON schema (done 23 Nov: rules read amount, direction, bank, last 4, date, reference, channel and known merchant phrasings; model asked only for merchant, category, channel; strict reply check, one retry, then please confirm; 26 tests; on 25 real transaction messages rules found amount, direction, last 4 and date in all 25)
- [x] Amount safety check (done 23 Nov: amount must literally appear in the SMS, tested with Indian number grouping)
- [x] Processing queue (light version chosen 27 Nov: a message is saved in the encrypted stage at once and survives the app being killed; with the app closed, Android now shows a plain "bank message saved, open Paisa Vault" notification with no sender, amount or text; the model still runs when the app is opened, same as iPhone. Android build compiles; not yet seen on the vivo. Running the model in the background was left out on purpose: it needs a hidden Flutter engine and a plugin refactor, and stays on the later list)
- [x] Duplicate check (same bank, last 4, amount, day and reference; none without a reference)
- [x] Bank, card and account mapping (bank + last 4; new ones saved as pending until confirmed in the accounts screen)
- [x] Pipeline log, local crash capture, redaction test (done 25 Nov: crash.log keeps error type and first stack lines only, never the error message; diagnostics lines are redacted; tests process a message with distinctive text and check no log holds it)
- [x] Consent screens and "Erase everything" (done 25 Nov: SMS disclosure on Android, Shortcut guide on iPhone, new Settings screen with privacy note and Erase everything; erase checked on the iPhone, not yet on the vivo)
- [x] Backup key design note (docs/adr/0002-backup-key.md, 27 Nov)
- [ ] Golden-SMS suite in CI, real SMS from all five banks on both phones (CI part done 25 Nov: 22 invented messages in each bank's format, per-field score printed; found and fixed one gap, "card ... was used for Rs"; real SMS from all five banks on both phones still to do)

**Exit gate**

- [ ] Real SMS from each bank becomes a mapped transaction on Android and iPhone
- [x] Amount safety check (done 23 Nov: amount must literally appear in the SMS, tested with Indian number grouping) proven
- [ ] Golden suite green and meets Phase 0 thresholds
- [x] Release build has no INTERNET permission (Android checked 27 Nov: the release APK asks only for RECEIVE_SMS, notifications, biometrics and vibrate; the INTERNET permission is only in the debug and profile manifests. The Wi-Fi household sync in Phase 4 will need it and must be justified then)
- [x] "Erase everything" works (iPhone checked 25 Nov; vivo checked 27 Nov)
- [x] Redaction test passes

## Phase 1B: Categorise, search, budgets, backup

[Details](phases/phase-1b-categorise-search-budgets.md)

- [x] Categories, merchants, merchant_rules, seed data (done 26 Nov, schema v5: categories table seeded with the default list; Income and Transfer fixed; seed data tested)
- [x] Categoriser (rule, similar, LLM, ask) (done 25 Nov: user rule, then similar merchant already categorised by you, then the model suggestion, else it waits for your answer; tested)
- [x] Income handling (done 25 Nov: money in only gets Income or Transfer, otherwise it is asked)
- [x] Manual entry and transaction detail/edit (cash entry done 2 Dec: Add cash transaction form with amount, money in/out, paid to, category, date, note; saved as channel CASH; detail and edit were done earlier; tested)
- [x] "What was this?" flow and notification (in-app part done 25 Nov: banner on the list, answer screen with category buttons and "always use for this merchant", same checkbox in the edit sheet; notification built earlier (one at once, several grouped into an evening reminder, no merchant or amount in the text); tapping it now opens the question screen, also after unlock or a cold start, done 5 Dec, tested; still to see on a real phone)
- [x] Category and merchant-rule management screens (categories done 26 Nov: Settings, Manage categories, add, rename everywhere, hide; merchant rules done 27 Nov: Settings, Merchant rules, change category, forget)
- [ ] Search (date, category, exact amount in range, text) with indexes (done 25 Nov: search screen with dates, category, exact amount and merchant or note text, filters combine, tested; text search uses a plain match, not full-text, which is enough for personal volumes; left open to check on the phone)
- [ ] Budgets and threshold alerts, once per period (done 25 Nov, schema v4: budgets per category per calendar month, alert log, 70/80/90/100% each once a month, only the highest level when spending jumps, local notification with category and percentage only, no amounts; Budgets screen with progress bars; left open until seen firing on a phone)
- [x] Uncategorised alert and evening grouping
- [x] Dashboard numbers from transactions (done 27 Nov: earning, spend, savings and spend by category for a month, month picker; own-account transfers left out; Budgets reached from the dashboard)
- [x] Encrypted backup and restore (checked on the vivo 27 Nov: backup, erase everything, new PIN, restore all worked; built 26 Nov: AES-256-GCM file, key from your own passphrase with PBKDF2 600,000 rounds, not from phone keys; holds transactions, accounts, categories, rules and budgets, no message text; replace-all restore; tested round trip, wrong passphrase, damaged file)
- [x] PIN recovery path (done 27 Nov: "Forgot PIN?" on the lock screen explains that nobody can reset it, points to Face ID or fingerprint if on, else erase and restore the backup, with two confirmations; setup note says to create a PIN then restore; the full erase and restore round trip on a phone is still to be checked)
- [x] Diagnostics screen and export (done 26 Nov: Settings, Diagnostics shows transaction counts, needs-a-check rate and reasons, hand-edit rate, saved messages by state, model speed and errors, crashes; shared report is numbers only; tested with canary merchant, note, sender, message text and amounts)
- [x] Re-check after model change (done 27 Nov: Settings, Re-check with the model reads up to 20 recent unedited transactions made by an older model or prompt, shows merchant, category and channel differences, applies only the ones you tick)
- [ ] One-week dogfood on both phones

**Exit gate**

- [ ] A week of real use with no lost or duplicated transactions
- [ ] Same merchant categorised automatically after first answer
- [ ] Each threshold alerts once per period
- [ ] Restore reproduces the ledger exactly
- [x] Diagnostics export has no amounts, merchants or SMS text (tested 26 Nov)

## Phase 2: Cards and privacy

[Details](phases/phase-2-cards-privacy.md)

- [x] cards and card_bill_settings, card mapping (done 27 Nov, schema v6: cards table with bank, type, network, last 4, expiry and a vault link, no CVV or full-number column; bill settings per credit card; adding a card reuses and confirms the account its SMS transactions already use, so earlier transactions are linked to it; 8 tests)
- [x] Card list and detail screens (done 27 Nov: Transactions top bar, card icon; list shows bank, last 4, type and network only; detail shows expiry and the bill reminder; full number and reveal come with the vault)
- [x] Edit card (done 28 Nov: pencil on the card detail opens the add form filled in; bank, credit or debit, network, last 4, expiry; moves the card to the matching account; switching to debit drops the bill reminder; saved number and PIN stay with the card; a clash with another card, bad last 4 or expiry are refused; 4 tests; not checked on a phone)
- [ ] Add card: manual, camera, NFC per Phase 0 result (manual entry and credit card bill setup done 27 Nov, no CVV field; camera scan built 29 Nov, see next line; NFC still to do)
- [x] vault.db with its own key (done 28 Nov: separate encrypted file, random key wrapped under the PIN, biometric copy only if turned on, PIN attempt limit applies, closes and forgets the key whenever the app locks, audit log, erased by Erase everything; tables hidden_transactions, hidden_fingerprints, card_secrets (no CVV), vault_audit; 9 tests; design in docs/adr/0003-vault-key.md; no screens yet; the hardware-bound biometric key is left for the security review)
- [x] Field-level encryption and timed reveal (done 28 Nov: card detail > Show full number asks for PIN, Face ID or fingerprint; first time it offers Add card number (digits, 12 to 19, Luhn check, CVV warning); number sealed with AES-256-GCM under a key derived from the vault key and tied to its card; shown 45 seconds, then hidden and the vault closes, also when the app goes to the background; 7 tests; not checked on a phone; removing a card does not yet delete its saved number, because the vault is closed then)
- [x] Optional card PIN with warning (done 28 Nov: off by default; Save card PIN in the revealed card section shows the liability warning first, then takes 4 to 6 digits; encrypted like the number, tied to its card, shown only inside the 45 second reveal, can be deleted; 3 more tests; not checked on a phone)
- [x] Screenshot block and app-switcher blur (built 28 Nov for the card screens, extended to the whole app 14 Dec, see "Block screenshots" below and ADR 0008)
- [x] Hide flow and unhide (done 28 Nov, not checked on a phone: detail screen > Hide this transaction asks for the PIN, copies it into vault.db, deletes it from main.db and blanks the saved SMS text (its hash stays); long-press the Transactions title opens the Private vault list, tap an item to unhide; it leaves lists, search, totals and budgets by construction; unhide never adds a second copy of one already visible; the vault closes when you leave or the app goes to the background; 7 tests; a temporary entry point, the final one is the next item; the answer screen's Hide option and the repeat-SMS hash are still to do)
- [x] Repeat SMS stays hidden while vault locked (done 29 Nov, schema v7 adds hidden_queue; vault.db goes to v2 with an sms_hash column: hiding stores HMAC-SHA256 hashes of the fingerprint and of the SMS in main.db's hidden_hash, key in the Keystore or Keychain; a matching message is not shown, its fields are encrypted into a queue and move into vault.db at the next unlock, and its SMS text is blanked; the fingerprint only counts when the SMS has a bank reference, so two real same-amount payments are not swallowed; unhide forgets the hashes; erase removes the key; 6 tests; not checked on a phone)
- [x] Non-obvious vault entry and true-budget view (done 29 Nov, not checked on a phone: long-press the Transactions title opens the PIN prompt and the Private vault, no icon, label or setting points to it; inside, a Hidden / True budget switch; True budget shows this month's earning, spend and savings with hidden items added back, how much of the spending is hidden, the category split, and every budget measured against the true spend; budget alerts and the normal dashboard still ignore hidden spending; 3 tests)
- [x] Exports and sharing exclude hidden data (done 29 Nov: privacy test over 60 generated transactions, 12 hidden with unique canary merchant, note, reference, message text and amount; checks the list, month totals, budgets, search by text, amount and category, every main.db table as text, the backup file and its restored copy, and the diagnostics report; it fails if one hide is skipped; household sync does not exist yet, add its payload here in Phase 4; also added Hide this transaction to the What was this? cards, sharing one helper with the detail screen)
- [x] Credit card bill setup and reminders (done 29 Nov, not checked on a phone: reminders are scheduled phone notifications, so they fire with the app closed; for each credit card with bill settings, the next 3 due dates at 9:00 local time, N days before for each chosen N (0 is the due day); day 31 falls on a month's last day; text names the bank, never the card digits; planned again when you save a bill, edit or remove a card, and each time the app opens; Android adds RECEIVE_BOOT_COMPLETED so they survive a restart; limit: if the app is not opened for about 3 months the plan runs out; 9 tests)
- [x] Vault audit log, auto-lock clears keys (done 29 Nov, Activity tab not yet seen on a phone: Private vault > Activity lists each opening with date, time and PIN or Face ID / fingerprint, newest first, last 200 kept; failed tries are not openings (the PIN lockout covers those); tests prove the idle timeout and leaving the app lock the app, close vault.db and make the key unreachable, and that locking overwrites the key bytes with zeros; 5 tests)
- [x] Security review (done 29 Nov, written up in docs/SECURITY_REVIEW.md: every line of section 7 checked; fixed iPhone backup exclusion, scheduled reminders surviving Erase, copyable card number and PIN, key list not wiped, screen recording on iPhone, keyboard learning; open: cards missing from the backup file (decision), hardware-bound biometric key; release APK still has no INTERNET or READ_SMS)
- [x] Cards in the backup (done 29 Nov: card summary and bill settings always included; full numbers and saved PINs only if the owner turns on a switch, confirms a warning and unlocks the vault, with a 12 character passphrase; CVV never, hidden never; restore unlocks the vault, replaces old card secrets and re-plans bill reminders; tested round trip, no secrets by default, restore without vault refused; not yet tried on a phone)
- [x] Removing a card deletes its saved number and PIN from the vault (done 29 Nov: Remove card asks for the PIN, clears the vault secret, then removes the card; cancelling the PIN leaves the card; tested)
- [x] Camera card scan in Add card (built 29 Nov, not yet tried on a phone: one photo of the front, read on the phone by ML Kit, fills last 4, expiry and network only when the card checksum passes, photo deleted at once, full number not kept; ML Kit 0.15.1 pinned as in the spike; Android keeps INTERNET removed from the manifest and shrinking off; Android APK 309 MB; live multi-frame scanning not done, still one photo)
- [x] Hardware-bound biometric key (built 29 Nov, native code not yet tried on a phone: iPhone Keychain item with biometry access control, Android Keystore RSA key needing a strong biometric per use; invalidated when a fingerprint or face is added; the phone asks once; old copy deleted at next PIN opening; Erase deletes it; Dart side tested with a fake; ADR 0003 and review item F8 updated. Needs both phones to confirm)
- [x] MPIN and UPI PIN on a card (done 30 Nov, vault.db v3: two optional codes next to the card PIN, each 4 to 6 digits, digits only (letters cannot be typed or pasted), sealed on their own with AES-256-GCM tied to the card, saved only after a warning, shown only after PIN or biometrics with the number, deleted separately; included in the encrypted backup only when the owner includes card secrets; not yet tried on a phone)

**Exit gate**

- [x] Hidden exclusion test green (privacy test, 29 Nov)
- [ ] No CVV stored or logged
- [ ] Card number only after auth, hides after timer
- [ ] Repeat hidden SMS stays hidden with vault locked
- [ ] Bill reminders fire

## Phase 3: Reports and self transfers

[Details](phases/phase-3-reports-self-transfers.md)

- [x] self_transfer_reviews table (done 30 Nov, schema v8: suggested transaction and optional paired transaction as plain ids with no foreign keys, reason, answer pending/yes/no, timestamps; one suggestion per transaction; in the backup file; migration v7 to v8 tested)
- [x] Detection rules (done 30 Nov, `lib/features/transfers/`: two legs with the same amount out of one own account and into another within a window (default 2 hours, setting `self_transfer_window_minutes`), closest pairs first, each transaction used once; credit card bill (a debit naming a card bill, or a payment received on a credit card account, never a refund or reversal); wallet top up; scan saves pending suggestions once, looks back 62 days, ignores already confirmed or Transfer-category rows; hiding a transaction removes suggestions naming it; 21 tests including near misses; nothing is excluded from totals until the owner confirms, the review screen is next; not yet run on real data)
- [x] Review screen and exclusion (done 30 Nov: Settings, Self transfers; each suggestion shows its reason and both legs (amount, account, date); Yes, mine marks the transaction and its pair as self transfers so they leave spending, earning and budgets; No, spending keeps them; answers can be changed later; a single leg answered No is not suggested again for that merchant, Yes files that merchant under Transfer from now on; scan runs when the screen opens; tested effect on month totals and budgets; not yet seen on a phone; no banner on the main list yet)
- [x] Month-end notification (done 30 Nov, not yet seen firing on a phone: one scheduled local notification on the last day of the month at 18:00, "You have N possible self transfers this month. Please review.", only when something is waiting; count only, no amounts or names; planned again when the app opens, after new transactions are processed and after each answer, so the count follows the pending list; removed when nothing is pending and by Erase everything; asks for notification permission when Self transfers is opened; if the app is not opened for a month the count can be out of date; 8 tests)
- [x] Report engine (done 30 Nov, `lib/features/reports/`: any month or custom date range, both end days included, local time; spending, earning, savings with counts; spending by category, top 10 merchants (spellings joined, unnamed skipped), spending by account or card; confirmed self transfers and the Transfer category counted neither way and reported as left out; shared-only switch ready for Phase 4; hidden data is not in main.db so it is in no report, and the privacy test now checks the report too; agrees with the main screen's month summary; 12 tests including 40 random months that add up to the ledger to the paisa; no screen yet)
- [x] Confirmation gate before reports (done 30 Nov: each time a report is made for a month or range, possible self transfers inside that range that are still unanswered are shown first with Yes, mine / No, spending, and no totals are shown until they are answered; "Show the report anyway" skips, and the report then says how many possible transfers are counted as spending, with a Review button that brings the question back; changing month or range asks again; only transfers inside the chosen range are asked about; 4 screen tests; not yet seen on a phone)
- [x] Reports screen (done 30 Nov, chart icon on the main list: month chips for the last 12 months, custom date range, earning / spend / savings, donut and category list with percentages, top merchants, by card and account, note of what was left out as own transfers; not yet seen on a phone; PDF and CSV export still to do)
- [x] PDF and CSV export (done 30 Nov, share icon on the Reports screen once a report is shown: a PDF summary (totals, categories, top merchants, by card, left-out and unconfirmed notes) and a CSV of every transaction in the range with an Own transfer column; plain files, so a warning is shown first and the temporary file is deleted after sharing; CSV opens in Excel (UTF-8 mark, CRLF), amounts are positive numbers with a Direction column, text that could run as a spreadsheet formula gets a leading apostrophe; the PDF writes Rs because the built-in fonts have no rupee sign; hidden data is in neither (checked in the privacy test); not yet opened on a phone)
- [x] Encrypted export (done 30 Nov: Reports, share icon, Share encrypted export: the report and every transaction in the range, locked with a passphrase you choose (8 or more characters, entered twice, not stored); same locking as the backup file (key from the passphrase only, PBKDF2 600,000 rounds, AES-256-GCM) in its own file type .pvexport so a backup cannot be opened as an export or the other way round; lock icon on Reports opens one read only, nothing is added to the phone; the locking code is now shared with the backup (core/sealed_file.dart) and the backup tests still pass; round trip, wrong passphrase, damaged file, other file types, nothing readable in the file; not yet tried on a phone)
- [x] Reconciliation tests (done 30 Nov, `test/reports/reconciliation_test.dart`, 7 tests on a real database: the second before midnight and midnight itself land in the right month; 600 random instants plus every month edge of a year add up, month by month, to the yearly report and to a hand count; year end and leap day ranges; a single day and a backwards range; one paisa and 90 billion rupees; report, CSV rows, main screen summary and each budgeted category all give the same figures on a random ledger; also run with the clock set to India, New York, Auckland and UTC; a refund is a credit and counts as earning, the same in the report, the main screen and budgets, because refund linking is a later feature)
- [ ] One month of real data

**Exit gate**

- [ ] Totals reconcile to the paisa
- [ ] Confirmed transfers excluded from totals and budgets
- [ ] Gate appears before every report with unconfirmed items
- [ ] Month-end notification fires
- [ ] PDF, CSV and encrypted exports work

## Phase 4: Household sharing

[Details](phases/phase-4-household-sharing.md)

- [x] Key design and pairing storage (done 30 Nov, docs/adr/0004-household-keys.md: Ed25519 identity per phone with the seed in the Keystore or Keychain; QR text with public key, one-time secret, name and address; pairing proof and 6-digit confirmation code from both keys and the QR secret; household_peers table (schema v9, not in the backup); sessions with fresh X25519 keys signed by the identities, one AES-256-GCM key per direction, counters that reject repeated, skipped, reordered or changed messages; remove and re-pair a phone; erase deletes the seed; 27 tests; no screens, no network yet; Phase 3 exit gate not passed yet, this runs ahead of it)
- [x] QR pairing with 6-digit code (built 30 Nov, not tried on two phones yet: Settings, Household sharing; one phone shows a QR (works once, 3 minutes, screen protected), the other scans it; both show 6 digits and each owner says match or differ, and nothing is saved unless both match; the phones talk directly over a small local web server on the home Wi-Fi; only home network addresses (10.x, 172.16-31.x, 192.168.x, 169.254.x) are ever used or accepted, never a public address; unlimited junk requests are turned away; 11 protocol tests on a real local socket and 2 screen tests)
- [x] Unpair and revoke (done 30 Nov: Remove on the Household screen after a confirm that says to remove it on the other phone too; a removed phone is not recognised again until paired afresh; re-pairing the same phone works)
- [x] INTERNET and local-network permissions added (done 30 Nov: Android INTERNET and CAMERA (for the QR scan) added, ACCESS_NETWORK_STATE kept out; iPhone NSLocalNetworkUsageDescription added, camera text updated; the release APK still has no READ_SMS; discovery keys (NSBonjourServices, Android multicast lock) come with discovery; the app code accepts only home network addresses)
- [x] Local transport and mDNS, with IP fallback (built 30 Nov, not tried on two real phones yet: each phone runs a server on its home Wi-Fi address while the Household screen is open and announces itself by a short tag (hash of its identity key, no name) over mDNS (_paisavault._tcp); a Test button on each paired phone finds it by tag, opens a signed session and pings it; if discovery fails the owner types the address the other phone shows; only paired, not removed phones get a session, a phone removed mid-session is cut off, the phone found must prove it is the paired one, idle sessions expire after 2 minutes, at most 4 sessions, requests answered in order, connections from or to non-home addresses refused; Android adds ACCESS_WIFI_STATE and CHANGE_WIFI_MULTICAST_STATE, iPhone adds NSBonjourServices; 10 tests on real sockets including a recording relay showing nothing readable on the wire)
- [x] E2E encrypted delta sync (built 30 Nov, not tried on two real phones: Household screen, Sync on a paired phone: this phone sends its changes, then collects the other's, all inside the sealed session; only changes since the last confirmed sync are sent (a change is marked sent only after the other phone confirmed, so a cut-off sync repeats safely and applying twice does nothing); edits replace the copy, unsharing or hiding removes it on the other phone; batches of 400; malformed items are skipped, oversized batches refused; schema v10 adds household_transactions, household_sent (what each phone has been told) and sync_log (counts only, not in the backup); 15 sync tests with two databases over real sockets)
- [x] Shared flag and share rules (built 30 Nov: Share with household switch on a transaction, and Categories to share on the Household screen; a transaction is sent if its switch is on or its category is chosen; never confirmed self transfers, the Transfer category, transactions still waiting to be checked, or hidden ones; notes, message text and account details are never sent; privacy test extended: with everything marked shared and the phone already told, hiding sends only the ids as gone)
- [x] household_transactions and shared list (built 30 Nov: Household, Shared transactions lists what the partner shared with who paid, newest first; a payment this phone already has is marked as a duplicate and shown once, the matching itself is the next item)
- [x] Joint-account dedupe (done 30 Nov, not tried on two phones: a received payment is marked as this phone's own when bank, last 4, amount, direction and bank reference all match and the times are within 36 hours, so it is shown once; no reference means never merged; matching is redone when sync applies changes and when the shared list opens, so a later or removed own copy fixes itself; a received payment that is the same as one the owner hid is not shown at all (matched by the hidden fingerprint) and shows again after Unhide; 12 tests including two phones with the same SMS)
- [x] Conflict rules
- [x] Home budget view
- [x] Home budget alerts (done 1 Dec, not tried on two phones: 70/80/90/100% of a category limit on the household total, each level once a month, both phones alert on their own copy; notification names only the category and percentage; limits are still set on each phone)
- [x] Encrypted file export and import (done 30 Nov: .pvhousehold file, same locking as backups, only from a paired phone, import replaces the sender's copies, older file refused; not tried across two phones)
- [x] LAN-only network test (automated part done 30 Nov: 10 tests, report and real-phone checklist in docs/NETWORK_TEST.md; real Wi-Fi isolation, hotspot and mid-sync Wi-Fi drop still to check on phones)
- [x] Phase 4 security review (done 30 Nov: docs/SECURITY_REVIEW_PHASE4.md; found the app's server still had a placeholder handler so real phones could not sync, fixed with a test; two small size limits added; not tried on two phones)
- [ ] Phase review and demo (review written 30 Nov: docs/PHASE4_REVIEW.md with demo script; the demo and the exit gate need two real phones)

**Exit gate**

- [x] Two phones pair and sync both ways (iPhone and vivo, 8 Dec 2026: sharing worked; shared rows now also show in the main list, checked on the iPhone 9 Dec)
- [ ] Hidden never leaves the device
- [ ] Duplicate SMS shows once
- [ ] No traffic outside the LAN
- [ ] File fallback works

## Phase 5: Release and polish

[Details](phases/phase-5-release.md)

- [ ] Visual polish
- [ ] Accessibility pass (automated part done for 22 screens 1 Dec, plus on 7 Dec the Correct transaction sheet, Add transaction with a bank, and the model download screen while downloading and after a failure, which found and fixed a category dropdown overflow: tap size, labels, contrast, 2x text; fixed vault title target, blue text contrast, Reports chips, SMS disclosure not scrolling at large text, "What was this" switch row ripple; still to do: pairing screens, hidden vault and revealed card screens, a TalkBack and VoiceOver walkthrough on phones)
- [ ] Mid-range Android performance and battery
- [ ] Privacy review and SDK audit (SDK audit written 30 Nov: docs/SDK_AUDIT.md; Google ML Kit (card scan, Android QR scan) may send device and usage diagnostics, now that Android has INTERNET; decision needed; privacy review of data inventory still to do)
- [ ] Google Play: SMS declaration, demo video, Data Safety, asset pack, listing (drafts written 15 Dec in docs/store/: Data safety answers, SMS declaration and demo script; not submitted, waits on the airplane-mode proof and network capture)
- [ ] Apple: privacy label, review notes, listing (drafts written 15 Dec in docs/store/apple-privacy.md; not submitted)
- [ ] Model licence screen if required
- [ ] Release candidates, closed testing, TestFlight
- [ ] Fix blockers, freeze prompt, tag, rollback plan
- [ ] Submit both stores

**Exit gate**

- [ ] Both stores approved, or fallback chosen
- [ ] Privacy, security and accessibility checklists signed
- [ ] Release build passes full tests and device matrix

## Ideas to discuss (not started)

- [x] Voice entry: planned 9 Dec 2026, built 9 to 14 Dec, all seven tasks done and tested on the phones. Decisions: speech to text uses the phone's built-in recogniser forced on-device only (no audio leaves the phone; no offline pack means a clear message, never a cloud fallback); the result pre-fills the Add form and the user taps Save; English only in v1; rules first, and the downloaded model refines merchant and category when installed (iPad: rules only). Out of v1: Hindi, auto-save, spoken questions such as "how much did I spend on food", a downloaded Whisper model. Tasks:
  - [x] V1 ADR 0006, permissions (Android RECORD_AUDIO plus the CI allow-list, iOS microphone and speech strings) and privacy docs (data inventory, policy draft, store forms, SDK audit)
  - [x] V2 Spoken-text parser (amount incl. number words and lakh, direction, date, category, merchant, bank) with tests on invented sentences (done 9 Dec: 53 tests; "three days ago" in words is not understood, digits are)
  - [x] V3 Speech service interface plus speech_to_text implementation, offline check, microphone explainer screen (done 9 Dec: `speech_to_text` 7.5.0, `features/voice/speech_service.dart`, `voice_intro_screen.dart`; the plugin falls back to the normal recogniser on Android when no on-device one exists, so a native check `paisa_vault/speech` requires Android 12+ with an on-device recogniser; the only new merged permission is RECORD_AUDIO; iOS build and a real phone still to check in V7)
  - [x] V4 Voice entry screen, pre-filled Add form with voice-filled fields marked, Add menu item (phone and iPad) (done 9 Dec: `voice_entry_screen.dart`; Add form takes `voice` and `heard`, marks heard fields until touched; the iPad plus button is now a menu with by hand and by voice; 8 screen tests with a fake recogniser)
  - [x] V5 Optional model refinement (merchant and category) with tests on a fake engine (done 9 Dec: `voice_refiner.dart`, `voice_prompt.dart` (prompt v1); only runs when the rules left the merchant or category empty; fills only what is missing, merchant must really have been said and not be a bank, 20 second limit, Cancel button (stays on the voice page), engine always released; no model or any failure keeps the rules result; log holds short codes only)
  - [x] V6 Accessibility checks for the new screens (1.0x and 2.0x) (done 9 Dec: explanation, listening, not available, and the Add form filled from voice; found the voice screen did not scroll at 2x text and fixed it; a screen reader walkthrough on a phone is still to do)
  - [x] V7 Device test on iPhone and vivo (done 14 Dec: voice works on the iPhone, iPad (rules only) and vivo; airplane mode on the iPhone still works, so recognition is on the phone; about 10 sentences said and almost every word came out right (the owner did not count exactly); screen reader checks passed; the form now opens at once on the vivo)


## Block screenshots in the whole app (decided 14 Dec 2026, ADR 0008)

- [x] S1 ADR 0008 and doc updates (14 Dec)
- [x] S2 Android `FLAG_SECURE` for the whole app in release builds, debug builds left open (14 Dec: `MainActivity.onCreate`; guard test `test/core/whole_app_protection_test.dart`)
- [x] S3 iPhone and iPad shield: window hosted in a secure text field, always-on blur cover (14 Dec; first version pushed the app to the bottom right, fixed by making the field fill the window plus a size check)
- [ ] S4 Real phones: iPhone done 14 Dec (screenshot blank, app normal, taps and keyboard fine); still to see on the vivo and the iPad

## Report drill-down (asked 14 Dec 2026)

Tap a figure or line on the Reports page to see the transactions behind it.

- [x] R1 Pure `reportTransactions` with the same rules as the totals (14 Dec: `report.dart`; tests prove each list adds up to its figure for spend, earning, every category incl. uncategorised, merchant and card; transfers and other months left out; newest first)
- [x] R2 Repository method, `reportRowsProvider` and `ReportDetailScreen` (14 Dec: count and total at the top, rows open the existing transaction detail, list refreshes after a correction)
- [x] R3 Tap targets: Earning, Spend, category, merchant and card lines, also on the Dashboard for the month shown (14 Dec: Savings is a sum so not tappable; an opened encrypted export has no taps because it is only a copy; 2 screen tests)
- [ ] R4 Accessibility checks done (14 Dec: detail screen at 1x and 2x text, full suite 711 pass); real-phone check on the iPhone and vivo still to do

---

## Remove Google ML Kit (decided 12 Dec 2026, ADR 0007)

Card scan and Android QR scan use ML Kit, which logs device and usage diagnostics. Owner chose to remove it.

- [x] M1 ADR 0007 written (12 Dec)
- [x] M2 iPhone and iPad card scan with Apple Vision (done 12 Dec: Swift `VisionText` channel `paisa_vault/vision` behind `TextScanner`, `services/vision_text_scanner.dart`; the Android scan button is hidden by `cardScanAvailableProvider` and the text says to type; `MlKitTextScanner` deleted; 2 tests; the Swift code compiles only in an iPhone build, so try it on the phone in M6; the ML Kit pods are still linked until M4)
- [x] M3 QR reader on ZXing for both phones (done 12 Dec: `lightweight_barcode_scanner` 0.4.1 pinned; source read first: ZXing-C++ decoded inside CameraX/AVFoundation, no ML runtime, no Play services, no network code, only the CAMERA permission, empty Apple privacy manifest; it needs CMake 3.22.1 and the NDK, both installed here; `mobile_scanner` removed; pairing scan screen uses `BarcodeScannerView`; release APK builds (318 MB); QR scanning itself is untested on a phone until M6)
- [x] M4 Remove `google_mlkit_*` and `mobile_scanner` (done 12 Dec: removed from pubspec; release APK 286 MB (was 318) has no `mlkit`, `firebase` or `datatransport` files or dex strings; iPhone build embeds only App, Flutter, llama, llamadart, objective_c and sqlite3mc frameworks and `Podfile.lock` has no Google pods; the Swift Vision code compiled in the iPhone release build; CI now fails if `pubspec.lock` has mlkit, firebase, analytics or crash-report packages; permissions unchanged)
- [x] M5 Docs (done 12 Dec: SDK audit rows and a resolved status, data inventory, privacy policy draft, store forms checklist, platform notes, DECISIONS, and the package table in CLAUDE.md; "no analytics SDK" is now true in the code, the store forms stay unticked until the M6 phone check)
- [x] M6 Real phones (done 14 Dec: card scan with Apple Vision works on the iPhone and now also fills the bank; the vivo Add card screen has no scan button and says to type; QR pairing works on the iPhone, vivo and iPad; household sync works between the iPhone, iPad and vivo after the crypto fix; voice works on the vivo. The airplane-mode network proof is still open in V7; the store forms "no data collected" stay unticked until then)

---

## Log

| Date        | What changed                                                                                                                                                                               |
| ----------- | ------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------ |
| 27 Nov 2026 | Fixed a missed transaction: a card AutoPay success message ("AutoPay (E-mandate) Success!", amount written INR2399.00, card written "CC 1111") was filed as a reminder because it says "mandate", had no direction and no card digits. Now it is a debit on the card. Messages set aside by older rules are looked at once more after an update (classifier version 2), so the missed one appears by itself. It appeared twice (the shortcut copy and an earlier paste were both saved), so messages with the same text (ignoring spacing, line breaks and punctuation) now make one transaction, and existing extras are removed once per update (classifier version 6). A second cleanup removes a copy saved without a merchant next to one with a merchant (same amount, day and card digits, no reference); rows you edited are never removed. Added to the golden suite with invented details. |
| 26 Nov 2026 | Diagnostics screen and shareable report (Settings, Diagnostics): rates, reasons, model speed, errors, crashes. A test with canary text proves the report holds no amounts, merchants, notes or message text. |
| 26 Nov 2026 | Paste-an-SMS now checks first: the same text is refused however old, and a transaction with the same amount, day and card asks "Add anyway?". Found when the + button let an already-saved message be added again. Tested. |
| 26 Nov 2026 | Encrypted backup and restore (Settings, Backup and restore): passphrase-locked file shared through the iOS and Android share sheet, restore from a picked file with a confirm step. Round trip, wrong passphrase and damaged file tested; not yet tried on a phone. |
| 26 Nov 2026 | Editable categories (schema v5): add, rename (updates transactions, rules and budgets) and hide, from Settings. Every picker and the model prompt use the stored list. Tested; not yet seen on a phone. |
| 26 Nov 2026 | Budgets (schema v4), once-per-month threshold alerts, local notifications (flutter_local_notifications), Budgets screen. Also fixed a bug found by a new test: changing the category for a merchant that already had a rule would have crashed. Tested; not yet seen on a phone. |
| 25 Nov 2026 | Search screen (magnifier on the Transactions screen): dates, category, exact amount, merchant or note text; filters combine. Tested; not yet seen on a phone. |
| 25 Nov 2026 | Phase 1B started: schema v3 (merchant_rules), categoriser (rule, similar merchant, model, else ask), "What was this?" screen and banner, "always use this category" learning. Tested; not yet seen on a phone. |
| 25 Nov 2026 | iPhone Shortcut health check: banner on the Transactions screen when no bank SMS has ever reached the app or none for 7 days, a last-received line and "Setup steps and test" button in Settings, and a test step in the guide that turns green when a message arrives. Built after two real transactions were missed once the reinstall broke the automations. Apple does not allow apps to create automations, so the user must re-check them after every reinstall. Tested; not yet seen on the phone. |
| 25 Nov 2026 | Local crash log (error type and stack lines only), redaction tests, and a golden SMS suite in CI (22 invented messages across HDFC, SBI, Yes, RBL, Indian Bank, OTP, promo, reminder, declined; all fields 100%). The suite found that "card ... was used for Rs" was not read as a transaction; fixed. |
| 25 Nov 2026 | Settings screen with privacy note and "Erase everything" (checked on the iPhone: app returns to PIN setup with an empty list). Original message text is deleted after 60 days; transactions stay, so 3 and 6 month reports are unaffected. |
| 24 Nov 2026 | Added "Add a bank SMS" (paste a missed message, + button on Transactions), an in-app banner that warns 3 days before the free Apple signing expires, and last 4 digits are now read when written in brackets. Stored transactions missing bank or last 4 are filled in again when the rules improve. Tested on iPhone; vivo not updated yet. |
| 24 Nov 2026 | Transactions are linked to an account by bank and last 4 (new accounts saved as pending), and a repeat of the same transaction with the same reference number is stored once. Existing rows get linked. iPhone app stopped working because the free Apple signing expired after 7 days; reinstalled (next expiry 1 Dec) until the paid account is set up. |
| 23 Nov 2026 | On-device model confirmed on both phones: iPhone 15 about 3.3 s per message, vivo 5 to 16 s. Fixed three problems found on real data: earlier failed rows were never re-checked, a model channel word like "Online" caused the whole reply to be rejected (now matched ignoring capitals; unknown channel ignored), and grey label text was too faint (darker). |
| 23 Nov 2026 | On-device model engine added (Qwen3 1.7B via llamadart, loaded from the app folder, freed after each batch) with a diagnostics log; not yet confirmed running on a real transaction. Lock fixes tested on iPhone: every touch resets the idle timer, the app locks as soon as it is left, and Face ID prompts again when the app returns to the front. |
| 23 Nov 2026 | Schema v2 (bank, last 4, account kind, category name, confirm reason, corrected flag) with migration tests; the v1 to v2 upgrade ran on the owner's iPhone with real data. Messages are now processed into transactions; Transactions list, detail with the original message, and an edit sheet added. |
| 23 Nov 2026 | AI pipeline logic built without the model: rule extractor, strict model-reply check, amount safety check, extraction pipeline around the LlmEngine interface (now text in, text out). Real model engine and bundling still to do. |
| 21 Nov 2026 | Lock screen shows a Face ID or fingerprint icon instead of text. OTP and promo filter built and run on the real corpus (counts only); three messages left to review. |
| 21 Nov 2026 | iPhone route confirmed with a real HDFC alert: automation fired, message staged and saved after unlock. Earlier misses were automation setup (old Llm Bench action, Ask Each Time). Llm Bench removed from the iPhone; inbox saved in testdata/raw/iphone_inbox_all.jsonl. |
| 20 Nov 2026 | iPhone Shortcut route built in the real app. Manual action proven end to end (found and fixed a lost-message bug in the first stage design). Real bank SMS automations are not triggering: under investigation. |
| 19 Nov 2026 | Android SMS receiver done: bank alerts are encrypted-staged even with the app closed and saved to raw_messages on unlock; disclosure screen added. Old test database on the phones had to be wiped (same schema version, fewer tables). |
| 18 Nov 2026 | App lock done and checked on iPhone 15 and vivo V29e. SMS tool reads the iPhone Shortcut inbox (35 lines, 26 unique; HDFC 21). |
| 17 Nov 2026 | Schema v1 done: banks, accounts, raw_messages, transactions, pipeline_log, hidden_hash, settings. |
| 17 Nov 2026 | Encrypted main.db done: file is unreadable without the key on both iPhone 15 and vivo V29e, wrong key refused. |
| 17 Nov 2026 | Package ids confirmed (Android `com.paisavault.paisa_vault`, iOS `com.paisavault.paisaVault`). Phase 1A started: app interfaces, fakes and Riverpod set up in `mobile/`. |
| 17 Nov 2026 | Design signed off from the screenshots (owner; later changes allowed). vivo benchmark rerun on the latest build: Qwen3 5.9 s and 93.8% merchant, Gemma 4.2 s and 87.5%. Device matrix recorded. NFC left for later. Owner's main phone is the iPhone and they will use the app themselves; Apple and Google accounts being created.  |
| 16 Nov 2026 | Camera card scan works on iPhone and vivo (`docs/spikes/camera-scan.md`). Wi-Fi sync spike works on home Wi-Fi (`docs/spikes/wifi-sync.md`). NFC spike app built, untested (vivo has no NFC). ADR 0001 and privacy drafts written. Technical decisions logged. |
| 14 Nov 2026 | vivo SMS delay fixed: with battery set to unrestricted, a real bank alert reached the receiver about 0.6 s after the system got it, app swiped away. `INDBNK` confirmed as Indian Bank. Still to test: after phone restart, RCS. |
| 13 Nov 2026 | Android SMS receiver works on the real vivo (plain SMS, sub id 1, no text logged). One SIM only, so dual SIM untested. Notes in `docs/spikes/android-sms-receiver.md`. |
| 13 Nov 2026 | iOS Shortcut spike: App Intent "Log Bank Message" saves SMS text from a Shortcuts automation on the iPhone 15 within seconds. Several keywords double-save, so the app must deduplicate. Notes in `docs/spikes/ios-shortcut.md`. |
| 12 Nov 2026 | Split extraction (rules plus model for merchant, category, channel) benchmarked on both phones. iPhone 15 release: Gemma 1.7 s, Qwen3 2.4 s per SMS; vivo: 4.7 s and 6.8 s. Working model choice Qwen3 1.7B recorded in `docs/DECISIONS.md`; ADR 0001 still needs vivo and real-SMS reruns, licence and pack-size checks. |
| 12 Nov 2026 | Benchmark app `spikes/llm_bench/` runs Gemma 3 1B and Qwen3 1.7B on the iPhone 15 and vivo. vivo avg per SMS: Gemma 12.5 s, Qwen3 60.7 s (target under 3 s). Next: rules take most fields, model returns merchant and category only. Runtime notes in `docs/spikes/llm-runtime.md`. |
| 2 Nov 2026  | Both phones detected by `flutter devices`: Android V2303 (Android 15) and iPhone (iOS 26.7.1).                                                                                              |
| 11 Nov 2026 | Added 24-message synthetic seed set and scorer. Mac result: Qwen3 1.7B 100% on all fields except channel (86.7%); Gemma 3 1B weaker on reference (63.6%) and channel (80%). Small synthetic test, not the model decision. |
| 6 Nov 2026  | Android SMS receiver spike (`mobile/android/.../SmsReceiver.kt`) logs sender and SIM id on the emulator. Sender ID table drafted. `models/` git-ignored.                                         |
| 6 Nov 2026  | Flutter skeleton in `mobile/`, stricter lints, one widget test, CI workflow. Gemma 3 1B console app in `tools/llm_console/`: first runs got several fields wrong, so prompt tuning is next. |
| 4 Nov 2026  | SMS tool now recognises 20 more Indian banks as bonus samples (core five unchanged), adds a `core` flag and `--list-senders`. 14 tests passing.                                           |
| 2 Nov 2026  | `adb` added to PATH by you and verified.                                                                                                                                                   |
| 2 Nov 2026  | Accepted Android licences, installed SDK 36 and build-tools 28.0.3, updated CocoaPods. Added SMS anonymiser, export guide and `.gitignore`. `flutter doctor` Android toolchain now passes. |
| 2 Nov 2026  | Verified the "Blocked on you" items: none done yet.                                                                                                                                        |
| 2 Nov 2026  | Created this tracker. Phase 0 in progress.                                                                                                                                                 |
| 29 Oct 2026 | Flutter upgraded to 3.47.8, JDK 17 configured, Intel Mac risk recorded. Planning docs committed.                                                                                           |
| 27 Nov 2026 | "Needs a category" notification: one new uncategorised transaction is announced at once; several waiting are grouped into one reminder a day, shown after 6 pm the next time the app processes messages. Text never names a merchant or amount. Exact-time reminders while the app is closed need the background job (WorkManager), still open. |
| 27 Nov 2026 | Merchant rules screen (Settings > Merchant rules): lists the merchants the app files automatically, change a rule's category or forget it. Changes affect new transactions only. |
| 27 Nov 2026 | Dashboard: earning, spend and savings for a calendar month with a category donut and list, previous and next month. Own-account transfers and the Transfer category do not count; money out with no category shows as Uncategorised. The Transactions top bar now opens the dashboard; Budgets is a button on it. |
| 27 Nov 2026 | PIN recovery: "Forgot PIN?" on the lock screen. Explains there is no reset, suggests Face ID or fingerprint when turned on, otherwise offers erase everything (two confirmations) and then restore from the encrypted backup after creating a new PIN. Erase logic shared with Settings. |
| 27 Nov 2026 | Re-check after a model change (T6): Settings > Re-check with the model. Looks at up to 20 recent transactions made by an older model or prompt version, never ones you edited, and needs the original message still saved. Shows old and new merchant, category and channel; nothing changes until you tick and apply. Unchanged ones are marked as checked so they are not run again. |
| 27 Nov 2026 | Android: when a bank SMS is saved while the app is closed, a notification says so (generic text only). Notification permission is now asked right after the SMS permission, not only when a budget is added. Chosen instead of a background model run, which is riskier and needs the vivo to prove. |
| 27 Nov 2026 | Android: the last row of every list was hidden behind the navigation bar on the vivo (newer Android draws the app edge to edge). The whole app now stops above the bar on Android; iPhone unchanged. |
| 27 Nov 2026 | Wrote the backup key design note (ADR 0002). Checked the Android release APK permissions: no INTERNET, no READ_SMS. |
| 27 Nov 2026 | vivo: backup, Erase everything, new PIN and restore from the file all worked. The iPhone round trip is still to do. |
| 27 Nov 2026 | Phase 2 started: schema v6 adds cards and card bill settings (statement day, due day, optional limit, reminder days) and a card repository. Adding a card takes over the account that SMS transactions for that bank and last 4 already use. No screens yet; the card list and add flow are next. |
| 27 Nov 2026 | Card vault screens: list, detail, add card by typing (bank, credit or debit, network, last 4, optional expiry) and the credit card bill reminder setup (statement day, due day, optional limit, remind 7, 5, 3, 2, 1 or 0 days before). A test caught a blank bill screen for a new card, fixed. List tiles now sit in a Material so taps show properly. Reminder notifications themselves are still to do (Week 4). |
| 28 Nov 2026 | Phase 2, Week 2 started: vault.db with its own key (ADR 0003). The key is wrapped under the PIN; Face ID and fingerprint use a second copy kept in the Keystore or Keychain behind the app's biometric check, which is weaker than a hardware-bound key and is noted as a known limit. No screens yet. |
| 28 Nov 2026 | Card number storage and reveal: Show full number on the card detail needs the PIN or biometrics, the number is encrypted field by field and hides after 45 seconds. Known gap: Remove card leaves the encrypted number in vault.db; to be cleaned when the vault screens land. |
| 28 Nov 2026 | Optional card PIN: off by default, warning about bank liability before saving, encrypted in vault.db, shown only during the timed reveal. |
| 28 Nov 2026 | Edit card added to the plan and built: pencil on the card detail, same form as add. Earlier transactions keep their old account; new SMS for the new digits link to the edited card. |
| 28 Nov 2026 | Screen protection on the card screens (Android screenshot block, iPhone app switcher blur). To tick after a check on the vivo and the iPhone. |
| 28 Nov 2026 | Hide and unhide: a hidden transaction moves into vault.db and is removed from main.db, so it is in no list, total, budget or search. Its saved SMS text is blanked. Private vault opens by long-pressing the Transactions title. Until the repeat-SMS hash item is done, the same SMS arriving again after more than 2 minutes would show up as a new visible transaction. |
| 29 Nov 2026 | Repeat SMS for a hidden transaction now stays hidden while the vault is locked (hash design, schema v7). Known limit: the hash key lives in the Keystore or Keychain, not behind the PIN, because it must work in the background; someone with the unlocked phone's keys and main.db could test guesses of a fingerprint. Same protection level as main.db's own key. |
| 29 Nov 2026 | Private vault gets a True budget tab: this month with hidden spending added back, and budgets against the true total. The entry stays a long-press on the Transactions title (the prototype's profile avatar does not exist in the app). |
| 29 Nov 2026 | Privacy test for hidden data (list, totals, budgets, search, all tables, backup, diagnostics) and a Hide button on the What was this? cards. |
| 29 Nov 2026 | Hidden transaction detail screen: tap a row in the Private vault to see everything the vault kept (amount, type, date, merchant, category, bank, account, last 4, channel, reference, note, hidden on) and Unhide from there. The original SMS text is not kept. |
| 29 Nov 2026 | Checked on the iPhone: the Private vault opens by long-press, the hidden transaction detail works. |
| 29 Nov 2026 | Credit card bill reminders are scheduled notifications (fire with the app closed). New Android permission RECEIVE_BOOT_COMPLETED (re-schedules after a restart); still no INTERNET or READ_SMS. Needs a phone check: set a due day tomorrow with 1 day before. |
| 29 Nov 2026 | Vault Activity tab (audit log of openings) and auto-lock tests: idle timeout and leaving the app both close the vault and wipe the key. |
| 29 Nov 2026 | Security review of Phase 2 against section 7. Six fixes, two open items (backup lacks cards; biometric key not hardware-bound). See docs/SECURITY_REVIEW.md. |
| 29 Nov 2026 | Backup now includes cards and bill settings, and optionally full card numbers and PINs after a warning and vault unlock. Closes review item F7. |
| 29 Nov 2026 | Remove card now opens the vault (PIN) and deletes the card's saved number and PIN before removing the card. |
| 29 Nov 2026 | Camera card scan added to Add card (photo, ML Kit on the phone, checksum must pass). ML Kit adds INTERNET and network-state permissions, so the manifest removes them: release APK still has no INTERNET or READ_SMS. iPhone now uses CocoaPods for ML Kit next to Swift Package Manager. |
| 29 Nov 2026 | Vault biometric key is now locked by the phone's secure hardware (iPhone Keychain biometry access control, Android Keystore). Closes review item F8 once checked on the phones. |
| 30 Nov 2026 | Phase 3 started: self_transfer_reviews table (schema v8) and the detector for own-account pairs, credit card bill payments and wallet top ups. No screen yet. |
| 30 Nov 2026 | Card details: optional MPIN and UPI PIN, numeric only, kept in the vault like the card PIN. Vault database moves to version 3. |
| 30 Nov 2026 | Self transfers review screen (Settings): Yes, mine / No, spending, change later, remembered per merchant for single legs. Confirmed transfers leave totals and budgets. |
| 30 Nov 2026 | Month-end self transfer reminder (scheduled local notification, count only). |
| 30 Nov 2026 | Report engine: totals, categories, top merchants and card-wise spending for a month or custom range, with self transfers left out. No screen yet. |
| 30 Nov 2026 | Reports screen with the self transfer confirmation gate. Reports icon on the main list. |
| 30 Nov 2026 | PDF and CSV export from the Reports screen, with a not-encrypted warning. New package pdf. |
| 30 Nov 2026 | Encrypted export (.pvexport) from Reports, and an Open encrypted export viewer. Backup and export now share one passphrase-locking class. |
| 30 Nov 2026 | Reconciliation tests for reports: month boundaries, time zones, leap day, extreme amounts, and report vs CSV vs main screen vs budgets. |
| 30 Nov 2026 | Phase 4 started ahead of the Phase 3 gate: household key design (ADR 0004), pairing and secure session crypto, household_peers table (schema v9). No screens or network yet. |
| 30 Nov 2026 | Household pairing screens and the local pairing protocol. The Android app now has INTERNET (and CAMERA for the QR scan); the iPhone app asks for local network access. Release APK 330 MB. |
| 30 Nov 2026 | Household transport: server, mDNS discovery by tag, sealed sessions, Test button and typed-address fallback. Sync itself is next. |
| 30 Nov 2026 | Household sync: share switch and shared categories, delta sync both ways over the sealed session, shared transactions list, schema v10. Duplicate matching and conflict rules are next. |
| 30 Nov 2026 | Household duplicate matching for joint accounts, including payments the owner hid. |
| 30 Nov 2026 | Conflict rules: one writer per transaction, own copy shown on a joint account, no clock comparisons, overlapping syncs refused as busy. Tests and ADR 0004 section added. Home budget is next. |
| 30 Nov 2026 | Home budget view: combined monthly spending per shared category (yours plus partner's, each payment once), optional limit per category kept on each phone. Reached from the Household screen. Encrypted file fallback is next. |
| 30 Nov 2026 | Household file fallback: send and import a passphrase-locked file of the shared transactions, from a paired phone only. Network test is next. |
| 30 Nov 2026 | Network test: only home addresses, network code in two files, isolated Wi-Fi, phone off, silent phone, cut off mid-sync. Fixed a raw error when the partner drops mid-sync. Report in docs/NETWORK_TEST.md. Phase 4 security review is next. |
| 30 Nov 2026 | Phase 4 security review: 11 findings in docs/SECURITY_REVIEW_PHASE4.md. Biggest: the app's household server answered every request with a placeholder, so two real phones could not have synced; fixed and now covered by the sync tests. Phase review and demo are next. |
| 30 Nov 2026 | Phase 4 review written (docs/PHASE4_REVIEW.md): built items, test results, exit gate state, demo script. Gate not passed: needs two real phones. |
| 30 Nov 2026 | Phase 5 started with the SDK audit (docs/SDK_AUDIT.md). All direct dependencies pass except Google ML Kit, which carries Google's logging code and, per Google, collects device and usage diagnostics. Needs a decision: capture traffic, replace, or disclose. |
| 1 Dec 2026 | Transactions screen opens on the current month, with arrows to earlier months and an empty-month message. Found during the iPhone test. |
| 1 Dec 2026 | CI fixed: the old check that failed on any INTERNET permission failed every run since Phase 4. It now checks the manifest against the agreed permission list. |
| 1 Dec 2026 | Accessibility checks added as tests (26 cases). Fixed: vault long-press title was 28 px tall, blue text on pale blue failed contrast (new PvColors.primaryText), Reports month chips were 36 px tall. A screen reader walkthrough on a phone is still to do. |
| 1 Dec 2026 | Added "Voice interaction" to Ideas to discuss. Not started. |
| 1 Dec 2026 | Accessibility checks widened to 22 screens (50 cases). Found and fixed: the SMS permission explanation did not scroll at large text, so Continue could be pushed off screen; the switch on "What was this" hid its touch ripple. |
| 1 Dec 2026 | Home budget alerts added (household total, once per level per month). Limits still per phone; syncing limits is not built. Tests and ADR 0004 updated. |
| 2 Dec 2026 | Add cash transaction form (+ menu on the list). On an iPad the app runs manual-entry only: no SMS reading, no Shortcuts setup. iPad detected by screen size (600 points or more). Not yet installed on a real iPad: no iPad was connected. |
| 5 Dec 2026 | Tapping the "What was this?" notification now opens the question screen (waits for unlock, works from a cold start). Added the iOS notification delegate line. Needs a check on a real phone. |
| 5 Dec 2026 | Decision change: the on-device model is downloaded after install instead of bundled (ADR 0005, DECISIONS, PLATFORM_AND_COMPLIANCE T6, NETWORK_TEST and the bundling spike updated). Built the downloader, status provider, four-page explanation, progress screen, list banner and Settings card; the feature stays off until the model is hosted and its address is set (done later the same day, see next line). CLAUDE.md decision 7 still describes the old plan. |
| 5 Dec 2026 | Model hosted as a GitHub release (`model-qwen3-1.7b-q4-v1`, public repository); allowed hosts switched from Hugging Face to GitHub; download address set, so the first-open offer is now on. 586 tests pass. |
| 6 Dec 2026 | From the first real model download on the iPhone: (1) the app locked every minute during the 3-minute download (idle lock, and the screen sleeping). The idle lock is now paused while a download runs (at most 15 minutes) and the screen is kept on; leaving the app still locks at once. (2) Add transaction by hand can now pick a bank (Cash is the default), how it was paid and the card's last 4. (3) The bank list for Add card and manual entry grew from 7 to 41 Indian banks (SMS rules still exist only for the first 7). Also fixed a dropdown overflow at the largest text size. 598 tests pass. |
| 6 Dec 2026 | The Correct transaction sheet had no way to close it except swiping: added a Close (X) button at the top and a Cancel button under Save. Test added. |
| 6 Dec 2026 | Edit (Correct transaction) can now change the bank, account type (bank account, debit card, credit card, UPI) and last 4, or set it to cash. `setAccount` relinks the account. Test added. |
| 6 Dec 2026 | App icon set from the owner's artwork (blue speech bubble with ₹ and a gold padlock). Master copy: `docs/design/app-icon-1024.png`. All iPhone/iPad sizes and the Android launcher icons were generated from it (no transparency, as Apple requires). Android uses the plain square icon, not the adaptive one. |
| 7 Dec 2026 | Accessibility checks for the screens changed this week: the Correct transaction sheet, Add transaction with a bank picked, and the model download screen while downloading and after a failure (8 new tests, both text sizes). Found and fixed one real problem: the Category dropdown on Add transaction and the Correct sheet overflowed at the largest text size; it now wraps with an ellipsis. |
| 8 Dec 2026 | Tidied this file: the header, Current focus, Blocked on you and the phase table were still from 11 Nov. Now they show the real state (built through Phase 4, open items are real phones and real data). Ticked the model engine and model download items (the real iPhone download ran), split out what is still open for the vivo, and ticked the hidden-exclusion exit gate. Nothing else was ticked without a test or a phone check. |
| 9 Dec 2026 | From the first two-phone household test (sharing works): the partner's shared transactions now also show in the main Transactions list, in date order, with a purple edge, a tinted card and "Shared by <name>", so they are easy to tell from your own. They stay out of this phone's own totals, dashboard and personal budgets (only the Home budget counts them). Tapping one opens the Shared transactions list. Test added. Full suite 608 pass. |
| 9 Dec 2026 | Voice entry planned and broken into tasks V1 to V7 in Ideas to discuss. Nothing built yet. |
| 9 Dec 2026 | Voice entry V1 and V2 done: ADR 0006, RECORD_AUDIO and iOS microphone/speech strings (CI allow-list updated), privacy docs, and the spoken-text parser (`features/voice/voice_parser.dart`, 53 tests). The plugin is not added yet (V3). |
| 9 Dec 2026 | Voice entry V3 done: speech service on the phone's recogniser, on-device only. Found that the plugin silently uses the normal recogniser on Android when no on-device one exists, so the app now checks first (Android 12 or newer) and turns voice off otherwise. Full suite 665 tests pass; Android debug build ok. |
| 9 Dec 2026 | Voice entry V4 done: "Add by voice" in the Add menu (phone and iPad), listening screen, and the Add form opens filled in with heard fields marked "please check" and the spoken words shown. Nothing saves until Save. A test caught a crash when leaving before the explanation was answered (fixed). 673 tests pass. |
| 9 Dec 2026 | Voice entry V5 done: the downloaded model can name a merchant or category the rules missed ("Working out the details on this phone..." with a Skip button). It never changes amount, date, direction or bank and never overrides the rules. 77 voice tests pass. |
| 9 Dec 2026 | Voice entry V6 done: 8 accessibility checks (4 screens at 1x and 2x). Found and fixed: the voice screen overflowed 790 px at 2x text; it now scrolls. Full suite 692 tests pass. Only V7, the real phone test, is left. |
| 11 Dec 2026 | Voice fixes from the first phone test: the sentence now finishes only after about 2.5 seconds of silence (a breath no longer starts processing), a spoken UPI is kept even with no bank (the form asks for the bank), "U P I" spelled out is understood, a bare "thousand" or "lakh" means one of it, and Skip became Cancel and stays on the voice page. Tests added. |
| 12 Dec 2026 | ML Kit removal M2 done: card scan on iPhone and iPad now uses Apple Vision through a small Swift channel (no Google code). Android no longer shows the camera scan button; it types or uses NFC. Full suite 698 pass. ML Kit packages are still in the project until M4; QR scan (M3) next. |
| 12 Dec 2026 | ML Kit removal M3 done: the QR scan on the pairing screen now uses `lightweight_barcode_scanner` (ZXing, no Google code, no network code, CAMERA permission only) on both iPhone and Android, replacing `mobile_scanner`. Full suite 698 pass and the release APK builds. Not yet tried on a phone. |
| 12 Dec 2026 | ML Kit removal M4 done: `google_mlkit_*` removed. Release APK 286 MB (was 318) and the iPhone build have no Google logging code (checked files, dex strings and embedded frameworks). New CI step blocks ML Kit, Firebase and analytics packages. Docs (M5) and phone tests (M6) next. |
| 12 Dec 2026 | ML Kit removal M5 done: SDK audit marked resolved, privacy docs, store forms notes, DECISIONS, platform notes and the CLAUDE.md package table updated. Only M6, the real phone test, is left. |
| 14 Dec 2026 | ML Kit removal M6 done: card scan, QR pairing and household sync confirmed on the phones. Fixed on the way: Android crypto (empty HKDF salt) broke sync and card PIN saving; the card scan now reads the bank; voice opens the form at once on a slow phone. |
| 14 Dec 2026 | Voice V7 done: airplane mode works, sentences read almost fully, screen reader checks pass on the owner's phones. Voice entry (V1 to V7) is complete. Still open for the store forms: a network traffic capture on a real phone. |
| 16 Dec 2026 | "Include household" toggle on Dashboard and Reports, off by default and always shown (with no partner paired it says how to pair). On adds what your partner shared with you to all your own transactions, each payment once, hidden never included; one shared rule with the Home budget (`HouseholdSync.countedReceived`). Partner rows show "Paid by <name>" and cannot be edited. Share and export stay off while it is on, so no partner data goes into a file. Full suite 722 pass. Phone check on iPhone and vivo left. |
| 19 Dec 2026 | Faster SMS on the vivo: the model is skipped when the rules found the merchant and channel and a saved rule or earlier answer already gives the category (2 tests). Voice: words heard and then a recogniser error or silence now open the form instead of being dropped; the form replaces the voice screen's own route (test: back works). Freeze after Face ID fixed (found in the phone's run log: two misread transactions made every unlock reload the model, 10 to 40 s; now tried once per app run, 1 test). Phone check open: speed on the vivo, voice on the iPhone and vivo |
| 29 Dec 2026 | Fixed `drain_failed StateError` seen 10 times in the iPhone run log: the check for new messages kept using app state after the screen had gone (app locked mid-check), which skipped the budget, home budget and uncategorised alerts for that round. Each step now checks the screen still exists first. Phone check: the log should show no more `drain_failed`. |
| 14 Dec 2026 | Reports and Dashboard drill-down built (R1 to R3): tap Earning, Spend, a category, a merchant or a card to see its transactions; lists add up to the figure tapped. Phone check (R4) left. |
| 14 Dec 2026 | Screenshots and screen recording blocked in the whole app (ADR 0008). Android: secure flag in release builds. iPhone and iPad: secure-text-field shield, seen working on the iPhone; the first version shifted the app and was fixed the same day. vivo and iPad still to check. |
| 13 Dec 2026 | Fixed household sync on Android (found on the vivo, which could not sync with the iPhone: `refused (500 PlatformException CAUGHT_ERROR ... Empty key)`). The hidden-transaction guard made a keyed hash with an empty salt through the plugin that uses Android's own crypto, which refuses an empty key; the iPhone's accepts it, so iPhone and iPad worked. It now uses the pure Dart crypto (same standard result); the secure session does too. Also: a failing budget alert can no longer fail a sync, the server's 500 now says the kind of error (never data), and the sync message says why a phone could not be reached. Full suite 699 pass. iPhone with vivo sync confirmed working by the owner. |
| 13 Dec 2026 | Same Android bug found in the card secret store: saving a Card PIN, MPIN, UPI PIN or the full card number did nothing on the vivo (HKDF with an empty salt through Android's own crypto). Fixed with the pure Dart HKDF, and a test now fails if any HKDF in `lib` is not the Dart one. Owner confirmed on the vivo: PIN saves, full number and hiding a transaction work. Full suite 700 pass. |
