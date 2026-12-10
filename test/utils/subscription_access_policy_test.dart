import 'package:flutter_test/flutter_test.dart';
import 'package:apartment_app/utils/subscription_access_policy.dart';

void main() {
  group('SubscriptionAccessPolicy', () {
    test('owner retains messages, subscriptions and settings', () {
      expect(
        SubscriptionAccessPolicy.visiblePageIndices('owner', restricted: true),
        [4, 6, 7],
      );
    });

    test('landlord retains messages and settings', () {
      expect(
        SubscriptionAccessPolicy.visiblePageIndices('landlord', restricted: true),
        [4, 7],
      );
    });

    test('tenant retains messages and settings', () {
      expect(
        SubscriptionAccessPolicy.visiblePageIndices('tenant', restricted: true),
        [1, 5],
      );
    });

    test('unrestricted users keep the normal dashboard navigation', () {
      expect(
        SubscriptionAccessPolicy.visiblePageIndices('owner', restricted: false),
        isEmpty,
      );
    });
  });
}
