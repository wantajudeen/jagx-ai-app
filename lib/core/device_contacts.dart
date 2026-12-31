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
    return contacts.where((contact) {
      final name = contact.displayName.toLowerCase();
      final numbers = contact.phones.map((phone) => phone.number.toLowerCase());
      return name.contains(needle) || numbers.any((number) => number.contains(needle));
    }).take(20).map((contact) {
      return <String, String>{
        'name': contact.displayName,
        'phones': contact.phones.map((phone) => phone.number).join(', '),
        'email': contact.emails.map((email) => email.address).join(', '),
      };
    }).toList();
  }
}
