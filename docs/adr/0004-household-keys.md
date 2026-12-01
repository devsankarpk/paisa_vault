# ADR 0004: Keys and pairing for household sharing

Status: **Accepted** (30 Nov 2026). Phase 4, week 1. Key design, pairing protocol and pairing screens are built; discovery and sync are not. Nothing here has been tried on two real phones.

## Context

Two phones of one household share chosen transactions over the same Wi-Fi, end to end encrypted, with no server (CLAUDE.md 3.9, decision 12). The Phase 0 spike (docs/spikes/wifi-sync.md) showed discovery and an encrypted message work between an iPhone and an Android phone, but its key exchange had no identity: it relied on a person comparing a code. The real design must recognise the paired phone on every later sync, keep working without a server, and let the owner remove a lost phone.

## Decision

1. **Identity.** Each phone has one long-term Ed25519 key pair, made on first use. The 32-byte seed is kept in the Keystore or Keychain (this device only, never in a backup or export). Erase everything deletes it. The public key is the phone's identity.
2. **Pairing by QR.** Phone A shows a QR code holding its public key, a one-time 16-byte secret, its name and optionally its Wi-Fi address (`pv1.` + base64url JSON). Phone B scans it. B proves it scanned it with an HMAC-SHA256 over both public keys under the QR secret, so a nearby phone that only guessed the address cannot join.
3. **Both phones show a 6-digit code**, an HMAC of both public keys under the QR secret, truncated. The owner confirms the two screens match before either phone saves the other. A person in the middle would have to use their own keys, so the two codes would differ. A mismatch aborts the pairing and nothing is stored.
4. **Storage.** The other phone's name and public key go into `household_peers` in main.db (schema v9): paired time, last sync, removed time. These rows belong to this phone's identity, so they are not in the backup file.
5. **Every sync starts a new session.** Each side makes a fresh ephemeral X25519 key and signs it, together with both identity keys, with its Ed25519 identity. The other side checks the signature against the key stored at pairing and refuses any other phone. The shared secret goes through HKDF-SHA256 into one AES-256-GCM key per direction. A recording of an old session cannot be read later, even if an identity key leaks (forward secrecy).
6. **Replay and tampering.** Every message carries a counter that must rise by exactly one. A changed, repeated, skipped, reordered, reflected or cross-session message is rejected.
7. **Removing a phone** (lost, sold, replaced) marks its row removed. A removed key is never recognised again until it is paired afresh. The other phone must remove this one too; the app will say so.

## Known limits

