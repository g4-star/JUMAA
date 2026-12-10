import 'package:flutter_test/flutter_test.dart';
import 'package:jumaa/utils/jumaa_subscription_pricing.dart';

void main() {
  group('calculateJumaaOwnerSubscriptionFee', () {
    test('uses KSh 200 for every started KSh 20,000 band', () {
      expect(calculateJumaaOwnerSubscriptionFee(1), 200);
      expect(calculateJumaaOwnerSubscriptionFee(20000), 200);
      expect(calculateJumaaOwnerSubscriptionFee(20001), 400);
      expect(calculateJumaaOwnerSubscriptionFee(40000), 400);
      expect(calculateJumaaOwnerSubscriptionFee(40001), 600);
    });

    test('calculates combined property rental values', () {
      // Greenview: 10 x 10,000; Betterly: 5 x 20,000.
      expect(calculateJumaaOwnerSubscriptionFee(100000 + 100000), 2000);
      expect(calculateJumaaOwnerSubscriptionFee(300000), 3000);
    });

    test('returns zero for an empty or invalid portfolio value', () {
      expect(calculateJumaaOwnerSubscriptionFee(0), 0);
      expect(calculateJumaaOwnerSubscriptionFee(-1), 0);
      expect(calculateJumaaOwnerSubscriptionFee(double.nan), 0);
      expect(calculateJumaaOwnerSubscriptionFee(double.infinity), 0);
    });
  });
}
