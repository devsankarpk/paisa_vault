# Network capture on the iPhone (proof that nothing leaves the phone)

Purpose: item 6 of the real-phone checklist in [NETWORK_TEST.md](NETWORK_TEST.md) and the last open item before the "no data collected" store forms can be ticked ([privacy/store-forms-checklist.md](privacy/store-forms-checklist.md)).

What it shows: every address the iPhone talked to while the app was in use, compared with the same time doing nothing. It records addresses and names only. The app's own data is encrypted and is never read.

## What you need
- The iPhone on a cable to the Mac, unlocked, Trust accepted.
- Wi-Fi on. Close every other app on the iPhone.
- Terminal on the Mac. The two `sudo` steps ask for your Mac password in the Terminal itself. Never type it in chat.

## Steps (about 15 minutes)

1. Start the capture link (the iPhone's UDID is `00008120-001265C10C69A01E`):

   ```
   sudo rvictl -s 00008120-001265C10C69A01E
   ```

   It should say "Starting device ... SUCCEEDED".

2. **Baseline, 3 minutes, app not opened.** Leave the iPhone locked, screen off:

   ```
   sudo tcpdump -i rvi0 -n -w ~/Desktop/pv-baseline.pcap
   ```

   Press Control-C after 3 minutes.

3. **App use, 5 minutes.** Start a second capture:

   ```
   sudo tcpdump -i rvi0 -n -w ~/Desktop/pv-app.pcap
   ```

   Then on the iPhone, using only Paisa Vault: unlock, add a transaction by hand, add one by voice, scan a card, hide and unhide a transaction, open Reports, open Household and press Sync with the vivo. **Do not tap Download model** (that one is the allowed HTTPS call to our model host). Press Control-C when done.

4. Stop the link:

   ```
   sudo rvictl -x 00008120-001265C10C69A01E
   ```

5. Tell me "capture done". I will list the destinations in both files (addresses and DNS names only, counts and names, no content) and compare them. Expected: during app use, the only new traffic is to the vivo's home address (10.x, 172.16 to 31 or 192.168.x.x). Anything else (a public address or a name that appears only in the app capture) is a finding.

## Notes
- iOS itself talks to Apple (push, time, updates). That appears in the baseline too, so it is ignored. Only what is new in the app capture counts.
- Do not share the `.pcap` files. They stay on your Mac. Delete them when we are done.
- On the vivo the same proof is harder (no cable capture without root); the Android check is the static one already done: no network SDK in the APK and only the three network permissions.
