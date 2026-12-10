import 'package:flutter_test/flutter_test.dart';
import 'package:apartment_app/services/owner_subscription_pricing.dart';

void main() {
  group('OwnerSubscriptionPricing.monthlyFeeFor', () {
    test('zero rent has no subscription charge', () {
      expect(OwnerSubscriptionPricing.monthlyFeeFor(0), 0);
    });

    test('first band includes KSh 1 through KSh 20,000', () {
      expect(OwnerSubscriptionPricing.monthlyFeeFor(1), 200);
      expect(OwnerSubscriptionPricing.monthlyFeeFor(20000), 200);
    });

    test('each additional KSh 20,000 starts the next band', () {
      expect(OwnerSubscriptionPricing.monthlyFeeFor(20000.01), 400);
      expect(OwnerSubscriptionPricing.monthlyFeeFor(40000), 400);
      expect(OwnerSubscriptionPricing.monthlyFeeFor(40000.01), 600);
    });

    test('combined owner examples produce the agreed fees', () {
      expect(OwnerSubscriptionPricing.monthlyFeeFor(50000), 600);
      expect(OwnerSubscriptionPricing.monthlyFeeFor(100000), 1000);
      expect(OwnerSubscriptionPricing.monthlyFeeFor(200000), 2000);
      expect(OwnerSubscriptionPricing.monthlyFeeFor(300000), 3000);
    });

    test('negative and non-finite values are treated as zero', () {
      expect(OwnerSubscriptionPricing.monthlyFeeFor(-500), 0);
      expect(OwnerSubscriptionPricing.monthlyFeeFor(double.nan), 0);
      expect(OwnerSubscriptionPricing.monthlyFeeFor(double.infinity), 0);
    });
  });
}