- The QR code is the trust anchor. Anyone who photographs it while it is on screen can try to pair, and the 6-digit code is the second check. The QR is shown only while pairing, on screen, and should expire (to do in the pairing screen).
- A removed phone is only removed on the phone that removed it. There is no server to tell the other side. If a phone is lost, remove it on the remaining phone; the lost phone can no longer open a session with it. The lost phone still holds old data it already received.
- Pure Dart crypto (`cryptography` package) is fast enough for a transaction list. Large first syncs are to be timed on the phones.
- Ed25519 and X25519 keys are not hardware-bound (the seed sits in the Keystore or Keychain, like the vault's hash key). Moving them to the Secure Enclave or StrongBox is possible later, but those do not hold Ed25519 on all phones.

## Pairing over the home network (built 30 Nov)

- Phone A opens a small web server on its Wi-Fi address and puts `address:port` in the QR. Phone B posts `hello` (name, public key, proof) and later `confirm`. The messages carry only public keys and the proof, so plain HTTP is acceptable here; the QR secret and the owner's code check are what stop a stranger.
- A wrong proof is refused (403) and does not use up the offer. A correct hello uses it (a second hello gets 409). It expires after 3 minutes. Bodies over 2 KB, wrong methods and unknown paths are refused.
- Both owners must say the codes match. A's reply to `confirm` waits for A's owner (up to 2 minutes; silence counts as no). Each phone saves the other only if both said yes.
- **Home network only.** Both sides refuse any address that is not 10.x, 172.16 to 31.x, 192.168.x or 169.254.x. The address picked for the QR skips mobile-data interfaces.
- **Permissions.** Android: INTERNET (new, needed for sockets), CAMERA (QR scan), ACCESS_NETWORK_STATE kept out. iPhone: local-network permission text. The phone asks the owner the first time; the Household screen explains it beforehand.

## Finding and talking to the paired phone (built 30 Nov)

- Each phone's server binds to its home-network address only and announces `_paisavault._tcp` with a TXT tag: 8 bytes of the SHA-256 of its identity key, base64url. The tag identifies a phone to its pair without showing a name; it is not secret.
- `POST /session/open` carries a Hello. The server answers only if the key is an active (not removed) paired phone, and the Hello's signature, which names the server's own key, checks out. `POST /session/msg` carries a session id and a sealed request; the reply is sealed too. Request and reply counters run per direction, requests go one at a time per session.
- The client checks the server's Hello against the stored key, so a phone at the right address that is not the paired phone is detected. A removed phone loses even an open session on its next message.
- Limits: 4 sessions, 2 minutes idle, 8 MB per message. Connections from a non-home address are refused. If mDNS cannot find the phone (isolated Wi-Fi), the owner types the address shown on the other phone; if the network blocks phone-to-phone traffic altogether, the file export is the fallback.

## What is synced and how (built 30 Nov)

- **What is shared:** a transaction whose switch is on, or whose category the owner chose. Never a confirmed self transfer, the Transfer category, a transaction still to be checked, a hidden transaction (it is not in main.db), the note, the message text or any account number. The other phone gets amount, currency, direction, date, merchant, category, channel, bank, last 4, account kind, reference and the fingerprint (needed for duplicate matching).
- **Changes only:** `household_sent` keeps, per paired phone, the version hash of each transaction it was told about. The next sync sends what is new or changed, and ids that stopped being shared as "gone". A row is written only after the other phone's confirmation. Applying an item is an upsert on (phone, remote id) and the same version twice is ignored, so repeating or resuming a sync is safe.
- **Order of a sync:** push own changes (batches of 400, each acknowledged), then pull the other's (each confirmed). Either phone can start it; both end up with both sides' changes.
- **Validation:** the receiving side checks every item (types, positive integer amount, direction, string lengths) and skips what is wrong. A batch over 400 or a wrong shape is refused.
- **Not in the backup:** received transactions, sent state and the log belong to the pairing, which is not restored with a backup.

## Duplicates on a joint account (built 30 Nov)

A joint account sends the same bank SMS to both phones, so both make the same transaction. Each phone keeps its own copy and marks the partner's copy as a duplicate, so the payment is counted and shown once on each phone (the combined home budget will use own copies plus received copies that are not duplicates).

- **Match:** same bank, last 4 digits, amount, direction and bank reference, within 36 hours. Without a bank reference on either copy nothing matches, the same rule as the ordinary duplicate check, so two real payments of one amount are never merged.
- **Hidden payments:** if the owner hid their copy, the partner's copy of the same payment (same fingerprint, which needs a reference) is marked with the value 0 and not shown, so a hidden payment cannot be seen through the partner's phone. Unhide makes it show again.
- **Self-healing:** matching runs again after every sync and whenever the shared list opens, so an own copy that arrives later, is deleted or is hidden changes the result.

## Conflict rules (edits on both phones)

The rule is **one writer per transaction**, so there is nothing to merge.

- **The owner decides.** A phone's own transactions are changed only by that phone. The partner receives a separate copy (in household_transactions), and an edit, an unshare or a delete on the owner's phone replaces or removes that copy at the next sync. The partner's copy can never change the owner's data.
- **Same payment on both phones (joint account).** Each phone keeps its own copy as made, including its own category. If the two phones filed it differently, each phone shows its **own** category and the partner's copy is listed as a duplicate. Neither phone's edit overwrites the other.
- **No clocks.** The payment's date comes from the SMS, and nothing in sync is decided by comparing times, so a wrong clock on either phone changes nothing. Versions are a hash of the shared fields: same hash, nothing to do.
- **No overlapping syncs.** While a phone runs its own sync with a peer it refuses that peer's requests ("busy"), and it refuses to start a second sync with the same peer. This stops an older batch landing after a newer one. The user just syncs again.
- **Sharing again** after an unshare brings the copy back; a lost answer is repaired by sending again, because a change is marked sent only after the confirmation.

## Home budget

A combined view of this month's spending per household category (the categories you share, plus any with a home limit). Money out only.

- **What counts:** this phone's shared transactions (the share switch or a shared category, never self transfers, never unconfirmed) plus the partner's received ones, each payment once. A partner copy that matches one of my shared copies is skipped. If my copy of a joint payment is not shared, the partner's copy counts, because it is the one the household sees. A partner copy that matches something I hid never counts.
- **What does not:** personal budgets, unshared transactions, hidden transactions, other months, money in. Nothing from the vault is read.
- **Limits:** one per category, kept on this phone only (settings key `household_budgets`), not synced, so the screen asks you to set the same figure on both phones. 
- **Alerts:** at 70, 80, 90 and 100% of a category's limit, each level once per month, using the household total (own shared spending plus the partner's, each payment once). Each phone checks its own copy of the total, so both phones alert. The check runs after new SMS are processed and whenever the partner's transactions change. Levels are logged in `budget_alert_log` under the name `home:<category>` so they stay apart from personal budgets. The text names only the category and the percentage, never amounts or merchants. Removing a limit clears its log.

## File fallback

When Wi-Fi sync is not possible, **Send a file instead of syncing** makes a `.pvhousehold` file and **Import a file from your partner** reads one.

- **Locking:** the same as backups and exports (passphrase only, PBKDF2 600,000 rounds, AES-256-GCM), with its own file type (PVHH), so a backup or export cannot be opened as one. Passphrase at least 8 characters, never stored.
- **Content:** exactly what sync sends: the shared transactions with the same fields (no notes, no message text, no account numbers, nothing hidden, no self transfers), always the full current set, plus a short tag of the sender's identity key and the time it was made.
- **Only from a paired phone.** The file names its sender by that tag; a tag that matches no active paired phone, or a removed phone, is refused. The passphrase protects the file in transit, it does not make anyone a household member. So pairing (once, on the same Wi-Fi) still comes first.
- **Import replaces:** the sender's copies become the file's contents: new and edited ones are added, ones no longer in the file are removed. Duplicate matching runs as for sync.
- **Order:** a file older than one already imported from the same phone is refused, so an old WhatsApp attachment cannot undo newer data. This compares times made by the same sender, never two phones' clocks.
- Sending a file marks nothing as sent, because nobody confirmed it; the next Wi-Fi sync sends the same changes again and the receiver ignores what it already has.

## Phase 4 still to do

network test, and a security review of the whole of Phase 4.

## Checks

Tested (`test/household/`): identity made once, stable after restart, forgotten on erase, signatures only for the right key and message; QR text round trip and rejection of anything else; both phones get the same code, a person in the middle gets two different codes, a different QR secret changes code and proof; messages both ways; nothing readable in the message; changed, repeated, skipped, reordered, reflected and old-session messages rejected; a stranger, a forged signature, a hello meant for someone else and a swapped ephemeral key refused; sessions have different keys; peers found by key, a phone cannot be paired twice, a removed phone is not recognised and can be paired again.
