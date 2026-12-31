import 'package:flutter_contacts/flutter_contacts.dart';

/// Searches contacts locally on the device. Contact data is not uploaded.
/// Android permission is declared by the APK workflow.
class DeviceContacts {
  static Future<bool> requestAccess() async {
    try {
      return await FlutterContacts.requestPermission();
    } catch (_) {
      return false;
    }
  }

  static Future<List<Map<String, String>>> search(String query) async {
    final allowed = await requestAccess();
    if (!allowed) return const [];
    final contacts = await FlutterContacts.getContacts(
      withProperties: true,
      withPhoto: false,
    );
    final needle = query.trim().toLowerCase();
    if (needle.isEmpty) return const [];
    final matches = contacts.where((contact) {
      final name = contact.displayName.toLowerCase();
      final numbers = contact.phones.map((phone) => phone.number.toLowerCase());
      return name.contains(needle) || numbers.any((number) => number.contains(needle));
    }).toList();

    // Put exact and prefix name matches first, while keeping lookup on-device.
    matches.sort((a, b) {
      final aName = a.displayName.toLowerCase();
      final bName = b.displayName.toLowerCase();
      int rank(String name) => name == needle ? 0 : (name.startsWith(needle) ? 1 : 2);
      return rank(aName).compareTo(rank(bName));
    });

    return matches.take(20).map((contact) {
      return <String, String>{
        'name': contact.displayName,
        'phones': contact.phones.map((phone) => phone.number).join(', '),
        'email': contact.emails.map((email) => email.address).join(', '),
      };
    }).toList();
  }
}
