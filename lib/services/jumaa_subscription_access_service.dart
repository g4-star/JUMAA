import 'package:supabase_flutter/supabase_flutter.dart';

/// Reads the server-calculated subscription access mode for the signed-in user.
/// A transient network error fails open so a temporary outage does not lock
/// legitimate users out; the database RPC remains the source of truth.
class JumaaSubscriptionAccessService {
  const JumaaSubscriptionAccessService();

  Future<bool> isRestricted({SupabaseClient? client}) async {
    final supabase = client ?? Supabase.instance.client;
    try {
      final result = await supabase.rpc('get_jumaa_access_mode');
      return result?.toString().toLowerCase().trim() == 'restricted';
    } catch (error) {
      // Keep navigation usable during a temporary connection failure.
      // The next navigation/login check retries the server-side decision.
      return false;
    }
  }
}
