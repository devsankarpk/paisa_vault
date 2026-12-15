# Store submission drafts (15 Dec 2026)

Drafts for the Google Play and Apple forms. Nothing here is submitted. Each answer names the code or ADR it rests on, so the owner can check it. The checklist is [../privacy/store-forms-checklist.md](../privacy/store-forms-checklist.md).

| File | For |
|---|---|
| [play-data-safety.md](play-data-safety.md) | Google Play Data safety form |
| [play-sms-declaration.md](play-sms-declaration.md) | Google Play SMS permission declaration, plus the demo video script |
| [apple-privacy.md](apple-privacy.md) | Apple App Privacy label, usage strings and review notes |

## Things to settle before anyone submits

1. **READ_SMS is not requested.** The manifest asks only for RECEIVE_SMS. The older declaration text (checklist) names both. These drafts say RECEIVE_SMS only. Keep it that way unless the app needs to read the inbox.
2. **"No internet" is not true without a qualifier.** The app downloads the model once from GitHub if the user chooses (ADR 0005). Forms and policy must say so. The privacy policy draft still needs this sentence.
3. **"No data collected" depends on two phone checks still open:** the airplane-mode proof (V7) and the network capture ([../NETWORK_CAPTURE.md](../NETWORK_CAPTURE.md)). Do not submit before both pass.
4. **Developer accounts and bundle ids** are not confirmed. Bundle ids cannot change after publishing.
5. **Privacy policy URL** needs a hosted page and a legal read.
6. **Raw message retention** is 60 days in the code (PROGRESS, 25 Nov), not the "30 or 90" in the older text. These drafts say 60.
