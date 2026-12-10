import 'package:flutter_test/flutter_test.dart';
import 'package:jumaa/utils/tenant_account_status.dart';

void main() {
  group('isVisibleTenantAccountStatus', () {
    test('keeps active and legacy tenant rows visible', () {
      expect(isVisibleTenantAccountStatus('active'), isTrue);
      expect(isVisibleTenantAccountStatus(' ACTIVE '), isTrue);
      expect(isVisibleTenantAccountStatus(null), isTrue);
      expect(isVisibleTenantAccountStatus(''), isTrue);
    });

    test('hides inactive tenant rows from the active tenant list', () {
      expect(isVisibleTenantAccountStatus('inactive'), isFalse);
      expect(isVisibleTenantAccountStatus('INACTIVE'), isFalse);
      expect(isVisibleTenantAccountStatus('closed'), isFalse);
    });
  });
}
