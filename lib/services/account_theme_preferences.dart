import 'package:shared_preferences/shared_preferences.dart';

/// Stores appearance preferences separately for each authenticated account.
class AccountThemePreferences {
  const AccountThemePreferences();

  String _keyFor(String userId) => 'jumaa_dark_mode_$userId';

  Future<bool> load(String userId) async {
    if (userId.trim().isEmpty) return false;
    final preferences = await SharedPreferences.getInstance();
    return preferences.getBool(_keyFor(userId)) ?? false;
  }

  Future<void> save(String userId, bool enabled) async {
    if (userId.trim().isEmpty) {
      throw ArgumentError.value(userId, 'userId', 'A user ID is required.');
    }

    final preferences = await SharedPreferences.getInstance();
    final saved = await preferences.setBool(_keyFor(userId), enabled);
    if (!saved) {
      throw StateError('The account appearance preference could not be saved.');
    }
  }
}
