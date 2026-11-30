import 'dart:io';

import 'pairing_service.dart';

/// This phone's address on the home Wi-Fi, or null when it is not on one. Mobile data
/// interfaces are skipped and only home-network (private) addresses are returned, so nothing
/// here can point at the internet.
Future<String?> findHomeAddress() async {
  try {
    final interfaces = await NetworkInterface.list(
      type: InternetAddressType.IPv4,
    );
    bool cellular(String n) =>
        RegExp(r'^(pdp_ip|rmnet|ccmni|ppp|tun|utun|ipsec)').hasMatch(n);
    // Wi-Fi first: en0 on iPhone, wlan0 on Android.
    interfaces.sort((a, b) {
      int rank(NetworkInterface i) =>
          i.name == 'en0' || i.name == 'wlan0' ? 0 : 1;
      return rank(a).compareTo(rank(b));
    });
    for (final i in interfaces) {
      if (cellular(i.name)) continue;
      for (final a in i.addresses) {
        if (isPrivateAddress(a.address)) return a.address;
      }
    }
  } catch (_) {}
  return null;
}
