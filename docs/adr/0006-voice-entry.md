# ADR 0006: Add a transaction by voice, recognised on the phone only

Status: **Accepted** (9 Dec 2026, by the owner). Not built yet; tasks V1 to V7 in `docs/PROGRESS.md`.

## Context

Adding a transaction by hand takes several taps. The owner wants to say it ("spent 450 on groceries at Reliance yesterday"). The privacy promise is that nothing about the user's money leaves the phone. The default speech recogniser on Android and iPhone can send audio to Google or Apple unless it is forced offline.

## Decision

1. **Speech to text uses the phone's built-in recogniser, forced to on-device mode.** Android: offline recognition only (needs the offline English pack). iPhone: on-device recognition only. If the phone cannot recognise offline, voice entry says so and points to manual entry. **There is no cloud fallback.** The plugin sits behind an app interface (`SpeechService`) so it can be replaced (for example by a bundled Whisper model later).
2. **The result pre-fills the Add form; the user taps Save.** Nothing is saved automatically, so a mis-heard amount is caught. Voice-filled fields are marked.
3. **English only** in version 1 (Indian English). Hindi is later.
4. **Understanding is rules first.** A pure-Dart parser reads amount (digits and number words, lakh, thousand), debit or credit, date, category, merchant and bank. If the downloaded model is installed it may refine merchant and category through one short prompt; any failure keeps the rules result. On iPad (manual entry only) there is no model, so rules only.
5. **Nothing is kept.** No audio file is written. The transcript lives in memory while the form is open and is never stored or logged; diagnostics may hold only counts and flags.

## Permissions

- Android: `RECORD_AUDIO` (added to the CI allow-list).
- iPhone and iPad: `NSMicrophoneUsageDescription` and `NSSpeechRecognitionUsageDescription`.
- Both: the app explains why before the system prompt. Voice is optional; refusing it changes nothing else.

## Consequences

- Play Data safety and the Apple privacy label stay "no data collected" **only if** on-device mode is really enforced. Check with airplane mode on a real phone (task V7) and in the SDK audit of the speech plugin.
- Accuracy is lower than cloud recognition, especially for Indian merchant names. The confirm form is the safety net.
- Out of version 1: Hindi, auto-save, spoken questions ("how much did I spend on food"), a downloaded Whisper model.
