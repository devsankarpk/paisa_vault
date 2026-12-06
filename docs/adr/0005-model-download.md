# ADR 0005: The on-device model is downloaded after install

Status: **Accepted** (5 Dec 2026, by the owner). Built and tested with a local stand-in server. The file is hosted (release `model-qwen3-1.7b-q4-v1`, uploaded 5 Dec 2026; GitHub reports the same size and SHA-256 as the pinned values) and the address is set. A real download on a phone is still to do. Supersedes the "model ships inside the app" parts of decision 7 (CLAUDE.md section 2), ADR 0001 (Size and delivery) and `docs/PLATFORM_AND_COMPLIANCE.md` T6.

## Context

Decision 7 said the Qwen3 1.7B model (1.36 GB) ships inside the app: a Play Asset Delivery install-time pack on Android, bundled on iPhone, with no download step. In practice nothing bundles it yet. The Phase 0 bundling check (`docs/spikes/bundling.md`) found that install-time packs give no file path, so the runtime needs a first-run copy that needs twice the space, and the iOS app would be about 1.4 GB. A 1.4 GB install is heavy for users and for both stores, and the app works without the model (rules read amount, bank, card last 4, direction, date and reference; only merchant, category and sometimes channel need the model).

## Decision

1. **Install the small app first. Offer the model on first open.** After the other first-run screens (SMS explanation, Shortcuts guide) the app shows four short pages: why a small AI model, it stays on the phone, what to expect (about 1.4 GB, one time, Wi-Fi recommended, 1.5 GB free), and what happens if the user waits. Then **Download now** or **Not now**. A video slot exists on page one and shows nothing until a video is supplied.
2. **The app works without the model.** Messages are still read; merchant and category are less accurate. Transactions saved without the model carry the reason `no_model`, and the existing re-check fills them in once the file exists (the next `drain()` after the download).
3. **The user can download it any time:** a banner on the list after "Not now", and Settings, On-device model (download, progress, delete).
4. **Host: a GitHub release of our own public repository** (changed from Hugging Face the same day, at the owner's request: free, one account, files up to 2 GB, no sign-in needed to download). The app has a fixed address, the exact size and the SHA-256 of the tested file. Without all three the download is not offered (`ModelManifest.canDownload`). Pinned values: `qwen3-1.7b-q4.gguf`, 1,359,279,776 bytes, SHA-256 `3d0b790534fe4b79525fc3692950408dca41171676ed7e21db57af5c65ef6ab6`.
5. **iPad (manual entry only) never sees any of this:** no SMS, no model use, no banner.

## How the download is made safe

- **One file does the networking:** `mobile/lib/features/model/model_downloader.dart`. It is the only file allowed to reach a public host. Household sync keeps its private-address-only rule (ADR 0004). `test/household/network_test.dart` pins the list of files with network code.
- **HTTPS only, host allow-list** (`github.com` and GitHub's file host `*.githubusercontent.com`, where a release link redirects). Redirects are followed by hand and every hop is checked, so a redirect cannot lead elsewhere. Look-alike hosts (`huggingface.co.evil.com`) are refused.
- **Integrity:** size and SHA-256 are checked after the download. A wrong file is deleted and never installed. The file is written to `.part` and renamed only when it passes, so the model loader never sees a half file. The loader's own check (starts with `GGUF`, at least 1 MB) stays.
- **Resume:** the download continues from the part file with a `Range` request. A server that ignores `Range` gives a correct file anyway.
- **Space check** before starting (about 1.5 GB), through a small platform channel (Android `StatFs`, iOS available capacity).
- **Started only by the user.** Foreground only: if the app is closed, the next attempt resumes. There is no background transfer and no automatic retry.

## What the request reveals

The download is an ordinary HTTPS request to GitHub. They can see the phone's IP address and that it fetched this file, as with any download. The app sends a generic User-Agent (`PaisaVault`), no cookies, no identifiers, no account, and nothing from the user's messages or data. This is the only internet use besides the optional home Wi-Fi sync (which never leaves the home network).

## Consequences

- **Privacy copy changes.** "No internet" is no longer true without qualification. Settings now says the only internet use is the one-time model download, and only if the user chooses it. The Play Data safety form and the Apple privacy label need no data collected; the privacy policy must mention the download (Phase 5).
- **Permissions:** Android already holds INTERNET for household sync, so the manifest allow-list in CI does not change. iOS needs no App Transport Security exception for HTTPS.
- **Store size:** the app no longer carries 1.4 GB. The Play asset pack and the first-run copy are not needed. Decision 7's risk (500 MB growth, 2x install space) goes away.
- **Dependency on a host.** The repository must stay public and the release must stay. If the file moves or the repository is made private or removed, new installs cannot get the model, but the app still works. Keep a second copy and update the address in the manifest. A release file is also tied to its tag: never replace the file, publish a new tag and a new manifest entry.
- **Licence.** Qwen3 is Apache 2.0, so it may be redistributed. The release notes must name the source model (Qwen3 1.7B, Alibaba Cloud), say the file is a GGUF int4 quantisation, and link the licence.
- **Model updates** become a new manifest entry (address, size, SHA-256) shipped with an app version, and the existing "re-check recent transactions" flow.
- **Still open:** a real download on the iPhone and the vivo, a network capture on the vivo, and a short explainer video.
