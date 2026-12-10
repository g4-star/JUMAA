class SubscriptionAccessPolicy {
  const SubscriptionAccessPolicy._();

  /// Page indices from the existing dashboards, retained to avoid changing
  /// the IndexedStack page order while restricting the navigation bar.
  static List<int> visiblePageIndices(String role, {required bool restricted}) {
    if (!restricted) return const [];
    switch (role.toLowerCase().trim()) {
      case 'owner':
        return const [4, 6, 7]; // Messages, Subscriptions, Settings.
      case 'landlord':
        return const [4, 7]; // Messages, Settings.
      case 'tenant':
        return const [1, 5]; // Messages, Settings.
      default:
        return const [];
    }
  }
}
