# Google Play: Data safety form (draft)

Status: draft, 15 Dec 2026. Answer only after the network capture and airplane-mode proof pass.

## Overview questions

| Question | Answer | Basis |
|---|---|---|
| Does the app collect or share any of the required user data types? | **No** | Everything stays on the phone: no server, no account, no analytics or crash SDK (docs/SDK_AUDIT.md, ML Kit removed 12 Dec, CI blocks Firebase and analytics packages). |
| Is all data encrypted in transit? | Yes (where any is sent) | The only internet request is the model download over HTTPS (ADR 0005). Household sync is end-to-end encrypted (ADR 0004). |
| Can users request that data is deleted? | Yes | Settings, Erase everything, deletes all app data on the phone. No server copy exists. |
| Account creation | None | |

## Why "not collected" is accurate

Google counts data as collected only when it leaves the device to the developer or a third party. Here:

- **Bank SMS, transactions, cards, hidden items, voice:** processed on the phone only. The model runs on the phone. Speech is recognised on the phone (ADR 0006).
- **Model download:** a plain HTTPS request to GitHub, started by the user. GitHub sees the IP address, as for any download. The app sends no identifier, account or user data (ADR 0005). This is not data the app collects, but the privacy policy must mention it.
- **Household sync:** phone to phone on the home Wi-Fi only, end-to-end encrypted, shared transactions only. It does not go to the developer or any server. The app refuses addresses that are not home network addresses.
- **Backup and export files:** created only when the user asks, protected by the user's passphrase, sent only where the user shares them.

## Data types, one by one

| Google data type | Collected | Shared | Note |
|---|---|---|---|
| Financial info (transactions, card details) | No | No | Stays on the phone; card number and PIN encrypted in vault.db |
| Messages (SMS) | No | No | Read on the phone; never uploaded |
| Audio (voice entry) | No | No | Recognised on the phone, nothing recorded or saved |
| Photos and videos (card scan, QR scan) | No | No | Camera frames in memory only |
| Contacts, location, health, web history, files | No | No | Not accessed |
| Device or other IDs | No | No | None read or sent |
| App activity, diagnostics, crash logs | No | No | Diagnostics screen is local; the shared report is numbers only and is sent only if the user shares it |

## Security practices section

- Data is encrypted in transit: yes (HTTPS download, E2E household sync).
- Users can request deletion: yes (Erase everything).
- Independent security review: none yet. Leave unticked.
- Follows Families policy: no (not a children's app).

## Permissions to be ready to explain

| Permission | Why |
|---|---|
| RECEIVE_SMS | Core feature, see play-sms-declaration.md |
| RECORD_AUDIO | Add a transaction by voice, on the phone only |
| POST_NOTIFICATIONS | Budget, bill due and "What was this?" alerts, no amounts or merchants in the text |
| USE_BIOMETRIC | Unlock the app and vault |
| RECEIVE_BOOT_COMPLETED | Re-plan bill reminders after a restart |
| INTERNET, ACCESS_WIFI_STATE, CHANGE_WIFI_MULTICAST_STATE | Model download, and household sync on the home Wi-Fi |

## Open before submitting
- [ ] Airplane-mode proof (V7) and network capture pass
- [ ] Privacy policy hosted, with the model download sentence
- [ ] Re-read this table against the final release manifest
