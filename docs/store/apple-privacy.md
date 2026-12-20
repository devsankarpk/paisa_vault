# Apple: App Privacy label, usage strings and review notes (draft)

Status: draft, 15 Dec 2026. Applies to iPhone; the iPad build is manual entry only.

## App Privacy label

**Data collection: "Data Not Collected"**, provided the airplane-mode proof (V7) and network capture pass.

Basis: nothing leaves the phone to the developer or any third party. The model download and household sync are covered below. No tracking, no third-party SDK, no analytics.

| Apple category | Collected |
|---|---|
| Financial info, contacts, location, user content, identifiers, usage data, diagnostics | No |

**Tracking:** No. No ATT prompt is needed.

## Usage strings already in Info.plist (check wording at release)

| Key | Text |
|---|---|
| NSCameraUsageDescription | The camera reads the front of your card, or the pairing code of your partner's phone. Photos are deleted right after and nothing leaves the phone. |
| NSMicrophoneUsageDescription | The microphone hears you say a transaction... Nothing is recorded or saved, and nothing leaves the phone. |
| NSSpeechRecognitionUsageDescription | Speech is turned into text on this phone only, never sent to a server. |
| NSLocalNetworkUsageDescription | ...talks to the phone you pair with, on your home Wi-Fi... It never uses the internet. |
| NSFaceIDUsageDescription | Paisa Vault uses Face ID to unlock the app. Your face data never leaves the phone. |

Note: the local network string says household sync "never uses the internet". That is true for sync. The model download does use the internet, once, if the user chooses (ADR 0005); keep the two statements apart in the policy.

## Review notes (paste into App Store Connect)

> Paisa Vault is a private, offline expense manager. All data and the AI model stay on the phone. There is no account and no server.
>
> **Bank SMS on iPhone.** iOS does not let apps read SMS. The user creates an optional Shortcuts automation (Automation, Message, "Message contains" a keyword such as "debited", Run Immediately) that runs our App Intent "Log Bank Message" with the message as input. The app has a step-by-step guide. No message leaves the phone. Without the automation the app still works with manual entry, voice entry and "Add a bank SMS" paste.
>
> **Model download.** On first open the app offers a one-time download of a 1.4 GB language model from GitHub over HTTPS. It is optional; the app works without it.
>
> **Local network.** Household sharing connects two paired phones on the same Wi-Fi, end-to-end encrypted. QR pairing needs the camera.
>
> **Test steps (no bank needed):** create a PIN, open Transactions, tap + and choose "Add a bank SMS", paste: "Rs.480.00 spent on HDFC Bank Card x1234 at TEST SHOP on 12-10-26." The transaction appears with merchant and category.
>
> **Demo account:** none, the app has no accounts.

## Other items
- [ ] Developer account open
- [ ] Privacy policy URL live
- [ ] Bundle id confirmed
- [ ] App size and the model download warning shown in the listing text
- [ ] Screenshots: use invented data only
