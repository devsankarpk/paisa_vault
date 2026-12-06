# Household network test (Phase 4)

Date: 30 Nov 2026. Automated part: `mobile/test/household/network_test.dart` (10 tests) plus the earlier checks in `household_node_test.dart` and `pairing_service_test.dart`. Real-phone part: not done yet (see the checklist).

## Rule
Household sync talks only to the paired phone, only at a home network address (10.x, 172.16 to 31, 192.168, 169.254), never to a public address, and never resolves a name.

One exception, added 5 Dec 2026 (ADR 0005): the one-time model download, started by the user, may reach our model host over HTTPS. It lives in `model_downloader.dart` only and is tested in `test/model/model_downloader_test.dart` (HTTPS only, host allow-list, redirects checked).

## Automated results
| Check | Result |
|---|---|
| Network code (HttpClient, HttpServer, sockets, http, dio, WebSocket, DNS lookup) exists only in household_node.dart, pairing_service.dart and model_downloader.dart (the one-time model download) | pass |
| Android manifest network permissions are exactly INTERNET, ACCESS_WIFI_STATE, CHANGE_WIFI_MULTICAST_STATE | pass |
| Public, carrier-grade NAT (100.64), IPv6, IPv4-mapped IPv6, names, empty text and loopback (outside tests) are refused | pass |
| Connecting to a public address or name is refused before any connection | pass (household_node_test) |
| A server refuses callers that are not on a home network | pass (household_node_test) |
| Isolated Wi-Fi, phone not announced: "not found", no crash | pass |
| Isolated Wi-Fi, typed address nobody answers: fails within the timeout | pass |
| Other phone off, stale announcement: clear error; when it is back the sync completes with no loss and no doubles | pass |
| Other phone accepts but never answers: gives up in time ("lost contact") | pass |
| Cut off before the partner confirms its batch: batch kept once, offered again, finishes next time, busy guard released | pass |
| Cut off after the partner applied our push but before the answer: kept once, sent again until confirmed | pass |
| A different phone at the announced address is refused and nothing is saved | pass |

## Found and fixed
A partner dropping off mid-sync, or going silent, raised a raw timeout or socket error from the open link instead of a clear message. It is now a `LinkException` ("lost contact with the other phone").

## Not covered by automation
- Real Wi-Fi with client isolation (guest networks, some hotel and office routers).
- Real mDNS on both platforms (iPhone local network permission prompt, Android multicast).
- Hotspot and cellular only (the app must say it cannot find the phone, and send nothing).
- Wi-Fi dropping in the middle of a large first sync.

## Real-phone checklist
1. Both phones on the home Wi-Fi: pair, sync, Test button. Expect success.
2. Turn the partner's Wi-Fi off, press Sync. Expect a plain message, nothing changed.
3. Put one phone on mobile data only. Expect "not found", no data sent anywhere.
4. Turn on the router's client isolation (or use a guest network). Expect "not found"; typing the address also fails; the file fallback still works.
5. Start a sync with a few hundred shared transactions and switch one phone's Wi-Fi off half way. Sync again. Expect no duplicates and nothing missing.
6. With a packet capture or router log, confirm the phone makes no connection to any public address while the app runs.
