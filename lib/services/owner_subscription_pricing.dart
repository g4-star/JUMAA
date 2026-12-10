class OwnerSubscriptionPricing {
  const OwnerSubscriptionPricing._();

  /// KSh 200 for every KSh 20,000 band of combined monthly rental value.
  static int monthlyFeeFor(num totalMonthlyRent) {
    final rent = totalMonthlyRent.toDouble();
    if (!rent.isFinite || rent <= 0) return 0;
    return rent.ceil() == 0 ? 0 : ((rent / 20000).ceil()) * 200;
  }
}
