/// Returns true for current tenants and legacy rows without a status.
///
/// Deleted/closed tenant accounts are retained for financial and audit history,
/// but must not be presented as active occupants.
bool isVisibleTenantAccountStatus(dynamic status) {
  final normalized = status?.toString().trim().toLowerCase();
  return normalized == null || normalized.isEmpty || normalized == 'active';
}
