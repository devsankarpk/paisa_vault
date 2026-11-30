# Security review: Phase 4, household sharing (30 Nov 2026)

Checked against CLAUDE.md sections 3.9, 7 and decision 12, and ADR 0004. Read the household code, ran the tests, added tests for what was found. Not an outside audit. Not yet tried on two real phones.

Note on section 7: "no internet needed at all" was true for Phases 1 to 3. Phase 4 adds the INTERNET permission on purpose, because Android needs it for a local Wi-Fi server. The app still never contacts a public address (see the network test, `docs/NETWORK_TEST.md`).

## Requirements, line by line
| Requirement | Result | Evidence |
|---|---|---|
| Pairing by QR with a 6-digit confirmation; each phone keeps the other's key | Met | `pairing.dart`, `pairing_service.dart`; tests for both owners confirming, mismatch, silence, one-use and expired offers |
| End-to-end encrypted, same Wi-Fi only | Met | Ed25519 identity, signed X25519 per session, AES-256-GCM with strict counters (`secure_channel.dart`); tests for tamper, replay, reorder, impostor, unpaired phone; only home addresses used or accepted |
| Only changes since the last sync | Met | `household_sent` hashes, marked only after confirmation; tests |
| Only shared transactions are sent; hidden never | Met | `sharedNow()`; privacy test builds a hidden transaction and checks the payload and the "gone" list; payload has no note, message text or account number |
| Hidden stays hidden through a joint account | Met | Partner copies matching a hidden fingerprint are not listed or counted (`hiddenMatch`); tests |
| Duplicates shown once | Met | `rematch()`; 12 dedupe tests |
| Home budget combines household categories only; personal budgets private | Met | `home_budget.dart`; reads main.db only, no vault; tests |
| Fallback: encrypted file with a passphrase | Met | `household_file.dart`; only from a paired phone; tests |
| Household data not in phone cloud backups or in the app backup | Met | Household tables are not in `BackupService`; identity seed is in the Keychain/Keystore; erase deletes the seed and the databases |

## Findings and what was done
| # | Finding | Severity | Action |
|---|---|---|---|
| G1 | The household server in the app answered every request with "unknown request". Tests built their own server with the real handler, so they passed, but two real phones could never have synced | High (functional) | Fixed: `buildHouseholdNode` builds the server with `sync.handle`; the sync tests now build the server through it, so a wrong handler fails them |
| G2 | The server read up to 16 MB from any caller on the Wi-Fi before checking who they were | Low | Fixed: opening a session accepts 4 KB at most; test |
| G3 | A paired phone could answer a pull with an unlimited number of items | Low | Fixed: more than one batch (400) is refused before anything is saved; test |
| G4 | When the partner dropped off or went silent mid-sync, a raw timeout or socket error escaped | Low | Fixed in the network test step: now "lost contact with the other phone" |
| G5 | The announcement on the Wi-Fi carries a stable tag of the identity key, so anyone on the same network could tell this phone is present | Low | Accepted. The tag is a hash prefix, not a name; it is sent only while the Household screen is open (the server stops when the screen closes). Not a fix to do without breaking discovery |
| G6 | Removing a phone only removes it on this phone; the other phone keeps the old pairing until its owner removes it | Low | Accepted, known (ADR 0004). A removed phone is refused at once on this side |
| G7 | A paired phone is trusted for what it sends: it can add made-up shared transactions to this phone's shared list and home budget | Low | Accepted by design (a husband and wife pair). Every field is validated and size limited; it cannot touch own transactions, the vault, rules or budgets |
| G8 | `fp` (transaction fingerprint) is sent. It is an unsalted hash of bank, last 4, amount, reference and day, all of which are already in the payload | Info | No leak; it is how hidden and joint payments are matched |
| G9 | Un-sharing or hiding a transaction tells the partner the payment is "gone", so they can tell it is no longer shared (not that it is hidden) | Info | Accepted: same message for unshare, delete and hide |
| G10 | Plain HTTP between the phones | Info | Everything after the first hello is AES-GCM sealed by the app, and the hello is signed; Android and iPhone transport rules do not apply to this kind of socket. Pairing carries only the signed offer proof |
| G11 | Home budget limits are kept on each phone and can differ | Functional | Accepted; the screen says to set the same figure on both |

## Not checked
- Two real phones, a real router with client isolation, real mDNS on iPhone and Android (checklist in `docs/NETWORK_TEST.md`).
- Behaviour while the app is in the background: the server runs only while the Household screen is open.
- No outside review of the key exchange. It follows the ADR and uses the `cryptography` package's primitives, with no home-made crypto.

## Phone checks to run
1. Pair two phones, share one transaction, press Sync on each. Expect it on the other phone (this is the check G1 would have failed).
2. Hide a shared payment, Sync. Expect it gone from the partner's list and nothing in the vault visible on the partner's phone.
3. A joint-account payment on both phones appears once on each.
4. Send a file from one phone, import on the other. Expect the same list.
5. The checklist in `docs/NETWORK_TEST.md`.
