# Google Play: SMS permission declaration and demo video (draft)

Status: draft, 15 Dec 2026.

## Permission requested

**RECEIVE_SMS only.** The app does not read the inbox and does not import old messages. (The older checklist text also named READ_SMS; the manifest does not ask for it.)

## Declaration form answers

**Core functionality:** Financial and money management. Paisa Vault is a personal expense manager that records money spent and received from the user's own bank and UPI transaction SMS.

**Why this permission is required:** Banks send every transaction as an SMS. The app receives each new message at arrival to find the amount, bank, card or account, merchant and category. Without it the user would type every transaction by hand, which is the manual-entry mode the app also offers.

**Exception claimed:** An app whose core function is financial or money management and needs SMS to provide it.

**How messages are handled**
- Processed only on the phone by an on-device model. Nothing is uploaded, shared or sold.
- OTP and promotional messages are dropped and never stored.
- Only messages received after install are handled.
- The raw text is stored encrypted and deleted 60 days after it arrives; the transaction stays.
- Transaction alerts hide sender, amount and text.

**Disclosure:** The app shows a full screen before the permission prompt. It says what is read, that it stays on the phone, and gives a "Not now" choice that leaves manual entry working.

**Not used for:** advertising, profiling, credit scoring, or anything except expense tracking.

**Fallback if refused:** a manual-entry build, or the APK installed directly for household use (risk table, CLAUDE.md section 9).

## Demo video script (1 to 2 minutes, screen recording on the vivo)

Use an invented bank message sent to the phone, never a real one. Narration or captions in plain English.

| Time | Show | Say or caption |
|---|---|---|
| 0:00 | Fresh install, first open | "Paisa Vault is a private expense manager." |
| 0:10 | The SMS disclosure screen | "Before asking, the app explains: bank messages are read on this phone only and never uploaded." |
| 0:25 | Tap Continue, the system SMS permission prompt, Allow | "The user decides." |
| 0:35 | Home screen, then send an invented bank SMS to the phone (Rs 480 spent at an invented shop) | "A new bank message arrives." |
| 0:50 | Open the app, the transaction appears with amount, merchant, category | "The on-device model reads it. This works in airplane mode." |
| 1:05 | Turn on airplane mode, send a second invented SMS, show it processed | "No internet is needed." |
| 1:20 | Settings, Erase everything screen (do not confirm) | "The user can erase all data." |
| 1:30 | An OTP-style invented message arrives and does not appear | "OTP and promotional messages are ignored." |

Checklist before recording: no real number, name or bank text on screen; notifications hide details (already so); screen recording permission shows no personal notification.

## Open before submitting
- [ ] Developer account verified
- [ ] Demo video recorded and uploaded (unlisted link)
- [ ] Privacy policy URL live
