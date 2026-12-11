import 'package:flutter_test/flutter_test.dart';
import 'package:jumaa/services/account_theme_preferences.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('AccountThemePreferences', () {
    setUp(() {
      SharedPreferences.setMockInitialValues({});
    });

    test('stores dark mode independently for each account', () async {
      const preferences = AccountThemePreferences();

      await preferences.save('owner-account-a', true);

      expect(await preferences.load('owner-account-a'), isTrue);
      expect(await preferences.load('owner-account-b'), isFalse);

      await preferences.save('owner-account-b', true);
      await preferences.save('owner-account-a', false);

      expect(await preferences.load('owner-account-a'), isFalse);
      expect(await preferences.load('owner-account-b'), isTrue);
    });

    test('defaults a new account to light mode', () async {
      const preferences = AccountThemePreferences();

      expect(await preferences.load('new-owner-account'), isFalse);
    });
  });
}
