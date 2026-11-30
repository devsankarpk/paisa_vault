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

## Phase 4 still to do

Discovery by name (mDNS, with the iPhone Bonjour keys and the Android multicast lock), delta sync over the secure session, shared flag and share rules, received transactions, duplicate handling for joint accounts, conflict rules, home budget, file fallback, network test, and a security review of the whole of Phase 4.

## Checks

Tested (`test/household/`): identity made once, stable after restart, forgotten on erase, signatures only for the right key and message; QR text round trip and rejection of anything else; both phones get the same code, a person in the middle gets two different codes, a different QR secret changes code and proof; messages both ways; nothing readable in the message; changed, repeated, skipped, reordered, reflected and old-session messages rejected; a stranger, a forged signature, a hello meant for someone else and a swapped ephemeral key refused; sessions have different keys; peers found by key, a phone cannot be paired twice, a removed phone is not recognised and can be paired again.
