/// JUMAA owner-level subscription pricing.
///
/// Every started KSh 20,000 band costs KSh 200. All rentable units count,
/// whether occupied or vacant. A zero-value portfolio has no subscription fee.
int calculateJumaaOwnerSubscriptionFee(num monthlyRentalValue) {
  if (!monthlyRentalValue.isFinite || monthlyRentalValue <= 0) return 0;
  return ((monthlyRentalValue / 20000).ceil()) * 200;
}
