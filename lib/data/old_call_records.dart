import 'package:flutter/foundation.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

// Versions before kept a record of the calls each phone saw in its keystore, one for each account, which nothing reads
// since the Calls tab lists the calls the API keeps. What's left of them goes here: the account's as it shows
// ([forgetOldCallRecord]), and every account's at a sign-out, with the recent chats ([isOldCallRecord]).
const _prefix = 'duvet_call_history_';

/// Whether the keystore's [key] keeps such a record, whichever account's.
bool isOldCallRecord(String key) => key.startsWith(_prefix);

/// Deletes [userId]'s, when there is one; one that can't be deleted waits for the app's next start. By its own name,
/// never found by reading the whole keystore: on Android, a readAll that meets one value it can't decrypt deletes them
/// all, the session and the encryption database's key among them (flutter_secure_storage's resetOnError).
Future<void> forgetOldCallRecord(String userId) async {
  try {
    await const FlutterSecureStorage().delete(key: '$_prefix$userId');
  } catch (e) {
    debugPrint('calls: the record kept before: $e');
  }
}
