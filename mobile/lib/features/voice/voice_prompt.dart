/// Bump when the voice prompt or the expected reply changes.
const voicePromptVersion = 'v1';

const _template = r'''Read what the person said about a payment. Name the merchant and the category.
Reply with one JSON object only: {"merchant": ..., "category": ...}
- merchant is the shop, app or person paid (or the payer for money received), copied exactly as spoken. Use null when none is named.
- category must be one of: __CATS__.

Said: spent two hundred on tea at the corner stall
{"merchant": "corner stall", "category": "Food"}
Said: paid Ramesh five thousand for rent
{"merchant": "Ramesh", "category": "Bills"}
Said: bought petrol 500
{"merchant": null, "category": "Travel"}
Said: __SAID__
''';

String buildVoicePrompt(String said, List<String> categories) => _template
    .replaceAll('__CATS__', categories.join(', '))
    .replaceAll('__SAID__', said);
