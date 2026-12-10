import 'package:supabase_flutter/supabase_flutter.dart';

/// Reads the server-calculated subscription access mode for the signed-in user.
/// A null result means the server could not be reached; callers must preserve
/// the last known access mode rather than accidentally unlocking a restricted
/// account during a temporary network or deployment issue.
class JumaaSubscriptionAccessService {
  const JumaaSubscriptionAccessService();

  Future<bool?> isRestricted({SupabaseClient? client}) async {
    final supabase = client ?? Supabase.instance.client;
    try {
      final result = await supabase.rpc('get_jumaa_access_mode');
      return result?.toString().toLowerCase().trim() == 'restricted';
    } catch (error) {
      return null;
    }
  }
}
