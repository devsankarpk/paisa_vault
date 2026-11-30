# Phase 4 review and demo (30 Nov 2026)

Phase 4 is built and tested on one machine. The exit gate needs two real phones, so it is **not passed yet**.

## What was built (against section 4 of the phase file)
| Planned | Status |
|---|---|
| Key design, QR pairing with 6-digit code, unpair and revoke | Built (ADR 0004) |
| Permissions, local transport, mDNS with typed-address fallback | Built |
| E2E encrypted delta sync both ways | Built |
| Shared flag, share rules by category or transaction | Built |
| household_transactions and shared list | Built |
| Joint-account duplicates | Built |
| Conflict rules | Built: one writer per transaction; no clock comparisons |
| Home budget view | Built; limits kept per phone, no alerts yet |
| Encrypted file fallback | Built; accepted only from a paired phone |
| Network test | Automated part done; real-network checks open (`docs/NETWORK_TEST.md`) |
| Security review | Done (`docs/SECURITY_REVIEW_PHASE4.md`); one high finding fixed |

## Tests against section 8 of the phase file
| Test area | Result |
|---|---|
| Privacy: hidden never in a sync payload | Pass (privacy_test, household_sync_test) |
| Crypto: unreadable without keys, tamper, replay | Pass (household_crypto_test, household_node_test) |
| Pairing: mismatching codes abort | Pass (pairing_service_test) |
| Sync: two-way delta, interrupted resumes, no duplicates | Pass (household_sync_test, network_test) |
| Dedupe: same joint SMS shows once | Pass (household_dedupe_test, two-phone test, shared_screen_test) |
| Network: capture shows only LAN traffic to the peer | Partly: code and permission checks pass; a real packet capture is open |
| Device pairs and isolated Wi-Fi on real phones | Not done |

Whole suite: 498 tests pass, analyzer clean.

## Exit gate
| Gate item | State |
|---|---|
| Two real phones pair by QR and sync both ways | Open, needs two phones |
| Hidden never leaves the device (test green) | Test green; phone check still to do |
| A duplicate SMS on both phones appears once | Test green; needs a real joint account or two phones |
| No traffic outside the LAN | Automated checks pass; capture open |
| File fallback works | Test green; real WhatsApp or AirDrop round trip open |

## Risks from the phase file
| Risk | State |
|---|---|
| Router blocks device-to-device traffic | IP entry and file fallback exist; not tried on a real isolating router |
| iOS local-network permission denied | Keys and text are in; the denied path is not tried on a phone |
| Clock differences cause conflicts | Avoided: no step compares two phones' clocks |
| Different OS pairs behave differently | Not tested; needs Android to iPhone, and same-OS pairs |

## Demo script (about 8 minutes, two phones on the same Wi-Fi)
1. Phone A: Settings, Household, Show my QR code. Phone B: Scan their QR code. Both show the same 6 digits; confirm on both.
2. Phone A: open a transaction, turn on Share with household. On the Household screen choose Categories to share and pick Groceries.
3. Phone A: Sync. Phone B: Shared transactions shows the payment with the name of who paid.
4. Phone B: Home budget. Set Groceries to a limit on both phones. Both total the same.
5. A payment that reached both phones (joint account, or add the same reference on both): shows once.
6. Phone A: hide a shared payment, Sync. It disappears from B's list; nothing about it is visible on B.
7. Turn off Wi-Fi on B, Sync on A: a plain message. Then Send a file instead of syncing from A, and Import it on B.

## Before calling Phase 4 done
- Run the demo above and the checklist in `docs/NETWORK_TEST.md` on two real phones (ideally Android and iPhone, and each pair if possible).
- Tick the five exit-gate items in `docs/PROGRESS.md` only after that.
- Decide: home budget alerts (70/80/90/100 per home category), syncing the home limits, and whether a removed phone should be told (needs the other phone online).
