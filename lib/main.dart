import 'dart:async';
import 'dart:convert';

import 'package:supabase_flutter/supabase_flutter.dart';

import 'screens/owner/contact_jumaa_owner_page.dart';
import 'screens/owner/owner_subscription_page.dart';
import 'screens/jumaa_owner/jumaa_owner_subscription_requests_page.dart';
import 'utils/subscription_access_policy.dart';
import 'widgets/unit_rent_entry_dialog.dart';

import 'package:firebase_core/firebase_core.dart';

import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:printing/printing.dart';

import 'services/jumaa_connectivity_service.dart';

import 'data/kenya_locations.dart';

import 'package:http/http.dart' as http;
import 'package:url_launcher/url_launcher.dart';
import 'package:geolocator/geolocator.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:image_picker/image_picker.dart';

import 'models/owner.dart';
import 'models/property.dart';
import 'models/apartment.dart';
import 'models/landlord.dart';
import 'models/tenant.dart';
import 'screens/admin/admin_dashboard.dart';
import 'screens/landlord/landlord_dashboard.dart';
import 'screens/tenant/tenant_rent_collection_page.dart';
import 'screens/chat/chat_screen.dart';
import 'screens/jumaa_owner/jumaa_owner_dashboard.dart';
import 'screens/jumaa_owner/owner_rent_collection_page.dart';
import 'services/booking_service.dart';
import 'services/notification_service.dart';
import 'services/account_theme_preferences.dart';
import 'utils/tenant_account_status.dart';
import 'services/jumaa_permission_service.dart';
import 'screens/jumaa_permissions_page.dart';
import 'firebase_options.dart';

// ============================================================
// Sign in with either the account email or its registered phone number.
// Phone lookup and password verification happen inside the phone-login Edge Function.
Future<void> _signInWithEmailOrPhone(String identifier, String password) async {
  final supabase = OpenNestStore.supabase;
  final value = identifier.trim();

  if (value.contains('@')) {
    await supabase.auth.signInWithPassword(
      email: value.toLowerCase(),
      password: password,
    );
    return;
  }

  final result = await supabase.functions.invoke(
    'phone-login',
    body: {'phone': value, 'password': password},
  );

  final data = result.data;
  if (data is! Map || data['refresh_token'] is! String) {
    throw const AuthException('Invalid phone number or password.');
  }

  await supabase.auth.setSession(data['refresh_token'].toString());
}

bool _isValidKenyanMobileNumber(String value) {
  final digits = value.replaceAll(RegExp(r'\D'), '');
  return RegExp(r'^(?:254[17]\d{8}|0[17]\d{8}|[17]\d{8})$').hasMatch(digits);
}

// ============================================================

class JumaaEmailService {
  static const String _functionUrl =
      'https://pdezijwjfqyulkkuhoun.supabase.co/functions/v1/send-email';

  static Future<bool> sendEmail({
    required String to,
    required String subject,
    required String html,
  }) async {
    try {
      final response = await http.post(
        Uri.parse(_functionUrl),
        headers: {'Content-Type': 'application/json'},
        body: jsonEncode({'to': to.trim(), 'subject': subject, 'html': html}),
      );

      debugPrint(
        'JUMAA EMAIL: status=${response.statusCode} body=${response.body}',
      );

      return response.statusCode >= 200 && response.statusCode < 300;
    } catch (e) {
      debugPrint('JUMAA EMAIL ERROR: $e');
      return false;
    }
  }

  static Future<bool> sendLandlordInvitation({
    required String name,
    required String email,
    required String landlordId,
    required String phone,
    required String temporaryPassword,
    required String apartmentName,
  }) {
    return sendEmail(
      to: email,
      subject: 'Welcome to JUMAA - Your Landlord Account',
      html:
          '''
<!DOCTYPE html>
<html>
<body style="font-family:Arial,sans-serif;background:#f5f7f6;padding:24px;">
  <div style="max-width:600px;margin:auto;background:#ffffff;padding:30px;border-radius:14px;">
    <h2 style="color:#0B3D2E;">Welcome to JUMAA</h2>

    <p>Hello <strong>${_escape(name)}</strong>,</p>

    <p>A landlord account has been created for you on JUMAA.</p>

    <h3 style="color:#0B3D2E;">Your account details</h3>

    <p><strong>Landlord ID:</strong> ${_escape(landlordId)}</p>
    <p><strong>Email:</strong> ${_escape(email)}</p>
    <p><strong>Phone:</strong> ${_escape(phone)}</p>
    <p><strong>Apartment:</strong> ${_escape(apartmentName)}</p>

    <div style="background:#eef5f1;padding:18px;border-radius:10px;margin:20px 0;">
      <p><strong>Temporary password</strong></p>
      <p style="font-size:22px;">
        <strong>${_escape(temporaryPassword)}</strong>
      </p>
    </div>

    <p>
      This temporary password is for first-time access only.
      You will be required to create a new password after signing in.
    </p>

    <p>Please keep your login credentials secure.</p>

    <p style="margin-top:30px;">
      Regards,<br>
      <strong>JUMAA</strong>
    </p>
  </div>
</body>
</html>
''',
    );
  }

  static Future<bool> sendPasswordResetCode({
    required String name,
    required String email,
    required String code,
  }) {
    return sendEmail(
      to: email,
      subject: 'JUMAA Password Reset Verification Code',
      html:
          '''
<!DOCTYPE html>
<html>
<body style="font-family:Arial,sans-serif;background:#f5f7f6;padding:24px;">
  <div style="max-width:600px;margin:auto;background:#ffffff;padding:30px;border-radius:14px;">
    <h2 style="color:#0B3D2E;">JUMAA Password Reset</h2>

    <p>Hello <strong>${_escape(name)}</strong>,</p>

    <p>
      We received a request to reset your JUMAA password.
      Use the verification code below:
    </p>

    <div style="background:#eef5f1;padding:22px;border-radius:10px;text-align:center;margin:25px 0;">
      <div style="font-size:32px;letter-spacing:8px;font-weight:bold;color:#0B3D2E;">
        ${_escape(code)}
      </div>
    </div>

    <p>
      Enter this code in the JUMAA app to continue resetting your password.
    </p>

    <p>
      If you did not request a password reset, you can safely ignore this email.
    </p>

    <p style="margin-top:30px;">
      Regards,<br>
      <strong>JUMAA</strong>
    </p>
  </div>
</body>
</html>
''',
    );
  }

  static String _escape(String value) {
    return value
        .replaceAll('&', '&amp;')
        .replaceAll('<', '&lt;')
        .replaceAll('>', '&gt;')
        .replaceAll('"', '&quot;')
        .replaceAll("'", '&#39;');
  }
}

Future<void> _initializeFirebaseMessaging() async {
  try {
    await NotificationService.instance.initialize();
  } catch (e) {
    debugPrint('FCM service initialization failed: $e');
  }
}

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();

  // Push notifications are optional; a Firebase configuration problem must
  // never prevent customers from opening JUMAA or accessing their accounts.
  try {
    await Firebase.initializeApp(options: DefaultFirebaseOptions.currentPlatform);
  } catch (e) {
    debugPrint('Firebase initialization failed; push notifications unavailable: $e');
  }

  await Supabase.initialize(
    url: 'https://pdezijwjfqyulkkuhoun.supabase.co',
    publishableKey: 'sb_publishable_wFuJsdho3es8WrD4vkqC_A_8MLx_0ft',
  );

  await JumaaConnectivityService.instance.initialize();

  await _initializeFirebaseMessaging();

  // Marketplace data is loaded by PublicUserPage when the
  // user opens Find an Apartment. Do not preload it here because
  // a slow network must never delay application startup.

  // Landlords are not required for the public marketplace.
  // Load them separately and never allow them to block startup.
  try {
    await OpenNestStore.loadLandlords().timeout(const Duration(seconds: 5));

    debugPrint(
      'STARTUP DEBUG: landlords loaded = '
      '${OpenNestStore.landlords.length}',
    );
  } on TimeoutException {
    debugPrint('STARTUP DEBUG: landlord loading timed out.');
  } catch (e) {
    debugPrint('STARTUP DEBUG: landlord loading failed: $e');
  }

  runApp(const ApartmentApp());
}

// After Supabase.initialize(), before runApp:

class ApartmentApp extends StatefulWidget {
  const ApartmentApp({super.key});

  @override
  State<ApartmentApp> createState() => _ApartmentAppState();
}

class _ApartmentAppState extends State<ApartmentApp> {
  ThemeMode _themeMode = ThemeMode.light;
  String? _themeUserId;
  int _themeLoadGeneration = 0;

  final AccountThemePreferences _themePreferences =
      const AccountThemePreferences();

  StreamSubscription<AuthState>? _authSubscription;
  final GlobalKey<NavigatorState> _navigatorKey = GlobalKey<NavigatorState>();
  StreamSubscription<Map<String, dynamic>>? _notificationTapSubscription;

  @override
  void initState() {
    super.initState();

    final client = Supabase.instance.client;
    _themeUserId = client.auth.currentUser?.id;

    _authSubscription = client.auth.onAuthStateChange.listen((_) {
      final nextUserId = client.auth.currentUser?.id;
      if (nextUserId == _themeUserId) return;

      // Never carry the previous account's appearance into a new session.
      _themeUserId = nextUserId;
      _themeLoadGeneration++;
      if (mounted) {
        setState(() {
          _themeMode = ThemeMode.light;
        });
      }
      _loadThemeMode(nextUserId);
    });

    _loadThemeMode(_themeUserId);

    _notificationTapSubscription =
        NotificationService.instance.notificationTapStream.listen(
      _handleNotificationTap,
    );
    final pendingTap =
        NotificationService.instance.takePendingNotificationTap();
    if (pendingTap != null) {
      unawaited(_handleNotificationTap(pendingTap));
    }
  }

  Future<void> _handleNotificationTap(Map<String, dynamic> data) async {
    final screen = data['screen']?.toString();
    if (screen != 'owner-subscription' &&
        screen != 'subscription-assistance-requests') {
      return;
    }

    final user = Supabase.instance.client.auth.currentUser;
    if (user == null) return;
    try {
      final profile = await Supabase.instance.client
          .from('profiles')
          .select('role')
          .eq('id', user.id)
          .maybeSingle();
      final role = profile?['role']?.toString().toLowerCase();
      WidgetsBinding.instance.addPostFrameCallback((_) {
        final navigator = _navigatorKey.currentState;
        if (navigator == null) return;
        if (screen == 'owner-subscription' && role == 'owner') {
          navigator.push(
            MaterialPageRoute(
              builder: (_) => const OwnerSubscriptionPage(),
            ),
          );
        } else if (screen == 'subscription-assistance-requests' &&
            role == 'jumaa_owner') {
          navigator.push(
            MaterialPageRoute(
              builder: (_) => const JumaaOwnerSubscriptionRequestsPage(),
            ),
          );
        }
      });
    } catch (error) {
      debugPrint('NOTIFICATION ROUTE: $error');
    }
  }

  Future<void> _loadThemeMode(String? userId) async {
    final generation = ++_themeLoadGeneration;
    var enabled = false;
    try {
      enabled = userId == null
          ? false
          : await _themePreferences.load(userId);
    } catch (error) {
      debugPrint('DARK MODE: Could not load account preference: $error');
    }

    if (!mounted ||
        generation != _themeLoadGeneration ||
        _themeUserId != userId ||
        Supabase.instance.client.auth.currentUser?.id != userId) {
      return;
    }

    setState(() {
      _themeMode = enabled ? ThemeMode.dark : ThemeMode.light;
    });
  }

  Future<void> _setDarkMode(bool enabled) async {
    final client = Supabase.instance.client;
    final userId = client.auth.currentUser?.id;

    if (userId == null || !mounted || client.auth.currentUser?.id != userId) {
      return;
    }

    // Apply immediately so the switch never waits for disk I/O.
    _themeUserId = userId;
    _themeLoadGeneration++;
    setState(() {
      _themeMode = enabled ? ThemeMode.dark : ThemeMode.light;
    });

    try {
      // The preference key includes this authenticated user's ID. A setting
      // changed by one owner cannot overwrite another owner's preference.
      await _themePreferences.save(userId, enabled);
    } catch (error) {
      debugPrint('DARK MODE: Could not persist account preference: $error');
    }
  }

  @override
  void dispose() {
    _authSubscription?.cancel();
    _notificationTapSubscription?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      navigatorKey: _navigatorKey,
      debugShowCheckedModeBanner: false,
      title: 'JUMAA',
      routes: {
        '/welcome': (_) => const JUMAAWelcomePage(),
        '/owner-subscription': (_) => const OwnerSubscriptionPage(),
        '/subscription-assistance-requests': (_) =>
            const JumaaOwnerSubscriptionRequestsPage(),
      },
      themeMode: _themeMode,
      theme: ThemeData(
        useMaterial3: true,
        colorScheme: ColorScheme.fromSeed(
          seedColor: const Color(0xFF4F46E5),
          brightness: Brightness.light,
        ),
        scaffoldBackgroundColor: const Color(0xFFF5F7FB),

        appBarTheme: const AppBarTheme(
          backgroundColor: Colors.white,
          foregroundColor: Color(0xFF172033),
          elevation: 0,
          surfaceTintColor: Colors.transparent,
          centerTitle: false,
        ),

        cardTheme: CardThemeData(
          color: Colors.white,
          elevation: 0,
          margin: EdgeInsets.zero,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.all(Radius.circular(16)),
            side: BorderSide(color: Color(0xFFE8EBF2), width: 1),
          ),
        ),

        inputDecorationTheme: InputDecorationTheme(
          filled: true,
          fillColor: Colors.white,
          border: OutlineInputBorder(
            borderRadius: BorderRadius.all(Radius.circular(14)),
            borderSide: BorderSide(color: Color(0xFFE2E6EF)),
          ),
          enabledBorder: OutlineInputBorder(
            borderRadius: BorderRadius.all(Radius.circular(14)),
            borderSide: BorderSide(color: Color(0xFFE2E6EF)),
          ),
          focusedBorder: OutlineInputBorder(
            borderRadius: BorderRadius.all(Radius.circular(14)),
            borderSide: BorderSide(color: Color(0xFF4F46E5), width: 2),
          ),
        ),

        floatingActionButtonTheme: const FloatingActionButtonThemeData(
          backgroundColor: Color(0xFF4F46E5),
          foregroundColor: Colors.white,
        ),

        filledButtonTheme: FilledButtonThemeData(
          style: FilledButton.styleFrom(
            backgroundColor: const Color(0xFF4F46E5),
            foregroundColor: Colors.white,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(12),
            ),
            padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 14),
          ),
        ),
      ),
      darkTheme: ThemeData(
        useMaterial3: true,
        colorScheme: ColorScheme.fromSeed(
          seedColor: const Color(0xFF818CF8),
          brightness: Brightness.dark,
        ),
        scaffoldBackgroundColor: const Color(0xFF0F1117),

        appBarTheme: const AppBarTheme(
          backgroundColor: Color(0xFF151923),
          foregroundColor: Colors.white,
          elevation: 0,
          surfaceTintColor: Colors.transparent,
        ),

        cardTheme: CardThemeData(
          color: const Color(0xFF181C25),
          elevation: 0,
          margin: EdgeInsets.zero,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.all(Radius.circular(16)),
            side: BorderSide(color: Color(0xFF292F3D), width: 1),
          ),
        ),

        inputDecorationTheme: const InputDecorationTheme(
          filled: true,
          fillColor: Color(0xFF181C25),
          border: OutlineInputBorder(
            borderRadius: BorderRadius.all(Radius.circular(14)),
          ),
        ),

        floatingActionButtonTheme: const FloatingActionButtonThemeData(
          backgroundColor: Color(0xFF6366F1),
          foregroundColor: Colors.white,
        ),
      ),
      home: const OpenNestAuthGate(),
      builder: (context, child) {
        return StreamBuilder<bool>(
          stream: JumaaConnectivityService.instance.statusStream,
          initialData: JumaaConnectivityService.instance.isOnline,
          builder: (context, snapshot) {
            final isOnline = snapshot.data ?? true;

            return Stack(
              children: [
                child ?? const SizedBox.shrink(),

                if (!isOnline)
                  Positioned(
                    top: 0,
                    left: 0,
                    right: 0,
                    child: SafeArea(
                      bottom: false,
                      child: Material(
                        color: const Color(0xFFB91C1C),
                        child: const Padding(
                          padding: EdgeInsets.symmetric(
                            horizontal: 16,
                            vertical: 9,
                          ),
                          child: Row(
                            children: [
                              Icon(
                                Icons.wifi_off_rounded,
                                color: Colors.white,
                                size: 18,
                              ),
                              SizedBox(width: 8),
                              Expanded(
                                child: Text(
                                  'You’re offline • Showing saved information',
                                  style: TextStyle(
                                    color: Colors.white,
                                    fontSize: 13,
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
              ],
            );
          },
        );
      },
    );
  }
}

// ============================================================
// AUTHENTICATION GATE
// ============================================================

class OpenNestAuthGate extends StatefulWidget {
  const OpenNestAuthGate({super.key});

  @override
  State<OpenNestAuthGate> createState() => _OpenNestAuthGateState();
}

class _OpenNestAuthGateState extends State<OpenNestAuthGate> {
  bool _loading = true;
  bool _loggedIn = false;
  bool _showPermissionPage = false;

  String? _restoredRole;

  Map<String, dynamic>? _tenantProfile;
  Landlord? _landlordProfile;

  @override
  void initState() {
    super.initState();
    _checkLogin();
  }

  Future<void> _preparePermissionPage() async {
    final prefs = await SharedPreferences.getInstance();
    final permissionsSeen = prefs.getBool('jumaa_permissions_seen') ?? false;

    if (!mounted) return;

    setState(() {
      _showPermissionPage = !permissionsSeen;
    });
  }

  Future<void> _checkLogin() async {
    try {
      // Clear plaintext landlord passwords saved by older app versions.
      final legacyPrefs = await SharedPreferences.getInstance();
      final legacyLandlordCount =
          legacyPrefs.getInt('landlord_count') ?? 0;
      for (var i = 0; i < legacyLandlordCount; i++) {
        await legacyPrefs.remove('landlord_${i}_password');
      }

      // ----------------------------------------------------------
      // CHECK FIRST-LAUNCH PERMISSIONS BEFORE AUTHENTICATION
      // ----------------------------------------------------------
      await _preparePermissionPage();

      if (!mounted) return;

      // ----------------------------------------------------------
      // CHECK THE REAL SUPABASE SESSION
      // ----------------------------------------------------------
      final session = OpenNestStore.supabase.auth.currentSession;

      if (session == null) {
        if (mounted) {
          setState(() {
            _loggedIn = false;
            _loading = false;
          });
        }
        return;
      }

      final user = OpenNestStore.supabase.auth.currentUser;

      if (user == null) {
        if (mounted) {
          setState(() {
            _loggedIn = false;
            _loading = false;
          });
        }
        return;
      }

      // ----------------------------------------------------------
      // DETERMINE ACCOUNT ROLE
      // ----------------------------------------------------------
      // The database profile is the authority for role and account status.
      // Auth user metadata is user-editable and must never grant a role.
      final profile = await OpenNestStore.supabase
          .from('profiles')
          .select('role,account_status,suspension_reason')
          .eq('id', user.id)
          .maybeSingle();

      final role = profile?['role']?.toString().toLowerCase().trim();
      if (role == null || role.isEmpty) {
        await OpenNestStore.supabase.auth.signOut();
        if (mounted) {
          setState(() {
            _loggedIn = false;
            _loading = false;
          });
        }
        return;
      }

      final accountStatus =
          profile?['account_status']?.toString().toLowerCase().trim() ?? 'active';
      final suspensionReason =
          profile?['suspension_reason']?.toString().trim() ?? '';

      // ----------------------------------------------------------
      // BLOCK SUSPENDED ACCOUNTS WITH EXISTING SESSIONS.
      //
      // JUMAA Owner is intentionally excluded.
      // ----------------------------------------------------------
      if (role != 'jumaa_owner' &&
          role != 'owner' &&
          accountStatus == 'suspended') {
        await OpenNestStore.supabase.auth.signOut();

        if (mounted) {
          final reason = suspensionReason.isNotEmpty
              ? '\nReason: $suspensionReason'
              : '';

          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              duration: const Duration(seconds: 6),
              content: Text('Your JUMAA account is suspended.$reason'),
            ),
          );

          setState(() {
            _loggedIn = false;
            _loading = false;
          });
        }

        return;
      }

      // Remember the restored role so the correct dashboard
      // can be opened automatically after the app is restarted.
      _restoredRole = role;

      // ----------------------------------------------------------
      // VALIDATE TENANT SESSION
      // ----------------------------------------------------------
      if (role == 'tenant') {
        final tenantProfile = await OpenNestStore.loadTenantProfile();

        if (tenantProfile != null && mounted) {
          _tenantProfile = Map<String, dynamic>.from(tenantProfile);

          await _preparePermissionPage();

          if (!mounted) return;

          setState(() {
            _loggedIn = true;
            _loading = false;
          });

          return;
        }
      }

      // ----------------------------------------------------------
      // VALIDATE LANDLORD SESSION
      // ----------------------------------------------------------
      if (role == 'landlord') {
        final landlord = await OpenNestStore.loadLandlordProfile();

        if (landlord != null && mounted) {
          _landlordProfile = landlord;
          await _preparePermissionPage();

          if (!mounted) return;

          setState(() {
            _loggedIn = true;
            _loading = false;
          });

          return;
        }
      }

      // ----------------------------------------------------------
      // VALIDATE JUMAA OWNER SESSION
      // ----------------------------------------------------------
      if (role == 'jumaa_owner') {
        if (mounted) {
          await _preparePermissionPage();

          if (!mounted) return;

          setState(() {
            _loggedIn = true;
            _loading = false;
          });

          return;
        }
      }

      // ----------------------------------------------------------
      // VALIDATE PROPERTY OWNER SESSION
      // ----------------------------------------------------------
      if (role == 'owner') {
        await OpenNestStore.loadOwners();

        if (mounted) {
          await _preparePermissionPage();

          if (!mounted) return;

          setState(() {
            _loggedIn = true;
            _loading = false;
          });

          return;
        }
      }

      // ----------------------------------------------------------
      // VALIDATE PUBLIC MARKETPLACE SESSION
      // ----------------------------------------------------------
      if (role == 'user' || role == 'public' || role == 'customer') {
        await _preparePermissionPage();

        if (!mounted) return;

        setState(() {
          _loggedIn = true;
          _loading = false;
        });

        return;
      }

      // ----------------------------------------------------------
      // INVALID SESSION
      // ----------------------------------------------------------
      await OpenNestStore.supabase.auth.signOut();

      final prefs = await SharedPreferences.getInstance();

      await prefs.remove('jumaa_logged_in');
      await prefs.remove('jumaa_logged_in_email');
      await prefs.remove('jumaa_logged_in_role');

      if (mounted) {
        setState(() {
          _loggedIn = false;
          _loading = false;
        });
      }
    } catch (e) {
      debugPrint('AUTH RESTORE: could not validate the saved session: $e');
      await OpenNestStore.supabase.auth.signOut();
      if (mounted) {
        setState(() {
          _loggedIn = false;
          _loading = false;
        });
      }
    }
  }

  Future<void> _finishPermissionSetup() async {
    final prefs = await SharedPreferences.getInstance();

    await prefs.setBool('jumaa_permissions_seen', true);

    if (!mounted) return;

    setState(() {
      _showPermissionPage = false;
    });
  }

  @override
  Widget build(BuildContext context) {
    if (_loading) {
      return const Scaffold(body: Center(child: CircularProgressIndicator()));
    }

    // First-launch permissions are shown before authentication.
    // This allows a brand-new user to grant or deny permissions
    // before creating or signing into a JUMAA account.
    if (_showPermissionPage) {
      return JumaaPermissionsPage(onFinished: _finishPermissionSetup);
    }

    if (_loggedIn) {
      // Restore tenants directly to the tenant dashboard.
      // Supabase keeps the authentication session alive until
      // the user explicitly signs out.
      if (_tenantProfile != null) {
        if (_tenantProfile!['must_reset_password'] == true) {
          return TenantResetPasswordPage(tenantProfile: _tenantProfile!);
        }
        return TenantDashboardPage(tenantProfile: _tenantProfile!);
      }

      // Landlord accounts created by an owner must complete their
      // first-login password change before any dashboard is accessible.
      if (_landlordProfile != null) {
        if (_landlordProfile!.mustResetPassword) {
          return LandlordResetPasswordPage(landlord: _landlordProfile!);
        }
        return LandlordDashboardPage(
          landlord: _landlordProfile!,
          isDarkMode: Theme.of(context).brightness == Brightness.dark,
          onDarkModeChanged: (enabled) {
            final state = context.findAncestorStateOfType<_ApartmentAppState>();
            state?._setDarkMode(enabled);
          },
          onLogout: () async {
            await OpenNestStore.supabase.auth.signOut();
            if (!mounted) return;
            setState(() {
              _loggedIn = false;
              _landlordProfile = null;
              _tenantProfile = null;
              _restoredRole = null;
            });
          },
        );
      }

      // Restore authenticated marketplace users to property discovery.
      if (_restoredRole == 'user' ||
          _restoredRole == 'public' ||
          _restoredRole == 'customer') {
        return const PublicUserPage();
      }

      // Restore the JUMAA platform owner directly to the
      // JUMAA Owner Dashboard after restarting the app.
      if (_restoredRole == 'jumaa_owner') {
        return const JumaaOwnerDashboard();
      }

      return DashboardPage(
        isDarkMode: Theme.of(context).brightness == Brightness.dark,
        onDarkModeChanged: (enabled) {
          final state = context.findAncestorStateOfType<_ApartmentAppState>();
          state?._setDarkMode(enabled);
        },
      );
    }

    return const JUMAAWelcomePage();
  }
}

// ============================================================
// DASHBOARD
// ============================================================

class DashboardPage extends StatefulWidget {
  const DashboardPage({
    super.key,
    required this.isDarkMode,
    required this.onDarkModeChanged,
  });

  final bool isDarkMode;
  final ValueChanged<bool> onDarkModeChanged;

  @override
  State<DashboardPage> createState() => _DashboardPageState();
}

class _DashboardPageState extends State<DashboardPage> {
  int currentIndex = 0;
  bool _loadingDashboardData = false;
  bool _checkingAccountStatus = true;
  bool _isSuspended = false;
  bool _isSubscriptionRestricted = false;
  String _suspensionReason = '';
  final GlobalKey<_TenantsPageState> _tenantsPageKey =
      GlobalKey<_TenantsPageState>();

  static const String _suspendedMessage =
      'This account is suspended and currently unavailable. '
      'Please take action before your account is deleted.';

  @override
  void initState() {
    super.initState();
    _checkAccountStatus();
    _checkSubscriptionAccess();
    _reloadDashboardData();
  }

  Future<void> _checkSubscriptionAccess() async {
    try {
      final access = await OpenNestStore.supabase.rpc(
        'get_jumaa_account_access_state',
      );
      final restricted = access is Map && access['is_restricted'] == true;
      if (!mounted) return;
      setState(() {
        _isSubscriptionRestricted = restricted;
        if (restricted && !const [4, 6, 7].contains(currentIndex)) {
          currentIndex = 6;
        }
      });
    } catch (error) {
      debugPrint('OWNER SUBSCRIPTION ACCESS CHECK ERROR: $error');
    }
  }

  Future<void> _checkAccountStatus() async {
    try {
      final user = OpenNestStore.supabase.auth.currentUser;

      if (user == null) {
        if (mounted) {
          setState(() {
            _checkingAccountStatus = false;
          });
        }
        return;
      }

      final profile = await OpenNestStore.supabase
          .from('profiles')
          .select('role,account_status,suspension_reason')
          .eq('id', user.id)
          .maybeSingle();

      if (!mounted) return;

      final role = profile?['role']?.toString().toLowerCase().trim() ?? '';

      final status =
          profile?['account_status']?.toString().toLowerCase().trim() ??
          'active';

      setState(() {
        _isSuspended = role == 'owner' && status == 'suspended';
        _suspensionReason =
            profile?['suspension_reason']?.toString().trim() ?? '';
        _checkingAccountStatus = false;
      });
    } catch (e) {
      if (!mounted) return;

      setState(() {
        _checkingAccountStatus = false;
      });
    }
  }

  Future<void> _reloadDashboardData() async {
    if (_loadingDashboardData) return;

    _loadingDashboardData = true;

    try {
      final user = OpenNestStore.supabase.auth.currentUser;

      if (user == null) {
        debugPrint('DASHBOARD DATA: no authenticated user.');
        return;
      }

      final profile = await OpenNestStore.supabase
          .from('profiles')
          .select('role')
          .eq('id', user.id)
          .maybeSingle();

      final role = profile?['role']?.toString().toLowerCase().trim() ?? '';

      debugPrint('DASHBOARD DATA: current role=$role');

      if (role == 'owner') {
        debugPrint('DASHBOARD DATA: loading owner data...');
        await OpenNestStore.loadOwnerPropertiesFromSupabase();
        await OpenNestStore.loadLandlords();
      } else {
        debugPrint('DASHBOARD DATA: skipping owner loaders for role=$role');
      }
    } catch (e) {
      debugPrint('Dashboard data reload failed: $e');
    } finally {
      _loadingDashboardData = false;

      if (mounted) {
        setState(() {});
      }
    }
  }

  List<Widget> get pages => [
    AdminDashboardPage(
      apartments: OpenNestStore.ownerApartments,
      properties: OpenNestStore.ownerProperties,
      landlords: OpenNestStore.landlords,
      onOpenApartments: () => _selectPage(1),
      onOpenLandlords: () => _selectPage(2),
      onOpenTenants: () => _selectPage(3),
      onOpenMessages: () => _selectPage(4),
      onOpenPayments: () => _selectPage(5),
      onOpenSubscriptions: () => _selectPage(6),
      onOpenSettings: () => _selectPage(7),
    ),
    const OwnerApartmentManagementPage(),
    const LandlordsPage(),
    TenantsPage(key: _tenantsPageKey),
    const ChatListScreen(),
    const OwnerPaymentsPage(),
    const OwnerSubscriptionPage(),
    SettingsPage(
      isDarkMode: widget.isDarkMode,
      onDarkModeChanged: widget.onDarkModeChanged,
      showLogout: true,
    ),
  ];

  Future<void> _selectPage(int index) async {
    if (!mounted) return;

    try {
      final access = await OpenNestStore.supabase.rpc(
        'get_jumaa_account_access_state',
      );
      final restricted = access is Map && access['is_restricted'] == true;
      if (mounted && _isSubscriptionRestricted != restricted) {
        setState(() {
          _isSubscriptionRestricted = restricted;
          if (restricted && !const [4, 6, 7].contains(currentIndex)) {
            currentIndex = 6;
          }
        });
      }
      if (restricted && !const [4, 6, 7].contains(index)) {
        index = 6;
      }
    } catch (error) {
      debugPrint('OWNER SUBSCRIPTION ACCESS REFRESH ERROR: $error');
      if (_isSubscriptionRestricted && !const [4, 6, 7].contains(index)) {
        index = 6;
      }
    }

    if (!mounted) return;
    setState(() {
      currentIndex = index;
    });

    if (index == 3) {
      final tenantsState = _tenantsPageKey.currentState;
      if (tenantsState != null) {
        unawaited(tenantsState._loadTenants());
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_checkingAccountStatus) {
      return const Scaffold(body: Center(child: CircularProgressIndicator()));
    }

    if (_isSuspended) {
      return Scaffold(
        body: Center(
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Icon(Icons.lock_outline, size: 56),
                const SizedBox(height: 16),
                const Text(
                  _suspendedMessage,
                  textAlign: TextAlign.center,
                  style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
                ),
                if (_suspensionReason.isNotEmpty) ...[
                  const SizedBox(height: 12),
                  Text(
                    'Reason: $_suspensionReason',
                    textAlign: TextAlign.center,
                  ),
                ],
                const SizedBox(height: 20),
                const Text(
                  'Your account can still be used to access subscriptions.',
                  textAlign: TextAlign.center,
                ),
              ],
            ),
          ),
        ),
      );
    }

    return PopScope<Object?>(
      canPop: false,
      onPopInvokedWithResult: (didPop, result) {
        if (didPop) return;
        if (_isSubscriptionRestricted) {
          if (currentIndex != 6) {
            _selectPage(6);
          } else {
            ScaffoldMessenger.of(context)
              ..hideCurrentSnackBar()
              ..showSnackBar(
                const SnackBar(content: Text('Your subscription page is available while your account is restricted.')),
              );
          }
        } else if (currentIndex != 0) {
          _selectPage(0);
        } else {
          ScaffoldMessenger.of(context)
            ..hideCurrentSnackBar()
            ..showSnackBar(
              const SnackBar(content: Text('You are already on your JUMAA home dashboard.')),
            );
        }
      },
      child: Scaffold(
      body: IndexedStack(index: currentIndex, children: pages),
      bottomNavigationBar: NavigationBarTheme(
        data: const NavigationBarThemeData(
          height: 64,
          labelTextStyle: WidgetStatePropertyAll(
            TextStyle(fontSize: 10, height: 1.0),
          ),
          iconTheme: WidgetStatePropertyAll(IconThemeData(size: 20)),
        ),
        child: NavigationBar(
          height: 64,
          labelBehavior: NavigationDestinationLabelBehavior.onlyShowSelected,
          selectedIndex: _isSubscriptionRestricted
              ? SubscriptionAccessPolicy.visiblePageIndices(
                  'owner',
                  restricted: true,
                ).indexOf(currentIndex)
              : currentIndex,
          onDestinationSelected: (visibleIndex) {
            final visible = _isSubscriptionRestricted
                ? SubscriptionAccessPolicy.visiblePageIndices(
                    'owner',
                    restricted: true,
                  )
                : List<int>.generate(pages.length, (index) => index);
            _selectPage(visible[visibleIndex]);
          },
          destinations: _isSubscriptionRestricted
              ? const [
                  NavigationDestination(
                    icon: Icon(Icons.chat_bubble_outline, size: 20),
                    selectedIcon: Icon(Icons.chat_bubble, size: 20),
                    label: 'Messages',
                  ),
                  NavigationDestination(
                    icon: Icon(Icons.workspace_premium_outlined, size: 20),
                    selectedIcon: Icon(Icons.workspace_premium, size: 20),
                    label: 'Subscriptions',
                  ),
                  NavigationDestination(
                    icon: Icon(Icons.settings_outlined, size: 20),
                    selectedIcon: Icon(Icons.settings, size: 20),
                    label: 'Settings',
                  ),
                ]
              : const [
            NavigationDestination(
              icon: Icon(Icons.dashboard_outlined, size: 20),
              selectedIcon: Icon(Icons.dashboard, size: 20),
              label: 'Dashboard',
            ),
            NavigationDestination(
              icon: Icon(Icons.apartment_outlined, size: 20),
              selectedIcon: Icon(Icons.apartment, size: 20),
              label: 'Apartments',
            ),
            NavigationDestination(
              icon: Icon(Icons.badge_outlined, size: 20),
              selectedIcon: Icon(Icons.badge, size: 20),
              label: 'Landlords',
            ),
            NavigationDestination(
              icon: Icon(Icons.people_outline, size: 20),
              selectedIcon: Icon(Icons.people, size: 20),
              label: 'Tenants',
            ),
            NavigationDestination(
              icon: Icon(Icons.chat_bubble_outline, size: 20),
              selectedIcon: Icon(Icons.chat_bubble, size: 20),
              label: 'Messages',
            ),
            NavigationDestination(
              icon: Icon(Icons.payments_outlined, size: 20),
              selectedIcon: Icon(Icons.payments, size: 20),
              label: 'Payments',
            ),
            NavigationDestination(
              icon: Icon(Icons.workspace_premium_outlined, size: 20),
              selectedIcon: Icon(Icons.workspace_premium, size: 20),
              label: 'Subscriptions',
            ),
            NavigationDestination(
              icon: Icon(Icons.settings_outlined, size: 20),
              selectedIcon: Icon(Icons.settings, size: 20),
              label: 'Settings',
            ),
          ],
        ),
      ),
      ),
    );
  }
}

class _SubscriptionsPlaceholderPage extends StatefulWidget {
  const _SubscriptionsPlaceholderPage();

  @override
  State<_SubscriptionsPlaceholderPage> createState() =>
      _SubscriptionsPlaceholderPageState();
}

class _SubscriptionsPlaceholderPageState
    extends State<_SubscriptionsPlaceholderPage> {
  bool _loading = true;
  bool _paying = false;

  Property? _property;
  List<Property> _properties = [];
  String? _selectedPropertyId;
  Map<String, dynamic>? _subscription;
  List<Map<String, dynamic>> _payments = [];
  String? _error;

  @override
  void initState() {
    super.initState();
    _loadSubscription();
  }

  Future<void> _loadSubscription({String? propertyId}) async {
    if (!mounted) return;

    setState(() {
      _loading = true;
      _error = null;
    });

    try {
      final user = OpenNestStore.supabase.auth.currentUser;

      if (user == null) {
        throw Exception('You are not signed in.');
      }

      var properties = OpenNestStore.ownerProperties
          .where((candidate) => candidate.ownerId == user.id)
          .toList();

      if (properties.isEmpty) {
        await OpenNestStore.loadOwnerPropertiesFromSupabase();
        properties = OpenNestStore.ownerProperties
            .where((candidate) => candidate.ownerId == user.id)
            .toList();
      }

      if (properties.isEmpty) {
        throw Exception('No property was found for your owner account.');
      }

      final requestedPropertyId = propertyId ?? _selectedPropertyId;
      Property? property;
      for (final candidate in properties) {
        if (candidate.id == requestedPropertyId) {
          property = candidate;
          break;
        }
      }
      final selectedProperty = property ?? properties.first;

      var response = await OpenNestStore.supabase
          .from('subscriptions')
          .select()
          .eq('owner_id', user.id)
          .eq('property_id', selectedProperty.id)
          .maybeSingle();

      if (response == null) {
        throw Exception('No subscription exists for ${selectedProperty.name}.');
      }

      // Apply complete months already funded by verified property credit
      // before displaying the amount due or offering another checkout.
      await OpenNestStore.supabase.rpc(
        'apply_jumaa_subscription_credit',
        params: {'p_subscription_id': response['id']},
      );
      response = await OpenNestStore.supabase
          .from('subscriptions')
          .select()
          .eq('owner_id', user.id)
          .eq('property_id', selectedProperty.id)
          .maybeSingle();

      if (response == null) {
        throw Exception('The subscription could not be reloaded.');
      }

      final paymentResponse = await OpenNestStore.supabase
          .from('subscription_payments')
          .select()
          .eq('owner_id', user.id)
          .eq('property_id', selectedProperty.id)
          .order('created_at', ascending: false)
          .limit(20);

      final payments = (paymentResponse as List)
          .map((item) => Map<String, dynamic>.from(item))
          .toList();

      if (!mounted) return;

      setState(() {
        _properties = properties;
        _selectedPropertyId = property!.id;
        _property = property;
        _subscription = Map<String, dynamic>.from(response!);
        _payments = payments;
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;

      setState(() {
        _loading = false;
        _error = e.toString().replaceFirst('Exception: ', '');
      });
    }
  }

  int get _unitCount {
    final value = _subscription?['unit_count'];

    if (value is num) {
      return value.toInt();
    }

    return int.tryParse(value?.toString() ?? '') ??
        OpenNestStore.apartments
            .where((unit) => unit.propertyId == _property?.id)
            .length;
  }

  double get _monthlyAmount {
    final value = _subscription?['monthly_amount'];

    if (value is num) {
      return value.toDouble();
    }

    return double.tryParse(value?.toString() ?? '') ?? 0;
  }

  double get _creditAmount {
    final value = _subscription?['available_credit_amount'];
    return double.tryParse(value?.toString() ?? '') ?? 0;
  }

  double get _legacyCreditAmount {
    final legacy = double.tryParse(_subscription?['legacy_credit_amount']?.toString() ?? '') ?? 0;
    final reviewed = double.tryParse(_subscription?['legacy_credit_reviewed_amount']?.toString() ?? '') ?? 0;
    return (legacy - reviewed).clamp(0, double.infinity).toDouble();
  }

  double get _scheduledAmountDue {
    return (_monthlyAmount - _creditAmount).clamp(0, double.infinity).toDouble();
  }

  bool get _isPaymentDue {
    final nextDue = DateTime.tryParse(
      (_subscription?['grace_until'] ?? _subscription?['next_payment_at'] ?? _subscription?['trial_ends_at'])?.toString() ?? '',
    );
    if (nextDue == null) return true;
    final today = DateTime.now();
    final dueDay = DateTime(nextDue.toLocal().year, nextDue.toLocal().month, nextDue.toLocal().day);
    final todayDay = DateTime(today.year, today.month, today.day);
    return !dueDay.isAfter(todayDay);
  }

  double get _amountDue => _isPaymentDue ? _scheduledAmountDue : 0;

  String get _status {
    return (_subscription?['status']?.toString() ?? 'unknown').toUpperCase();
  }

  String _formatDate(dynamic value) {
    if (value == null) return '—';

    final date = DateTime.tryParse(value.toString());

    if (date == null) return value.toString();

    const months = [
      'January',
      'February',
      'March',
      'April',
      'May',
      'June',
      'July',
      'August',
      'September',
      'October',
      'November',
      'December',
    ];

    return '${date.day} ${months[date.month - 1]} ${date.year}';
  }

  Color _statusColor() {
    switch (_status) {
      case 'ACTIVE':
        return Colors.green;
      case 'TRIAL':
        return Colors.orange;
      case 'EXPIRED':
      case 'PAST_DUE':
        return Colors.red;
      default:
        return Colors.grey;
    }
  }

  Future<void> _payWithPaystack() async {
    if (_paying) return;

    final user = OpenNestStore.supabase.auth.currentUser;

    if (user == null) {
      _showMessage('You are not signed in.', isError: true);
      return;
    }

    final property = _property;

    if (property == null) {
      _showMessage('No property is available for payment.', isError: true);
      return;
    }

    if (_monthlyAmount <= 0) {
      _showMessage(
        'The subscription has an invalid monthly amount.',
        isError: true,
      );
      return;
    }

    if (!_isPaymentDue) {
      _showMessage('Your next subscription payment is not due yet.');
      return;
    }

    if (_scheduledAmountDue <= 0) {
      _showMessage('Your available property credit covers the next billing period.');
      return;
    }

    final email = user.email?.trim();

    if (email == null || email.isEmpty) {
      _showMessage(
        'Your account does not have an email address for Paystack.',
        isError: true,
      );
      return;
    }

    setState(() {
      _paying = true;
    });

    try {
      final response = await OpenNestStore.supabase.functions.invoke(
        'initialize-subscription-payment',
        body: {
          'owner_id': user.id,
          'property_id': property.id,
          'amount': _scheduledAmountDue,
          'email': email,
        },
      );

      final data = response.data;

      if (response.status != 200 || data is! Map || data['success'] != true) {
        throw Exception(
          data is Map && data['error'] != null
              ? data['error'].toString()
              : 'Could not initialize the Paystack payment.',
        );
      }

      final authorizationUrl = data['authorization_url']?.toString();

      if (authorizationUrl == null || authorizationUrl.trim().isEmpty) {
        throw Exception('Paystack did not return a checkout URL.');
      }

      final uri = Uri.tryParse(authorizationUrl);

      if (uri == null ||
          !uri.hasScheme ||
          (uri.scheme != 'https' && uri.scheme != 'http')) {
        throw Exception('Paystack returned an invalid checkout URL.');
      }

      final launched = await launchUrl(
        uri,
        mode: LaunchMode.externalApplication,
      );

      if (!launched) {
        throw Exception('Could not open Paystack checkout.');
      }

      if (!mounted) return;

      _showMessage('Paystack checkout opened. Complete the payment there.');

      await Future.delayed(const Duration(seconds: 3));

      if (mounted) {
        await _loadSubscription();
      }
    } catch (e) {
      if (!mounted) return;

      _showMessage(
        'Payment could not be started: '
        '${e.toString().replaceFirst('Exception: ', '')}',
        isError: true,
      );
    } finally {
      if (mounted) {
        setState(() {
          _paying = false;
        });
      }
    }
  }

  void _showMessage(String message, {bool isError = false}) {
    if (!mounted) return;

    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(message),
        backgroundColor: isError ? Colors.red : null,
        behavior: SnackBarBehavior.floating,
      ),
    );
  }

  Widget _infoRow(String label, String value) {
    return Row(
      children: [
        Expanded(
          child: Text(label, style: TextStyle(color: Colors.grey.shade600)),
        ),
        Text(value, style: const TextStyle(fontWeight: FontWeight.w600)),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text(
          'Subscriptions',
          style: TextStyle(fontWeight: FontWeight.bold),
        ),
        actions: [
          IconButton(
            tooltip: 'Refresh',
            onPressed: _loading || _paying ? null : _loadSubscription,
            icon: const Icon(Icons.refresh),
          ),
        ],
      ),
      body: _buildBody(),
    );
  }

  Widget _buildBody() {
    if (_loading) {
      return const Center(child: CircularProgressIndicator());
    }

    if (_error != null) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Icons.error_outline, size: 60, color: Colors.red),
              const SizedBox(height: 16),
              const Text(
                'Unable to load subscription',
                textAlign: TextAlign.center,
                style: TextStyle(fontSize: 20, fontWeight: FontWeight.bold),
              ),
              const SizedBox(height: 8),
              Text(_error!, textAlign: TextAlign.center),
              const SizedBox(height: 20),
              FilledButton.icon(
                onPressed: _loadSubscription,
                icon: const Icon(Icons.refresh),
                label: const Text('TRY AGAIN'),
              ),
            ],
          ),
        ),
      );
    }

    final property = _property;
    final subscription = _subscription;

    if (property == null || subscription == null) {
      return const Center(
        child: Text('No subscription information available.'),
      );
    }

    final statusColor = _statusColor();

    return RefreshIndicator(
      onRefresh: _loadSubscription,
      child: ListView(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.all(16),
        children: [
          if (_properties.length > 1)
            Card(
              elevation: 0,
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: DropdownButtonFormField<String>(
                  initialValue: _selectedPropertyId,
                  decoration: const InputDecoration(
                    labelText: 'Choose property subscription',
                    border: OutlineInputBorder(),
                  ),
                  items: _properties.map((item) => DropdownMenuItem<String>(
                    value: item.id,
                    child: Text(item.name, overflow: TextOverflow.ellipsis),
                  )).toList(),
                  onChanged: _loading ? null : (value) {
                    if (value != null && value != _selectedPropertyId) {
                      _loadSubscription(propertyId: value);
                    }
                  },
                ),
              ),
            ),
          Card(
            elevation: 0,
            child: Padding(
              padding: const EdgeInsets.all(20),
              child: Row(
                children: [
                  CircleAvatar(
                    radius: 27,
                    child: const Icon(Icons.apartment, size: 28),
                  ),
                  const SizedBox(width: 14),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          property.name,
                          style: const TextStyle(
                            fontSize: 22,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                        const SizedBox(height: 4),
                        Text(
                          '$_unitCount units',
                          style: TextStyle(color: Colors.grey.shade600),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),

          const SizedBox(height: 16),

          Card(
            elevation: 0,
            child: Padding(
              padding: const EdgeInsets.all(20),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text(
                    'JUMAA SUBSCRIPTION',
                    style: TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.bold,
                      letterSpacing: 1,
                    ),
                  ),
                  const SizedBox(height: 18),

                  Row(
                    children: [
                      const Expanded(child: Text('Current status')),
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 12,
                          vertical: 6,
                        ),
                        decoration: BoxDecoration(
                          color: statusColor.withValues(alpha: 0.12),
                          borderRadius: BorderRadius.circular(20),
                        ),
                        child: Text(
                          _status,
                          style: TextStyle(
                            color: statusColor,
                            fontWeight: FontWeight.bold,
                            fontSize: 12,
                          ),
                        ),
                      ),
                    ],
                  ),

                  const Divider(height: 28),

                  _infoRow(
                    'Monthly plan',
                    'KES ${_monthlyAmount.toStringAsFixed(0)}',
                  ),

                  const SizedBox(height: 12),

                  _infoRow('Units covered', _unitCount.toString()),

                  const SizedBox(height: 12),

                  _infoRow('Available credit', 'KES ${_creditAmount.toStringAsFixed(2)}'),

                  if (_legacyCreditAmount > 0) ...[
                    const SizedBox(height: 12),
                    _infoRow('Legacy credit awaiting review', 'KES ${_legacyCreditAmount.toStringAsFixed(2)}'),
                  ],

                  const SizedBox(height: 12),

                  _infoRow('Amount due now', 'KES ${_amountDue.toStringAsFixed(2)}'),

                  if (!_isPaymentDue) ...[
                    const SizedBox(height: 12),
                    _infoRow('Next scheduled amount', 'KES ${_scheduledAmountDue.toStringAsFixed(2)}'),
                  ],

                  const SizedBox(height: 12),

                  _infoRow('Next payment date', _formatDate(subscription['grace_until'] ?? subscription['next_payment_at'])),

                  if (subscription['grace_until'] != null) ...[
                    const SizedBox(height: 12),
                    _infoRow('Approved grace until', _formatDate(subscription['grace_until'])),
                  ],

                  const SizedBox(height: 12),

                  _infoRow(
                    'Trial ends',
                    _formatDate(subscription['trial_ends_at']),
                  ),

                  const SizedBox(height: 12),

                  _infoRow(
                    'Subscription starts',
                    _formatDate(subscription['subscription_starts_at']),
                  ),

                  const SizedBox(height: 12),

                  _infoRow(
                    'Subscription ends',
                    _formatDate(subscription['subscription_ends_at']),
                  ),
                ],
              ),
            ),
          ),

          const SizedBox(height: 16),

          Card(
            elevation: 0,
            child: Padding(
              padding: const EdgeInsets.all(20),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text(
                    'Subscription payment',
                    style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
                  ),
                  const SizedBox(height: 6),
                  Text(
                    'Your property credit is applied first. Pay the remaining amount securely through Paystack.',
                    style: TextStyle(color: Colors.grey.shade600),
                  ),
                  const SizedBox(height: 18),

                  Container(
                    width: double.infinity,
                    padding: const EdgeInsets.all(16),
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(12),
                      color: Theme.of(context)
                          .colorScheme
                          .surfaceContainerHighest,
                    ),
                    child: Row(
                      children: [
                        const Icon(Icons.payments_outlined),
                        const SizedBox(width: 12),
                        const Expanded(
                          child: Text(
                            'Amount to pay',
                            style: TextStyle(fontWeight: FontWeight.w600),
                          ),
                        ),
                        Text(
                          'KES ${_amountDue.toStringAsFixed(2)}',
                          style: const TextStyle(
                            fontSize: 18,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                      ],
                    ),
                  ),

                  const SizedBox(height: 18),

                  SizedBox(
                    width: double.infinity,
                    child: FilledButton.icon(
                      onPressed: _paying || _amountDue <= 0
                          ? null
                          : _payWithPaystack,
                      icon: _paying
                          ? const SizedBox(
                              width: 18,
                              height: 18,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            )
                          : const Icon(Icons.lock_outline),
                      label: Text(
                        _paying
                            ? 'OPENING PAYSTACK...'
                            : !_isPaymentDue
                            ? 'PAYMENT NOT DUE YET'
                            : _scheduledAmountDue <= 0
                            ? 'CREDIT COVERS NEXT PERIOD'
                            : _status == 'ACTIVE'
                            ? 'RENEW WITH PAYSTACK'
                            : 'PAY WITH PAYSTACK',
                      ),
                    ),
                  ),

                  const SizedBox(height: 10),

                  Text(
                    'Only the property owner/admin can make '
                    'subscription payments.',
                    textAlign: TextAlign.center,
                    style: TextStyle(fontSize: 12, color: Colors.grey.shade600),
                  ),

                  const SizedBox(height: 14),

                  SizedBox(
                    width: double.infinity,
                    child: OutlinedButton.icon(
                      onPressed: _payments.isEmpty
                          ? null
                          : _showSubscriptionHistory,
                      icon: const Icon(Icons.history),
                      label: const Text('VIEW SUBSCRIPTION HISTORY'),
                    ),
                  ),
                ],
              ),
            ),
          ),

          if (_payments.any((item) => _isSuccessfulPayment(item))) ...[
            const SizedBox(height: 16),
            _buildLatestReceipt(context),
          ],
        ],
      ),
    );
  }

  bool _isSuccessfulPayment(Map<String, dynamic> payment) {
    final status = payment['status']?.toString().toLowerCase();
    return status == 'success' || status == 'successful';
  }

  String _receiptNumber(Map<String, dynamic> payment) {
    final stored = payment['receipt_number']?.toString();
    if (stored != null && stored.trim().isNotEmpty) return stored;
    final reference = payment['reference']?.toString() ?? '';
    final clean = reference.replaceAll(RegExp(r'[^A-Za-z0-9]'), '');

    if (clean.isEmpty) {
      return 'JUMAA-RCP-${payment['id']?.toString().substring(0, 8) ?? '00000000'}';
    }

    final suffix = clean.length > 12
        ? clean.substring(clean.length - 12)
        : clean;

    return 'JUMAA-RCP-$suffix';
  }

  String _formatDateTime(dynamic value) {
    if (value == null) return '—';

    final date = DateTime.tryParse(value.toString());

    if (date == null) return value.toString();

    const months = [
      'January',
      'February',
      'March',
      'April',
      'May',
      'June',
      'July',
      'August',
      'September',
      'October',
      'November',
      'December',
    ];

    final hour = date.hour % 12 == 0 ? 12 : date.hour % 12;
    final minute = date.minute.toString().padLeft(2, '0');
    final period = date.hour >= 12 ? 'PM' : 'AM';

    return '${date.day} ${months[date.month - 1]} ${date.year} '
        '$hour:$minute $period';
  }

  Widget _buildLatestReceipt(BuildContext context) {
    final payment = _payments.firstWhere(
      (item) => _isSuccessfulPayment(item),
      orElse: () => <String, dynamic>{},
    );
    if (payment.isEmpty) return const SizedBox.shrink();

    return Card(
      elevation: 0,
      child: Padding(
        padding: const EdgeInsets.all(20),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                const Icon(Icons.receipt_long_outlined),
                const SizedBox(width: 10),
                const Expanded(
                  child: Text(
                    'LATEST RECEIPT',
                    style: TextStyle(
                      fontSize: 14,
                      fontWeight: FontWeight.bold,
                      letterSpacing: 1,
                    ),
                  ),
                ),
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 5,
                  ),
                  decoration: BoxDecoration(
                    color: Colors.green.withValues(alpha: 0.12),
                    borderRadius: BorderRadius.circular(20),
                  ),
                  child: const Text(
                    'PAID',
                    style: TextStyle(
                      color: Colors.green,
                      fontWeight: FontWeight.bold,
                      fontSize: 11,
                    ),
                  ),
                ),
              ],
            ),

            const SizedBox(height: 16),

            const Divider(),

            const SizedBox(height: 14),

            _infoRow('Receipt number', _receiptNumber(payment)),

            const SizedBox(height: 12),

            _infoRow(
              'Payment date',
              _formatDateTime(payment['paid_at'] ?? payment['created_at']),
            ),

            const SizedBox(height: 12),

            _infoRow(
              'Amount paid',
              'KES ${_paymentAmount(payment).toStringAsFixed(0)}',
            ),

            const SizedBox(height: 12),

            _infoRow(
              'Payment method',
              (payment['payment_method']?.toString() ?? '—').toUpperCase(),
            ),

            const SizedBox(height: 12),

            _infoRow('Reference', payment['reference']?.toString() ?? '—'),

            const SizedBox(height: 18),

            SizedBox(
              width: double.infinity,
              child: OutlinedButton.icon(
                onPressed: () => _showReceipt(payment),
                icon: const Icon(Icons.receipt_long),
                label: const Text('VIEW RECEIPT'),
              ),
            ),
          ],
        ),
      ),
    );
  }

  double _paymentAmount(Map<String, dynamic> payment) {
    return double.tryParse(payment['amount']?.toString() ?? '') ?? 0;
  }

  int _paymentMonths(Map<String, dynamic> payment) {
    return int.tryParse(payment['months_covered']?.toString() ?? '') ?? 0;
  }

  void _showSubscriptionHistory() {
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (context) {
        return SafeArea(
          child: SizedBox(
            height: MediaQuery.of(context).size.height * 0.82,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(20, 8, 20, 24),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text(
                    'Subscription History',
                    style: TextStyle(fontSize: 24, fontWeight: FontWeight.bold),
                  ),

                  const SizedBox(height: 6),

                  Text(
                    '${_property?.name ?? 'Property'} • '
                    '${_payments.length} payment'
                    '${_payments.length == 1 ? '' : 's'}',
                    style: TextStyle(color: Colors.grey.shade600),
                  ),

                  const SizedBox(height: 18),

                  Expanded(
                    child: _payments.isEmpty
                        ? Center(
                            child: Column(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Icon(
                                  Icons.receipt_long_outlined,
                                  size: 56,
                                  color: Colors.grey.shade400,
                                ),
                                const SizedBox(height: 12),
                                const Text(
                                  'No payment history yet.',
                                  style: TextStyle(fontWeight: FontWeight.w600),
                                ),
                              ],
                            ),
                          )
                        : ListView.builder(
                            itemCount: _payments.length,
                            itemBuilder: (context, index) {
                              final payment = _payments[index];

                              final amount = _paymentAmount(payment);

                              final months = _paymentMonths(payment);

                              final status =
                                  payment['status']?.toString().toUpperCase() ??
                                  '—';

                              final paymentDate =
                                  payment['paid_at'] ?? payment['created_at'];

                              return Padding(
                                padding: const EdgeInsets.only(bottom: 14),
                                child: Card(
                                  elevation: 0,
                                  child: Padding(
                                    padding: const EdgeInsets.all(16),
                                    child: Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      children: [
                                        Row(
                                          children: [
                                            CircleAvatar(
                                              child: Icon(
                                                status == 'SUCCESS'
                                                    ? Icons.check
                                                    : Icons.receipt_long,
                                              ),
                                            ),

                                            const SizedBox(width: 12),

                                            Expanded(
                                              child: Column(
                                                crossAxisAlignment:
                                                    CrossAxisAlignment.start,
                                                children: [
                                                  Text(
                                                    _formatDate(paymentDate),
                                                    style: const TextStyle(
                                                      fontWeight:
                                                          FontWeight.bold,
                                                      fontSize: 16,
                                                    ),
                                                  ),
                                                  const SizedBox(height: 3),
                                                  Text(
                                                    '$months month'
                                                    '${months == 1 ? '' : 's'} • '
                                                    'Paystack',
                                                    style: TextStyle(
                                                      color:
                                                          Colors.grey.shade600,
                                                    ),
                                                  ),
                                                ],
                                              ),
                                            ),

                                            Text(
                                              'KES ${amount.toStringAsFixed(0)}',
                                              style: const TextStyle(
                                                fontWeight: FontWeight.bold,
                                                fontSize: 16,
                                              ),
                                            ),
                                          ],
                                        ),

                                        const SizedBox(height: 14),

                                        const Divider(),

                                        const SizedBox(height: 10),

                                        Row(
                                          children: [
                                            Icon(
                                              status == 'SUCCESS'
                                                  ? Icons.verified
                                                  : Icons.info_outline,
                                              size: 17,
                                              color: status == 'SUCCESS'
                                                  ? Colors.green
                                                  : Colors.grey,
                                            ),
                                            const SizedBox(width: 7),
                                            Text(
                                              status == 'SUCCESS'
                                                  ? 'Payment successful'
                                                  : status,
                                              style: TextStyle(
                                                color: status == 'SUCCESS'
                                                    ? Colors.green
                                                    : Colors.grey,
                                                fontWeight: FontWeight.w600,
                                              ),
                                            ),
                                          ],
                                        ),

                                        const SizedBox(height: 10),

                                        Text(
                                          'Ref: ${payment['reference'] ?? '—'}',
                                          style: TextStyle(
                                            fontSize: 11,
                                            color: Colors.grey.shade600,
                                          ),
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                        ),

                                        const SizedBox(height: 12),

                                        SizedBox(
                                          width: double.infinity,
                                          child: OutlinedButton.icon(
                                            onPressed: () {
                                              Navigator.of(context).pop();
                                              _showReceipt(payment);
                                            },
                                            icon: const Icon(
                                              Icons.receipt_long,
                                            ),
                                            label: const Text('VIEW RECEIPT'),
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                ),
                              );
                            },
                          ),
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }

  Future<void> _downloadReceipt(Map<String, dynamic> payment) async {
    if (!_isSuccessfulPayment(payment)) {
      _showMessage('Only verified successful payments have downloadable receipts.', isError: true);
      return;
    }

    final document = pw.Document();
    final receipt = _receiptNumber(payment);
    final paidAt = _formatDateTime(payment['paid_at'] ?? payment['created_at']);
    final periodStart = payment['period_start']?.toString() ?? '—';
    final periodEnd = payment['period_end']?.toString() ?? '—';

    document.addPage(
      pw.Page(
        pageFormat: PdfPageFormat.a4,
        margin: const pw.EdgeInsets.all(36),
        build: (context) => pw.Column(
          crossAxisAlignment: pw.CrossAxisAlignment.start,
          children: [
            pw.Center(
              child: pw.Column(
                children: [
                  pw.Text('JUMAA', style: pw.TextStyle(fontSize: 26, fontWeight: pw.FontWeight.bold)),
                  pw.SizedBox(height: 4),
                  pw.Text('PROPERTY SUBSCRIPTION RECEIPT', style: const pw.TextStyle(fontSize: 11)),
                  pw.SizedBox(height: 8),
                  pw.Text('PAID', style: pw.TextStyle(fontSize: 12, fontWeight: pw.FontWeight.bold)),
                ],
              ),
            ),
            pw.SizedBox(height: 28),
            pw.Divider(),
            pw.SizedBox(height: 14),
            _pdfReceiptRow('Receipt number', receipt),
            _pdfReceiptRow('Property', _property?.name ?? '—'),
            _pdfReceiptRow('Owner email', OpenNestStore.supabase.auth.currentUser?.email ?? '—'),
            _pdfReceiptRow('Payment date', paidAt),
            _pdfReceiptRow('Payment method', (payment['payment_method']?.toString() ?? 'Paystack').toUpperCase()),
            _pdfReceiptRow('Transaction reference', payment['reference']?.toString() ?? '—'),
            _pdfReceiptRow('Units', payment['units_count']?.toString() ?? _unitCount.toString()),
            _pdfReceiptRow('Monthly rate', 'KES ${(double.tryParse(payment['monthly_rate']?.toString() ?? '') ?? _monthlyAmount).toStringAsFixed(2)}'),
            _pdfReceiptRow('Amount applied to subscription', 'KES ${(double.tryParse(payment['amount_applied']?.toString() ?? '') ?? _paymentAmount(payment)).toStringAsFixed(2)}'),
            _pdfReceiptRow('Credit generated', 'KES ${(double.tryParse(payment['credit_generated']?.toString() ?? '') ?? 0).toStringAsFixed(2)}'),
            _pdfReceiptRow('Subscription period', '$periodStart to $periodEnd'),
            pw.SizedBox(height: 18),
            pw.Container(
              width: double.infinity,
              padding: const pw.EdgeInsets.all(16),
              decoration: pw.BoxDecoration(
                border: pw.Border.all(color: PdfColors.grey400),
                borderRadius: pw.BorderRadius.circular(8),
              ),
              child: pw.Column(
                children: [
                  pw.Text('TOTAL PAID', style: const pw.TextStyle(fontSize: 10)),
                  pw.SizedBox(height: 5),
                  pw.Text('KES ${_paymentAmount(payment).toStringAsFixed(2)}', style: pw.TextStyle(fontSize: 22, fontWeight: pw.FontWeight.bold)),
                ],
              ),
            ),
            pw.Spacer(),
            pw.Divider(),
            pw.Center(
              child: pw.Text('This receipt confirms a verified JUMAA subscription payment.', style: const pw.TextStyle(fontSize: 9)),
            ),
          ],
        ),
      ),
    );

    await Printing.sharePdf(
      bytes: await document.save(),
      filename: '$receipt.pdf',
    );
  }

  pw.Widget _pdfReceiptRow(String label, String value) {
    return pw.Padding(
      padding: const pw.EdgeInsets.symmetric(vertical: 6),
      child: pw.Row(
        crossAxisAlignment: pw.CrossAxisAlignment.start,
        children: [
          pw.Expanded(child: pw.Text(label, style: const pw.TextStyle(fontSize: 10))),
          pw.SizedBox(width: 12),
          pw.Expanded(
            child: pw.Text(value, textAlign: pw.TextAlign.right, style: pw.TextStyle(fontSize: 10, fontWeight: pw.FontWeight.bold)),
          ),
        ],
      ),
    );
  }

  void _showReceipt(Map<String, dynamic> payment) {
    final amount = _paymentAmount(payment);
    final months = _paymentMonths(payment);
    final status = _isSuccessfulPayment(payment)
        ? 'SUCCESS'
        : (payment['status']?.toString().toUpperCase() ?? '—');

    showDialog(
      context: context,
      builder: (dialogContext) {
        return Dialog(
          insetPadding: const EdgeInsets.all(18),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 520),
            child: SingleChildScrollView(
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Center(
                      child: Column(
                        children: [
                          CircleAvatar(
                            radius: 28,
                            child: Icon(
                              status == 'SUCCESS'
                                  ? Icons.check
                                  : Icons.receipt_long,
                              size: 30,
                            ),
                          ),

                          const SizedBox(height: 12),

                          const Text(
                            'JUMAA',
                            style: TextStyle(
                              fontSize: 24,
                              fontWeight: FontWeight.w900,
                              letterSpacing: 2,
                            ),
                          ),

                          const SizedBox(height: 4),

                          const Text(
                            'SUBSCRIPTION RECEIPT',
                            style: TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.bold,
                              letterSpacing: 1.5,
                            ),
                          ),

                          const SizedBox(height: 14),

                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 14,
                              vertical: 7,
                            ),
                            decoration: BoxDecoration(
                              color: Colors.green.withValues(alpha: 0.12),
                              borderRadius: BorderRadius.circular(20),
                            ),
                            child: Text(
                              status == 'SUCCESS'
                                  ? '✓ PAYMENT SUCCESSFUL'
                                  : status,
                              style: const TextStyle(
                                color: Colors.green,
                                fontWeight: FontWeight.bold,
                                fontSize: 12,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),

                    const SizedBox(height: 24),

                    const Divider(),

                    const SizedBox(height: 14),

                    _receiptRow('Receipt number', _receiptNumber(payment)),

                    _receiptRow(
                      'Payment date',
                      _formatDateTime(
                        payment['paid_at'] ?? payment['created_at'],
                      ),
                    ),

                    _receiptRow('Property', _property?.name ?? '—'),

                    _receiptRow(
                      'Units covered',
                      payment['units_count']?.toString() ??
                          _unitCount.toString(),
                    ),

                    _receiptRow('Billing plan', 'Monthly JUMAA subscription'),

                    _receiptRow(
                      'Months covered',
                      '$months month${months == 1 ? '' : 's'}',
                    ),

                    _receiptRow(
                      'Payment method',
                      (payment['payment_method']?.toString() ?? '—')
                          .toUpperCase(),
                    ),

                    _receiptRow(
                      'Transaction reference',
                      payment['reference']?.toString() ?? '—',
                    ),

                    const SizedBox(height: 18),

                    Container(
                      width: double.infinity,
                      padding: const EdgeInsets.all(18),
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(14),
                        color: Theme.of(dialogContext)
                            .colorScheme
                            .surfaceContainerHighest,
                      ),
                      child: Column(
                        children: [
                          Text(
                            'AMOUNT PAID',
                            style: TextStyle(
                              fontSize: 11,
                              letterSpacing: 1.2,
                              fontWeight: FontWeight.bold,
                              color: Colors.grey.shade600,
                            ),
                          ),

                          const SizedBox(height: 6),

                          Text(
                            'KES ${amount.toStringAsFixed(2)}',
                            style: const TextStyle(
                              fontSize: 28,
                              fontWeight: FontWeight.w900,
                            ),
                          ),
                        ],
                      ),
                    ),

                    const SizedBox(height: 20),

                    const Text(
                      'SUBSCRIPTION PERIOD',
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.bold,
                        letterSpacing: 1.2,
                      ),
                    ),

                    const SizedBox(height: 12),

                    Row(
                      children: [
                        Expanded(
                          child: _periodBox(
                            'STARTS',
                            _formatDate(
                              _subscription?['subscription_starts_at'],
                            ),
                          ),
                        ),

                        const Padding(
                          padding: EdgeInsets.symmetric(horizontal: 8),
                          child: Icon(Icons.arrow_forward),
                        ),

                        Expanded(
                          child: _periodBox(
                            'ENDS',
                            _formatDate(payment['period_end'] ?? _subscription?['subscription_ends_at']),
                          ),
                        ),
                      ],
                    ),

                    const SizedBox(height: 22),

                    const Divider(),

                    const SizedBox(height: 12),

                    Center(
                      child: Text(
                        'This receipt confirms successful payment '
                        'of the JUMAA subscription.',
                        textAlign: TextAlign.center,
                        style: TextStyle(
                          fontSize: 12,
                          color: Colors.grey.shade600,
                        ),
                      ),
                    ),

                    const SizedBox(height: 18),

                    if (status == 'SUCCESS') ...[
                      SizedBox(
                        width: double.infinity,
                        child: OutlinedButton.icon(
                          onPressed: () async {
                            Navigator.of(dialogContext).pop();
                            await _downloadReceipt(payment);
                          },
                          icon: const Icon(Icons.download),
                          label: const Text('DOWNLOAD PDF RECEIPT'),
                        ),
                      ),
                      const SizedBox(height: 8),
                    ],
                    SizedBox(
                      width: double.infinity,
                      child: FilledButton.icon(
                        onPressed: () => Navigator.of(dialogContext).pop(),
                        icon: const Icon(Icons.close),
                        label: const Text('CLOSE'),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        );
      },
    );
  }

  Widget _receiptRow(String label, String value) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 13),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            child: Text(
              label,
              style: TextStyle(color: Colors.grey.shade600, fontSize: 13),
            ),
          ),
          const SizedBox(width: 16),
          Flexible(
            child: Text(
              value,
              textAlign: TextAlign.right,
              style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 13),
            ),
          ),
        ],
      ),
    );
  }

  Widget _periodBox(String label, String value) {
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: Colors.grey.shade300),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            label,
            style: TextStyle(
              fontSize: 10,
              fontWeight: FontWeight.bold,
              letterSpacing: 1,
              color: Colors.grey.shade600,
            ),
          ),
          const SizedBox(height: 5),
          Text(
            value,
            style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 13),
          ),
        ],
      ),
    );
  }
}

// DASHBOARD HOME
// ============================================================

class DashboardHome extends StatelessWidget {
  const DashboardHome({super.key});

  @override
  Widget build(BuildContext context) {
    final apartments = OpenNestStore.apartments;
    final totalApartments = apartments.length;
    final occupied = apartments
        .where((apartment) => apartment.status == 'Occupied')
        .length;
    final vacant = apartments
        .where((apartment) => apartment.status == 'Vacant')
        .length;
    final maintenance = apartments
        .where((apartment) => apartment.status == 'Maintenance')
        .length;
    return SafeArea(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const SizedBox(height: 4),

            const Text(
              'JUMAA',
              style: TextStyle(fontSize: 9.0, fontWeight: FontWeight.bold),
            ),

            const SizedBox(height: 8),

            const Text(
              'Welcome back 👋',
              style: TextStyle(fontSize: 9.0, fontWeight: FontWeight.bold),
            ),

            const SizedBox(height: 4),

            Text(
              'Manage your apartment easily.',
              style: TextStyle(color: Colors.grey.shade600, fontSize: 8.0),
            ),

            const SizedBox(height: 5),

            Row(
              children: [
                Expanded(
                  child: _statCard(
                    icon: Icons.apartment,
                    value: totalApartments.toString(),
                    title: 'Apartments',
                  ),
                ),
                const SizedBox(width: 6),
                Expanded(
                  child: _statCard(
                    icon: Icons.people,
                    value: occupied.toString(),
                    title: 'Occupied',
                  ),
                ),
              ],
            ),

            const SizedBox(height: 6),

            Row(
              children: [
                Expanded(
                  child: _statCard(
                    icon: Icons.home_outlined,
                    value: vacant.toString(),
                    title: 'Vacant',
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: _statCard(
                    icon: Icons.build,
                    value: maintenance.toString(),
                    title: 'Maintenance',
                  ),
                ),
              ],
            ),

            const SizedBox(height: 12),

            const Text(
              'Quick Actions',
              style: TextStyle(fontSize: 9.0, fontWeight: FontWeight.bold),
            ),

            const SizedBox(height: 10),

            _actionButton(
              icon: Icons.apartment,
              title: 'View Apartments',
              onTap: () {
                Navigator.push(
                  context,
                  MaterialPageRoute(
                    builder: (_) => const OwnerApartmentManagementPage(),
                  ),
                );
              },
            ),

            _actionButton(
              icon: Icons.badge_outlined,
              title: 'Manage Landlords',
              onTap: () {
                Navigator.push(
                  context,
                  MaterialPageRoute(builder: (_) => const LandlordsPage()),
                );
              },
            ),

            _actionButton(
              icon: Icons.people,
              title: 'Manage Tenants',
              onTap: () {
                Navigator.push(
                  context,
                  MaterialPageRoute(builder: (_) => const TenantsPage()),
                );
              },
            ),

            _actionButton(
              icon: Icons.payments,
              title: 'View Payments',
              onTap: () {
                Navigator.push(
                  context,
                  MaterialPageRoute(builder: (_) => const OwnerPaymentsPage()),
                );
              },
            ),

            _actionButton(
              icon: Icons.build,
              title: 'Maintenance Requests',
              onTap: () {
                Navigator.push(
                  context,
                  MaterialPageRoute(builder: (_) => const MaintenancePage()),
                );
              },
            ),
          ],
        ),
      ),
    );
  }

  static Widget _statCard({
    required IconData icon,
    required String value,
    required String title,
  }) {
    return Card(
      elevation: 0,
      margin: EdgeInsets.zero,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(3)),
      child: SizedBox(
        height: 20,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 3, vertical: 0),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.start,
            children: [
              Icon(icon, size: 8),
              const SizedBox(width: 2),
              Expanded(
                child: Text(
                  '$value $title',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 6,
                    fontWeight: FontWeight.w600,
                    height: 0.8,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  static Widget _actionButton({
    required IconData icon,
    required String title,
    required VoidCallback onTap,
  }) {
    return Card(
      elevation: 0,
      margin: const EdgeInsets.only(bottom: 3),
      child: ListTile(
        dense: true,
        visualDensity: const VisualDensity(horizontal: -4, vertical: -4),
        contentPadding: const EdgeInsets.symmetric(horizontal: 6, vertical: 0),
        leading: Icon(icon, size: 14),
        title: Text(
          title,
          style: const TextStyle(fontSize: 8, fontWeight: FontWeight.w500),
        ),
        trailing: const Icon(Icons.arrow_forward_ios, size: 8),
        onTap: onTap,
      ),
    );
  }
}

// ============================================================
// OWNER APARTMENT MANAGEMENT
// ============================================================

class OwnerApartmentManagementPage extends StatefulWidget {
  const OwnerApartmentManagementPage({super.key});

  @override
  State<OwnerApartmentManagementPage> createState() =>
      _OwnerApartmentManagementPageState();
}

class _OwnerApartmentManagementPageState
    extends State<OwnerApartmentManagementPage> {
  bool _loadingOwnerProperty = false;

  @override
  void initState() {
    super.initState();
    _loadOwnerPropertyData();
  }

  Future<void> _loadOwnerPropertyData() async {
    final user = OpenNestStore.supabase.auth.currentUser;

    if (user == null) {
      debugPrint('OWNER APARTMENT PAGE: skipped - no authenticated user.');
      return;
    }

    final profile = await OpenNestStore.supabase
        .from('profiles')
        .select('role')
        .eq('id', user.id)
        .maybeSingle();

    final role = profile?['role']?.toString().toLowerCase().trim() ?? '';

    if (role != 'owner') {
      debugPrint('OWNER APARTMENT PAGE: skipped because role=$role');
      return;
    }
    if (_loadingOwnerProperty) return;

    _loadingOwnerProperty = true;

    try {
      debugPrint('OWNER APARTMENT PAGE: Loading owner property data...');

      await OpenNestStore.loadOwnerPropertiesFromSupabase();

      debugPrint(
        'OWNER APARTMENT PAGE: Properties='
        '${OpenNestStore.ownerProperties.length}, '
        'apartments=${OpenNestStore.ownerApartments.length}',
      );

      for (final property in OpenNestStore.ownerProperties) {
        debugPrint(
          'OWNER APARTMENT PAGE PROPERTY: '
          '${property.name} (${property.id}) '
          'owner=${property.ownerId}',
        );
      }

      if (mounted) {
        setState(() {});
      }
    } catch (e, stackTrace) {
      debugPrint('OWNER APARTMENT PAGE LOAD ERROR: $e');
      debugPrint('$stackTrace');

      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Failed to load apartments: $e'),
            backgroundColor: Colors.red,
          ),
        );
      }
    } finally {
      _loadingOwnerProperty = false;
    }
  }

  Property? get property {
    final user = OpenNestStore.supabase.auth.currentUser;

    if (user == null) {
      return null;
    }

    final ownedProperties = OpenNestStore.ownerProperties
        .where((property) => property.ownerId == user.id)
        .toList();

    if (ownedProperties.isEmpty) {
      return null;
    }

    return ownedProperties.first;
  }

  List<Apartment> get units {
    final currentProperty = property;

    if (currentProperty == null) {
      return [];
    }

    return OpenNestStore.ownerApartments
        .where((unit) => unit.propertyId == currentProperty.id)
        .toList();
  }

  int get occupied => units.where((unit) => unit.status == 'Occupied').length;

  int get vacant => units.where((unit) => unit.status == 'Vacant').length;

  int get maintenance =>
      units.where((unit) => unit.status == 'Maintenance').length;

  @override
  Widget build(BuildContext context) {
    final currentProperty = property;

    if (_loadingOwnerProperty && currentProperty == null) {
      return const Scaffold(body: Center(child: CircularProgressIndicator()));
    }

    if (currentProperty == null) {
      return Scaffold(
        appBar: AppBar(
          title: const Text(
            'Apartment Management',
            style: TextStyle(fontWeight: FontWeight.bold),
          ),
          actions: [
            IconButton(
              tooltip: 'Add Property',
              icon: const Icon(Icons.add_home_work_outlined),
              onPressed: () async {
                await Navigator.push(
                  context,
                  MaterialPageRoute(builder: (_) => const AddPropertyPage()),
                );

                if (mounted) {
                  await OpenNestStore.loadOwnerPropertiesFromSupabase();
                  setState(() {});
                }
              },
            ),
          ],
        ),
        body: Center(
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(
                  Icons.apartment_outlined,
                  size: 70,
                  color: Colors.grey.shade400,
                ),
                const SizedBox(height: 16),
                const Text(
                  'No property found',
                  style: TextStyle(fontSize: 20, fontWeight: FontWeight.bold),
                ),
                const SizedBox(height: 8),
                const Text(
                  'Add your first property to start managing apartments.',
                  textAlign: TextAlign.center,
                  style: TextStyle(color: Colors.grey, fontSize: 14),
                ),
                const SizedBox(height: 6),
                FilledButton.icon(
                  onPressed: () async {
                    await Navigator.push(
                      context,
                      MaterialPageRoute(
                        builder: (_) => const AddPropertyPage(),
                      ),
                    );

                    if (mounted) {
                      await OpenNestStore.loadOwnerPropertiesFromSupabase();
                      setState(() {});
                    }
                  },
                  icon: const Icon(Icons.add_home_work_outlined),
                  label: const Text('Add Property'),
                ),
              ],
            ),
          ),
        ),
      );
    }

    return Scaffold(
      appBar: AppBar(
        title: const Text(
          'Apartment Management',
          style: TextStyle(fontWeight: FontWeight.bold),
        ),
        actions: [
          IconButton(
            tooltip: 'Add Property',
            icon: const Icon(Icons.add_home_work_outlined),
            onPressed: () async {
              await Navigator.push(
                context,
                MaterialPageRoute(builder: (_) => const AddPropertyPage()),
              );

              if (mounted) {
                await OpenNestStore.loadOwnerPropertiesFromSupabase();
                setState(() {});
              }
            },
          ),
        ],
      ),
      body: RefreshIndicator(
        onRefresh: () async {
          setState(() {});
        },
        child: ListView(
          padding: const EdgeInsets.all(18),
          children: [
            // PROPERTY HEADER
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
              decoration: BoxDecoration(
                gradient: const LinearGradient(
                  colors: [Color(0xFF0B3D2E), Color(0xFF126B4F)],
                ),
                borderRadius: BorderRadius.circular(10),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Icon(
                    Icons.apartment_rounded,
                    color: Colors.white,
                    size: 20,
                  ),
                  const SizedBox(height: 3),
                  Text(
                    currentProperty.name,
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 14,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  const SizedBox(height: 3),
                  Row(
                    children: [
                      const Icon(
                        Icons.location_on_outlined,
                        color: Colors.white70,
                        size: 11,
                      ),
                      const SizedBox(width: 3),
                      Expanded(
                        child: Text(
                          currentProperty.location.isEmpty
                              ? 'Location not provided'
                              : currentProperty.location,
                          style: const TextStyle(
                            color: Colors.white70,
                            fontSize: 8,
                          ),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),

            const SizedBox(height: 22),

            const Text(
              'Property Overview',
              style: TextStyle(fontSize: 9.0, fontWeight: FontWeight.bold),
            ),

            const SizedBox(height: 5),

            Row(
              children: [
                Expanded(
                  child: _managementStat(
                    'Total Units',
                    units.length.toString(),
                    Icons.home_work_outlined,
                  ),
                ),
                const SizedBox(width: 3),
                Expanded(
                  child: _managementStat(
                    'Occupied',
                    occupied.toString(),
                    Icons.people_outline,
                  ),
                ),
              ],
            ),

            const SizedBox(height: 4),

            Row(
              children: [
                Expanded(
                  child: _managementStat(
                    'Vacant',
                    vacant.toString(),
                    Icons.home_outlined,
                  ),
                ),
                const SizedBox(width: 3),
                Expanded(
                  child: _managementStat(
                    'Maintenance',
                    maintenance.toString(),
                    Icons.build_outlined,
                  ),
                ),
              ],
            ),

            const SizedBox(height: 24),

            const Text(
              'Property Management',
              style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
            ),

            const SizedBox(height: 12),

            _managementAction(
              icon: Icons.edit_outlined,
              title: 'Edit Property',
              subtitle: 'Change name, location, address and contact details',
              onTap: () {
                Navigator.push(
                  context,
                  MaterialPageRoute(
                    builder: (_) =>
                        OwnerEditPropertyPage(property: currentProperty),
                  ),
                ).then((_) {
                  if (mounted) {
                    setState(() {});
                  }
                });
              },
            ),

            _managementAction(
              icon: Icons.photo_library_outlined,
              title: 'Photos & Videos',
              subtitle: 'Manage the photos and videos shown publicly',
              onTap: () {
                Navigator.push(
                  context,
                  MaterialPageRoute(
                    builder: (_) =>
                        OwnerPropertyMediaPage(property: currentProperty),
                  ),
                ).then((_) {
                  if (mounted) {
                    setState(() {});
                  }
                });
              },
            ),

            _managementAction(
              icon: Icons.home_work_outlined,
              title: 'Manage Units',
              subtitle: 'Manage occupied, vacant and maintenance units',
              onTap: () {
                Navigator.push(
                  context,
                  MaterialPageRoute(
                    builder: (_) =>
                        OwnerUnitsManagementPage(property: currentProperty),
                  ),
                ).then((_) {
                  if (mounted) {
                    setState(() {});
                  }
                });
              },
            ),

            const SizedBox(height: 24),

            const Text(
              'Property Information',
              style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
            ),

            const SizedBox(height: 12),

            Card(
              elevation: 0,
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    _infoRow(
                      Icons.location_on_outlined,
                      'Location',
                      currentProperty.location,
                    ),
                    const Divider(height: 24),
                    _infoRow(
                      Icons.place_outlined,
                      'Address',
                      currentProperty.address,
                    ),
                    const Divider(height: 24),
                    _infoRow(
                      Icons.phone_outlined,
                      'Phone',
                      currentProperty.phone,
                    ),
                    const Divider(height: 24),
                    _infoRow(
                      Icons.email_outlined,
                      'Email',
                      currentProperty.email,
                    ),
                  ],
                ),
              ),
            ),

            const SizedBox(height: 20),
          ],
        ),
      ),
    );
  }

  Widget _managementStat(String title, String value, IconData icon) {
    return Card(
      elevation: 0,
      margin: EdgeInsets.zero,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
      child: SizedBox(
        height: 88,
        child: Padding(
          padding: const EdgeInsets.all(14),
          child: Row(
            children: [
              Container(
                width: 46,
                height: 46,
                decoration: BoxDecoration(
                  color: const Color(0xFF0B3D2E).withValues(alpha: .08),
                  borderRadius: BorderRadius.circular(13),
                ),
                child: Icon(icon, size: 27, color: const Color(0xFF0B3D2E)),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      value,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 24,
                        fontWeight: FontWeight.w900,
                        height: 1,
                      ),
                    ),
                    const SizedBox(height: 5),
                    Text(
                      title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.w600,
                        color: Colors.grey.shade600,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _managementAction({
    required IconData icon,
    required String title,
    required String subtitle,
    required VoidCallback onTap,
  }) {
    return Card(
      elevation: 0,
      margin: const EdgeInsets.only(bottom: 10),
      child: ListTile(
        contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 5),
        leading: CircleAvatar(child: Icon(icon)),
        title: Text(title, style: const TextStyle(fontWeight: FontWeight.bold)),
        subtitle: Text(subtitle),
        trailing: const Icon(Icons.arrow_forward_ios, size: 15),
        onTap: onTap,
      ),
    );
  }

  Widget _infoRow(IconData icon, String title, String value) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Icon(icon, size: 21),
        const SizedBox(width: 12),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                title,
                style: TextStyle(fontSize: 12, color: Colors.grey.shade600),
              ),
              const SizedBox(height: 3),
              Text(
                value.isEmpty ? 'Not provided' : value,
                style: const TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

// ============================================================
// OWNER EDIT PROPERTY PAGE
// ============================================================

class OwnerEditPropertyPage extends StatefulWidget {
  final Property property;

  const OwnerEditPropertyPage({super.key, required this.property});

  @override
  State<OwnerEditPropertyPage> createState() => _OwnerEditPropertyPageState();
}

class _OwnerEditPropertyPageState extends State<OwnerEditPropertyPage> {
  late final TextEditingController nameController;
  late final TextEditingController locationController;
  late final TextEditingController addressController;
  late final TextEditingController phoneController;
  late final TextEditingController emailController;
  late final TextEditingController descriptionController;

  @override
  void initState() {
    super.initState();

    nameController = TextEditingController(text: widget.property.name);
    locationController = TextEditingController(text: widget.property.location);
    addressController = TextEditingController(text: widget.property.address);
    phoneController = TextEditingController(text: widget.property.phone);
    emailController = TextEditingController(text: widget.property.email);
    descriptionController = TextEditingController(
      text: widget.property.description,
    );
  }

  @override
  void dispose() {
    nameController.dispose();
    locationController.dispose();
    addressController.dispose();
    phoneController.dispose();
    emailController.dispose();
    descriptionController.dispose();
    super.dispose();
  }

  Future<void> saveProperty() async {
    final name = nameController.text.trim();

    if (name.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Apartment name is required.')),
      );
      return;
    }

    try {
      // Save the property to Supabase.
      await OpenNestStore.supabase
          .from('properties')
          .update({
            'name': name,
            'location': locationController.text.trim(),
            'address': addressController.text.trim(),
            'phone': phoneController.text.trim(),
            'email': emailController.text.trim(),
            'description': descriptionController.text.trim(),
            'updated_at': DateTime.now().toIso8601String(),
          })
          .eq('id', widget.property.id);

      if (!mounted) return;

      // Update the local property after Supabase succeeds.
      widget.property.name = name;
      widget.property.location = locationController.text.trim();
      widget.property.address = addressController.text.trim();
      widget.property.phone = phoneController.text.trim();
      widget.property.email = emailController.text.trim();
      widget.property.description = descriptionController.text.trim();

      // Keep existing units synchronized with the property.
      for (final unit in OpenNestStore.ownerApartments) {
        if (unit.propertyId == widget.property.id) {
          unit.propertyName = widget.property.name;
          unit.location = widget.property.location;
          unit.description = widget.property.description;
        }
      }

      Navigator.pop(context);

      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Property updated successfully.'),
          behavior: SnackBarBehavior.floating,
        ),
      );
    } catch (e) {
      if (!mounted) return;

      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Failed to update property: $e'),
          behavior: SnackBarBehavior.floating,
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text(
          'Edit Property',
          style: TextStyle(fontWeight: FontWeight.bold),
        ),
      ),
      body: ListView(
        padding: const EdgeInsets.all(20),
        children: [
          _input(
            controller: nameController,
            label: 'Apartment / Property Name',
            icon: Icons.apartment_outlined,
          ),
          _input(
            controller: locationController,
            label: 'Location',
            icon: Icons.location_on_outlined,
          ),
          _input(
            controller: addressController,
            label: 'Address',
            icon: Icons.place_outlined,
          ),
          _input(
            controller: phoneController,
            label: 'Contact Phone',
            icon: Icons.phone_outlined,
            keyboardType: TextInputType.phone,
          ),
          _input(
            controller: emailController,
            label: 'Contact Email',
            icon: Icons.email_outlined,
            keyboardType: TextInputType.emailAddress,
          ),
          _input(
            controller: descriptionController,
            label: 'Description',
            icon: Icons.description_outlined,
            maxLines: 5,
          ),
          const SizedBox(height: 18),
          SizedBox(
            width: double.infinity,
            child: FilledButton.icon(
              onPressed: saveProperty,
              icon: const Icon(Icons.save_outlined),
              label: const Padding(
                padding: EdgeInsets.symmetric(vertical: 14),
                child: Text('SAVE CHANGES'),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _input({
    required TextEditingController controller,
    required String label,
    required IconData icon,
    TextInputType? keyboardType,
    int maxLines = 1,
  }) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 14),
      child: TextField(
        controller: controller,
        keyboardType: keyboardType,
        maxLines: maxLines,
        decoration: InputDecoration(
          labelText: label,
          prefixIcon: Icon(icon),
          border: const OutlineInputBorder(),
        ),
      ),
    );
  }
}

// ============================================================
// PROPERTY MEDIA MANAGEMENT PAGE
// ============================================================

class OwnerPropertyMediaPage extends StatefulWidget {
  final Property property;

  const OwnerPropertyMediaPage({super.key, required this.property});

  @override
  State<OwnerPropertyMediaPage> createState() => _OwnerPropertyMediaPageState();
}

class _OwnerPropertyMediaPageState extends State<OwnerPropertyMediaPage> {
  bool _uploading = false;

  Future<void> _addPhotos() async {
    if (_uploading) return;

    try {
      final picker = ImagePicker();

      final pickedFiles = await picker.pickMultiImage(imageQuality: 85);

      if (pickedFiles.isEmpty) {
        return;
      }

      setState(() {
        _uploading = true;
      });

      final existingUrls = List<String>.from(widget.property.imagePaths);

      for (final file in pickedFiles) {
        final extension = file.path.contains('.')
            ? file.path.split('.').last.toLowerCase()
            : 'jpg';

        final safeExtension = RegExp(r'^[a-zA-Z0-9]+$').hasMatch(extension)
            ? extension
            : 'jpg';

        final fileName =
            '${DateTime.now().millisecondsSinceEpoch}_${existingUrls.length}.$safeExtension';

        final storagePath = '${widget.property.id}/$fileName';

        final bytes = await file.readAsBytes();

        String contentType = 'image/jpeg';

        if (safeExtension == 'png') {
          contentType = 'image/png';
        } else if (safeExtension == 'webp') {
          contentType = 'image/webp';
        } else if (safeExtension == 'heic') {
          contentType = 'image/heic';
        } else if (safeExtension == 'heif') {
          contentType = 'image/heif';
        }

        await OpenNestStore.supabase.storage
            .from('property-images')
            .uploadBinary(
              storagePath,
              bytes,
              fileOptions: FileOptions(upsert: true, contentType: contentType),
            );

        final publicUrl = OpenNestStore.supabase.storage
            .from('property-images')
            .getPublicUrl(storagePath);

        existingUrls.add(publicUrl);
      }

      await OpenNestStore.supabase
          .from('properties')
          .update({
            'image_paths': existingUrls,
            'updated_at': DateTime.now().toIso8601String(),
          })
          .eq('id', widget.property.id);

      widget.property.imagePaths = existingUrls;

      if (!mounted) return;

      setState(() {});

      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            '${pickedFiles.length} photo${pickedFiles.length == 1 ? '' : 's'} uploaded successfully.',
          ),
        ),
      );
    } catch (e) {
      debugPrint('PROPERTY PHOTO UPLOAD ERROR: $e');

      if (!mounted) return;

      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Photo upload failed: $e'),
          backgroundColor: Colors.red,
        ),
      );
    } finally {
      if (mounted) {
        setState(() {
          _uploading = false;
        });
      }
    }
  }

  String? _storagePathFromUrl(String url) {
    try {
      final uri = Uri.parse(url);

      const marker = '/storage/v1/object/public/property-images/';

      final index = uri.path.indexOf(marker);

      if (index == -1) {
        return null;
      }

      return Uri.decodeComponent(uri.path.substring(index + marker.length));
    } catch (_) {
      return null;
    }
  }

  Future<void> _deletePhoto(String photoUrl) async {
    if (_uploading) return;

    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) {
        return AlertDialog(
          title: const Text('Delete Photo?'),
          content: const Text(
            'This photo will be removed from the property gallery.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext, false),
              child: const Text('CANCEL'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(dialogContext, true),
              child: const Text('DELETE'),
            ),
          ],
        );
      },
    );

    if (confirmed != true) return;

    try {
      final updatedUrls = List<String>.from(widget.property.imagePaths)
        ..remove(photoUrl);

      final storagePath = _storagePathFromUrl(photoUrl);

      if (storagePath != null && storagePath.isNotEmpty) {
        try {
          await OpenNestStore.supabase.storage.from('property-images').remove([
            storagePath,
          ]);
        } catch (e) {
          debugPrint('PROPERTY PHOTO STORAGE DELETE ERROR: $e');
        }
      }

      await OpenNestStore.supabase
          .from('properties')
          .update({
            'image_paths': updatedUrls,
            'updated_at': DateTime.now().toIso8601String(),
          })
          .eq('id', widget.property.id);

      widget.property.imagePaths = updatedUrls;

      if (!mounted) return;

      setState(() {});

      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Photo deleted successfully.')),
      );
    } catch (e) {
      debugPrint('PROPERTY PHOTO DELETE ERROR: $e');

      if (!mounted) return;

      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Could not delete photo: $e'),
          backgroundColor: Colors.red,
        ),
      );
    }
  }

  Widget _photoThumbnail(String path) {
    if (path.startsWith('http://') || path.startsWith('https://')) {
      return Image.network(
        path,
        width: 90,
        height: 90,
        fit: BoxFit.cover,
        errorBuilder: (_, _, _) {
          return Container(
            width: 90,
            height: 90,
            color: Colors.grey.shade200,
            child: const Icon(Icons.broken_image_outlined),
          );
        },
      );
    }

    return Image.file(
      File(path),
      width: 90,
      height: 90,
      fit: BoxFit.cover,
      errorBuilder: (_, _, _) {
        return Container(
          width: 90,
          height: 90,
          color: Colors.grey.shade200,
          child: const Icon(Icons.broken_image_outlined),
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final images = widget.property.imagePaths;
    final videos = widget.property.videoPaths;

    return Scaffold(
      appBar: AppBar(
        title: const Text(
          'Photos & Videos',
          style: TextStyle(fontWeight: FontWeight.bold),
        ),
      ),
      body: ListView(
        padding: const EdgeInsets.all(18),
        children: [
          const Text(
            'Property Photos',
            style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
          ),

          const SizedBox(height: 6),

          Text(
            'These photos will be displayed on the public apartment page.',
            style: TextStyle(color: Colors.grey.shade600),
          ),

          const SizedBox(height: 14),

          SizedBox(
            width: double.infinity,
            height: 52,
            child: FilledButton.icon(
              onPressed: _uploading ? null : _addPhotos,
              icon: _uploading
                  ? const SizedBox(
                      width: 20,
                      height: 20,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Icon(Icons.add_photo_alternate_outlined),
              label: Text(
                _uploading ? 'UPLOADING PHOTOS...' : 'ADD PHOTOS',
                style: const TextStyle(fontWeight: FontWeight.bold),
              ),
            ),
          ),

          const SizedBox(height: 18),

          if (images.isEmpty)
            Card(
              child: Padding(
                padding: const EdgeInsets.all(30),
                child: Column(
                  children: [
                    Icon(
                      Icons.photo_library_outlined,
                      size: 55,
                      color: Colors.grey.shade500,
                    ),
                    const SizedBox(height: 12),
                    const Text(
                      'No apartment photos added yet.',
                      textAlign: TextAlign.center,
                    ),
                    const SizedBox(height: 6),
                    Text(
                      'Tap ADD PHOTOS to select images from your phone.',
                      textAlign: TextAlign.center,
                      style: TextStyle(color: Colors.grey.shade600),
                    ),
                  ],
                ),
              ),
            )
          else
            ...images.map(
              (path) => Card(
                margin: const EdgeInsets.only(bottom: 10),
                clipBehavior: Clip.antiAlias,
                child: ListTile(
                  contentPadding: const EdgeInsets.all(8),
                  leading: ClipRRect(
                    borderRadius: BorderRadius.circular(8),
                    child: _photoThumbnail(path),
                  ),
                  title: const Text(
                    'Property Photo',
                    style: TextStyle(fontWeight: FontWeight.w600),
                  ),
                  subtitle: Text(
                    path.startsWith('http')
                        ? 'Uploaded to Supabase Storage'
                        : path,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                  trailing: IconButton(
                    icon: const Icon(Icons.delete_outline),
                    color: Colors.red,
                    onPressed: () => _deletePhoto(path),
                  ),
                ),
              ),
            ),

          const SizedBox(height: 20),

          const Text(
            'Property Videos',
            style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
          ),

          const SizedBox(height: 6),

          Text(
            'Videos can be connected to the property media system here.',
            style: TextStyle(color: Colors.grey.shade600),
          ),

          const SizedBox(height: 14),

          if (videos.isEmpty)
            const Card(
              child: Padding(
                padding: EdgeInsets.all(25),
                child: Text(
                  'No apartment videos added yet.',
                  textAlign: TextAlign.center,
                ),
              ),
            )
          else
            ...videos.map(
              (path) => Card(
                child: ListTile(
                  leading: const Icon(Icons.video_library_outlined),
                  title: Text(
                    path,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                  trailing: IconButton(
                    icon: const Icon(Icons.delete_outline),
                    onPressed: () {
                      setState(() {
                        videos.remove(path);
                      });
                    },
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

// ============================================================
// OWNER UNIT MANAGEMENT PAGE
// ============================================================

class OwnerUnitsManagementPage extends StatefulWidget {
  final Property property;

  const OwnerUnitsManagementPage({super.key, required this.property});

  @override
  State<OwnerUnitsManagementPage> createState() =>
      _OwnerUnitsManagementPageState();
}

class _OwnerUnitsManagementPageState extends State<OwnerUnitsManagementPage> {
  List<Apartment> get units {
    return OpenNestStore.ownerApartments
        .where((unit) => unit.propertyId == widget.property.id)
        .toList();
  }

  Future<void> _addUnit() async {
    final numberController = TextEditingController();
    final typeController = TextEditingController();
    final rentController = TextEditingController();

    String selectedStatus = 'Vacant';

    final result = await showDialog<bool>(
      context: context,
      builder: (dialogContext) {
        return StatefulBuilder(
          builder: (context, setDialogState) {
            return AlertDialog(
              title: const Text(
                'Add Unit',
                style: TextStyle(fontWeight: FontWeight.bold),
              ),
              content: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    TextField(
                      controller: numberController,
                      decoration: const InputDecoration(
                        labelText: 'Unit Number',
                        hintText: 'e.g. A101',
                        prefixIcon: Icon(Icons.tag),
                        border: OutlineInputBorder(),
                      ),
                    ),

                    const SizedBox(height: 14),

                    TextField(
                      controller: typeController,
                      decoration: const InputDecoration(
                        labelText: 'Unit Type',
                        hintText: 'e.g. 2 Bedroom',
                        prefixIcon: Icon(Icons.bed_outlined),
                        border: OutlineInputBorder(),
                      ),
                    ),

                    const SizedBox(height: 14),

                    TextField(
                      controller: rentController,
                      keyboardType: TextInputType.number,
                      decoration: const InputDecoration(
                        labelText: 'Monthly Rent',
                        hintText: 'e.g. 25000',
                        prefixIcon: Icon(Icons.payments_outlined),
                        border: OutlineInputBorder(),
                      ),
                    ),

                    const SizedBox(height: 14),

                    DropdownButtonFormField<String>(
                      initialValue: selectedStatus,
                      decoration: const InputDecoration(
                        labelText: 'Unit Status',
                        prefixIcon: Icon(Icons.circle_outlined),
                        border: OutlineInputBorder(),
                      ),
                      items: const [
                        DropdownMenuItem(
                          value: 'Vacant',
                          child: Text('Vacant'),
                        ),
                        DropdownMenuItem(
                          value: 'Occupied',
                          child: Text('Occupied'),
                        ),
                        DropdownMenuItem(
                          value: 'Maintenance',
                          child: Text('Maintenance'),
                        ),
                        DropdownMenuItem(
                          value: 'Reserved',
                          child: Text('Reserved'),
                        ),
                      ],
                      onChanged: (value) {
                        if (value != null) {
                          setDialogState(() {
                            selectedStatus = value;
                          });
                        }
                      },
                    ),
                  ],
                ),
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.pop(dialogContext, false),
                  child: const Text('CANCEL'),
                ),
                FilledButton.icon(
                  onPressed: () async {
                    final number = numberController.text.trim();
                    final type = typeController.text.trim();
                    final rent = rentController.text.trim();
                    final monthlyRent = double.tryParse(
                      rent.replaceAll(',', ''),
                    );

                    if (number.isEmpty ||
                        type.isEmpty ||
                        monthlyRent == null ||
                        !monthlyRent.isFinite ||
                        monthlyRent <= 0) {
                      ScaffoldMessenger.of(context).showSnackBar(
                        const SnackBar(
                          content: Text(
                            'Enter a unit number, type and monthly rent greater than zero.',
                          ),
                        ),
                      );
                      return;
                    }

                    final messenger = ScaffoldMessenger.of(context);
                    final navigator = Navigator.of(context);

                    try {
                      await OpenNestStore.supabase.from('units').insert({
                        'property_id': widget.property.id,
                        'unit_number': number,
                        'unit_type': type,
                        'monthly_rent': monthlyRent,
                        'rent': monthlyRent,
                        'status': selectedStatus.toLowerCase(),
                        'description': '',
                      });

                      await OpenNestStore.loadOwnerPropertiesFromSupabase();
                      if (!mounted) return;

                      navigator.pop(true);
                    } catch (e) {
                      if (!mounted) return;

                      messenger.showSnackBar(
                        SnackBar(
                          content: Text('Failed to add unit: $e'),
                          behavior: SnackBarBehavior.floating,
                        ),
                      );
                    }
                  },
                  icon: const Icon(Icons.add),
                  label: const Text('ADD UNIT'),
                ),
              ],
            );
          },
        );
      },
    );

    numberController.dispose();
    typeController.dispose();
    rentController.dispose();

    if (result == true && mounted) {
      setState(() {});
    }
  }

  Future<void> _deleteUnit(Apartment unit) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) {
        return AlertDialog(
          title: const Text('Delete Unit?'),
          content: Text(
            'Are you sure you want to delete unit ${unit.number}? '
            'This action cannot be undone.',
          ),
          actions: [
            TextButton(
              onPressed: () {
                Navigator.pop(dialogContext, false);
              },
              child: const Text('CANCEL'),
            ),
            FilledButton(
              style: FilledButton.styleFrom(backgroundColor: Colors.red),
              onPressed: () {
                Navigator.pop(dialogContext, true);
              },
              child: const Text('DELETE'),
            ),
          ],
        );
      },
    );

    if (confirmed != true) {
      return;
    }

    try {
      await OpenNestStore.supabase
          .from('units')
          .delete()
          .eq('property_id', unit.propertyId)
          .eq('unit_number', unit.number);

      await OpenNestStore.loadOwnerPropertiesFromSupabase();

      if (!mounted) return;

      setState(() {});

      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Unit ${unit.number} deleted successfully.'),
          behavior: SnackBarBehavior.floating,
        ),
      );
    } catch (e) {
      if (!mounted) return;

      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Failed to delete unit: $e'),
          behavior: SnackBarBehavior.floating,
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final propertyUnits = units;

    final occupied = propertyUnits.where((u) => u.status == 'Occupied').length;

    final vacant = propertyUnits.where((u) => u.status == 'Vacant').length;

    final maintenance = propertyUnits
        .where((u) => u.status == 'Maintenance')
        .length;

    return Scaffold(
      appBar: AppBar(
        title: const Text(
          'Manage Units',
          style: TextStyle(fontWeight: FontWeight.bold),
        ),
        actions: [
          IconButton(
            tooltip: 'Add Unit',
            onPressed: _addUnit,
            icon: const Icon(Icons.add),
          ),
        ],
      ),

      floatingActionButton: FloatingActionButton.extended(
        heroTag: 'manage_units_add_unit',
        onPressed: _addUnit,
        icon: const Icon(Icons.add),
        label: const Text('Add Unit'),
      ),

      body: ListView(
        padding: const EdgeInsets.fromLTRB(18, 18, 18, 100),
        children: [
          Text(
            widget.property.name,
            style: const TextStyle(fontSize: 23, fontWeight: FontWeight.bold),
          ),

          const SizedBox(height: 5),

          Text(
            '${propertyUnits.length} total units',
            style: TextStyle(color: Colors.grey.shade600),
          ),

          const SizedBox(height: 18),

          Row(
            children: [
              Expanded(
                child: _statusCard('Occupied', occupied, Icons.people_outline),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: _statusCard('Vacant', vacant, Icons.home_outlined),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: _statusCard(
                  'Maintenance',
                  maintenance,
                  Icons.build_outlined,
                ),
              ),
            ],
          ),

          const SizedBox(height: 22),

          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              const Text(
                'Units',
                style: TextStyle(fontSize: 20, fontWeight: FontWeight.bold),
              ),
              Text(
                '${propertyUnits.length}',
                style: TextStyle(
                  color: Colors.grey.shade600,
                  fontWeight: FontWeight.bold,
                ),
              ),
            ],
          ),

          const SizedBox(height: 12),

          ...propertyUnits.map(
            (unit) => Card(
              elevation: 0,
              margin: const EdgeInsets.only(bottom: 10),
              child: ListTile(
                contentPadding: const EdgeInsets.symmetric(
                  horizontal: 15,
                  vertical: 5,
                ),

                leading: CircleAvatar(
                  child: Text(
                    unit.number.length > 3
                        ? unit.number.substring(unit.number.length - 3)
                        : unit.number,
                    style: const TextStyle(fontSize: 11),
                  ),
                ),

                title: Text(
                  unit.number,
                  style: const TextStyle(fontWeight: FontWeight.bold),
                ),

                subtitle: Text(
                  '${unit.type} • ${unit.rent}\n'
                  '${unit.tenant.isEmpty ? 'No tenant' : unit.tenant}',
                ),

                isThreeLine: true,

                trailing: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    _statusBadge(unit.status),

                    const SizedBox(width: 5),

                    IconButton(
                      tooltip: 'Delete unit',
                      icon: const Icon(Icons.delete_outline, color: Colors.red),
                      onPressed: () => _deleteUnit(unit),
                    ),
                  ],
                ),

                onTap: () {
                  Navigator.push(
                    context,
                    MaterialPageRoute(
                      builder: (_) => OwnerEditUnitPage(unit: unit),
                    ),
                  ).then((_) {
                    if (mounted) {
                      setState(() {});
                    }
                  });
                },
              ),
            ),
          ),

          if (propertyUnits.isEmpty)
            Padding(
              padding: const EdgeInsets.all(35),
              child: Column(
                children: [
                  const Icon(Icons.home_work_outlined, size: 55),
                  const SizedBox(height: 12),
                  const Text(
                    'No units are connected to this property yet.',
                    textAlign: TextAlign.center,
                  ),
                  const SizedBox(height: 18),
                  FilledButton.icon(
                    onPressed: _addUnit,
                    icon: const Icon(Icons.add),
                    label: const Text('ADD FIRST UNIT'),
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }

  Widget _statusCard(String title, int value, IconData icon) {
    return Card(
      elevation: 0,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 13),
        child: Column(
          children: [
            Icon(icon, size: 20),
            const SizedBox(height: 6),
            Text(
              value.toString(),
              style: const TextStyle(fontSize: 21, fontWeight: FontWeight.bold),
            ),
            Text(
              title,
              style: const TextStyle(fontSize: 10),
              textAlign: TextAlign.center,
            ),
          ],
        ),
      ),
    );
  }

  Widget _statusBadge(String status) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 6),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(20),
        color: Colors.grey.shade200,
      ),
      child: Text(
        status,
        style: const TextStyle(fontSize: 10, fontWeight: FontWeight.bold),
      ),
    );
  }
}

// ============================================================
// OWNER EDIT UNIT PAGE
// ============================================================

class OwnerEditUnitPage extends StatefulWidget {
  final Apartment unit;

  const OwnerEditUnitPage({super.key, required this.unit});

  @override
  State<OwnerEditUnitPage> createState() => _OwnerEditUnitPageState();
}

class _OwnerEditUnitPageState extends State<OwnerEditUnitPage> {
  late final TextEditingController numberController;
  late final TextEditingController typeController;
  late final TextEditingController rentController;
  late String selectedStatus;
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    numberController = TextEditingController(text: widget.unit.number);
    typeController = TextEditingController(text: widget.unit.type);
    rentController = TextEditingController(
      text: widget.unit.rent.replaceAll('KSh ', '').replaceAll(',', ''),
    );
    selectedStatus = widget.unit.status;
  }

  @override
  void dispose() {
    numberController.dispose();
    typeController.dispose();
    rentController.dispose();
    super.dispose();
  }

  Future<void> saveUnit() async {
    final number = numberController.text.trim();
    final type = typeController.text.trim();
    final monthlyRent = double.tryParse(
      rentController.text.trim().replaceAll(',', ''),
    );

    if (number.isEmpty || type.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Enter the unit number and type.')),
      );
      return;
    }
    if (monthlyRent == null ||
        !monthlyRent.isFinite ||
        monthlyRent <= 0) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Enter a monthly rent greater than zero.')),
      );
      return;
    }

    setState(() => _saving = true);
    try {
      final values = {
        'unit_number': number,
        'unit_type': type,
        'monthly_rent': monthlyRent,
        'rent': monthlyRent,
        'status': selectedStatus.toLowerCase(),
      };

      if (widget.unit.id.isNotEmpty) {
        await OpenNestStore.supabase
            .from('units')
            .update(values)
            .eq('id', widget.unit.id);
      } else {
        await OpenNestStore.supabase
            .from('units')
            .update(values)
            .eq('property_id', widget.unit.propertyId)
            .eq('unit_number', widget.unit.number);
      }

      widget.unit.number = number;
      widget.unit.type = type;
      widget.unit.rent = monthlyRent.toString();
      widget.unit.status = selectedStatus;

      await OpenNestStore.loadOwnerPropertiesFromSupabase();
      if (!mounted) return;
      Navigator.pop(context, true);
    } catch (error) {
      if (!mounted) return;
      setState(() => _saving = false);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Could not update unit: $error')),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Text(
          'Edit ${widget.unit.number}',
          style: const TextStyle(fontWeight: FontWeight.bold),
        ),
      ),
      body: ListView(
        padding: const EdgeInsets.all(20),
        children: [
          TextField(
            controller: numberController,
            decoration: const InputDecoration(
              labelText: 'Unit Number',
              prefixIcon: Icon(Icons.tag),
              border: OutlineInputBorder(),
            ),
          ),
          const SizedBox(height: 14),
          TextField(
            controller: typeController,
            decoration: const InputDecoration(
              labelText: 'Unit Type',
              prefixIcon: Icon(Icons.bed_outlined),
              border: OutlineInputBorder(),
            ),
          ),
          const SizedBox(height: 14),
          TextField(
            controller: rentController,
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            decoration: const InputDecoration(
              labelText: 'Monthly rent',
              prefixIcon: Icon(Icons.payments_outlined),
              helperText: 'Changes update the upcoming subscription calculation.',
              border: OutlineInputBorder(),
            ),
          ),
          const SizedBox(height: 14),
          DropdownButtonFormField<String>(
            initialValue: selectedStatus,
            decoration: const InputDecoration(
              labelText: 'Unit Status',
              prefixIcon: Icon(Icons.circle_outlined),
              border: OutlineInputBorder(),
            ),
            items: const [
              DropdownMenuItem(value: 'Vacant', child: Text('Vacant')),
              DropdownMenuItem(value: 'Occupied', child: Text('Occupied')),
              DropdownMenuItem(value: 'Maintenance', child: Text('Maintenance')),
              DropdownMenuItem(value: 'Reserved', child: Text('Reserved')),
            ],
            onChanged: _saving
                ? null
                : (value) {
                    if (value != null) setState(() => selectedStatus = value);
                  },
          ),
          const SizedBox(height: 25),
          SizedBox(
            width: double.infinity,
            child: FilledButton.icon(
              onPressed: _saving ? null : saveUnit,
              icon: _saving
                  ? const SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Icon(Icons.save_outlined),
              label: Text(_saving ? 'Saving…' : 'SAVE UNIT'),
            ),
          ),
        ],
      ),
    );
  }
}

// APARTMENTS SCREEN
// ============================================================

// ============================================================
// PUBLIC PROPERTY DETAILS PAGE
// ============================================================

class PublicPropertyDetailsPage extends StatefulWidget {
  final Property property;

  const PublicPropertyDetailsPage({super.key, required this.property});

  @override
  State<PublicPropertyDetailsPage> createState() =>
      _PublicPropertyDetailsPageState();
}

class _PublicPropertyDetailsPageState extends State<PublicPropertyDetailsPage> {
  bool _bookingSubmitting = false;
  bool _openingChat = false;
  final PageController _pageController = PageController();

  int _currentPhoto = 0;
  late List<String> _photos;

  // Fallback photos used only when the owner has not uploaded
  // property photos yet.
  static const List<String> _fallbackPhotos = [
    'https://images.unsplash.com/photo-1600585154340-be6161a56a0c',
    'https://images.unsplash.com/photo-1600607687939-ce8a6c25118c',
    'https://images.unsplash.com/photo-1600566753190-17f0baa2a6c3',
    'https://images.unsplash.com/photo-1600047509807-ba8f99d2cdde',
    'https://images.unsplash.com/photo-1600585154526-990dced4db0d',
  ];

  @override
  void initState() {
    super.initState();

    final uploadedPhotos = widget.property.imagePaths
        .where((photo) => photo.trim().isNotEmpty)
        .toList();

    if (uploadedPhotos.isNotEmpty) {
      _photos = List<String>.from(uploadedPhotos)..shuffle();
    } else {
      _photos = List<String>.from(_fallbackPhotos)..shuffle();
    }
  }

  @override
  void dispose() {
    _pageController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final property = widget.property;

    final units = OpenNestStore.apartments
        .where((unit) => unit.propertyId == property.id)
        .toList();

    final availableUnits = units
        .where((unit) => unit.status.toLowerCase() == 'vacant')
        .toList();

    return Scaffold(
      backgroundColor: Theme.of(context).colorScheme.surface,
      body: CustomScrollView(
        slivers: [
          SliverAppBar(
            expandedHeight: 330,
            pinned: true,
            backgroundColor: Theme.of(context).colorScheme.primary,
            foregroundColor: Colors.white,
            title: const Text(
              'Apartment Details',
              style: TextStyle(fontWeight: FontWeight.bold),
            ),
            flexibleSpace: FlexibleSpaceBar(background: _photoGallery()),
          ),

          SliverToBoxAdapter(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(20, 22, 20, 35),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  // PROPERTY NAME
                  Text(
                    property.name.trim().isEmpty ? 'Apartment' : property.name,
                    style: const TextStyle(
                      fontSize: 28,
                      fontWeight: FontWeight.w800,
                      height: 1.15,
                    ),
                  ),

                  const SizedBox(height: 12),

                  // LOCATION
                  if (property.location.trim().isNotEmpty)
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Icon(
                          Icons.location_on_rounded,
                          size: 21,
                          color: Theme.of(context).colorScheme.primary,
                        ),
                        const SizedBox(width: 7),
                        Expanded(
                          child: Text(
                            property.location,
                            style: TextStyle(
                              fontSize: 15,
                              color: Theme.of(context).colorScheme.onSurfaceVariant,
                              height: 1.4,
                            ),
                          ),
                        ),
                      ],
                    ),

                  if (property.address.trim().isNotEmpty) ...[
                    const SizedBox(height: 3),
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Icon(
                          Icons.home_outlined,
                          size: 20,
                          color: Theme.of(context).colorScheme.onSurfaceVariant,
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            property.address,
                            style: TextStyle(
                              fontSize: 14,
                              color: Theme.of(context).colorScheme.onSurfaceVariant,
                              height: 1.4,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ],

                  const SizedBox(height: 22),

                  // QUICK PROPERTY STATS
                  Row(
                    children: [
                      Expanded(
                        child: _statCard(
                          icon: Icons.apartment_rounded,
                          value: '${units.length}',
                          label: 'Total Units',
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: _statCard(
                          icon: Icons.check_circle_rounded,
                          value: '${availableUnits.length}',
                          label: 'Available',
                        ),
                      ),
                    ],
                  ),

                  const SizedBox(height: 28),

                  // ABOUT
                  const Text(
                    'About this apartment',
                    style: TextStyle(fontSize: 20, fontWeight: FontWeight.w800),
                  ),

                  const SizedBox(height: 10),

                  Text(
                    property.description.trim().isEmpty
                        ? 'This apartment offers comfortable living spaces in a convenient location. Contact the landlord to learn more about availability and the available units.'
                        : property.description,
                    style: TextStyle(
                      color: Theme.of(context).colorScheme.onSurfaceVariant,
                      height: 1.6,
                      fontSize: 14.5,
                    ),
                  ),

                  const SizedBox(height: 28),

                  // AVAILABLE UNITS
                  Row(
                    children: [
                      const Expanded(
                        child: Text(
                          'Available Units',
                          style: TextStyle(
                            fontSize: 20,
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                      ),
                      Text(
                        '${availableUnits.length} available',
                        style: TextStyle(
                          color: Theme.of(context).colorScheme.primary,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                    ],
                  ),

                  const SizedBox(height: 12),

                  if (availableUnits.isEmpty)
                    Container(
                      width: double.infinity,
                      padding: const EdgeInsets.all(18),
                      decoration: BoxDecoration(
                        color: Theme.of(context).colorScheme.surfaceContainerHighest,
                        borderRadius: BorderRadius.circular(16),
                      ),
                      child: Row(
                        children: [
                          Icon(Icons.info_outline, color: Colors.grey),
                          SizedBox(width: 10),
                          Expanded(
                            child: Text(
                              'There are currently no vacant units in this apartment.',
                              style: TextStyle(color: Theme.of(context).colorScheme.onSurfaceVariant),
                            ),
                          ),
                        ],
                      ),
                    )
                  else
                    ...availableUnits.map(_publicUnitCard),

                  const SizedBox(height: 30),

                  // LOCATION + BOOKING ACTIONS
                  Row(
                    children: [
                      Expanded(
                        child: OutlinedButton.icon(
                          onPressed: _showPropertyLocation,
                          icon: const Icon(Icons.location_on_rounded),
                          label: const Text(
                            'SEE LOCATION',
                            style: TextStyle(fontWeight: FontWeight.bold),
                          ),
                          style: OutlinedButton.styleFrom(
                            padding: const EdgeInsets.symmetric(vertical: 16),
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(14),
                            ),
                          ),
                        ),
                      ),

                      const SizedBox(width: 12),

                      Expanded(
                        child: FilledButton.icon(
                          onPressed: availableUnits.isEmpty
                              ? null
                              : _openBookingForm,
                          icon: const Icon(Icons.calendar_month_rounded),
                          label: const Text(
                            'BOOK NOW',
                            style: TextStyle(fontWeight: FontWeight.bold),
                          ),
                          style: FilledButton.styleFrom(
                            padding: const EdgeInsets.symmetric(vertical: 16),
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(14),
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  SizedBox(
                    width: double.infinity,
                    child: OutlinedButton.icon(
                      onPressed: _openingChat ? null : _messageLandlord,
                      icon: _openingChat
                          ? const SizedBox(
                              width: 18,
                              height: 18,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            )
                          : const Icon(Icons.chat_bubble_outline_rounded),
                      label: const Text(
                        'MESSAGE LANDLORD',
                        style: TextStyle(fontWeight: FontWeight.bold),
                      ),
                      style: OutlinedButton.styleFrom(
                        padding: const EdgeInsets.symmetric(vertical: 16),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(14),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _photoGallery() {
    return Stack(
      fit: StackFit.expand,
      children: [
        PageView.builder(
          controller: _pageController,
          itemCount: _photos.length,
          onPageChanged: (index) {
            if (!mounted) return;

            setState(() {
              _currentPhoto = index;
            });
          },
          itemBuilder: (context, index) {
            final photo = _photos[index];

            // Owner-uploaded images are local files.
            if (!photo.startsWith('http://') && !photo.startsWith('https://')) {
              return Image.file(
                File(photo),
                fit: BoxFit.cover,
                errorBuilder: (_, _, _) {
                  return _photoFallback();
                },
              );
            }

            // Fallback/network images.
            return Image.network(
              photo,
              fit: BoxFit.cover,
              errorBuilder: (_, _, _) {
                return _photoFallback();
              },
            );
          },
        ),

        // DARK GRADIENT OVER PHOTO
        Positioned(
          left: 0,
          right: 0,
          bottom: 0,
          height: 110,
          child: IgnorePointer(
            child: DecoratedBox(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: [
                    Colors.transparent,
                    Colors.black.withValues(alpha: 0.65),
                  ],
                ),
              ),
            ),
          ),
        ),

        // PHOTO COUNTER
        Positioned(
          right: 16,
          bottom: 18,
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 7),
            decoration: BoxDecoration(
              color: Colors.black.withValues(alpha: 0.55),
              borderRadius: BorderRadius.circular(20),
            ),
            child: Text(
              '${_currentPhoto + 1} / ${_photos.length}',
              style: const TextStyle(
                color: Colors.white,
                fontSize: 12,
                fontWeight: FontWeight.bold,
              ),
            ),
          ),
        ),

        // DOT INDICATORS
        Positioned(
          left: 16,
          bottom: 20,
          child: Row(
            children: List.generate(_photos.length > 7 ? 7 : _photos.length, (
              index,
            ) {
              final active = index == _currentPhoto;

              return AnimatedContainer(
                duration: const Duration(milliseconds: 200),
                margin: const EdgeInsets.only(right: 5),
                width: active ? 20 : 7,
                height: 7,
                decoration: BoxDecoration(
                  color: active ? Colors.white : Colors.white54,
                  borderRadius: BorderRadius.circular(10),
                ),
              );
            }),
          ),
        ),
      ],
    );
  }

  Widget _photoFallback() {
    return Container(
      color: const Color(0xFF0B3D2E),
      child: const Center(
        child: Icon(Icons.apartment_rounded, color: Colors.white, size: 75),
      ),
    );
  }

  Widget _statCard({
    required IconData icon,
    required String value,
    required String label,
  }) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 16),
      decoration: BoxDecoration(
        color: Theme.of(context).colorScheme.primary.withValues(alpha: 0.07),
        borderRadius: BorderRadius.circular(16),
      ),
      child: Row(
        children: [
          Icon(icon, color: Theme.of(context).colorScheme.primary, size: 25),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  value,
                  style: const TextStyle(
                    fontSize: 18,
                    fontWeight: FontWeight.w800,
                  ),
                ),
                Text(
                  label,
                  style: TextStyle(fontSize: 11, color: Theme.of(context).colorScheme.onSurfaceVariant),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _publicUnitCard(Apartment unit) {
    return Card(
      elevation: 0,
      margin: const EdgeInsets.only(bottom: 10),
      color: Theme.of(context).colorScheme.surfaceContainerLow,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      child: Padding(
        padding: const EdgeInsets.all(15),
        child: Row(
          children: [
            Container(
              width: 48,
              height: 48,
              decoration: BoxDecoration(
                color: Theme.of(context).colorScheme.primary
                    .withValues(alpha: 0.10),
                borderRadius: BorderRadius.circular(13),
              ),
              child: Icon(
                Icons.home_outlined,
                color: Theme.of(context).colorScheme.primary,
              ),
            ),

            const SizedBox(width: 12),

            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Unit ${unit.number}',
                    style: const TextStyle(
                      fontWeight: FontWeight.bold,
                      fontSize: 15,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    unit.type,
                    style: TextStyle(color: Theme.of(context).colorScheme.onSurfaceVariant, fontSize: 13),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    unit.rent,
                    style: TextStyle(
                      color: Theme.of(context).colorScheme.primary,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                ],
              ),
            ),

            Container(
              padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 6),
              decoration: BoxDecoration(
                color: Theme.of(context).colorScheme.tertiaryContainer,
                borderRadius: BorderRadius.circular(20),
              ),
              child: Text(
                'Available',
                style: TextStyle(
                  color: Theme.of(context).colorScheme.onTertiaryContainer,
                  fontSize: 11,
                  fontWeight: FontWeight.bold,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  void _openBookingForm() {
    _showBookingDialog();
  }

  Future<void> _messageLandlord() async {
    final user = OpenNestStore.supabase.auth.currentUser;
    if (user == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Sign in to message this property\'s landlord.'),
          behavior: SnackBarBehavior.floating,
        ),
      );
      await Navigator.push(
        context,
        MaterialPageRoute(builder: (_) => const JUMAALoginPage()),
      );
      return;
    }

    if (_openingChat) return;
    setState(() => _openingChat = true);

    try {
      // This server-side directory returns only contacts the signed-in
      // account is permitted to message for this specific property.
      final response = await OpenNestStore.supabase.rpc(
        'get_messaging_contacts',
        params: {'p_property_id': widget.property.id},
      );
      final contacts = List<Map<String, dynamic>>.from(response);
      final landlord = contacts.cast<Map<String, dynamic>?>().firstWhere(
        (contact) =>
            contact?['role']?.toString().trim().toLowerCase() == 'landlord' &&
            contact?['can_chat'] == true,
        orElse: () => null,
      );

      final landlordId = landlord?['profile_id']?.toString() ?? '';
      if (landlordId.isEmpty) {
        throw Exception(
          'This account is not permitted to message the landlord for this property.',
        );
      }

      if (!mounted) return;
      await Navigator.push(
        context,
        MaterialPageRoute(
          builder: (_) => ChatScreen(
            propertyId: widget.property.id,
            landlordId: landlordId,
            otherUserName:
                landlord?['display_name']?.toString() ?? 'Landlord',
          ),
        ),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            e.toString().replaceFirst('Exception: ', ''),
          ),
          behavior: SnackBarBehavior.floating,
        ),
      );
    } finally {
      if (mounted) setState(() => _openingChat = false);
    }
  }

  Future<void> _showPropertyLocation() async {
    final property = widget.property;
    final latitude = property.latitude;
    final longitude = property.longitude;

    if (latitude == null || longitude == null) {
      if (!mounted) return;

      final areaParts = <String>[
        property.location.trim(),
        property.subcounty.trim(),
        property.county.trim(),
      ].where((part) => part.isNotEmpty).toList();

      final areaLabel = areaParts.isEmpty
          ? 'Location not specified'
          : areaParts.join(', ');

      await showModalBottomSheet<void>(
        context: context,
        backgroundColor: Colors.transparent,
        builder: (sheetContext) {
          return Container(
            padding: const EdgeInsets.fromLTRB(20, 20, 20, 28),
            decoration: BoxDecoration(
              color: Theme.of(context).colorScheme.surface,
              borderRadius: BorderRadius.vertical(top: Radius.circular(25)),
            ),
            child: SafeArea(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Container(
                        padding: const EdgeInsets.all(10),
                        decoration: BoxDecoration(
                          color: Theme.of(context).colorScheme.primary
                              .withValues(alpha: 0.1),
                          shape: BoxShape.circle,
                        ),
                        child: Icon(
                          Icons.location_on_rounded,
                          color: Theme.of(context).colorScheme.primary,
                        ),
                      ),
                      const SizedBox(width: 12),
                      const Expanded(
                        child: Text(
                          'Property Area',
                          style: TextStyle(
                            fontSize: 21,
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                      ),
                      IconButton(
                        onPressed: () => Navigator.pop(sheetContext),
                        icon: const Icon(Icons.close),
                      ),
                    ],
                  ),
                  const SizedBox(height: 18),
                  Text(
                    property.name,
                    style: const TextStyle(
                      fontSize: 18,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  const SizedBox(height: 10),
                  Container(
                    width: double.infinity,
                    padding: const EdgeInsets.all(16),
                    decoration: BoxDecoration(
                      color: Theme.of(context).colorScheme.surfaceContainerHighest,
                      borderRadius: BorderRadius.circular(16),
                    ),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Icon(Icons.place_rounded),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Text(
                            areaLabel,
                            style: const TextStyle(
                              fontSize: 16,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 14),
                  Text('This is the general area provided for this property. '
                    'An exact GPS location has not been provided by the property owner.',
                    style: TextStyle(color: Theme.of(context).colorScheme.onSurfaceVariant, fontSize: 13),
                  ),
                  const SizedBox(height: 18),
                  SizedBox(
                    width: double.infinity,
                    child: FilledButton.icon(
                      onPressed: () async {
                        final mapsUrl = Uri.parse(
                          'https://www.google.com/maps/dir/?api=1'
                          '&destination=${Uri.encodeComponent(areaLabel)}'
                          '&travelmode=driving',
                        );

                        final launched = await launchUrl(
                          mapsUrl,
                          mode: LaunchMode.externalApplication,
                        );

                        if (!launched && sheetContext.mounted) {
                          ScaffoldMessenger.of(sheetContext).showSnackBar(
                            const SnackBar(
                              content: Text('Could not open Google Maps.'),
                              behavior: SnackBarBehavior.floating,
                            ),
                          );
                        }
                      },
                      icon: const Icon(Icons.map_rounded),
                      label: const Text(
                        'OPEN AREA IN MAPS',
                        style: TextStyle(fontWeight: FontWeight.bold),
                      ),
                      style: FilledButton.styleFrom(
                        padding: const EdgeInsets.symmetric(vertical: 16),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(14),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          );
        },
      );

      return;
    }

    try {
      final serviceEnabled = await Geolocator.isLocationServiceEnabled();

      if (!serviceEnabled) {
        if (!mounted) return;

        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text(
              'Please turn on Location/GPS to find the route to this apartment.',
            ),
            behavior: SnackBarBehavior.floating,
          ),
        );
        return;
      }

      LocationPermission permission = await Geolocator.checkPermission();

      if (permission == LocationPermission.denied) {
        permission = await JumaaPermissionService.instance.requestLocation();
      }

      if (permission == LocationPermission.denied) {
        if (!mounted) return;

        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Location permission was denied.'),
            behavior: SnackBarBehavior.floating,
          ),
        );
        return;
      }

      if (permission == LocationPermission.deniedForever) {
        if (!mounted) return;

        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text(
              'Location permission is permanently denied. Enable it in app settings.',
            ),
            behavior: SnackBarBehavior.floating,
          ),
        );
        return;
      }

      final position = await Geolocator.getCurrentPosition(
        locationSettings: const LocationSettings(
          accuracy: LocationAccuracy.high,
        ),
      );

      // Calculate straight-line distance only for the quick preview.
      // The actual road route and travel time are calculated by Google Maps.
      final distanceMeters = Geolocator.distanceBetween(
        position.latitude,
        position.longitude,
        latitude,
        longitude,
      );

      final distanceText = distanceMeters >= 1000
          ? '${(distanceMeters / 1000).toStringAsFixed(1)} km'
          : '${distanceMeters.round()} m';

      if (!mounted) return;

      await showModalBottomSheet<void>(
        context: context,
        backgroundColor: Colors.transparent,
        builder: (sheetContext) {
          return Container(
            padding: const EdgeInsets.fromLTRB(20, 20, 20, 28),
            decoration: BoxDecoration(
              color: Theme.of(context).colorScheme.surface,
              borderRadius: BorderRadius.vertical(top: Radius.circular(25)),
            ),
            child: SafeArea(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Container(
                        padding: const EdgeInsets.all(10),
                        decoration: BoxDecoration(
                          color: Theme.of(context).colorScheme.primary
                              .withValues(alpha: 0.1),
                          shape: BoxShape.circle,
                        ),
                        child: Icon(
                          Icons.location_on_rounded,
                          color: Theme.of(context).colorScheme.primary,
                        ),
                      ),
                      const SizedBox(width: 12),
                      const Expanded(
                        child: Text(
                          'Your Route',
                          style: TextStyle(
                            fontSize: 21,
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                      ),
                      IconButton(
                        onPressed: () => Navigator.pop(sheetContext),
                        icon: const Icon(Icons.close),
                      ),
                    ],
                  ),

                  const SizedBox(height: 18),

                  Text(
                    property.name,
                    style: const TextStyle(
                      fontSize: 18,
                      fontWeight: FontWeight.w700,
                    ),
                  ),

                  const SizedBox(height: 6),

                  Text(
                    '${property.location}, ${property.subcounty}, ${property.county}',
                    style: TextStyle(color: Theme.of(context).colorScheme.onSurfaceVariant, fontSize: 14),
                  ),

                  const SizedBox(height: 18),

                  Container(
                    width: double.infinity,
                    padding: const EdgeInsets.all(16),
                    decoration: BoxDecoration(
                      color: Theme.of(context).colorScheme.surfaceContainerHighest,
                      borderRadius: BorderRadius.circular(16),
                    ),
                    child: Column(
                      children: [
                        Row(
                          children: [
                            const Icon(Icons.my_location_rounded),
                            const SizedBox(width: 12),
                            const Expanded(
                              child: Text(
                                'Your current location',
                                style: TextStyle(fontWeight: FontWeight.w600),
                              ),
                            ),
                            const Icon(Icons.arrow_forward_rounded, size: 20),
                            const SizedBox(width: 8),
                            const Icon(Icons.home_rounded),
                          ],
                        ),

                        const SizedBox(height: 14),

                        Row(
                          children: [
                            const Icon(Icons.straighten_rounded),
                            const SizedBox(width: 12),
                            Text(
                              'Approx. distance',
                              style: TextStyle(color: Theme.of(context).colorScheme.onSurfaceVariant),
                            ),
                            const Spacer(),
                            Text(
                              distanceText,
                              style: const TextStyle(
                                fontSize: 18,
                                fontWeight: FontWeight.w800,
                              ),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),

                  const SizedBox(height: 10),

                  Text('Google Maps will calculate the actual road route, '
                    'driving distance and travel time from your current '
                    'location to this apartment.',
                    style: TextStyle(color: Theme.of(context).colorScheme.onSurfaceVariant, fontSize: 13),
                  ),

                  const SizedBox(height: 18),

                  SizedBox(
                    width: double.infinity,
                    child: FilledButton.icon(
                      onPressed: () async {
                        final mapsUrl = Uri.parse(
                          'https://www.google.com/maps/dir/?api=1'
                          '&origin=${position.latitude},${position.longitude}'
                          '&destination=$latitude,$longitude'
                          '&travelmode=driving',
                        );

                        final launched = await launchUrl(
                          mapsUrl,
                          mode: LaunchMode.externalApplication,
                        );

                        if (!launched && sheetContext.mounted) {
                          ScaffoldMessenger.of(sheetContext).showSnackBar(
                            const SnackBar(
                              content: Text('Could not open Google Maps.'),
                              behavior: SnackBarBehavior.floating,
                            ),
                          );
                        }
                      },
                      icon: const Icon(Icons.directions_rounded),
                      label: const Text(
                        'SHOW ROUTE TO APARTMENT',
                        style: TextStyle(fontWeight: FontWeight.bold),
                      ),
                      style: FilledButton.styleFrom(
                        padding: const EdgeInsets.symmetric(vertical: 16),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(14),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          );
        },
      );
    } catch (e) {
      if (!mounted) return;

      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Could not determine your location: $e'),
          behavior: SnackBarBehavior.floating,
        ),
      );
    }
  }

  void _showBookingDialog() {
    final property = widget.property;

    final nameController = TextEditingController();
    final emailController = TextEditingController();
    final phoneController = TextEditingController();
    final messageController = TextEditingController();

    final availableUnits = OpenNestStore.apartments
        .where(
          (unit) =>
              unit.propertyId == property.id &&
              unit.status.toLowerCase() == 'vacant',
        )
        .toList();

    String? selectedUnit = availableUnits.isNotEmpty
        ? availableUnits.first.number
        : null;

    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (sheetContext) {
        return StatefulBuilder(
          builder: (context, setModalState) {
            return Padding(
              padding: EdgeInsets.only(
                bottom: MediaQuery.of(context).viewInsets.bottom,
              ),
              child: Container(
                constraints: const BoxConstraints(maxHeight: 720),
                decoration: BoxDecoration(
                  color: Theme.of(context).colorScheme.surface,
                  borderRadius: BorderRadius.vertical(top: Radius.circular(25)),
                ),
                child: SingleChildScrollView(
                  padding: const EdgeInsets.fromLTRB(20, 22, 20, 25),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          const Expanded(
                            child: Text(
                              'Book Now',
                              style: TextStyle(
                                fontSize: 24,
                                fontWeight: FontWeight.w800,
                              ),
                            ),
                          ),
                          IconButton(
                            onPressed: () => Navigator.pop(sheetContext),
                            icon: const Icon(Icons.close),
                          ),
                        ],
                      ),

                      Text(
                        property.name,
                        style: TextStyle(
                          color: Theme.of(context).colorScheme.onSurfaceVariant,
                          fontSize: 14,
                        ),
                      ),

                      const SizedBox(height: 20),

                      TextField(
                        controller: nameController,
                        textCapitalization: TextCapitalization.words,
                        decoration: const InputDecoration(
                          labelText: 'Full Name',
                          prefixIcon: Icon(Icons.person_outline),
                        ),
                      ),

                      const SizedBox(height: 12),

                      TextField(
                        controller: emailController,
                        keyboardType: TextInputType.emailAddress,
                        decoration: const InputDecoration(
                          labelText: 'Email Address',
                          prefixIcon: Icon(Icons.email_outlined),
                        ),
                      ),

                      const SizedBox(height: 12),

                      TextField(
                        controller: phoneController,
                        keyboardType: TextInputType.phone,
                        decoration: const InputDecoration(
                          labelText: 'Phone Number',
                          prefixIcon: Icon(Icons.phone_outlined),
                        ),
                      ),

                      const SizedBox(height: 12),

                      if (availableUnits.isNotEmpty)
                        DropdownButtonFormField<String>(
                          initialValue: selectedUnit,
                          decoration: const InputDecoration(
                            labelText: 'Preferred Unit',
                            prefixIcon: Icon(Icons.home_outlined),
                          ),
                          items: availableUnits.map((unit) {
                            return DropdownMenuItem<String>(
                              value: unit.number,
                              child: Text(
                                '${unit.number} • ${unit.type} • ${unit.rent}',
                              ),
                            );
                          }).toList(),
                          onChanged: (value) {
                            setModalState(() {
                              selectedUnit = value;
                            });
                          },
                        ),

                      const SizedBox(height: 12),

                      TextField(
                        controller: messageController,
                        maxLines: 3,
                        decoration: const InputDecoration(
                          labelText: 'Message (optional)',
                          alignLabelWithHint: true,
                          prefixIcon: Icon(Icons.message_outlined),
                        ),
                      ),

                      const SizedBox(height: 20),

                      SizedBox(
                        width: double.infinity,
                        child: FilledButton.icon(
                          onPressed: _bookingSubmitting
                              ? null
                              : () async {
                                  if (nameController.text.trim().isEmpty ||
                                      emailController.text.trim().isEmpty ||
                                      phoneController.text.trim().isEmpty) {
                                    ScaffoldMessenger.of(context).showSnackBar(
                                      const SnackBar(
                                        content: Text(
                                          'Please enter your name, email and phone number.',
                                        ),
                                      ),
                                    );
                                    return;
                                  }

                                  if (selectedUnit == null ||
                                      selectedUnit!.trim().isEmpty) {
                                    ScaffoldMessenger.of(context).showSnackBar(
                                      const SnackBar(
                                        content: Text(
                                          'Please select a vacant unit.',
                                        ),
                                      ),
                                    );
                                    return;
                                  }

                                  final selectedApartment = availableUnits
                                      .firstWhere(
                                        (unit) => unit.number == selectedUnit,
                                        orElse: () => availableUnits.first,
                                      );

                                  try {
                                    setState(() {
                                      _bookingSubmitting = true;
                                    });

                                    final bookingService = BookingService();

                                    debugPrint(
                                      'BOOKING UI: submitting booking request...',
                                    );

                                    await bookingService.createBooking(
                                      propertyId: property.id,
                                      unitId: selectedApartment.id,
                                      fullName: nameController.text,
                                      email: emailController.text,
                                      phone: phoneController.text,
                                      message: messageController.text,
                                    );

                                    if (!context.mounted) return;

                                    Navigator.pop(sheetContext);

                                    ScaffoldMessenger.of(context).showSnackBar(
                                      const SnackBar(
                                        content: Text(
                                          'Your booking request has been successfully submitted. '
                                          'You will receive a notification via email once the landlord responds.',
                                        ),
                                        behavior: SnackBarBehavior.floating,
                                      ),
                                    );
                                  } catch (e, stackTrace) {
                                    debugPrint('BOOKING UI ERROR: $e');
                                    debugPrint('BOOKING UI STACK: $stackTrace');

                                    if (context.mounted) {
                                      setState(() {
                                        _bookingSubmitting = false;
                                      });
                                    }

                                    if (!context.mounted) return;

                                    ScaffoldMessenger.of(context).showSnackBar(
                                      SnackBar(
                                        content: Text(
                                          'Failed to submit booking request: $e',
                                        ),
                                        behavior: SnackBarBehavior.floating,
                                      ),
                                    );
                                  }
                                },
                          icon: const Icon(Icons.send_rounded),
                          label: const Text(
                            'SUBMIT BOOKING REQUEST',
                            style: TextStyle(fontWeight: FontWeight.bold),
                          ),
                          style: FilledButton.styleFrom(
                            padding: const EdgeInsets.symmetric(vertical: 16),
                          ),
                        ),
                      ),

                      const SizedBox(height: 8),

                      Center(
                        child: Text(
                          'The landlord will review your booking request.',
                          style: TextStyle(color: Theme.of(context).colorScheme.onSurfaceVariant, fontSize: 12),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            );
          },
        );
      },
    );
  }
}

class ManageApartmentsPage extends StatefulWidget {
  const ManageApartmentsPage({super.key});

  @override
  State<ManageApartmentsPage> createState() => _ManageApartmentsPageState();
}

class _ManageApartmentsPageState extends State<ManageApartmentsPage> {
  String _searchQuery = '';

  List<Property> get _properties => OpenNestStore.ownerProperties;

  List<Apartment> _unitsForProperty(String propertyId) {
    return OpenNestStore.ownerApartments
        .where((unit) => unit.propertyId == propertyId)
        .toList();
  }

  void _refresh() {
    setState(() {});
  }

  void _openProperty(Property property) {
    Navigator.push(
      context,
      MaterialPageRoute(builder: (_) => ManagePropertyPage(property: property)),
    ).then((_) => _refresh());
  }

  @override
  Widget build(BuildContext context) {
    final query = _searchQuery.trim().toLowerCase();

    final properties = _properties.where((property) {
      if (query.isEmpty) {
        return true;
      }

      return property.name.toLowerCase().contains(query) ||
          property.location.toLowerCase().contains(query) ||
          property.address.toLowerCase().contains(query);
    }).toList();

    final totalUnits = OpenNestStore.ownerApartments.length;
    final vacantUnits = OpenNestStore.ownerApartments
        .where((unit) => unit.status == 'Vacant')
        .length;
    final occupiedUnits = OpenNestStore.ownerApartments
        .where((unit) => unit.status == 'Occupied')
        .length;

    return Scaffold(
      appBar: AppBar(
        title: const Text(
          'Manage Apartments',
          style: TextStyle(fontWeight: FontWeight.bold),
        ),
      ),
      body: RefreshIndicator(
        onRefresh: () async => _refresh(),
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            TextField(
              onChanged: (value) {
                setState(() {
                  _searchQuery = value;
                });
              },
              decoration: InputDecoration(
                hintText: 'Search apartments...',
                prefixIcon: const Icon(Icons.search),
                suffixIcon: _searchQuery.isEmpty
                    ? null
                    : IconButton(
                        icon: const Icon(Icons.clear),
                        onPressed: () {
                          setState(() {
                            _searchQuery = '';
                          });
                        },
                      ),
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(14),
                ),
              ),
            ),

            const SizedBox(height: 16),

            Row(
              children: [
                Expanded(
                  child: _summaryCard(
                    'Properties',
                    _properties.length.toString(),
                    Icons.apartment_outlined,
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: _summaryCard(
                    'Units',
                    totalUnits.toString(),
                    Icons.home_outlined,
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: _summaryCard(
                    'Vacant',
                    vacantUnits.toString(),
                    Icons.check_circle_outline,
                  ),
                ),
              ],
            ),

            const SizedBox(height: 8),

            Card(
              elevation: 0,
              child: ListTile(
                leading: const Icon(Icons.people_outline),
                title: const Text('Occupied Units'),
                trailing: Text(
                  occupiedUnits.toString(),
                  style: const TextStyle(
                    fontSize: 18,
                    fontWeight: FontWeight.bold,
                  ),
                ),
              ),
            ),

            const SizedBox(height: 20),

            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                const Text(
                  'Your Properties',
                  style: TextStyle(fontSize: 20, fontWeight: FontWeight.bold),
                ),
                FilledButton.icon(
                  onPressed: () {
                    Navigator.push(
                      context,
                      MaterialPageRoute(
                        builder: (_) => const AddPropertyPage(),
                      ),
                    ).then((_) async {
                      await OpenNestStore.loadOwnerPropertiesFromSupabase();
                      if (mounted) {
                        setState(() {});
                      }
                    });
                  },
                  icon: const Icon(Icons.add),
                  label: const Text('Add'),
                ),
              ],
            ),

            const SizedBox(height: 12),

            if (properties.isEmpty)
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(24),
                  child: Column(
                    children: [
                      Icon(
                        Icons.apartment_outlined,
                        size: 55,
                        color: Colors.grey.shade400,
                      ),
                      const SizedBox(height: 12),
                      const Text(
                        'No apartments found',
                        style: TextStyle(
                          fontSize: 17,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                      const SizedBox(height: 6),
                      const Text(
                        'Register a property to start managing apartments.',
                        textAlign: TextAlign.center,
                        style: TextStyle(color: Colors.grey),
                      ),
                    ],
                  ),
                ),
              )
            else
              ...properties.map(_propertyCard),
          ],
        ),
      ),
    );
  }

  Widget _summaryCard(String title, String value, IconData icon) {
    return Card(
      elevation: 0,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 14),
        child: Column(
          children: [
            Icon(icon),
            const SizedBox(height: 6),
            Text(
              value,
              style: const TextStyle(fontSize: 20, fontWeight: FontWeight.bold),
            ),
            const SizedBox(height: 2),
            Text(
              title,
              textAlign: TextAlign.center,
              style: const TextStyle(fontSize: 11, color: Colors.grey),
            ),
          ],
        ),
      ),
    );
  }

  Widget _propertyCard(Property property) {
    final units = _unitsForProperty(property.id);
    final vacant = units.where((unit) => unit.status == 'Vacant').length;
    final occupied = units.where((unit) => unit.status == 'Occupied').length;

    return Card(
      margin: const EdgeInsets.only(bottom: 12),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: () => _openProperty(property),
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Container(
                    width: 52,
                    height: 52,
                    decoration: BoxDecoration(
                      color: Theme.of(context).colorScheme.primary
                          .withValues(alpha: 0.10),
                      borderRadius: BorderRadius.circular(14),
                    ),
                    child: const Icon(Icons.apartment_outlined),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          property.name,
                          style: const TextStyle(
                            fontSize: 17,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                        if (property.location.trim().isNotEmpty)
                          Text(
                            property.location,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(color: Colors.grey),
                          ),
                      ],
                    ),
                  ),
                  const Icon(Icons.chevron_right),
                ],
              ),

              const SizedBox(height: 14),

              Row(
                children: [
                  _statusChip('${units.length} units', Icons.home_outlined),
                  const SizedBox(width: 8),
                  _statusChip('$vacant vacant', Icons.check_circle_outline),
                  const SizedBox(width: 8),
                  _statusChip('$occupied occupied', Icons.person_outline),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _statusChip(String text, IconData icon) {
    return Expanded(
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 8),
        decoration: BoxDecoration(
          color: Theme.of(context).colorScheme.surfaceContainerHighest
              .withValues(alpha: 0.55),
          borderRadius: BorderRadius.circular(9),
        ),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(icon, size: 14),
            const SizedBox(width: 4),
            Flexible(
              child: Text(
                text,
                textAlign: TextAlign.center,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontSize: 11),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class ManagePropertyPage extends StatefulWidget {
  final Property property;

  const ManagePropertyPage({super.key, required this.property});

  @override
  State<ManagePropertyPage> createState() => _ManagePropertyPageState();
}

class _ManagePropertyPageState extends State<ManagePropertyPage> {
  List<Apartment> get _units => OpenNestStore.ownerApartments
      .where((unit) => unit.propertyId == widget.property.id)
      .toList();

  @override
  Widget build(BuildContext context) {
    final property = widget.property;
    final units = _units;

    final vacant = units.where((unit) => unit.status == 'Vacant').length;
    final occupied = units.where((unit) => unit.status == 'Occupied').length;

    return Scaffold(
      appBar: AppBar(
        title: Text(
          property.name,
          style: const TextStyle(fontWeight: FontWeight.bold),
        ),
      ),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Card(
            elevation: 0,
            child: Padding(
              padding: const EdgeInsets.all(18),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    property.name,
                    style: const TextStyle(
                      fontSize: 22,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                  if (property.location.trim().isNotEmpty) ...[
                    const SizedBox(height: 6),
                    Text(
                      property.location,
                      style: const TextStyle(color: Colors.grey),
                    ),
                  ],
                  if (property.address.trim().isNotEmpty) ...[
                    const SizedBox(height: 4),
                    Text(
                      property.address,
                      style: const TextStyle(color: Colors.grey),
                    ),
                  ],
                  if (property.description.trim().isNotEmpty) ...[
                    const SizedBox(height: 14),
                    Text(
                      property.description,
                      style: const TextStyle(height: 1.4),
                    ),
                  ],
                ],
              ),
            ),
          ),

          const SizedBox(height: 16),

          Row(
            children: [
              Expanded(
                child: _metric(
                  'Total',
                  units.length.toString(),
                  Icons.home_outlined,
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: _metric(
                  'Vacant',
                  vacant.toString(),
                  Icons.check_circle_outline,
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: _metric(
                  'Occupied',
                  occupied.toString(),
                  Icons.person_outline,
                ),
              ),
            ],
          ),

          const SizedBox(height: 22),

          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              const Text(
                'Units',
                style: TextStyle(fontSize: 20, fontWeight: FontWeight.bold),
              ),
              FilledButton.icon(
                onPressed: () async {
                  await Navigator.push(
                    context,
                    MaterialPageRoute(
                      builder: (_) =>
                          OwnerUnitsManagementPage(property: widget.property),
                    ),
                  );

                  if (mounted) {
                    setState(() {});
                  }
                },
                icon: const Icon(Icons.add),
                label: const Text('Add Unit'),
              ),
            ],
          ),

          const SizedBox(height: 12),

          if (units.isEmpty)
            const Card(
              child: Padding(
                padding: EdgeInsets.all(22),
                child: Text(
                  'No units have been added to this property yet.',
                  textAlign: TextAlign.center,
                ),
              ),
            )
          else
            ...units.map(_unitTile),
        ],
      ),
    );
  }

  Widget _metric(String title, String value, IconData icon) {
    return Card(
      elevation: 0,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 14),
        child: Column(
          children: [
            Icon(icon),
            const SizedBox(height: 5),
            Text(
              value,
              style: const TextStyle(fontSize: 19, fontWeight: FontWeight.bold),
            ),
            Text(
              title,
              style: const TextStyle(fontSize: 11, color: Colors.grey),
            ),
          ],
        ),
      ),
    );
  }

  Widget _unitTile(Apartment unit) {
    final available = unit.status == 'Vacant';

    return Card(
      elevation: 0,
      margin: const EdgeInsets.only(bottom: 10),
      child: ListTile(
        onTap: () async {
          await Navigator.push(
            context,
            MaterialPageRoute(builder: (_) => OwnerEditUnitPage(unit: unit)),
          );

          if (mounted) {
            setState(() {});
          }
        },
        leading: CircleAvatar(
          child: Text(
            unit.number.length > 3
                ? unit.number.substring(unit.number.length - 3)
                : unit.number,
            style: const TextStyle(fontSize: 11),
          ),
        ),
        title: Text(
          unit.number,
          style: const TextStyle(fontWeight: FontWeight.bold),
        ),
        subtitle: Text('${unit.type} • ${unit.rent}'),
        trailing: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(available ? Icons.check_circle_outline : Icons.person_outline),
            const SizedBox(width: 5),
            const Icon(Icons.chevron_right),
          ],
        ),
      ),
    );
  }
}

class ApartmentsPage extends StatefulWidget {
  const ApartmentsPage({super.key});

  @override
  State<ApartmentsPage> createState() => _ApartmentsPageState();
}

class _ApartmentsPageState extends State<ApartmentsPage> {
  String searchQuery = '';

  @override
  void initState() {
    super.initState();
    _loadMarketplace();
  }

  Future<void> _loadMarketplace() async {
    if (mounted) {}

    try {
      await OpenNestStore.loadMarketplaceDataFromSupabase();

      if (!mounted) return;

      debugPrint(
        'APARTMENTS PAGE: marketplace loaded: '
        '${OpenNestStore.properties.length} properties, '
        '${OpenNestStore.apartments.length} units.',
      );

      setState(() {});
    } catch (e) {
      debugPrint('APARTMENTS PAGE LOAD ERROR: $e');

      if (!mounted) return;
    }
  }

  String? selectedCounty;
  String? selectedSubcounty;
  String? selectedHouseType;

  double? minimumRent;
  double? maximumRent;

  List<Property> get properties => OpenNestStore.properties;

  List<Apartment> get apartments => OpenNestStore.apartments;

  List<Apartment> unitsForProperty(String propertyId) {
    return apartments.where((unit) => unit.propertyId == propertyId).toList();
  }

  Property? propertyById(String propertyId) {
    for (final property in properties) {
      if (property.id == propertyId) {
        return property;
      }
    }

    return null;
  }

  List<String> propertyImages(String propertyId) {
    final property = propertyById(propertyId);

    if (property == null) {
      return [];
    }

    return property.imagePaths.toSet().toList();
  }

  String propertyLocation(Property property) {
    final parts = <String>[];

    if (property.location.trim().isNotEmpty) {
      parts.add(property.location.trim());
    }

    if (property.subcounty.trim().isNotEmpty &&
        !parts.contains(property.subcounty.trim())) {
      parts.add(property.subcounty.trim());
    }

    if (property.county.trim().isNotEmpty &&
        !parts.contains(property.county.trim())) {
      parts.add(property.county.trim());
    }

    if (parts.isEmpty && property.address.trim().isNotEmpty) {
      return property.address.trim();
    }

    return parts.isEmpty ? 'Location not provided' : parts.join(', ');
  }

  String propertyDescription(Property property) {
    if (property.description.trim().isEmpty) {
      return 'Comfortable living spaces with convenient access to the surrounding area.';
    }

    return property.description.trim();
  }

  List<String> get availableCounties {
    final values = properties
        .map((property) => property.county.trim())
        .where((value) => value.isNotEmpty)
        .toSet()
        .toList();

    values.sort();
    return values;
  }

  List<String> get availableSubcounties {
    final values = properties
        .where(
          (property) =>
              selectedCounty == null ||
              selectedCounty!.isEmpty ||
              property.county.trim().toLowerCase() ==
                  selectedCounty!.trim().toLowerCase(),
        )
        .map((property) => property.subcounty.trim())
        .where((value) => value.isNotEmpty)
        .toSet()
        .toList();

    values.sort();
    return values;
  }

  List<String> get availableHouseTypes {
    final values = <String>{};

    for (final unit in apartments) {
      if (unit.type.trim().isNotEmpty) {
        values.add(unit.type.trim());
      }
    }

    return values.toList()..sort();
  }

  double _rentValue(String value) {
    final cleaned = value.replaceAll(RegExp(r'[^0-9.]'), '');
    return double.tryParse(cleaned) ?? 0;
  }

  bool _propertyMatches(Property property) {
    final query = searchQuery.trim().toLowerCase();

    if (query.isNotEmpty) {
      final searchable = [
        property.name,
        property.location,
        property.address,
        property.county,
        property.subcounty,
        property.description,
      ].join(' ').toLowerCase();

      if (!searchable.contains(query)) {
        return false;
      }
    }

    if (selectedCounty != null &&
        selectedCounty!.isNotEmpty &&
        property.county.trim().toLowerCase() !=
            selectedCounty!.trim().toLowerCase()) {
      return false;
    }

    if (selectedSubcounty != null &&
        selectedSubcounty!.isNotEmpty &&
        property.subcounty.trim().toLowerCase() !=
            selectedSubcounty!.trim().toLowerCase()) {
      return false;
    }

    final units = unitsForProperty(property.id);

    if (selectedHouseType != null && selectedHouseType!.isNotEmpty) {
      final matchingType = units.any(
        (unit) =>
            unit.type.trim().toLowerCase() ==
            selectedHouseType!.trim().toLowerCase(),
      );

      if (!matchingType) {
        return false;
      }
    }

    if (minimumRent != null || maximumRent != null) {
      final hasMatchingRent = units.any((unit) {
        final rent = _rentValue(unit.rent);

        if (minimumRent != null && rent < minimumRent!) {
          return false;
        }

        if (maximumRent != null && rent > maximumRent!) {
          return false;
        }

        return true;
      });

      if (!hasMatchingRent) {
        return false;
      }
    }

    return true;
  }

  List<Property> get filteredProperties {
    return properties.where(_propertyMatches).toList();
  }

  int availableUnits(Property property) {
    return unitsForProperty(property.id)
        .where((unit) => unit.status.toLowerCase() == 'vacant')
        .length;
  }

  void _clearFilters() {
    setState(() {
      selectedCounty = null;
      selectedSubcounty = null;
      selectedHouseType = null;
      minimumRent = null;
      maximumRent = null;
    });
  }

  bool get hasFilters {
    return selectedCounty != null ||
        selectedSubcounty != null ||
        selectedHouseType != null ||
        minimumRent != null ||
        maximumRent != null;
  }

  Future<void> _openFilters() async {
    String? tempCounty = selectedCounty;
    String? tempSubcounty = selectedSubcounty;
    String? tempHouseType = selectedHouseType;

    final minController = TextEditingController(
      text: minimumRent?.toStringAsFixed(0) ?? '',
    );

    final maxController = TextEditingController(
      text: maximumRent?.toStringAsFixed(0) ?? '',
    );

    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (sheetContext) {
        return StatefulBuilder(
          builder: (context, setSheetState) {
            final subcounties =
                properties
                    .where(
                      (property) =>
                          tempCounty == null ||
                          tempCounty!.isEmpty ||
                          property.county.trim().toLowerCase() ==
                              tempCounty!.trim().toLowerCase(),
                    )
                    .map((property) => property.subcounty.trim())
                    .where((value) => value.isNotEmpty)
                    .toSet()
                    .toList()
                  ..sort();

            return Padding(
              padding: EdgeInsets.only(
                bottom: MediaQuery.of(context).viewInsets.bottom,
              ),
              child: Container(
                constraints: const BoxConstraints(maxHeight: 720),
                decoration: BoxDecoration(
                  color: Theme.of(context).scaffoldBackgroundColor,
                  borderRadius: const BorderRadius.vertical(
                    top: Radius.circular(28),
                  ),
                ),
                child: SingleChildScrollView(
                  padding: const EdgeInsets.fromLTRB(20, 18, 20, 28),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Center(
                        child: Container(
                          width: 42,
                          height: 4,
                          decoration: BoxDecoration(
                            color: Colors.grey.shade400,
                            borderRadius: BorderRadius.circular(20),
                          ),
                        ),
                      ),

                      const SizedBox(height: 22),

                      Row(
                        children: [
                          const Expanded(
                            child: Text(
                              'Filter Apartments',
                              style: TextStyle(
                                fontSize: 23,
                                fontWeight: FontWeight.bold,
                              ),
                            ),
                          ),
                          if (hasFilters)
                            TextButton(
                              onPressed: () {
                                setSheetState(() {
                                  tempCounty = null;
                                  tempSubcounty = null;
                                  tempHouseType = null;
                                  minController.clear();
                                  maxController.clear();
                                });
                              },
                              child: const Text('Reset'),
                            ),
                        ],
                      ),

                      const SizedBox(height: 20),

                      DropdownButtonFormField<String>(
                        initialValue: tempCounty,
                        decoration: const InputDecoration(
                          labelText: 'County',
                          prefixIcon: Icon(Icons.location_city_outlined),
                          border: OutlineInputBorder(),
                        ),
                        items: availableCounties
                            .map(
                              (county) => DropdownMenuItem<String>(
                                value: county,
                                child: Text(county),
                              ),
                            )
                            .toList(),
                        onChanged: (value) {
                          setSheetState(() {
                            tempCounty = value;
                            tempSubcounty = null;
                          });
                        },
                      ),

                      const SizedBox(height: 14),

                      DropdownButtonFormField<String>(
                        initialValue: tempSubcounty,
                        decoration: const InputDecoration(
                          labelText: 'Subcounty / Area',
                          prefixIcon: Icon(Icons.map_outlined),
                          border: OutlineInputBorder(),
                        ),
                        items: subcounties
                            .map(
                              (area) => DropdownMenuItem(
                                value: area,
                                child: Text(area),
                              ),
                            )
                            .toList(),
                        onChanged: (value) {
                          setSheetState(() {
                            tempSubcounty = value;
                          });
                        },
                      ),

                      const SizedBox(height: 14),

                      DropdownButtonFormField<String>(
                        initialValue: tempHouseType,
                        decoration: const InputDecoration(
                          labelText: 'House Type',
                          prefixIcon: Icon(Icons.home_work_outlined),
                          border: OutlineInputBorder(),
                        ),
                        items: availableHouseTypes
                            .map(
                              (type) => DropdownMenuItem(
                                value: type,
                                child: Text(type),
                              ),
                            )
                            .toList(),
                        onChanged: (value) {
                          setSheetState(() {
                            tempHouseType = value;
                          });
                        },
                      ),

                      const SizedBox(height: 14),

                      Row(
                        children: [
                          Expanded(
                            child: TextField(
                              controller: minController,
                              keyboardType: TextInputType.number,
                              decoration: const InputDecoration(
                                labelText: 'Min rent',
                                prefixText: 'KSh ',
                                border: OutlineInputBorder(),
                              ),
                            ),
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: TextField(
                              controller: maxController,
                              keyboardType: TextInputType.number,
                              decoration: const InputDecoration(
                                labelText: 'Max rent',
                                prefixText: 'KSh ',
                                border: OutlineInputBorder(),
                              ),
                            ),
                          ),
                        ],
                      ),

                      const SizedBox(height: 22),

                      SizedBox(
                        width: double.infinity,
                        height: 52,
                        child: FilledButton.icon(
                          onPressed: () {
                            final min = double.tryParse(
                              minController.text.trim(),
                            );

                            final max = double.tryParse(
                              maxController.text.trim(),
                            );

                            setState(() {
                              selectedCounty = tempCounty;
                              selectedSubcounty = tempSubcounty;
                              selectedHouseType = tempHouseType;
                              minimumRent = min;
                              maximumRent = max;
                            });

                            Navigator.pop(sheetContext);
                          },
                          icon: const Icon(Icons.check_rounded),
                          label: const Text(
                            'APPLY FILTERS',
                            style: TextStyle(fontWeight: FontWeight.bold),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            );
          },
        );
      },
    );

    minController.dispose();
    maxController.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final results = filteredProperties;

    return Scaffold(
      appBar: AppBar(
        title: const Text(
          'Find an Apartment',
          style: TextStyle(fontWeight: FontWeight.bold),
        ),
      ),
      body: CustomScrollView(
        slivers: [
          SliverToBoxAdapter(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 10),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text(
                    'Find your next home',
                    style: TextStyle(
                      fontSize: 25,
                      fontWeight: FontWeight.w800,
                      color: Color(0xFF0B3D2E),
                    ),
                  ),
                  const SizedBox(height: 5),
                  Text(
                    'Search apartments and connect with landlords.',
                    style: TextStyle(color: Colors.grey.shade600, fontSize: 13),
                  ),
                  const SizedBox(height: 16),
                  Row(
                    children: [
                      Expanded(
                        child: TextField(
                          onChanged: (value) => setState(() => searchQuery = value),
                          decoration: InputDecoration(
                            hintText: 'Search apartments or locations',
                            prefixIcon: const Icon(Icons.search_rounded),
                            suffixIcon: searchQuery.isEmpty
                                ? null
                                : IconButton(
                                    icon: const Icon(Icons.close_rounded),
                                    onPressed: () => setState(() => searchQuery = ''),
                                  ),
                            filled: true,
                            fillColor: Colors.white,
                            contentPadding: const EdgeInsets.symmetric(vertical: 13),
                            border: OutlineInputBorder(
                              borderRadius: BorderRadius.circular(15),
                              borderSide: BorderSide(color: Colors.grey.shade300),
                            ),
                            enabledBorder: OutlineInputBorder(
                              borderRadius: BorderRadius.circular(15),
                              borderSide: BorderSide(color: Colors.grey.shade300),
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(width: 9),
                      Material(
                        color: const Color(0xFF0B3D2E),
                        borderRadius: BorderRadius.circular(14),
                        child: InkWell(
                          borderRadius: BorderRadius.circular(14),
                          onTap: _openFilters,
                          child: SizedBox(
                            width: 50,
                            height: 52,
                            child: Stack(
                              alignment: Alignment.center,
                              children: [
                                const Icon(Icons.tune_rounded, color: Colors.white),
                                if (hasFilters)
                                  Positioned(
                                    right: 9,
                                    top: 8,
                                    child: Container(
                                      width: 8,
                                      height: 8,
                                      decoration: const BoxDecoration(
                                        color: Colors.orange,
                                        shape: BoxShape.circle,
                                      ),
                                    ),
                                  ),
                              ],
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                  if (hasFilters) ...[
                    const SizedBox(height: 9),
                    SizedBox(
                      height: 38,
                      child: ListView(
                        scrollDirection: Axis.horizontal,
                        children: [
                          if (selectedCounty != null)
                            _filterChip(Icons.location_city_outlined, selectedCounty!),
                          if (selectedSubcounty != null)
                            _filterChip(Icons.map_outlined, selectedSubcounty!),
                          if (selectedHouseType != null)
                            _filterChip(Icons.home_work_outlined, selectedHouseType!),
                          if (minimumRent != null || maximumRent != null)
                            _filterChip(Icons.payments_outlined, _rentFilterLabel()),
                          ActionChip(
                            label: const Text('Clear'),
                            avatar: const Icon(Icons.close, size: 16),
                            onPressed: _clearFilters,
                          ),
                        ],
                      ),
                    ),
                  ],
                  const SizedBox(height: 14),
                  Row(
                    children: [
                      Text(
                        '${results.length} properties found',
                        style: const TextStyle(fontWeight: FontWeight.w700),
                      ),
                      const Spacer(),
                      if (hasFilters)
                        TextButton(
                          onPressed: _clearFilters,
                          child: const Text('Clear filters'),
                        ),
                    ],
                  ),
                ],
              ),
            ),
          ),
          if (results.isEmpty)
            SliverFillRemaining(
              hasScrollBody: false,
              child: _emptyState(),
            )
          else
            SliverPadding(
              padding: const EdgeInsets.fromLTRB(14, 2, 14, 24),
              sliver: SliverLayoutBuilder(
                builder: (context, constraints) {
                  final width = constraints.crossAxisExtent;
                  final columns = width < 600 ? 2 : width < 1000 ? 3 : 4;
                  return SliverGrid(
                    gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                      crossAxisCount: columns,
                      crossAxisSpacing: 10,
                      mainAxisSpacing: 10,
                      childAspectRatio: width < 600 ? 0.57 : 0.72,
                    ),
                    delegate: SliverChildBuilderDelegate(
                      (context, index) => _propertyCard(results[index]),
                      childCount: results.length,
                    ),
                  );
                },
              ),
            ),
        ],
      ),
    );
  }

  String _rentFilterLabel() {
    if (minimumRent != null && maximumRent != null) {
      return 'KSh ${minimumRent!.toStringAsFixed(0)} - ${maximumRent!.toStringAsFixed(0)}';
    }

    if (minimumRent != null) {
      return 'From KSh ${minimumRent!.toStringAsFixed(0)}';
    }

    return 'Up to KSh ${maximumRent!.toStringAsFixed(0)}';
  }

  Widget _filterChip(IconData icon, String label) {
    return Padding(
      padding: const EdgeInsets.only(right: 8),
      child: Chip(avatar: Icon(icon, size: 16), label: Text(label)),
    );
  }

  Widget _propertyCard(Property property) {
    final units = unitsForProperty(property.id);
    final available = availableUnits(property);
    final images = propertyImages(property.id);
    final primary = Theme.of(context).colorScheme.primary;

    return Card(
      elevation: 2,
      margin: EdgeInsets.zero,
      clipBehavior: Clip.antiAlias,
      color: Colors.white,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: BorderSide(color: primary.withValues(alpha: 0.10)),
      ),
      child: InkWell(
        onTap: () => _showPropertyDetails(property),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            SizedBox(
              height: 112,
              child: _propertyImage(property, images),
            ),
            Expanded(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(9, 9, 9, 8),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      property.name,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        color: Color(0xFF17211D),
                        fontSize: 13,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                    const SizedBox(height: 5),
                    Row(
                      children: [
                        const Icon(Icons.location_on_outlined,
                            size: 13, color: Colors.black54),
                        const SizedBox(width: 3),
                        Expanded(
                          child: Text(
                            propertyLocation(property),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              fontSize: 10,
                              color: Colors.black54,
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 7),
                    Wrap(
                      spacing: 4,
                      runSpacing: 4,
                      children: [
                        _compactPropertyTag(
                          Icons.apartment_outlined,
                          '${units.length} units',
                          primary,
                        ),
                        _compactPropertyTag(
                          Icons.check_circle_outline,
                          '$available vacant',
                          Colors.green.shade700,
                        ),
                      ],
                    ),
                    const Spacer(),
                    SizedBox(
                      width: double.infinity,
                      height: 34,
                      child: FilledButton(
                        onPressed: () => _showPropertyDetails(property),
                        style: FilledButton.styleFrom(
                          backgroundColor: primary,
                          padding: EdgeInsets.zero,
                          visualDensity: VisualDensity.compact,
                          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(9),
                          ),
                        ),
                        child: const Text(
                          'VIEW APARTMENT',
                          style: TextStyle(
                            fontSize: 9,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _compactPropertyTag(IconData icon, String label, Color color) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 5),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.09),
        borderRadius: BorderRadius.circular(7),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 11, color: color),
          const SizedBox(width: 3),
          Text(
            label,
            style: TextStyle(
              color: color,
              fontSize: 9,
              fontWeight: FontWeight.w700,
            ),
          ),
        ],
      ),
    );
  }

  Widget _propertyImage(Property property, List<String> images) {
    if (images.isEmpty) {
      return _propertyPlaceholder();
    }

    return _PropertyImageCarousel(
      images: images,
      placeholder: _propertyPlaceholder(),
    );
  }

  Widget _propertyPlaceholder() {
    return SizedBox(
      height: 118,
      width: 105,
      child: Container(
        color: Theme.of(context).colorScheme.primary.withValues(alpha: 0.10),
        child: Center(
          child: Icon(
            Icons.apartment_rounded,
            size: 70,
            color: Theme.of(context).colorScheme.primary,
          ),
        ),
      ),
    );
  }

  Widget _emptyState() {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(30),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              Icons.search_off_rounded,
              size: 64,
              color: Colors.grey.shade400,
            ),
            const SizedBox(height: 15),
            const Text(
              'No apartments found',
              style: TextStyle(fontSize: 19, fontWeight: FontWeight.bold),
            ),
            const SizedBox(height: 7),
            const Text(
              'Try another location, house type or rent range.',
              textAlign: TextAlign.center,
              style: TextStyle(color: Colors.black54, height: 1.4),
            ),
            const SizedBox(height: 18),
            if (hasFilters)
              OutlinedButton.icon(
                onPressed: _clearFilters,
                icon: const Icon(Icons.refresh_rounded),
                label: const Text('Clear Filters'),
              ),
          ],
        ),
      ),
    );
  }

  void _showPropertyDetails(Property property) {
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => PublicPropertyDetailsPage(property: property),
      ),
    );
  }
}

// ============================================================
// PAYMENTS PAGE
// ============================================================

// ============================================================
// OWNER PAYMENTS PAGE
// ============================================================

class OwnerPaymentsPage extends StatefulWidget {
  const OwnerPaymentsPage({super.key});

  @override
  State<OwnerPaymentsPage> createState() => _OwnerPaymentsPageState();
}

class _OwnerPaymentsPageState extends State<OwnerPaymentsPage> {
  bool _loading = true;
  String? _error;
  List<Map<String, dynamic>> _payments = [];

  @override
  void initState() {
    super.initState();
    _loadPayments();
  }

  Future<void> _loadPayments() async {
    if (!mounted) return;

    try {
      final user = OpenNestStore.supabase.auth.currentUser;

      if (user == null) {
        debugPrint(
          'OWNER PAYMENTS: skipped because there is no authenticated user.',
        );
        return;
      }

      final profile = await OpenNestStore.supabase
          .from('profiles')
          .select('role')
          .eq('id', user.id)
          .maybeSingle();

      final role = profile?['role']?.toString().toLowerCase().trim() ?? '';

      if (role != 'owner') {
        debugPrint(
          'OWNER PAYMENTS: skipped because role=$role '
          '(user=${user.id})',
        );
        return;
      }

      if (!mounted) return;

      setState(() {
        _loading = true;
        _error = null;
      });

      debugPrint('OWNER PAYMENTS: owner=${user.id}');

      final propertyResponse = await OpenNestStore.supabase
          .from('properties')
          .select('id, name')
          .eq('owner_id', user.id);

      final properties = List<Map<String, dynamic>>.from(propertyResponse);

      debugPrint('OWNER PAYMENTS: found ${properties.length} owned properties');

      if (properties.isEmpty) {
        if (!mounted) return;

        setState(() {
          _payments = [];
          _loading = false;
        });

        return;
      }

      final propertyIds = properties
          .map((row) => row['id']?.toString())
          .where((id) => id != null && id.isNotEmpty)
          .cast<String>()
          .toList();

      final propertyNames = <String, String>{};

      for (final property in properties) {
        final id = property['id']?.toString() ?? '';
        final name = property['name']?.toString() ?? '';

        if (id.isNotEmpty) {
          propertyNames[id] = name;
        }
      }

      final paymentResponse = await OpenNestStore.supabase
          .from('payments')
          .select('''
            id,
            tenant_id,
            property_id,
            unit_id,
            amount,
            payment_method,
            payment_destination,
            reference,
            status,
            payment_date,
            due_date,
            created_at
          ''')
          .inFilter('property_id', propertyIds)
          .eq('account_status', 'active')
          .order('created_at', ascending: false);

      final payments = List<Map<String, dynamic>>.from(paymentResponse);

      for (final payment in payments) {
        final propertyId = payment['property_id']?.toString() ?? '';

        payment['property_name'] =
            propertyNames[propertyId] ?? 'Unknown property';
      }

      if (!mounted) return;

      setState(() {
        _payments = payments;
        _loading = false;
      });

      debugPrint('OWNER PAYMENTS: loaded ${_payments.length} payment(s)');
    } catch (e) {
      debugPrint('OWNER PAYMENTS LOAD ERROR: $e');

      if (!mounted) return;

      setState(() {
        _loading = false;
        _error = e.toString();
      });
    }
  }

  String _formatAmount(dynamic amount) {
    final value = double.tryParse(amount?.toString() ?? '');

    if (value == null) {
      return 'KSh 0.00';
    }

    return 'KSh ${value.toStringAsFixed(2)}';
  }

  String _formatDate(dynamic value) {
    if (value == null) {
      return 'Date unavailable';
    }

    final date = DateTime.tryParse(value.toString());

    if (date == null) {
      return value.toString();
    }

    return '${date.day.toString().padLeft(2, '0')}/'
        '${date.month.toString().padLeft(2, '0')}/'
        '${date.year}';
  }

  Color _statusColor(String status) {
    switch (status.toLowerCase()) {
      case 'completed':
      case 'paid':
      case 'success':
        return Colors.green;
      case 'pending':
        return Colors.orange;
      case 'failed':
      case 'cancelled':
        return Colors.red;
      default:
        return Colors.grey;
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text(
          'Payments',
          style: TextStyle(fontWeight: FontWeight.bold),
        ),
        actions: [
          IconButton(
            tooltip: 'Rent accounting',
            icon: const Icon(Icons.home_work_outlined),
            onPressed: () => Navigator.push(
              context,
              MaterialPageRoute(builder: (_) => const OwnerRentCollectionPage()),
            ),
          ),
          IconButton(
            tooltip: 'Refresh',
            icon: const Icon(Icons.refresh),
            onPressed: _loadPayments,
          ),
        ],
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : _error != null
          ? Center(
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Icon(
                      Icons.error_outline,
                      size: 55,
                      color: Colors.red,
                    ),
                    const SizedBox(height: 12),
                    const Text(
                      'Unable to load payments',
                      style: TextStyle(
                        fontSize: 18,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                    const SizedBox(height: 8),
                    Text(_error!, textAlign: TextAlign.center),
                    const SizedBox(height: 16),
                    FilledButton.icon(
                      onPressed: _loadPayments,
                      icon: const Icon(Icons.refresh),
                      label: const Text('Try Again'),
                    ),
                  ],
                ),
              ),
            )
          : _payments.isEmpty
          ? RefreshIndicator(
              onRefresh: _loadPayments,
              child: ListView(
                physics: const AlwaysScrollableScrollPhysics(),
                children: const [
                  SizedBox(height: 180),
                  Center(
                    child: Icon(
                      Icons.payments_outlined,
                      size: 70,
                      color: Colors.grey,
                    ),
                  ),
                  SizedBox(height: 16),
                  Center(
                    child: Text(
                      'No payments yet',
                      style: TextStyle(
                        fontSize: 20,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                  ),
                  SizedBox(height: 8),
                  Padding(
                    padding: EdgeInsets.symmetric(horizontal: 30),
                    child: Text(
                      'Tenant payments for your properties will appear here.',
                      textAlign: TextAlign.center,
                    ),
                  ),
                ],
              ),
            )
          : RefreshIndicator(
              onRefresh: _loadPayments,
              child: ListView.builder(
                padding: const EdgeInsets.all(16),
                itemCount: _payments.length,
                itemBuilder: (context, index) {
                  final payment = _payments[index];

                  final status = payment['status']?.toString() ?? 'unknown';

                  final reference = payment['reference']?.toString() ?? '';

                  final method = payment['payment_method']?.toString() ?? '';

                  final destination =
                      payment['payment_destination']?.toString() ?? '';

                  final propertyName =
                      payment['property_name']?.toString() ??
                      'Unknown property';

                  return Card(
                    margin: const EdgeInsets.only(bottom: 12),
                    child: Padding(
                      padding: const EdgeInsets.all(16),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              const CircleAvatar(
                                child: Icon(Icons.payments_outlined),
                              ),
                              const SizedBox(width: 12),
                              Expanded(
                                child: Text(
                                  propertyName,
                                  style: const TextStyle(
                                    fontSize: 16,
                                    fontWeight: FontWeight.bold,
                                  ),
                                ),
                              ),
                              Text(
                                _formatAmount(payment['amount']),
                                style: const TextStyle(
                                  fontWeight: FontWeight.bold,
                                  fontSize: 16,
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 12),
                          Row(
                            children: [
                              const Icon(
                                Icons.calendar_today_outlined,
                                size: 16,
                              ),
                              const SizedBox(width: 6),
                              Text(
                                _formatDate(
                                  payment['payment_date'] ??
                                      payment['created_at'],
                                ),
                              ),
                            ],
                          ),
                          if (method.isNotEmpty) ...[
                            const SizedBox(height: 8),
                            Row(
                              children: [
                                const Icon(
                                  Icons.account_balance_wallet_outlined,
                                  size: 16,
                                ),
                                const SizedBox(width: 6),
                                Text(method),
                              ],
                            ),
                          ],
                          if (destination.isNotEmpty) ...[
                            const SizedBox(height: 8),
                            Row(
                              children: [
                                const Icon(
                                  Icons.location_on_outlined,
                                  size: 16,
                                ),
                                const SizedBox(width: 6),
                                Text(destination),
                              ],
                            ),
                          ],
                          if (reference.isNotEmpty) ...[
                            const SizedBox(height: 8),
                            Row(
                              children: [
                                const Icon(
                                  Icons.receipt_long_outlined,
                                  size: 16,
                                ),
                                const SizedBox(width: 6),
                                Expanded(child: Text('Reference: $reference')),
                              ],
                            ),
                          ],
                          const SizedBox(height: 12),
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 10,
                              vertical: 5,
                            ),
                            decoration: BoxDecoration(
                              color: _statusColor(status)
                                  .withValues(alpha: 0.12),
                              borderRadius: BorderRadius.circular(20),
                            ),
                            child: Text(
                              status.toUpperCase(),
                              style: TextStyle(
                                color: _statusColor(status),
                                fontSize: 11,
                                fontWeight: FontWeight.bold,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  );
                },
              ),
            ),
    );
  }
}

class PaymentsPage extends StatefulWidget {
  final Map<String, dynamic>? tenantProfile;

  const PaymentsPage({super.key, this.tenantProfile});

  @override
  State<PaymentsPage> createState() => _PaymentsPageState();
}

class _PaymentsPageState extends State<PaymentsPage> {
  bool _loading = true;
  String? _error;

  List<Map<String, dynamic>> _payments = [];

  String get _tenantId {
    return widget.tenantProfile?['id']?.toString() ?? '';
  }

  @override
  void initState() {
    super.initState();
    _loadPayments();
  }

  Future<void> _loadPayments() async {
    if (!mounted) return;

    setState(() {
      _loading = true;
      _error = null;
    });

    try {
      if (_tenantId.isEmpty) {
        throw Exception('Tenant profile is missing.');
      }

      final response = await OpenNestStore.supabase
          .from('payments')
          .select('''
            id,
            tenant_id,
            property_id,
            unit_id,
            amount,
            payment_method,
            payment_destination,
            reference,
            status,
            payment_date,
            due_date,
            created_at
          ''')
          .eq('tenant_id', _tenantId)
          .order('created_at', ascending: false);

      if (!mounted) return;

      setState(() {
        _payments = List<Map<String, dynamic>>.from(response);
        _loading = false;
      });

      debugPrint(
        'TENANT PAYMENTS: loaded ${_payments.length} payment(s) '
        'for tenant $_tenantId',
      );
    } catch (e) {
      if (!mounted) return;

      setState(() {
        _loading = false;
        _error = e.toString();
      });

      debugPrint('TENANT PAYMENT LOADING ERROR: $e');
    }
  }

  int get _paidCount {
    return _payments.where((p) => p['status'] == 'paid').length;
  }

  int get _pendingCount {
    return _payments.where((p) {
      final status = p['status']?.toString() ?? 'pending';
      return status == 'pending' || status == 'processing';
    }).length;
  }

  int get _failedCount {
    return _payments.where((p) {
      return p['status'] == 'failed';
    }).length;
  }

  double get _totalPaid {
    return _payments.where((p) => p['status'] == 'paid').fold<double>(0, (
      total,
      payment,
    ) {
      return total +
          (double.tryParse(payment['amount']?.toString() ?? '0') ?? 0);
    });
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text(
          'Payments',
          style: TextStyle(fontWeight: FontWeight.bold),
        ),
        actions: [
          IconButton(onPressed: _loadPayments, icon: const Icon(Icons.refresh)),
        ],
      ),
      body: _buildBody(),
    );
  }

  Widget _buildBody() {
    if (_loading) {
      return const Center(child: CircularProgressIndicator());
    }

    if (_error != null) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Icons.cloud_off, size: 56, color: Colors.grey.shade500),
              const SizedBox(height: 12),
              const Text(
                'Could not load payments',
                style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
              ),
              const SizedBox(height: 8),
              Text(
                _error!,
                textAlign: TextAlign.center,
                style: TextStyle(color: Colors.grey.shade600, fontSize: 12),
              ),
              const SizedBox(height: 16),
              FilledButton.icon(
                onPressed: _loadPayments,
                icon: const Icon(Icons.refresh),
                label: const Text('Retry'),
              ),
            ],
          ),
        ),
      );
    }

    return RefreshIndicator(
      onRefresh: _loadPayments,
      child: ListView(
        padding: const EdgeInsets.fromLTRB(16, 16, 16, 100),
        children: [
          Row(
            children: [
              _summaryCard('Paid', '$_paidCount', Icons.check_circle),
              const SizedBox(width: 8),
              _summaryCard('Pending', '$_pendingCount', Icons.pending),
              const SizedBox(width: 8),
              _summaryCard('Failed', '$_failedCount', Icons.error),
            ],
          ),

          const SizedBox(height: 16),

          Card(
            elevation: 0,
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Row(
                children: [
                  const CircleAvatar(child: Icon(Icons.account_balance_wallet)),
                  const SizedBox(width: 12),
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Total collected',
                        style: TextStyle(
                          color: Colors.grey.shade600,
                          fontSize: 12,
                        ),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        'KSh ${_totalPaid.toStringAsFixed(2)}',
                        style: const TextStyle(
                          fontSize: 22,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),

          const SizedBox(height: 20),

          const Text(
            'Payment Records',
            style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
          ),

          const SizedBox(height: 10),

          if (_payments.isEmpty)
            _emptyPayments()
          else
            ..._payments.map(_paymentCard),
        ],
      ),
    );
  }

  Widget _summaryCard(String title, String value, IconData icon) {
    return Expanded(
      child: Card(
        elevation: 0,
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 14, horizontal: 5),
          child: Column(
            children: [
              Icon(icon, size: 22),
              const SizedBox(height: 6),
              Text(
                value,
                style: const TextStyle(
                  fontSize: 18,
                  fontWeight: FontWeight.bold,
                ),
              ),
              Text(
                title,
                style: TextStyle(fontSize: 10, color: Colors.grey.shade600),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _emptyPayments() {
    return Card(
      elevation: 0,
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: Column(
          children: [
            Icon(
              Icons.payments_outlined,
              size: 56,
              color: Colors.grey.shade400,
            ),
            const SizedBox(height: 12),
            const Text(
              'No payments yet',
              style: TextStyle(fontSize: 17, fontWeight: FontWeight.bold),
            ),
            const SizedBox(height: 6),
            Text(
              'Payments made by tenants will appear here automatically.',
              textAlign: TextAlign.center,
              style: TextStyle(color: Colors.grey.shade600),
            ),
          ],
        ),
      ),
    );
  }

  Widget _paymentCard(Map<String, dynamic> payment) {
    final amount = double.tryParse(payment['amount']?.toString() ?? '0') ?? 0;

    final status = payment['status']?.toString() ?? 'pending';

    final reference = payment['reference']?.toString() ?? '';

    final destination = payment['payment_destination']?.toString() ?? '';

    final tillNumber = payment['till_number']?.toString() ?? '';

    return Card(
      elevation: 0,
      margin: const EdgeInsets.only(bottom: 10),
      child: InkWell(
        borderRadius: BorderRadius.circular(14),
        onTap: () => _showPaymentDetails(payment),
        child: Padding(
          padding: const EdgeInsets.all(14),
          child: Row(
            children: [
              CircleAvatar(
                child: Text(
                  status == 'paid' ? '✓' : 'KSh',
                  style: const TextStyle(fontWeight: FontWeight.bold),
                ),
              ),

              const SizedBox(width: 12),

              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Tenant payment',
                      style: const TextStyle(
                        fontWeight: FontWeight.bold,
                        fontSize: 15,
                      ),
                    ),

                    const SizedBox(height: 4),

                    Text(
                      'Tenant ID: ${payment['tenant_id'] ?? 'Unknown'}',
                      style: TextStyle(
                        fontSize: 11,
                        color: Colors.grey.shade600,
                      ),
                    ),

                    const SizedBox(height: 3),

                    Text(
                      'Property ID: ${payment['property_id'] ?? 'Unknown'}',
                      style: TextStyle(
                        fontSize: 11,
                        color: Colors.grey.shade600,
                      ),
                    ),

                    if (tillNumber.isNotEmpty) ...[
                      const SizedBox(height: 3),
                      Text(
                        'Till: $tillNumber',
                        style: TextStyle(
                          fontSize: 11,
                          color: Colors.grey.shade600,
                        ),
                      ),
                    ],

                    if (destination.isNotEmpty) ...[
                      const SizedBox(height: 3),
                      Text(
                        'Destination: $destination',
                        style: TextStyle(
                          fontSize: 11,
                          color: Colors.grey.shade600,
                        ),
                      ),
                    ],

                    if (reference.isNotEmpty) ...[
                      const SizedBox(height: 3),
                      Text(
                        'Ref: $reference',
                        style: TextStyle(
                          fontSize: 11,
                          color: Colors.grey.shade600,
                        ),
                      ),
                    ],
                  ],
                ),
              ),

              const SizedBox(width: 8),

              Column(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  Text(
                    'KSh ${amount.toStringAsFixed(2)}',
                    style: const TextStyle(fontWeight: FontWeight.bold),
                  ),
                  const SizedBox(height: 6),
                  _statusChip(status),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _statusChip(String status) {
    String label;

    switch (status) {
      case 'paid':
        label = 'Paid';
        break;
      case 'processing':
        label = 'Processing';
        break;
      case 'failed':
        label = 'Failed';
        break;
      case 'cancelled':
        label = 'Cancelled';
        break;
      default:
        label = 'Pending';
    }

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(20),
        color: status == 'paid'
            ? Colors.green.withValues(alpha: 0.12)
            : status == 'failed'
            ? Colors.red.withValues(alpha: 0.12)
            : Colors.orange.withValues(alpha: 0.12),
      ),
      child: Text(
        label,
        style: TextStyle(
          fontSize: 10,
          fontWeight: FontWeight.bold,
          color: status == 'paid'
              ? Colors.green.shade700
              : status == 'failed'
              ? Colors.red.shade700
              : Colors.orange.shade700,
        ),
      ),
    );
  }

  void _showPaymentDetails(Map<String, dynamic> payment) {
    final amount = double.tryParse(payment['amount']?.toString() ?? '0') ?? 0;

    showModalBottomSheet(
      context: context,
      showDragHandle: true,
      builder: (sheetContext) {
        return Padding(
          padding: const EdgeInsets.fromLTRB(20, 8, 20, 30),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                'Payment Details',
                style: TextStyle(fontSize: 20, fontWeight: FontWeight.bold),
              ),

              const Divider(height: 28),

              _detailRow('Amount', 'KSh ${amount.toStringAsFixed(2)}'),

              _detailRow(
                'Status',
                payment['status']?.toString().toUpperCase() ?? 'PENDING',
              ),

              _detailRow(
                'Payment method',
                payment['payment_method']?.toString() ?? 'till',
              ),

              _detailRow(
                'Till number',
                payment['till_number']?.toString() ?? 'Not available',
              ),

              _detailRow(
                'Destination',
                payment['payment_destination']?.toString() ?? 'Not available',
              ),

              _detailRow(
                'Reference',
                payment['reference']?.toString() ?? 'Not available',
              ),

              const SizedBox(height: 16),

              SizedBox(
                width: double.infinity,
                child: OutlinedButton(
                  onPressed: () => Navigator.pop(sheetContext),
                  child: const Text('Close'),
                ),
              ),
            ],
          ),
        );
      },
    );
  }

  Widget _detailRow(String label, String value) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 130,
            child: Text(
              label,
              style: TextStyle(color: Colors.grey.shade600, fontSize: 13),
            ),
          ),
          Expanded(
            child: Text(
              value,
              style: const TextStyle(fontWeight: FontWeight.w600),
            ),
          ),
        ],
      ),
    );
  }
}

// ============================================================
// MAINTENANCE PAGE
// ============================================================

class MaintenancePage extends StatelessWidget {
  const MaintenancePage({super.key});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text(
          'Maintenance',
          style: TextStyle(fontWeight: FontWeight.bold),
        ),
      ),
      body: const Center(
        child: Text(
          'Maintenance',
          style: TextStyle(fontSize: 20, fontWeight: FontWeight.bold),
        ),
      ),
    );
  }
}

class OpenNestStore {
  // ============================================================
  // SUPABASE
  // ============================================================

  static final SupabaseClient supabase = Supabase.instance.client;

  static String _normalizeUnitStatus(String status) {
    switch (status.toLowerCase().trim()) {
      case 'occupied':
        return 'Occupied';
      case 'reserved':
        return 'Reserved';
      case 'maintenance':
        return 'Maintenance';
      case 'vacant':
      default:
        return 'Vacant';
    }
  }

  // ============================================================
  // LOAD PROPERTIES FROM SUPABASE
  // ============================================================

  // Prevent multiple pages from loading the same data simultaneously.
  static Future<void>? _propertiesLoadRequest;

  static double? _toDouble(dynamic value) {
    if (value == null) return null;

    if (value is num) {
      return value.toDouble();
    }

    return double.tryParse(value.toString());
  }

  static Future<void> loadPropertiesFromSupabase() async {
    if (_propertiesLoadRequest != null) {
      await _propertiesLoadRequest;
      return;
    }

    final request = _loadPropertiesFromSupabaseInternal();
    _propertiesLoadRequest = request;

    try {
      await request;
    } finally {
      if (identical(_propertiesLoadRequest, request)) {
        _propertiesLoadRequest = null;
      }
    }
  }

  static Future<void> _loadPropertiesFromSupabaseInternal() async {
    // Marketplace data is loaded through a SECURITY DEFINER RPC that
    // exposes only fields safe for public apartment discovery.
    //
    // Do NOT query the private properties/units tables directly here.
    final response = await supabase.rpc('get_public_marketplace');

    if (response.isEmpty) {
      debugPrint('Supabase: no public marketplace listings found.');
      properties.clear();
      apartments.clear();
      return;
    }

    final propertyMap = <String, Property>{};
    final loadedApartments = <Apartment>[];

    for (final rawRow in response) {
      final row = Map<String, dynamic>.from(rawRow as Map);

      final propertyId = row['property_id']?.toString() ?? '';

      if (propertyId.isEmpty) {
        continue;
      }

      // Build each property only once.
      propertyMap.putIfAbsent(
        propertyId,
        () => Property(
          id: propertyId,
          // ownerId is intentionally NOT loaded by the marketplace RPC.
          ownerId: '',
          name: row['property_name']?.toString() ?? '',
          county: row['county']?.toString() ?? '',
          subcounty: row['subcounty']?.toString() ?? '',
          location: row['location']?.toString() ?? '',
          address: row['address']?.toString() ?? '',
          latitude: _toDouble(row['latitude']),
          longitude: _toDouble(row['longitude']),
          description: row['description']?.toString() ?? '',
          imagePaths: row['image_paths'] is List
              ? List<String>.from(
                  (row['image_paths'] as List)
                      .map((item) => item.toString())
                      .where((item) => item.trim().isNotEmpty),
                )
              : const [],
        ),
      );

      final unitId = row['unit_id']?.toString() ?? '';

      if (unitId.isEmpty) {
        continue;
      }

      loadedApartments.add(
        Apartment(
          id: unitId,
          number: row['unit_number']?.toString() ?? '',
          type: row['unit_type']?.toString() ?? '',
          rent: ((row['monthly_rent'] as num?)?.toDouble() ?? 0) > 0

              ? row['monthly_rent'].toString()

              : (row['rent']?.toString() ?? '0'),
          tenant: '',
          status: _normalizeUnitStatus(row['status']?.toString() ?? 'vacant'),
          propertyId: propertyId,
          propertyName: row['property_name']?.toString() ?? '',
          location: row['location']?.toString() ?? '',
          description: row['description']?.toString() ?? '',

          isBoosted: row['is_boosted'] == true,
          boostExpiresAt: row['boost_expires_at'] != null
              ? DateTime.tryParse(row['boost_expires_at'].toString())
              : null,
          likeCount: int.tryParse(row['like_count']?.toString() ?? '0') ?? 0,
        ),
      );
    }

    properties
      ..clear()
      ..addAll(propertyMap.values);

    apartments
      ..clear()
      ..addAll(loadedApartments);

    debugPrint(
      'Supabase: secure marketplace loaded '
      '${properties.length} properties and '
      '${apartments.length} vacant units.',
    );
  }

  // Load only properties and units belonging to the logged-in owner.
  // This is separate from the public marketplace loader.
  static Future<void> loadOwnerPropertiesFromSupabase() async {
    final user = supabase.auth.currentUser;

    if (user == null) {
      debugPrint('OWNER PROPERTIES: No authenticated user.');
      ownerProperties.clear();
      ownerApartments.clear();
      return;
    }

    // This loader is ONLY for property-owner accounts.
    // Never let a landlord, tenant, or JUMAA owner/admin
    // accidentally clear the shared property/unit state.
    final profile = await supabase
        .from('profiles')
        .select('role')
        .eq('id', user.id)
        .maybeSingle();

    final role = profile?['role']?.toString().toLowerCase().trim() ?? '';

    if (role != 'owner') {
      debugPrint(
        'OWNER PROPERTIES: skipped because current role=$role '
        '(user=${user.id})',
      );
      return;
    }

    debugPrint('OWNER PROPERTIES: loading properties for owner ${user.id}');

    final propertyResponse = await supabase
        .from('properties')
        .select('''
          id,
          owner_id,
          name,
          description,
          location,
          address,
          county,
          subcounty,
          latitude,
          longitude,
          email,
          phone,
          payment_method,
          mpesa_till_number,
          mpesa_paybill_number,
          mpesa_account_number,
          payments_enabled,
          image_paths
        ''')
        .eq('owner_id', user.id)
        .order('created_at', ascending: false);

    final rows = List<Map<String, dynamic>>.from(propertyResponse);

    final loadedOwnerProperties = <Property>[];

    for (final row in rows) {
      loadedOwnerProperties.add(
        Property(
          id: row['id']?.toString() ?? '',
          ownerId: row['owner_id']?.toString() ?? user.id,
          name: row['name']?.toString() ?? '',
          county: row['county']?.toString() ?? '',
          subcounty: row['subcounty']?.toString() ?? '',
          location: row['location']?.toString() ?? '',
          address: row['address']?.toString() ?? '',
          latitude: _toDouble(row['latitude']),
          longitude: _toDouble(row['longitude']),
          description: row['description']?.toString() ?? '',
          email: row['email']?.toString() ?? '',
          phone: row['phone']?.toString() ?? '',
          paymentMethod: row['payment_method']?.toString() ?? 'till',
          mpesaTillNumber: row['mpesa_till_number']?.toString() ?? '',
          mpesaPaybillNumber: row['mpesa_paybill_number']?.toString() ?? '',
          mpesaAccountNumber: row['mpesa_account_number']?.toString() ?? '',
          paymentsEnabled: row['payments_enabled'] is bool
              ? row['payments_enabled'] as bool
              : true,
          imagePaths: row['image_paths'] is List
              ? List<String>.from(
                  (row['image_paths'] as List).map((item) => item.toString()),
                )
              : const [],
        ),
      );
    }

    final propertyIds = loadedOwnerProperties
        .map((property) => property.id)
        .toSet();

    final ownerUnits = <Apartment>[];

    if (propertyIds.isNotEmpty) {
      final unitResponse = await supabase
          .from('units')
          .select('''
            id,
            property_id,
            unit_number,
            unit_type,
            monthly_rent,

            rent,
            status
          ''')
          .inFilter('property_id', propertyIds.toList());

      for (final rawRow in unitResponse) {
        final row = Map<String, dynamic>.from(rawRow as Map);
        final propertyId = row['property_id']?.toString() ?? '';

        if (!propertyIds.contains(propertyId)) {
          continue;
        }

        final property = loadedOwnerProperties.firstWhere(
          (item) => item.id == propertyId,
        );

        ownerUnits.add(
          Apartment(
            id: row['id']?.toString() ?? '',
            number: row['unit_number']?.toString() ?? '',
            type: row['unit_type']?.toString() ?? '',
            rent: row['monthly_rent']?.toString() ?? '0',
            tenant: '',
            status: _normalizeUnitStatus(row['status']?.toString() ?? 'vacant'),
            propertyId: propertyId,
            propertyName: property.name,
            location: property.location,
            description: property.description,
          ),
        );
      }
    }

    ownerProperties
      ..clear()
      ..addAll(loadedOwnerProperties);

    ownerApartments
      ..clear()
      ..addAll(ownerUnits);

    debugPrint(
      'OWNER PROPERTIES: loaded '
      '${ownerProperties.length} properties and '
      '${ownerApartments.length} units for owner ${user.id}',
    );

    for (final property in ownerProperties) {
      debugPrint(
        'OWNER PROPERTY: ${property.name} '
        '(${property.id}) owner=${property.ownerId}',
      );
    }
  }

  static Future<void> loadUnitsFromSupabase() async {
    // Marketplace units are loaded together with their property through
    // get_public_marketplace(). This method is intentionally a no-op for
    // marketplace loading so we don't query the private units table.
    debugPrint(
      'Supabase: units are loaded through the secure marketplace RPC.',
    );
  }

  static Future<void> loadMarketplaceDataFromSupabase() async {
    // Properties must load first because units use property information
    // such as property name and location.
    await loadPropertiesFromSupabase();
    // Load units only after properties are available.
    await loadUnitsFromSupabase();
  }

  // ============================================================
  // PROPERTIES
  // ============================================================

  // Data is loaded from Supabase.
  // No hardcoded properties or apartments.
  // ============================================================
  // PUBLIC MARKETPLACE STATE
  // ============================================================

  static final List<Property> properties = [];

  static final List<Apartment> apartments = [];

  // ============================================================
  // OWNER / PRIVATE MANAGEMENT STATE
  // ============================================================

  static final List<Property> ownerProperties = [];

  static final List<Apartment> ownerApartments = [];

  static final List<Owner> owners = [];

  // ============================================================
  // OWNER PERSISTENCE
  // ============================================================

  static Future<void> loadOwners() async {
    final prefs = await SharedPreferences.getInstance();

    final count = prefs.getInt('owner_count') ?? 0;

    owners.clear();

    for (int i = 0; i < count; i++) {
      // Remove passwords saved by older JUMAA versions. Owner authentication
      // is handled exclusively by Supabase Auth.
      await prefs.remove('owner_${i}_password');
      final email = prefs.getString('owner_${i}_email');

      if (email == null || email.isEmpty) {
        continue;
      }

      owners.add(
        Owner(
          id:
              prefs.getString('owner_${i}_id') ??
              DateTime.now().millisecondsSinceEpoch.toString(),
          fullName: prefs.getString('owner_${i}_fullName') ?? '',
          email: email,
          phone: prefs.getString('owner_${i}_phone') ?? '',
          propertyName: prefs.getString('owner_${i}_propertyName') ?? '',
          location: prefs.getString('owner_${i}_location') ?? '',
          units: prefs.getString('owner_${i}_units') ?? '',
          address: prefs.getString('owner_${i}_address') ?? '',
        ),
      );
    }
  }

  static Future<void> saveOwners() async {
    final prefs = await SharedPreferences.getInstance();

    await prefs.setInt('owner_count', owners.length);

    for (int i = 0; i < owners.length; i++) {
      final owner = owners[i];

      // Clear any plaintext password left by earlier app versions.
      await prefs.remove('owner_${i}_password');
      await prefs.setString('owner_${i}_id', owner.id);
      await prefs.setString('owner_${i}_fullName', owner.fullName);
      await prefs.setString('owner_${i}_email', owner.email);
      await prefs.setString('owner_${i}_phone', owner.phone);
      await prefs.setString('owner_${i}_propertyName', owner.propertyName);
      await prefs.setString('owner_${i}_location', owner.location);
      await prefs.setString('owner_${i}_units', owner.units);
      await prefs.setString('owner_${i}_address', owner.address);
    }
  }

  static Owner? findOwnerByEmail(String email) {
    final normalized = email.trim().toLowerCase();

    for (final owner in owners) {
      if (owner.email.trim().toLowerCase() == normalized) {
        return owner;
      }
    }

    return null;
  }

  static final List<Landlord> landlords = [];

  static Future<void> loadLandlords() async {
    try {
      debugPrint('LANDLORDS: Loading landlords for current owner...');

      final user = supabase.auth.currentUser;

      if (user == null) {
        debugPrint('LANDLORDS: No authenticated user.');
        landlords.clear();
        return;
      }

      debugPrint('LANDLORDS: Current user = ${user.id}');

      // Get only properties belonging to the logged-in owner.
      final propertyRows = await supabase
          .from('properties')
          .select('id, name, landlord_id')
          .eq('owner_id', user.id);

      debugPrint(
        'LANDLORDS: Found ${propertyRows.length} property/properties '
        'for owner ${user.id}',
      );

      final landlordIds = <String>[];

      for (final row in propertyRows) {
        final landlordId = row['landlord_id']?.toString();

        if (landlordId != null &&
            landlordId.isNotEmpty &&
            !landlordIds.contains(landlordId)) {
          landlordIds.add(landlordId);
        }
      }

      landlords.clear();

      if (landlordIds.isEmpty) {
        debugPrint(
          'LANDLORDS: No landlords assigned to this owner properties.',
        );
        return;
      }

      // Load only landlords assigned to those properties.
      debugPrint(
        'LANDLORDS DEBUG: landlord IDs from properties = $landlordIds',
      );

      final landlordRows = await supabase
          .from('landlords')
          .select('id, full_name, email, phone')
          .inFilter('id', landlordIds);

      debugPrint(
        'LANDLORDS DEBUG: landlord query returned ${landlordRows.length} row(s)',
      );

      for (final landlordRow in landlordRows) {
        debugPrint(
          'LANDLORD DEBUG ROW: '
          'id=${landlordRow['id']} '
          'name=${landlordRow['full_name']} '
          'email=${landlordRow['email']}',
        );
      }

      final propertiesByLandlordId = <String, Map<String, dynamic>>{};

      for (final row in propertyRows) {
        final landlordId = row['landlord_id']?.toString();

        if (landlordId != null && landlordId.isNotEmpty) {
          propertiesByLandlordId[landlordId] = Map<String, dynamic>.from(row);
        }
      }

      for (final row in landlordRows) {
        final landlordId = row['id']?.toString() ?? '';

        if (landlordId.isEmpty) continue;

        final property = propertiesByLandlordId[landlordId];

        landlords.add(
          Landlord(
            id: landlordId,
            fullName: row['full_name']?.toString() ?? '',
            email: row['email']?.toString() ?? '',
            phone: row['phone']?.toString() ?? '',
            temporaryPassword: '',
            mustResetPassword: false,
            propertyName: property?['name']?.toString() ?? '',
            propertyId: property?['id']?.toString() ?? '',
          ),
        );
      }

      debugPrint(
        'LANDLORDS: Loaded ${landlords.length} landlord(s) '
        'for owner ${user.id}.',
      );
    } catch (e) {
      debugPrint('LANDLORDS LOAD ERROR: $e');
      rethrow;
    }
  }

  static Future<void> saveLandlords() async {
    final prefs = await SharedPreferences.getInstance();

    await prefs.setInt('landlord_count', landlords.length);

    for (int i = 0; i < landlords.length; i++) {
      final landlord = landlords[i];

      await prefs.setString('landlord_${i}_id', landlord.id);
      await prefs.setString('landlord_${i}_fullName', landlord.fullName);
      await prefs.setString('landlord_${i}_email', landlord.email);
      await prefs.setString('landlord_${i}_phone', landlord.phone);
      // Do not persist temporary or permanent passwords on the device.
      await prefs.remove('landlord_${i}_password');
      await prefs.setBool(
        'landlord_${i}_mustReset',
        landlord.mustResetPassword,
      );
      await prefs.setString(
        'landlord_${i}_propertyName',
        landlord.propertyName,
      );
      await prefs.setString('landlord_${i}_propertyId', landlord.propertyId);
    }
  }

  static Landlord? findLandlordByEmail(String email) {
    final normalized = email.trim().toLowerCase();

    for (final landlord in landlords) {
      if (landlord.email.trim().toLowerCase() == normalized) {
        return landlord;
      }
    }

    return null;
  }

  static Future<void> savePropertyDescription({
    required String propertyId,
    required String description,
  }) async {
    if (propertyId.isEmpty) {
      throw Exception('Property ID is missing.');
    }

    await supabase
        .from('properties')
        .update({'description': description.trim()})
        .eq('id', propertyId);

    final propertyIndex = properties.indexWhere(
      (property) => property.id == propertyId,
    );

    if (propertyIndex != -1) {
      properties[propertyIndex].description = description.trim();
    }

    for (final unit in apartments) {
      if (unit.propertyId == propertyId) {
        unit.description = description.trim();
      }
    }
  }

  static Future<Landlord?> loadLandlordProfile() async {
    final user = supabase.auth.currentUser;

    if (user == null) {
      return null;
    }

    try {
      final landlordRow = await supabase
          .from('landlords')
          .select('id, full_name, email, phone')
          .eq('id', user.id)
          .maybeSingle();

      if (landlordRow == null) {
        debugPrint(
          'LANDLORD PROFILE: No landlord found for auth user ${user.id}',
        );
        return null;
      }

      // The profiles table is authoritative for the mandatory first-login
      // password reset. Fail closed if its status cannot be read.
      final authProfile = await supabase
          .from('profiles')
          .select('role,must_reset_password')
          .eq('id', user.id)
          .maybeSingle();

      if (authProfile == null ||
          authProfile['role']?.toString().toLowerCase() != 'landlord') {
        throw Exception('Landlord authentication profile could not be verified.');
      }

      final propertyRow = await supabase
          .from('properties')
          .select('id, name')
          .eq('landlord_id', user.id)
          .maybeSingle();

      final landlord = Landlord(
        id: landlordRow['id']?.toString() ?? user.id,
        fullName: landlordRow['full_name']?.toString() ?? '',
        email: landlordRow['email']?.toString() ?? user.email ?? '',
        phone: landlordRow['phone']?.toString() ?? '',
        temporaryPassword: '',
        mustResetPassword: authProfile['must_reset_password'] == true,
        propertyName: propertyRow?['name']?.toString() ?? '',
        propertyId: propertyRow?['id']?.toString() ?? '',
      );

      landlords
        ..clear()
        ..add(landlord);

      debugPrint(
        'LANDLORD PROFILE: ${landlord.fullName} | '
        '${landlord.email} | '
        '${landlord.propertyName} | '
        '${landlord.propertyId}',
      );

      return landlord;
    } catch (e) {
      debugPrint('LANDLORD PROFILE LOAD ERROR: $e');
      return null;
    }
  }

  static Future<Map<String, dynamic>?> loadTenantProfile() async {
    final user = supabase.auth.currentUser;

    if (user == null) {
      debugPrint('TENANT PROFILE: No authenticated user.');
      return null;
    }

    try {
      // Load the tenant record first.
      final tenantRow = await supabase
          .from('tenants')
          .select('''
            id,
            auth_user_id,
            property_id,
            unit_id,
            full_name,
            email,
            phone,
            account_status,
            move_in_date,
            properties (
              id,
              name,
              description,
              location,
              address,
              phone,
              email,
              county,
              subcounty,
              is_suspended
            )
          ''')
          .eq('auth_user_id', user.id)
          .maybeSingle();

      if (tenantRow == null) {
        debugPrint('TENANT PROFILE: No tenant found for auth user ${user.id}');
        return null;
      }

      final profile = Map<String, dynamic>.from(tenantRow);

      // Tenant invitations require a password change before dashboard access.
      // Fail closed if the profile flag cannot be verified.
      var mustResetPassword = true;
      try {
        final authProfile = await supabase
            .from('profiles')
            .select('must_reset_password')
            .eq('id', user.id)
            .maybeSingle();

        if (authProfile == null) {
          throw Exception('Tenant authentication profile was not found.');
        }
        mustResetPassword = authProfile['must_reset_password'] == true;
      } catch (_) {
        debugPrint(
          'TENANT PASSWORD STATUS: could not verify reset requirement; '
          'requiring a password change.',
        );
      }
      profile['must_reset_password'] = mustResetPassword;

      final propertyId = tenantRow['property_id']?.toString().trim() ?? '';
      final unitId = tenantRow['unit_id']?.toString().trim() ?? '';

      debugPrint(
        'TENANT PROFILE: '
        '${tenantRow['full_name']} | '
        '${tenantRow['email']} | '
        'property=$propertyId | '
        'unit=$unitId',
      );

      // Explicitly load the assigned unit using tenants.unit_id.
      // We do this instead of relying on PostgREST's nested relationship,
      // because the tenant can have a valid unit_id even when the embedded
      // units relationship returns null.
      if (unitId.isNotEmpty) {
        try {
          final unitRow = await supabase
              .from('units')
              .select('''
                id,
                property_id,
                unit_number,
                unit_type,
                rent,
                monthly_rent,
                status
              ''')
              .eq('id', unitId)
              .maybeSingle();

          if (unitRow != null) {
            profile['units'] = Map<String, dynamic>.from(unitRow);

            debugPrint(
              'TENANT UNIT LOAD: '
              'id=${unitRow['id']} | '
              'number=${unitRow['unit_number']} | '
              'type=${unitRow['unit_type']} | '
              'rent=${unitRow['monthly_rent'] ?? unitRow['rent']} | '
              'status=${unitRow['status']}',
            );
          } else {
            profile['units'] = null;

            debugPrint('TENANT UNIT LOAD: No unit found for unit_id=$unitId');
          }
        } catch (e) {
          profile['units'] = null;
          debugPrint('TENANT UNIT LOAD ERROR: $e');
        }
      } else {
        profile['units'] = null;
        debugPrint('TENANT UNIT LOAD: Tenant has no unit_id.');
      }

      debugPrint('TENANT PROPERTY DATA: ${profile['properties']}');
      debugPrint('TENANT UNIT DATA: ${profile['units']}');

      return profile;
    } catch (e) {
      debugPrint('TENANT PROFILE LOAD ERROR: $e');
      return null;
    }
  }

  static Future<Landlord?> loadLandlordById(String id) async {
    final row = await supabase
        .from('landlords')
        .select('id, full_name, email, phone')
        .eq('id', id)
        .maybeSingle();

    if (row == null) {
      return null;
    }

    final propertyRow = await supabase
        .from('properties')
        .select('id, name')
        .eq('landlord_id', id)
        .maybeSingle();

    return Landlord(
      id: row['id']?.toString() ?? id,
      fullName: row['full_name']?.toString() ?? '',
      email: row['email']?.toString() ?? '',
      phone: row['phone']?.toString() ?? '',
      temporaryPassword: '',
      mustResetPassword: false,
      propertyName: propertyRow?['name']?.toString() ?? '',
      propertyId: propertyRow?['id']?.toString() ?? '',
    );
  }
}

// ============================================================
// TENANT FIRST-LOGIN PASSWORD CHANGE
// ============================================================

class TenantResetPasswordPage extends StatefulWidget {
  final Map<String, dynamic> tenantProfile;

  const TenantResetPasswordPage({super.key, required this.tenantProfile});

  @override
  State<TenantResetPasswordPage> createState() =>
      _TenantResetPasswordPageState();
}

class _TenantResetPasswordPageState extends State<TenantResetPasswordPage> {
  final _passwordController = TextEditingController();
  final _confirmController = TextEditingController();
  bool _obscurePassword = true;
  bool _obscureConfirm = true;
  bool _saving = false;

  Future<void> _savePassword() async {
    final password = _passwordController.text;
    final confirmation = _confirmController.text;

    if (password.length < 8) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Your new password must be at least 8 characters.'),
        ),
      );
      return;
    }

    if (password != confirmation) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('The passwords do not match.')),
      );
      return;
    }

    setState(() => _saving = true);
    try {
      final response = await OpenNestStore.supabase.functions.invoke(
        'update-tenant-password',
        body: {'new_password': password},
      );
      final data = response.data;
      if (data is! Map || data['success'] != true) {
        throw Exception(
          data is Map && data['error'] != null
              ? data['error'].toString()
              : 'Could not update your password.',
        );
      }

      widget.tenantProfile['must_reset_password'] = false;
      if (!mounted) return;

      Navigator.pushAndRemoveUntil(
        context,
        MaterialPageRoute(
          builder: (_) => TenantDashboardPage(
            tenantProfile: widget.tenantProfile,
          ),
        ),
        (route) => false,
      );
    } catch (error) {
      if (!mounted) return;
      setState(() => _saving = false);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            error.toString().replaceFirst('Exception: ', ''),
          ),
          behavior: SnackBarBehavior.floating,
        ),
      );
    }
  }

  @override
  void dispose() {
    _passwordController.dispose();
    _confirmController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final name = widget.tenantProfile['full_name']?.toString() ?? 'Tenant';
    return Scaffold(
      appBar: AppBar(
        automaticallyImplyLeading: false,
        title: const Text('Create New Password'),
      ),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.all(24),
          children: [
            const SizedBox(height: 24),
            const Icon(Icons.lock_reset_rounded, size: 72),
            const SizedBox(height: 20),
            const Text(
              'Secure your account',
              textAlign: TextAlign.center,
              style: TextStyle(fontSize: 26, fontWeight: FontWeight.bold),
            ),
            const SizedBox(height: 10),
            Text(
              'Welcome $name. Your temporary password is for first-time '
              'access only. Create a new password to continue to JUMAA.',
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: 30),
            TextField(
              controller: _passwordController,
              obscureText: _obscurePassword,
              decoration: InputDecoration(
                labelText: 'New password',
                border: const OutlineInputBorder(),
                suffixIcon: IconButton(
                  onPressed: () => setState(
                    () => _obscurePassword = !_obscurePassword,
                  ),
                  icon: Icon(
                    _obscurePassword
                        ? Icons.visibility_outlined
                        : Icons.visibility_off_outlined,
                  ),
                ),
              ),
            ),
            const SizedBox(height: 16),
            TextField(
              controller: _confirmController,
              obscureText: _obscureConfirm,
              decoration: InputDecoration(
                labelText: 'Confirm new password',
                border: const OutlineInputBorder(),
                suffixIcon: IconButton(
                  onPressed: () => setState(
                    () => _obscureConfirm = !_obscureConfirm,
                  ),
                  icon: Icon(
                    _obscureConfirm
                        ? Icons.visibility_outlined
                        : Icons.visibility_off_outlined,
                  ),
                ),
              ),
            ),
            const SizedBox(height: 24),
            FilledButton(
              onPressed: _saving ? null : _savePassword,
              child: _saving
                  ? const SizedBox(
                      height: 20,
                      width: 20,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Text('SAVE NEW PASSWORD'),
            ),
          ],
        ),
      ),
    );
  }
}

// ============================================================
// JUMAA - TENANT DASHBOARD
// ============================================================

class TenantDashboardPage extends StatefulWidget {
  final Map<String, dynamic> tenantProfile;

  const TenantDashboardPage({super.key, required this.tenantProfile});

  @override
  State<TenantDashboardPage> createState() => _TenantDashboardPageState();
}

class _TenantDashboardPageState extends State<TenantDashboardPage> {
  int currentIndex = 0;
  bool _isSubscriptionRestricted = false;

  @override
  void initState() {
    super.initState();
    _checkSubscriptionAccess();
  }

  Future<void> _checkSubscriptionAccess() async {
    try {
      final access = await OpenNestStore.supabase.rpc(
        'get_jumaa_account_access_state',
      );
      final restricted = access is Map && access['is_restricted'] == true;
      if (!mounted) return;
      setState(() {
        _isSubscriptionRestricted = restricted;
        if (restricted && !const [1, 5].contains(currentIndex)) {
          currentIndex = 1;
        }
      });
    } catch (error) {
      debugPrint('TENANT SUBSCRIPTION ACCESS CHECK ERROR: $error');
    }
  }

  Map<String, dynamic> get tenant {
    return widget.tenantProfile;
  }

  Map<String, dynamic> get property {
    final value = tenant['properties'];
    if (value is Map) {
      return Map<String, dynamic>.from(value);
    }
    return {};
  }

  Map<String, dynamic> get unit {
    final value = tenant['units'];
    if (value is Map) {
      return Map<String, dynamic>.from(value);
    }
    return {};
  }

  String _value(dynamic value, [String fallback = 'Not provided']) {
    final text = value?.toString().trim() ?? '';
    return text.isEmpty ? fallback : text;
  }

  Future<bool> _isTenantPropertySuspended() async {
    final propertyId = tenant['property_id']?.toString().trim() ?? '';

    if (propertyId.isEmpty) {
      debugPrint(
        'TENANT SUSPENSION: No property ID available; '
        'treating property as active.',
      );
      return false;
    }

    try {
      final row = await OpenNestStore.supabase
          .from('properties')
          .select('is_suspended')
          .eq('id', propertyId)
          .maybeSingle();

      final suspended = row?['is_suspended'] == true;

      debugPrint(
        'TENANT SUSPENSION: property=$propertyId '
        'is_suspended=$suspended',
      );

      return suspended;
    } catch (e) {
      debugPrint('TENANT SUSPENSION CHECK ERROR: $e');

      // Do not unexpectedly lock a tenant because of a temporary
      // network/query failure. The server-side property state will
      // still be enforced where applicable.
      return false;
    }
  }

  Future<void> _selectPage(int index) async {
    if (!mounted) return;

    try {
      final access = await OpenNestStore.supabase.rpc(
        'get_jumaa_account_access_state',
      );
      final restricted = access is Map && access['is_restricted'] == true;
      if (mounted && restricted != _isSubscriptionRestricted) {
        setState(() {
          _isSubscriptionRestricted = restricted;
          if (restricted && !const [1, 5].contains(currentIndex)) {
            currentIndex = 1;
          }
        });
      }
      if (restricted) {
        if (!const [1, 5].contains(index)) {
          if (mounted) {
            setState(() => currentIndex = 1);
            ScaffoldMessenger.of(context).showSnackBar(
              const SnackBar(
                content: Text('Your property owner subscription is suspended. Messages and Settings remain available.'),
              ),
            );
          }
          return;
        }
        if (!mounted) return;
        setState(() => currentIndex = index);
        return;
      }
    } catch (error) {
      debugPrint('TENANT SUBSCRIPTION ACCESS REFRESH ERROR: $error');
      if (_isSubscriptionRestricted && !const [1, 5].contains(index)) {
        if (mounted) setState(() => currentIndex = 1);
        return;
      }
    }

    // Dashboard is always available when the subscription is active.
    if (index == 0) {
      setState(() => currentIndex = 0);
      return;
    }

    final suspended = await _isTenantPropertySuspended();

    if (!mounted) return;

    if (suspended) {
      debugPrint(
        'TENANT NAV LOCK: property is suspended; '
        'blocked index=$index',
      );

      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'This apartment is currently suspended. '
            'Only your dashboard is accessible.',
          ),
          behavior: SnackBarBehavior.floating,
        ),
      );

      // Make sure the tenant remains on Dashboard.
      if (currentIndex != 0) {
        setState(() {
          currentIndex = 0;
        });
      }

      return;
    }

    setState(() {
      currentIndex = index;
    });

    debugPrint('TENANT NAV DEBUG: currentIndex changed to $currentIndex');
  }

  List<Widget> get pages => [
    _buildDashboardPage(),
    ChatListScreen(
      tenantProfile: widget.tenantProfile,
      propertyId: widget.tenantProfile['property_id']?.toString(),
      propertyName: property['name']?.toString(),
    ),
    const TenantAnnouncementsPage(),
    TenantNotificationsPage(tenantProfile: widget.tenantProfile),
    TenantRentCollectionPage(tenantProfile: widget.tenantProfile),
    SettingsPage(
      isDarkMode: Theme.of(context).brightness == Brightness.dark,
      onDarkModeChanged: (enabled) {
        final state = context.findAncestorStateOfType<_ApartmentAppState>();

        state?._setDarkMode(enabled);
      },
      showLogout: true,
      tenantProfile: widget.tenantProfile,
    ),
  ];

  Widget _buildDashboardPage() {
    final tenantName = _value(tenant['full_name'], 'Tenant');
    final propertyName = _value(property['name'], 'My Home');
    final unitNumber = _value(unit['unit_number'], '');
    final unitType = _value(unit['unit_type'], '');
    final rent = _value(unit['monthly_rent'] ?? unit['rent'], '');
    final location = _value(property['location'], '');
    final accountStatus = _value(tenant['account_status'], 'active');

    final hasUnit = unitNumber.isNotEmpty;
    final hasRent = rent.isNotEmpty;
    final hasLocation = location.isNotEmpty;
    final hasUnitType = unitType.isNotEmpty;

    return Scaffold(
      appBar: AppBar(
        title: const Text(
          'My Home',
          style: TextStyle(fontWeight: FontWeight.bold),
        ),
        actions: [
          IconButton(
            tooltip: 'Logout',
            icon: const Icon(Icons.logout),
            onPressed: () async {
              final navigator = Navigator.of(context);

              await OpenNestStore.supabase.auth.signOut();

              if (!mounted) return;

              final prefs = await SharedPreferences.getInstance();
              await prefs.remove('jumaa_logged_in');
              await prefs.remove('jumaa_logged_in_email');
              await prefs.remove('jumaa_logged_in_role');

              if (!mounted) return;

              navigator.pushAndRemoveUntil(
                MaterialPageRoute(builder: (_) => const JUMAALoginPage()),
                (route) => false,
              );
            },
          ),
        ],
      ),
      body: RefreshIndicator(
        onRefresh: () async {
          final profile = await OpenNestStore.loadTenantProfile();

          if (!mounted || profile == null) return;

          setState(() {
            widget.tenantProfile
              ..clear()
              ..addAll(profile);
          });
        },
        child: ListView(
          physics: const AlwaysScrollableScrollPhysics(),
          padding: const EdgeInsets.fromLTRB(20, 18, 20, 30),
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Welcome, $tenantName 👋',
                        style: const TextStyle(
                          fontSize: 27,
                          fontWeight: FontWeight.w800,
                          color: Color(0xFF0B3D2E),
                        ),
                      ),
                      const SizedBox(height: 7),
                      const Text(
                        "Here's what's happening with your home.",
                        style: TextStyle(color: Colors.black54, fontSize: 15),
                      ),
                    ],
                  ),
                ),
              ],
            ),

            const SizedBox(height: 24),

            // ----------------------------------------------------------
            // MY HOME
            // ----------------------------------------------------------
            Card(
              elevation: 2,
              margin: EdgeInsets.zero,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(22),
              ),
              child: Padding(
                padding: const EdgeInsets.all(20),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Container(
                          width: 54,
                          height: 54,
                          decoration: BoxDecoration(
                            color: const Color(0xFFE8F3EE),
                            borderRadius: BorderRadius.circular(16),
                          ),
                          child: const Icon(
                            Icons.apartment_rounded,
                            color: Color(0xFF0B3D2E),
                            size: 29,
                          ),
                        ),
                        const SizedBox(width: 14),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              const Text(
                                'MY HOME',
                                style: TextStyle(
                                  fontSize: 11,
                                  fontWeight: FontWeight.bold,
                                  color: Colors.black54,
                                  letterSpacing: 1,
                                ),
                              ),
                              const SizedBox(height: 4),
                              Text(
                                propertyName,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  fontSize: 21,
                                  fontWeight: FontWeight.w800,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),

                    const SizedBox(height: 20),

                    if (hasUnit)
                      Container(
                        width: double.infinity,
                        padding: const EdgeInsets.all(16),
                        decoration: BoxDecoration(
                          color: const Color(0xFFF5F8F6),
                          borderRadius: BorderRadius.circular(16),
                        ),
                        child: Row(
                          children: [
                            const Icon(
                              Icons.door_front_door_outlined,
                              color: Color(0xFF0B3D2E),
                            ),
                            const SizedBox(width: 12),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  const Text(
                                    'YOUR UNIT',
                                    style: TextStyle(
                                      fontSize: 10,
                                      fontWeight: FontWeight.bold,
                                      color: Colors.black54,
                                      letterSpacing: 0.8,
                                    ),
                                  ),
                                  const SizedBox(height: 3),
                                  Text(
                                    unitNumber,
                                    style: const TextStyle(
                                      fontSize: 20,
                                      fontWeight: FontWeight.w800,
                                    ),
                                  ),
                                  if (hasUnitType) ...[
                                    const SizedBox(height: 2),
                                    Text(
                                      unitType,
                                      style: const TextStyle(
                                        color: Colors.black54,
                                        fontSize: 13,
                                      ),
                                    ),
                                  ],
                                ],
                              ),
                            ),
                          ],
                        ),
                      )
                    else
                      _emptyHomeMessage(
                        Icons.home_work_outlined,
                        'No unit assigned yet',
                        'Your property manager has not assigned a unit to this account.',
                      ),

                    if (hasLocation) ...[
                      const SizedBox(height: 14),
                      Row(
                        children: [
                          const Icon(
                            Icons.location_on_outlined,
                            size: 20,
                            color: Colors.black54,
                          ),
                          const SizedBox(width: 9),
                          Expanded(
                            child: Text(
                              location,
                              style: const TextStyle(
                                color: Colors.black54,
                                fontSize: 14,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ],
                  ],
                ),
              ),
            ),

            const SizedBox(height: 16),

            // ----------------------------------------------------------
            // RENT
            // ----------------------------------------------------------
            Card(
              elevation: 1,
              margin: EdgeInsets.zero,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(20),
              ),
              child: InkWell(
                borderRadius: BorderRadius.circular(20),
                onTap: () => _selectPage(4),
                child: Padding(
                  padding: const EdgeInsets.all(18),
                  child: Row(
                    children: [
                      Container(
                        width: 48,
                        height: 48,
                        decoration: BoxDecoration(
                          color: const Color(0xFFE8F3EE),
                          borderRadius: BorderRadius.circular(14),
                        ),
                        child: const Icon(
                          Icons.payments_outlined,
                          color: Color(0xFF0B3D2E),
                        ),
                      ),
                      const SizedBox(width: 14),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            const Text(
                              'RENT',
                              style: TextStyle(
                                fontSize: 11,
                                fontWeight: FontWeight.bold,
                                color: Colors.black54,
                                letterSpacing: 0.8,
                              ),
                            ),
                            const SizedBox(height: 4),
                            Text(
                              hasRent ? rent : 'Rent details unavailable',
                              style: TextStyle(
                                fontSize: 18,
                                fontWeight: FontWeight.w800,
                                color: hasRent
                                    ? const Color(0xFF0B3D2E)
                                    : Colors.black54,
                              ),
                            ),
                          ],
                        ),
                      ),
                      const Icon(
                        Icons.chevron_right_rounded,
                        color: Colors.black45,
                      ),
                    ],
                  ),
                ),
              ),
            ),

            const SizedBox(height: 18),

            // ----------------------------------------------------------
            // ACCOUNT STATUS
            // ----------------------------------------------------------
            Row(
              children: [
                const Icon(
                  Icons.verified_user_outlined,
                  size: 19,
                  color: Color(0xFF0B3D2E),
                ),
                const SizedBox(width: 8),
                const Text(
                  'Account',
                  style: TextStyle(
                    fontWeight: FontWeight.w600,
                    color: Colors.black87,
                  ),
                ),
                const Spacer(),
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 5,
                  ),
                  decoration: BoxDecoration(
                    color: Colors.green.shade50,
                    borderRadius: BorderRadius.circular(20),
                  ),
                  child: Text(
                    accountStatus.toUpperCase(),
                    style: TextStyle(
                      color: Colors.green.shade700,
                      fontWeight: FontWeight.bold,
                      fontSize: 10,
                    ),
                  ),
                ),
              ],
            ),

            const SizedBox(height: 26),

            const Text(
              'Tenant Services',
              style: TextStyle(fontSize: 19, fontWeight: FontWeight.w800),
            ),

            const SizedBox(height: 12),

            Row(
              children: [
                Expanded(
                  child: _serviceCard(
                    icon: Icons.payments_outlined,
                    title: 'Payments',
                    subtitle: 'Rent & history',
                    onTap: () => _selectPage(4),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: _serviceCard(
                    icon: Icons.build_outlined,
                    title: 'Maintenance',
                    subtitle: 'Request repairs',
                    onTap: () {
                      ScaffoldMessenger.of(context).showSnackBar(
                        const SnackBar(
                          content: Text(
                            'Maintenance is currently unavailable. '
                            'Only your dashboard is accessible.',
                          ),
                          behavior: SnackBarBehavior.floating,
                        ),
                      );
                    },
                  ),
                ),
              ],
            ),

            const SizedBox(height: 12),

            Row(
              children: [
                Expanded(
                  child: _serviceCard(
                    icon: Icons.chat_bubble_outline,
                    title: 'Messages',
                    subtitle: 'Contact landlord',
                    onTap: () => _selectPage(1),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: _serviceCard(
                    icon: Icons.notifications_none,
                    title: 'Notifications',
                    subtitle: 'Stay updated',
                    onTap: () => _selectPage(3),
                  ),
                ),
              ],
            ),

            const SizedBox(height: 12),

            _serviceCard(
              icon: Icons.campaign_outlined,
              title: 'Announcements',
              subtitle: 'Apartment updates',
              onTap: () => _selectPage(2),
            ),
          ],
        ),
      ),
    );
  }

  Widget _emptyHomeMessage(IconData icon, String title, String subtitle) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: const Color(0xFFF8F8F8),
        borderRadius: BorderRadius.circular(16),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, color: Colors.black45),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: const TextStyle(
                    fontWeight: FontWeight.w700,
                    fontSize: 14,
                  ),
                ),
                const SizedBox(height: 3),
                Text(
                  subtitle,
                  style: const TextStyle(
                    color: Colors.black54,
                    fontSize: 12,
                    height: 1.4,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _serviceCard({
    required IconData icon,
    required String title,
    required String subtitle,
    required VoidCallback onTap,
  }) {
    final accentColors = <String, Color>{
      'Payments': const Color(0xFF4F46E5),
      'Maintenance': const Color(0xFFF97316),
      'Messages': const Color(0xFF0EA5E9),
      'Notifications': const Color(0xFFE11D48),
      'Announcements': const Color(0xFF16A34A),
    };

    final accent = accentColors[title] ?? const Color(0xFF6366F1);

    return Card(
      elevation: 1,
      margin: EdgeInsets.zero,
      shadowColor: accent.withValues(alpha: 0.15),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
      child: InkWell(
        borderRadius: BorderRadius.circular(14),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 11),
          child: Row(
            children: [
              Container(
                width: 38,
                height: 38,
                decoration: BoxDecoration(
                  color: accent.withValues(alpha: 0.10),
                  borderRadius: BorderRadius.circular(11),
                ),
                child: Icon(icon, size: 21, color: accent),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 13.5,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      subtitle,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 10.5,
                        color: Colors.grey.shade600,
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                  ],
                ),
              ),
              Icon(
                Icons.chevron_right_rounded,
                size: 19,
                color: accent.withValues(alpha: 0.65),
              ),
            ],
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final pages = [
      _buildDashboardPage(),
      ChatListScreen(
        tenantProfile: widget.tenantProfile,
        propertyId: widget.tenantProfile['property_id']?.toString(),
        propertyName: property['name']?.toString(),
      ),
      const TenantAnnouncementsPage(),
      TenantNotificationsPage(tenantProfile: widget.tenantProfile),
      TenantRentCollectionPage(tenantProfile: widget.tenantProfile),
      SettingsPage(
        isDarkMode: Theme.of(context).brightness == Brightness.dark,
        onDarkModeChanged: (enabled) {
          final state = context.findAncestorStateOfType<_ApartmentAppState>();

          state?._setDarkMode(enabled);
        },
        showLogout: true,
        tenantProfile: widget.tenantProfile,
      ),
    ];

    return PopScope<Object?>(
      canPop: false,
      onPopInvokedWithResult: (didPop, result) {
        if (didPop) return;
        if (_isSubscriptionRestricted) {
          if (currentIndex != 1) {
            setState(() => currentIndex = 1);
          } else {
            ScaffoldMessenger.of(context)
              ..hideCurrentSnackBar()
              ..showSnackBar(
                const SnackBar(content: Text('Messages and Settings remain available while the owner subscription is suspended.')),
              );
          }
        } else if (currentIndex != 0) {
          setState(() => currentIndex = 0);
        } else {
          ScaffoldMessenger.of(context)
            ..hideCurrentSnackBar()
            ..showSnackBar(
              const SnackBar(content: Text('You are already on your home dashboard.')),
            );
        }
      },
      child: Scaffold(
      body: IndexedStack(index: currentIndex, children: pages),
      bottomNavigationBar: NavigationBarTheme(
        data: const NavigationBarThemeData(
          height: 62,
          labelTextStyle: WidgetStatePropertyAll(
            TextStyle(fontSize: 9, fontWeight: FontWeight.w600),
          ),
          iconTheme: WidgetStatePropertyAll(IconThemeData(size: 21)),
        ),
        child: NavigationBar(
          selectedIndex: _isSubscriptionRestricted
              ? SubscriptionAccessPolicy.visiblePageIndices(
                  'tenant',
                  restricted: true,
                ).indexOf(currentIndex)
              : currentIndex,
          onDestinationSelected: (visibleIndex) {
            final visible = _isSubscriptionRestricted
                ? SubscriptionAccessPolicy.visiblePageIndices(
                    'tenant',
                    restricted: true,
                  )
                : List<int>.generate(pages.length, (index) => index);
            _selectPage(visible[visibleIndex]);
          },
          destinations: _isSubscriptionRestricted
              ? const [
                  NavigationDestination(
                    icon: Icon(Icons.chat_bubble_outline),
                    selectedIcon: Icon(Icons.chat_bubble),
                    label: 'Messages',
                  ),
                  NavigationDestination(
                    icon: Icon(Icons.settings_outlined),
                    selectedIcon: Icon(Icons.settings),
                    label: 'Settings',
                  ),
                ]
              : const [
            NavigationDestination(
              icon: Icon(Icons.dashboard_outlined),
              selectedIcon: Icon(Icons.dashboard),
              label: 'Dashboard',
            ),
            NavigationDestination(
              icon: Icon(Icons.chat_bubble_outline),
              selectedIcon: Icon(Icons.chat_bubble),
              label: 'Messages',
            ),
            NavigationDestination(
              icon: Icon(Icons.campaign_outlined),
              selectedIcon: Icon(Icons.campaign),
              label: 'Announcements',
            ),
            NavigationDestination(
              icon: Icon(Icons.notifications_none),
              selectedIcon: Icon(Icons.notifications),
              label: 'Notifications',
            ),
            NavigationDestination(
              icon: Icon(Icons.payments_outlined),
              selectedIcon: Icon(Icons.payments),
              label: 'Payments',
            ),
            NavigationDestination(
              icon: Icon(Icons.settings_outlined),
              selectedIcon: Icon(Icons.settings),
              label: 'Settings',
            ),
          ],
        ),
      ),
      ),
    );
  }
}

// ============================================================
// TENANT ANNOUNCEMENTS
// ============================================================

class TenantAnnouncementsPage extends StatelessWidget {
  const TenantAnnouncementsPage({super.key});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text(
          'Announcements',
          style: TextStyle(fontWeight: FontWeight.bold),
        ),
      ),
      body: ListView(
        padding: const EdgeInsets.all(20),
        children: const [
          Card(
            child: ListTile(
              leading: Icon(Icons.campaign_outlined),
              title: Text('No announcements yet'),
              subtitle: Text(
                'Apartment announcements from management will appear here.',
              ),
            ),
          ),
        ],
      ),
    );
  }
}

// ============================================================
// TENANT NOTIFICATIONS
// ============================================================

class TenantNotificationsPage extends StatefulWidget {
  final Map<String, dynamic> tenantProfile;

  const TenantNotificationsPage({super.key, required this.tenantProfile});

  @override
  State<TenantNotificationsPage> createState() =>
      _TenantNotificationsPageState();
}

class _TenantNotificationsPageState extends State<TenantNotificationsPage> {
  List<Map<String, dynamic>> _notifications = [];
  bool _loading = true;

  String get _propertyId =>
      widget.tenantProfile['property_id']?.toString() ?? '';

  String get _tenantId => widget.tenantProfile['id']?.toString() ?? '';

  @override
  void initState() {
    super.initState();
    _loadNotifications();
  }

  Future<void> _loadNotifications() async {
    if (_propertyId.isEmpty) {
      if (mounted) {
        setState(() => _loading = false);
      }
      return;
    }

    try {
      final response = await OpenNestStore.supabase
          .from('notifications')
          .select(
            'id, user_id, property_id, title, message, type, '
            'is_read, created_at, sender_type, sender_name',
          )
          .eq('property_id', _propertyId)
          .order('created_at', ascending: false);

      if (!mounted) return;

      setState(() {
        _notifications = List<Map<String, dynamic>>.from(response);
        _loading = false;
      });
    } catch (e) {
      debugPrint('TENANT NOTIFICATIONS LOAD ERROR: $e');

      if (!mounted) return;

      setState(() => _loading = false);

      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Could not load notifications: $e')),
      );
    }
  }

  Future<void> _createNotification() async {
    final titleController = TextEditingController();
    final messageController = TextEditingController();

    final result = await showDialog<bool>(
      context: context,
      builder: (dialogContext) {
        return AlertDialog(
          title: const Text('Add Notification'),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                TextField(
                  controller: titleController,
                  decoration: const InputDecoration(
                    labelText: 'Title',
                    hintText: 'e.g. Water interruption',
                    border: OutlineInputBorder(),
                  ),
                ),
                const SizedBox(height: 14),
                TextField(
                  controller: messageController,
                  maxLines: 4,
                  decoration: const InputDecoration(
                    labelText: 'Message',
                    hintText: 'Write your notification...',
                    border: OutlineInputBorder(),
                  ),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext, false),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () {
                if (titleController.text.trim().isEmpty ||
                    messageController.text.trim().isEmpty) {
                  ScaffoldMessenger.of(context).showSnackBar(
                    const SnackBar(
                      content: Text('Enter both a title and message.'),
                    ),
                  );
                  return;
                }

                Navigator.pop(dialogContext, true);
              },
              child: const Text('Post Notification'),
            ),
          ],
        );
      },
    );

    if (result != true) {
      titleController.dispose();
      messageController.dispose();
      return;
    }

    if (_propertyId.isEmpty || _tenantId.isEmpty) {
      titleController.dispose();
      messageController.dispose();

      if (!mounted) return;

      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Your apartment information is missing.')),
      );
      return;
    }

    try {
      await OpenNestStore.supabase.from('notifications').insert({
        'user_id': OpenNestStore.supabase.auth.currentUser?.id,
        'property_id': _propertyId,
        'title': titleController.text.trim(),
        'message': messageController.text.trim(),
        'type': 'general',
        'is_read': false,
        'sender_type': 'tenant',
        'sender_name':
            widget.tenantProfile['full_name']?.toString() ??
            widget.tenantProfile['name']?.toString() ??
            'Tenant',
      });

      titleController.dispose();
      messageController.dispose();

      await _loadNotifications();

      if (!mounted) return;

      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'Notification posted. Everyone in your apartment can see it.',
          ),
        ),
      );
    } catch (e) {
      titleController.dispose();
      messageController.dispose();

      debugPrint('TENANT NOTIFICATION CREATE ERROR: $e');

      if (!mounted) return;

      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Could not create notification: $e')),
      );
    }
  }

  String _formatDate(dynamic value) {
    if (value == null) return '';

    final date = DateTime.tryParse(value.toString());

    if (date == null) return value.toString();

    return '${date.day.toString().padLeft(2, '0')}/'
        '${date.month.toString().padLeft(2, '0')}/'
        '${date.year} '
        '${date.hour.toString().padLeft(2, '0')}:'
        '${date.minute.toString().padLeft(2, '0')}';
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text(
          'Notifications',
          style: TextStyle(fontWeight: FontWeight.bold),
        ),
        actions: [
          IconButton(
            tooltip: 'Refresh',
            icon: const Icon(Icons.refresh),
            onPressed: _loadNotifications,
          ),
        ],
      ),

      floatingActionButton: FloatingActionButton.extended(
        heroTag: 'notifications_add',
        onPressed: _createNotification,
        icon: const Icon(Icons.add),
        label: const Text('Add Notification'),
      ),

      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : RefreshIndicator(
              onRefresh: _loadNotifications,
              child: ListView(
                padding: const EdgeInsets.all(18),
                children: [
                  Card(
                    child: Padding(
                      padding: const EdgeInsets.all(16),
                      child: Row(
                        children: [
                          const CircleAvatar(
                            child: Icon(Icons.campaign_outlined),
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                const Text(
                                  'Apartment Notifications',
                                  style: TextStyle(
                                    fontWeight: FontWeight.bold,
                                    fontSize: 16,
                                  ),
                                ),
                                const SizedBox(height: 5),
                                Text(
                                  'Tenants and landlords can post important '
                                  'updates. Everyone in this apartment can '
                                  'see them.',
                                  style: TextStyle(
                                    color: Colors.grey.shade600,
                                    fontSize: 13,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),

                  const SizedBox(height: 22),

                  const Text(
                    'Recent Notifications',
                    style: TextStyle(fontSize: 19, fontWeight: FontWeight.bold),
                  ),

                  const SizedBox(height: 12),

                  if (_notifications.isEmpty)
                    Card(
                      child: Padding(
                        padding: const EdgeInsets.all(28),
                        child: Column(
                          children: [
                            Icon(
                              Icons.notifications_none_outlined,
                              size: 55,
                              color: Colors.grey.shade500,
                            ),
                            const SizedBox(height: 12),
                            const Text(
                              'No notifications yet',
                              style: TextStyle(
                                fontSize: 17,
                                fontWeight: FontWeight.bold,
                              ),
                            ),
                            const SizedBox(height: 6),
                            Text(
                              'Be the first to post an important update '
                              'for your apartment.',
                              textAlign: TextAlign.center,
                              style: TextStyle(color: Colors.grey.shade600),
                            ),
                          ],
                        ),
                      ),
                    )
                  else
                    ..._notifications.map((notification) {
                      final title = notification['title']?.toString() ?? '';
                      final message = notification['message']?.toString() ?? '';
                      final createdAt = notification['created_at'];

                      final isMine =
                          notification['user_id']?.toString() ==
                          OpenNestStore.supabase.auth.currentUser?.id;

                      return Card(
                        margin: const EdgeInsets.only(bottom: 10),
                        child: ListTile(
                          contentPadding: const EdgeInsets.symmetric(
                            horizontal: 16,
                            vertical: 8,
                          ),
                          leading: const CircleAvatar(
                            child: Icon(Icons.notifications_outlined),
                          ),
                          title: Text(
                            title,
                            style: const TextStyle(fontWeight: FontWeight.bold),
                          ),
                          subtitle: Padding(
                            padding: const EdgeInsets.only(top: 6),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(message),
                                const SizedBox(height: 7),
                                Text(
                                  '${isMine ? 'You' : 'Apartment member'}'
                                  ' • ${_formatDate(createdAt)}',
                                  style: TextStyle(
                                    color: Colors.grey.shade600,
                                    fontSize: 12,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      );
                    }),
                ],
              ),
            ),
    );
  }
}

class TenantsPage extends StatefulWidget {
  const TenantsPage({super.key});

  @override
  State<TenantsPage> createState() => _TenantsPageState();
}

class _TenantsPageState extends State<TenantsPage> {
  String searchQuery = '';

  final List<Tenant> tenants = [];

  bool _loadingTenants = true;
  String? _tenantLoadError;

  @override
  void initState() {
    super.initState();
    _loadTenants();
  }

  Future<void> _loadTenants() async {
    try {
      final currentUser = OpenNestStore.supabase.auth.currentUser;

      if (currentUser == null) {
        debugPrint('TENANTS: skipped because there is no authenticated user.');
        return;
      }

      final profile = await OpenNestStore.supabase
          .from('profiles')
          .select('role')
          .eq('id', currentUser.id)
          .maybeSingle();

      final role = profile?['role']?.toString().toLowerCase().trim() ?? '';

      if (role != 'owner') {
        debugPrint(
          'TENANTS: skipped because role=$role '
          '(user=${currentUser.id})',
        );
        return;
      }

      if (mounted) {
        setState(() {
          _loadingTenants = true;
          _tenantLoadError = null;
        });
      }

      // Get only properties belonging to the logged-in apartment owner.
      final propertyRows = await OpenNestStore.supabase
          .from('properties')
          .select('id')
          .eq('owner_id', currentUser.id);

      final propertyIds = propertyRows
          .map((row) => row['id']?.toString())
          .whereType<String>()
          .where((id) => id.isNotEmpty)
          .toList();

      // This owner has no properties, so there cannot be any tenants.
      if (propertyIds.isEmpty) {
        if (!mounted) return;

        setState(() {
          tenants.clear();
          _loadingTenants = false;
        });

        debugPrint('TENANTS: Owner has no properties.');
        return;
      }

      debugPrint(
        'TENANTS: Loading tenants for ${propertyIds.length} owner properties.',
      );

      final response = await OpenNestStore.supabase
          .from('tenants')
          .select('''
            id,
            booking_request_id,
            property_id,
            unit_id,
            full_name,
            email,
            phone,
            account_status,
            move_in_date,
            units (
              unit_number,
              monthly_rent
            )
          ''')
          .inFilter('property_id', propertyIds)
          .order('created_at', ascending: false);

      final loadedTenants = <Tenant>[];

      for (final row in response) {
        // Keep legacy rows with a null status visible, but never show an
        // inactive tenant whose login/account has been closed.
        if (!isVisibleTenantAccountStatus(row['account_status'])) {
          continue;
        }

        final unit = row['units'];

        String unitNumber = '';
        String rent = 'KSh 0';

        if (unit is Map) {
          unitNumber = unit['unit_number']?.toString() ?? '';

          final monthlyRent = unit['monthly_rent'];

          if (monthlyRent != null) {
            rent = 'KSh $monthlyRent';
          }
        }

        loadedTenants.add(
          Tenant(
            id: row['id']?.toString() ?? '',
            bookingRequestId: row['booking_request_id']?.toString() ?? '',
            propertyId: row['property_id']?.toString() ?? '',
            unitId: row['unit_id']?.toString() ?? '',
            name: row['full_name']?.toString() ?? '',
            email: row['email']?.toString() ?? '',
            phone: row['phone']?.toString() ?? '',
            apartment: unitNumber,
            rent: rent,
            paymentStatus: 'Pending',
            accountStatus: row['account_status']?.toString() ?? 'active',
            moveInDate: row['move_in_date'] == null
                ? null
                : DateTime.tryParse(row['move_in_date'].toString()),
          ),
        );
      }

      if (!mounted) return;

      setState(() {
        tenants
          ..clear()
          ..addAll(loadedTenants);
        _loadingTenants = false;
      });

      debugPrint('TENANTS: Loaded ${loadedTenants.length} tenants.');
    } catch (e) {
      if (!mounted) return;

      setState(() {
        _loadingTenants = false;
        _tenantLoadError = e.toString();
      });

      debugPrint('Supabase tenant load failed: $e');
    }
  }

  List<Tenant> get filteredTenants {
    final query = searchQuery.toLowerCase();

    return tenants.where((tenant) {
      return tenant.name.toLowerCase().contains(query) ||
          tenant.apartment.toLowerCase().contains(query) ||
          tenant.phone.contains(query);
    }).toList();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text(
          'Tenants',
          style: TextStyle(fontWeight: FontWeight.bold),
        ),
        actions: [
          IconButton(
            onPressed: () {},
            icon: const Icon(Icons.notifications_none),
          ),
        ],
      ),

      body: Column(
        children: [
          // Search
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
            child: TextField(
              onChanged: (value) {
                setState(() {
                  searchQuery = value;
                });
              },
              decoration: InputDecoration(
                hintText: 'Search tenants...',
                prefixIcon: const Icon(Icons.search),
                suffixIcon: searchQuery.isNotEmpty
                    ? IconButton(
                        onPressed: () {
                          setState(() {
                            searchQuery = '';
                          });
                        },
                        icon: const Icon(Icons.clear),
                      )
                    : null,
                filled: true,
                fillColor: Colors.white,
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(14),
                  borderSide: BorderSide.none,
                ),
              ),
            ),
          ),

          // Summary
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: Row(
              children: [
                _summaryItem(
                  'Tenants',
                  tenants.length.toString(),
                  Icons.people,
                ),
                const SizedBox(width: 10),
                _summaryItem(
                  'Paid',
                  tenants
                      .where((t) => t.paymentStatus == 'Paid')
                      .length
                      .toString(),
                  Icons.check_circle,
                ),
                const SizedBox(width: 10),
                _summaryItem(
                  'Pending',
                  tenants
                      .where((t) => t.paymentStatus != 'Paid')
                      .length
                      .toString(),
                  Icons.warning,
                ),
              ],
            ),
          ),

          const SizedBox(height: 12),

          Expanded(
            child: _loadingTenants
                ? const Center(child: CircularProgressIndicator())
                : _tenantLoadError != null
                ? Center(
                    child: Padding(
                      padding: const EdgeInsets.all(24),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(
                            Icons.cloud_off,
                            size: 56,
                            color: Colors.grey.shade500,
                          ),
                          const SizedBox(height: 12),
                          const Text(
                            'Could not load tenants',
                            style: TextStyle(
                              fontSize: 18,
                              fontWeight: FontWeight.bold,
                            ),
                          ),
                          const SizedBox(height: 8),
                          Text(
                            _tenantLoadError!,
                            textAlign: TextAlign.center,
                            style: TextStyle(
                              color: Colors.grey.shade600,
                              fontSize: 12,
                            ),
                          ),
                          const SizedBox(height: 16),
                          FilledButton.icon(
                            onPressed: _loadTenants,
                            icon: const Icon(Icons.refresh),
                            label: const Text('Retry'),
                          ),
                        ],
                      ),
                    ),
                  )
                : filteredTenants.isEmpty
                ? _emptyState()
                : RefreshIndicator(
                    onRefresh: _loadTenants,
                    child: ListView.builder(
                      padding: const EdgeInsets.fromLTRB(16, 0, 16, 100),
                      itemCount: filteredTenants.length,
                      itemBuilder: (context, index) {
                        return _tenantCard(filteredTenants[index]);
                      },
                    ),
                  ),
          ),
        ],
      ),

      floatingActionButton: FloatingActionButton.extended(
        heroTag: 'tenants_add',
        onPressed: _showAddTenantDialog,
        icon: const Icon(Icons.person_add),
        label: const Text('Add Tenant'),
      ),
    );
  }

  Widget _summaryItem(String title, String value, IconData icon) {
    return Expanded(
      child: Card(
        elevation: 0,
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 12, horizontal: 8),
          child: Column(
            children: [
              Icon(icon, size: 20),
              const SizedBox(height: 5),
              Text(
                value,
                style: const TextStyle(
                  fontSize: 18,
                  fontWeight: FontWeight.bold,
                ),
              ),
              Text(
                title,
                style: TextStyle(fontSize: 10, color: Colors.grey.shade600),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _tenantCard(Tenant tenant) {
    return Card(
      elevation: 0,
      margin: const EdgeInsets.only(bottom: 10),
      child: InkWell(
        borderRadius: BorderRadius.circular(14),
        onTap: () => _showTenantDetails(tenant),
        child: Padding(
          padding: const EdgeInsets.all(14),
          child: Row(
            children: [
              ClipRRect(
                borderRadius: BorderRadius.circular(12),
                child: Image.asset(
                  'assets/jumaa_house_icon.png',
                  width: 58,
                  height: 58,
                  fit: BoxFit.cover,
                ),
              ),

              const SizedBox(width: 12),

              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      tenant.name,
                      style: const TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.bold,
                      ),
                    ),

                    const SizedBox(height: 4),

                    Row(
                      children: [
                        const Icon(Icons.apartment, size: 14),
                        const SizedBox(width: 4),
                        Text(
                          tenant.apartment,
                          style: TextStyle(
                            fontSize: 11,
                            color: Colors.grey.shade600,
                          ),
                        ),
                      ],
                    ),

                    const SizedBox(height: 3),

                    Text(
                      tenant.phone,
                      style: TextStyle(
                        fontSize: 11,
                        color: Colors.grey.shade600,
                      ),
                    ),
                  ],
                ),
              ),

              Column(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  _paymentBadge(tenant.paymentStatus),
                  const SizedBox(height: 6),
                  Text(
                    tenant.rent,
                    style: const TextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _paymentBadge(String status) {
    Color color;

    switch (status) {
      case 'Paid':
        color = Colors.green;
        break;
      case 'Pending':
        color = Colors.orange;
        break;
      case 'Overdue':
        color = Colors.red;
        break;
      default:
        color = Colors.grey;
    }

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 4),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(20),
      ),
      child: Text(
        status,
        style: TextStyle(
          fontSize: 9,
          fontWeight: FontWeight.bold,
          color: color,
        ),
      ),
    );
  }

  void _showTenantDetails(Tenant tenant) {
    showModalBottomSheet(
      context: context,
      showDragHandle: true,
      builder: (sheetContext) {
        return Padding(
          padding: const EdgeInsets.fromLTRB(20, 5, 20, 30),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  CircleAvatar(
                    radius: 30,
                    child: Text(
                      tenant.name[0].toUpperCase(),
                      style: const TextStyle(
                        fontSize: 22,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                  ),

                  const SizedBox(width: 12),

                  Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        tenant.name,
                        style: const TextStyle(
                          fontSize: 19,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                      Text(
                        tenant.phone,
                        style: TextStyle(color: Colors.grey.shade600),
                      ),
                    ],
                  ),
                ],
              ),

              const SizedBox(height: 22),

              _tenantDetailRow(Icons.apartment, 'Apartment', tenant.apartment),

              _tenantDetailRow(Icons.payments, 'Monthly Rent', tenant.rent),

              _tenantDetailRow(
                Icons.account_balance_wallet,
                'Payment Status',
                tenant.paymentStatus,
              ),

              const SizedBox(height: 12),

              SizedBox(
                width: double.infinity,
                child: FilledButton.icon(
                  onPressed: () {
                    Navigator.pop(sheetContext);
                    _editTenantDialog(tenant);
                  },
                  icon: const Icon(Icons.edit),
                  label: const Text('Edit Tenant'),
                ),
              ),

              const SizedBox(height: 10),

              SizedBox(
                width: double.infinity,
                child: OutlinedButton.icon(
                  style: OutlinedButton.styleFrom(
                    foregroundColor: Colors.red,
                    side: const BorderSide(color: Colors.red),
                  ),
                  onPressed: () {
                    Navigator.pop(sheetContext);
                    _deleteTenant(tenant);
                  },
                  icon: const Icon(Icons.delete_outline),
                  label: const Text('Delete Tenant'),
                ),
              ),
            ],
          ),
        );
      },
    );
  }

  Future<void> _deleteTenant(Tenant tenant) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) {
        return AlertDialog(
          title: const Text('Delete Tenant?'),
          content: Text(
            'Are you sure you want to permanently delete '
            '${tenant.name}?\n\n'
            'This will remove the tenant from this owner account '
            'and delete their JUMAA account access.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext, false),
              child: const Text('CANCEL'),
            ),
            FilledButton(
              style: FilledButton.styleFrom(backgroundColor: Colors.red),
              onPressed: () => Navigator.pop(dialogContext, true),
              child: const Text('DELETE'),
            ),
          ],
        );
      },
    );

    if (confirmed != true || !mounted) {
      return;
    }

    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(
        content: Text('Deleting tenant...'),
        duration: Duration(seconds: 2),
      ),
    );

    try {
      final response = await OpenNestStore.supabase.functions.invoke(
        'delete-tenant-account',
        body: {'tenant_id': tenant.id, 'email': tenant.email},
      );

      final data = response.data;

      if (response.status != 200 || data is! Map || data['success'] != true) {
        throw Exception(
          data is Map && data['error'] != null
              ? data['error'].toString()
              : 'Tenant could not be deleted.',
        );
      }

      // Remove it immediately from the current owner's screen.
      if (!mounted) return;

      setState(() {
        tenants.removeWhere((item) => item.id == tenant.id);
      });

      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('${tenant.name} deleted successfully.'),
          backgroundColor: Colors.green,
        ),
      );

      // Re-sync from Supabase so it cannot return after refresh.
      await _loadTenants();
    } catch (e) {
      if (!mounted) return;

      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Failed to delete tenant: $e'),
          backgroundColor: Colors.red,
        ),
      );
    }
  }

  Widget _tenantDetailRow(IconData icon, String title, String value) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 14),
      child: Row(
        children: [
          Icon(icon, size: 20),
          const SizedBox(width: 12),
          Text(title, style: TextStyle(color: Colors.grey.shade600)),
          const Spacer(),
          Text(value, style: const TextStyle(fontWeight: FontWeight.w600)),
        ],
      ),
    );
  }

  void _showAddTenantDialog() {
    final nameController = TextEditingController();
    final emailController = TextEditingController();
    final phoneController = TextEditingController();
    final apartmentController = TextEditingController();

    showDialog(
      context: context,
      builder: (dialogContext) {
        bool saving = false;

        return StatefulBuilder(
          builder: (context, setDialogState) {
            return AlertDialog(
              title: const Text('Add Tenant'),
              content: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    TextField(
                      controller: nameController,
                      decoration: const InputDecoration(
                        labelText: 'Full name',
                        prefixIcon: Icon(Icons.person),
                      ),
                    ),
                    const SizedBox(height: 12),
                    TextField(
                      controller: emailController,
                      keyboardType: TextInputType.emailAddress,
                      decoration: const InputDecoration(
                        labelText: 'Email',
                        prefixIcon: Icon(Icons.email_outlined),
                      ),
                    ),
                    const SizedBox(height: 12),
                    TextField(
                      controller: phoneController,
                      keyboardType: TextInputType.phone,
                      decoration: const InputDecoration(
                        labelText: 'Phone number',
                        prefixIcon: Icon(Icons.phone),
                      ),
                    ),
                    const SizedBox(height: 12),
                    TextField(
                      controller: apartmentController,
                      decoration: const InputDecoration(
                        labelText: 'Unit number',
                        prefixIcon: Icon(Icons.apartment),
                      ),
                    ),
                  ],
                ),
              ),
              actions: [
                TextButton(
                  onPressed: saving ? null : () => Navigator.pop(dialogContext),
                  child: const Text('Cancel'),
                ),
                FilledButton(
                  onPressed: saving
                      ? null
                      : () async {
                          final name = nameController.text.trim();
                          final email = emailController.text.trim();
                          final phone = phoneController.text.trim();
                          final unitNumber = apartmentController.text
                              .trim()
                              .toUpperCase();

                          if (name.isEmpty ||
                              email.isEmpty ||
                              phone.isEmpty ||
                              unitNumber.isEmpty) {
                            ScaffoldMessenger.of(context).showSnackBar(
                              const SnackBar(
                                content: Text(
                                  'Please fill in all tenant details.',
                                ),
                              ),
                            );
                            return;
                          }

                          setDialogState(() {
                            saving = true;
                          });

                          try {
                            final unitResponse = await OpenNestStore.supabase
                                .from('units')
                                .select(
                                  'id, property_id, monthly_rent, unit_number',
                                )
                                .eq('unit_number', unitNumber)
                                .maybeSingle();

                            if (unitResponse == null) {
                              throw Exception(
                                'Unit $unitNumber was not found.',
                              );
                            }

                            final unitId = unitResponse['id']?.toString() ?? '';
                            final propertyId =
                                unitResponse['property_id']?.toString() ?? '';
                            final monthlyRent = unitResponse['monthly_rent'];

                            if (unitId.isEmpty || propertyId.isEmpty) {
                              throw Exception(
                                'The selected unit is missing property information.',
                              );
                            }

                            final tenantResponse = await OpenNestStore.supabase
                                .from('tenants')
                                .insert({
                                  'property_id': propertyId,
                                  'unit_id': unitId,
                                  'full_name': name,
                                  'email': email,
                                  'phone': phone,
                                  'account_status': 'active',
                                })
                                .select()
                                .single();

                            final tenantId =
                                tenantResponse['id']?.toString() ?? '';

                            if (tenantId.isEmpty) {
                              throw Exception(
                                'Tenant was created but no tenant ID was returned.',
                              );
                            }

                            // Create the tenant's Supabase Auth account,
                            // tenant profile and send login credentials.
                            final accountResponse = await OpenNestStore
                                .supabase
                                .functions
                                .invoke(
                                  'create-tenant-account',
                                  body: {
                                    'tenant_id': tenantId,
                                    'full_name': name,
                                    'email': email,
                                    'phone': phone,
                                    'apartment': unitNumber,
                                  },
                                );

                            final accountData = accountResponse.data;

                            if (accountResponse.status != 200) {
                              String accountError =
                                  'Tenant account could not be created.';

                              if (accountData is Map &&
                                  accountData['error'] != null) {
                                accountError = accountData['error'].toString();
                              }

                              throw Exception(accountError);
                            }

                            if (accountData is Map &&
                                accountData['email_sent'] == false) {
                              throw Exception(
                                'Tenant account was created, but the invitation email could not be sent.',
                              );
                            }

                            final tenant = Tenant(
                              id: tenantResponse['id']?.toString() ?? '',
                              bookingRequestId:
                                  tenantResponse['booking_request_id']
                                      ?.toString() ??
                                  '',
                              propertyId: propertyId,
                              unitId: unitId,
                              name:
                                  tenantResponse['full_name']?.toString() ??
                                  name,
                              email:
                                  tenantResponse['email']?.toString() ?? email,
                              phone:
                                  tenantResponse['phone']?.toString() ?? phone,
                              apartment: unitNumber,
                              rent: 'KSh ${monthlyRent ?? 0}',
                              paymentStatus: 'Pending',
                              accountStatus:
                                  tenantResponse['account_status']
                                      ?.toString() ??
                                  'active',
                              moveInDate: tenantResponse['move_in_date'] == null
                                  ? null
                                  : DateTime.tryParse(
                                      tenantResponse['move_in_date'].toString(),
                                    ),
                            );

                            if (!mounted) return;

                            setState(() {
                              tenants.add(tenant);
                            });

                            if (!dialogContext.mounted) return;

                            Navigator.pop(dialogContext);

                            if (!dialogContext.mounted) return;
                            ScaffoldMessenger.of(context).showSnackBar(
                              const SnackBar(
                                content: Text('Tenant added successfully.'),
                              ),
                            );
                          } catch (e) {
                            if (!mounted) return;

                            setDialogState(() {
                              saving = false;
                            });

                            if (!mounted) return;

                            if (!dialogContext.mounted) return;
                            ScaffoldMessenger.of(context).showSnackBar(
                              SnackBar(
                                content: Text('Could not add tenant: $e'),
                              ),
                            );
                          }
                        },
                  child: saving
                      ? const SizedBox(
                          width: 20,
                          height: 20,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Text('Add Tenant'),
                ),
              ],
            );
          },
        );
      },
    );
  }

  void _editTenantDialog(Tenant tenant) {
    final nameController = TextEditingController(text: tenant.name);
    final phoneController = TextEditingController(text: tenant.phone);
    final apartmentController = TextEditingController(text: tenant.apartment);
    final rentController = TextEditingController(
      text: tenant.rent.replaceAll('KSh ', '').replaceAll(',', ''),
    );

    String status = tenant.paymentStatus;

    showDialog(
      context: context,
      builder: (dialogContext) {
        return StatefulBuilder(
          builder: (context, setDialogState) {
            return AlertDialog(
              title: const Text('Edit Tenant'),
              content: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    TextField(
                      controller: nameController,
                      decoration: const InputDecoration(labelText: 'Full name'),
                    ),
                    TextField(
                      controller: phoneController,
                      decoration: const InputDecoration(labelText: 'Phone'),
                    ),
                    TextField(
                      controller: apartmentController,
                      decoration: const InputDecoration(labelText: 'Apartment'),
                    ),
                    TextField(
                      controller: rentController,
                      keyboardType: TextInputType.number,
                      decoration: const InputDecoration(
                        labelText: 'Monthly rent',
                      ),
                    ),
                    const SizedBox(height: 12),
                    DropdownButtonFormField<String>(
                      initialValue: status,
                      decoration: const InputDecoration(
                        labelText: 'Payment status',
                      ),
                      items: const [
                        DropdownMenuItem(value: 'Paid', child: Text('Paid')),
                        DropdownMenuItem(
                          value: 'Pending',
                          child: Text('Pending'),
                        ),
                        DropdownMenuItem(
                          value: 'Overdue',
                          child: Text('Overdue'),
                        ),
                      ],
                      onChanged: (value) {
                        if (value != null) {
                          setDialogState(() {
                            status = value;
                          });
                        }
                      },
                    ),
                  ],
                ),
              ),
              actions: [
                TextButton(
                  onPressed: () {
                    Navigator.pop(dialogContext);
                  },
                  child: const Text('Cancel'),
                ),
                FilledButton(
                  onPressed: () {
                    setState(() {
                      tenant.name = nameController.text.trim();
                      tenant.phone = phoneController.text.trim();
                      tenant.apartment = apartmentController.text
                          .trim()
                          .toUpperCase();
                      tenant.rent = 'KSh ${rentController.text.trim()}';
                      tenant.paymentStatus = status;
                    });

                    Navigator.pop(dialogContext);
                  },
                  child: const Text('Save'),
                ),
              ],
            );
          },
        );
      },
    );
  }

  Widget _emptyState() {
    return Center(
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Icon(Icons.people_outline, size: 65, color: Colors.grey.shade400),
          const SizedBox(height: 15),
          const Text(
            'No tenants found',
            style: TextStyle(fontSize: 17, fontWeight: FontWeight.bold),
          ),
        ],
      ),
    );
  }
}

// ============================================================
// LANDLORD MODEL
class LandlordLoginPage extends StatefulWidget {
  const LandlordLoginPage({super.key});

  @override
  State<LandlordLoginPage> createState() => _LandlordLoginPageState();
}

class _LandlordLoginPageState extends State<LandlordLoginPage> {
  final emailController = TextEditingController();
  final passwordController = TextEditingController();

  bool obscurePassword = true;
  bool isLoading = false;

  Future<void> _login() async {
    final identifier = emailController.text.trim();
    final password = passwordController.text;

    if (identifier.isEmpty || password.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Enter your email or phone number and password.')),
      );
      return;
    }

    setState(() {
      isLoading = true;
    });

    try {
      await _signInWithEmailOrPhone(identifier, password);

      final responseUser = OpenNestStore.supabase.auth.currentUser;

      if (responseUser == null) {
        throw const AuthException('Login failed.');
      }

      // ============================================================
      // Register this landlord's phone for JUMAA push notifications.
      try {
        await NotificationService.instance.registerCurrentDevice();
      } catch (e) {
        debugPrint('LANDLORD LOGIN: Push token registration failed: $e');
      }
      final landlord = await OpenNestStore.loadLandlordProfile();

      if (!mounted) return;

      if (landlord == null) {
        await OpenNestStore.supabase.auth.signOut();

        if (!mounted) return;

        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('This account is not registered as a landlord.'),
            behavior: SnackBarBehavior.floating,
          ),
        );

        setState(() {
          isLoading = false;
        });
        return;
      }

      if (landlord.mustResetPassword) {
        Navigator.pushReplacement(
          context,
          MaterialPageRoute(
            builder: (_) => LandlordResetPasswordPage(landlord: landlord),
          ),
        );
        return;
      }

      Navigator.pushReplacement(
        context,
        MaterialPageRoute(
          builder: (_) => LandlordDashboardPage(
            landlord: landlord,
            isDarkMode: Theme.of(context).brightness == Brightness.dark,
            onDarkModeChanged: (enabled) {
              final state = context
                  .findAncestorStateOfType<_ApartmentAppState>();

              state?._setDarkMode(enabled);
            },
            onLogout: () async {
              await OpenNestStore.supabase.auth.signOut();

              if (!mounted) return;

              Navigator.pushAndRemoveUntil(
                context,
                MaterialPageRoute(builder: (_) => const JUMAAWelcomePage()),
                (route) => false,
              );
            },
          ),
        ),
      );
    } on AuthException catch (e) {
      await OpenNestStore.supabase.auth.signOut();
      if (!mounted) return;

      setState(() {
        isLoading = false;
      });

      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            e.message.isNotEmpty ? e.message : 'Invalid email or password.',
          ),
          behavior: SnackBarBehavior.floating,
        ),
      );
    } catch (e) {
      await OpenNestStore.supabase.auth.signOut();
      if (!mounted) return;

      setState(() {
        isLoading = false;
      });

      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Unable to sign in. Please try again.'),
          behavior: SnackBarBehavior.floating,
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Landlord Login')),
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(24),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 450),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  const Icon(Icons.business_outlined, size: 70),
                  const SizedBox(height: 16),
                  const Text(
                    'Welcome, Landlord',
                    textAlign: TextAlign.center,
                    style: TextStyle(fontSize: 28, fontWeight: FontWeight.bold),
                  ),
                  const SizedBox(height: 8),
                  Text(
                    'Sign in to manage your assigned apartment.',
                    textAlign: TextAlign.center,
                    style: TextStyle(color: Colors.grey.shade600),
                  ),
                  const SizedBox(height: 32),
                  TextField(
                    controller: emailController,
                    keyboardType: TextInputType.text,
                    autocorrect: false,
                    style: const TextStyle(color: Colors.black, fontSize: 16),
                    cursorColor: Colors.black,
                    decoration: InputDecoration(
                      labelText: 'Email or phone number',
                      hintText: 'Enter your registered email or phone number',
                      labelStyle: const TextStyle(color: Colors.grey),
                      prefixIcon: const Icon(
                        Icons.email_outlined,
                        color: Colors.grey,
                      ),
                      filled: true,
                      fillColor: Colors.white,
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(12),
                      ),
                      enabledBorder: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(12),
                        borderSide: const BorderSide(color: Colors.grey),
                      ),
                      focusedBorder: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(12),
                        borderSide: const BorderSide(
                          color: Colors.green,
                          width: 2,
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(height: 16),
                  TextField(
                    controller: passwordController,
                    obscureText: obscurePassword,
                    style: const TextStyle(color: Colors.black, fontSize: 16),
                    cursorColor: Colors.black,
                    decoration: InputDecoration(
                      labelText: 'Password',
                      labelStyle: const TextStyle(color: Colors.grey),
                      prefixIcon: const Icon(
                        Icons.lock_outline,
                        color: Colors.grey,
                      ),
                      filled: true,
                      fillColor: Colors.white,
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(12),
                      ),
                      enabledBorder: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(12),
                        borderSide: const BorderSide(color: Colors.grey),
                      ),
                      focusedBorder: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(12),
                        borderSide: const BorderSide(
                          color: Colors.green,
                          width: 2,
                        ),
                      ),
                      suffixIcon: IconButton(
                        onPressed: () {
                          setState(() {
                            obscurePassword = !obscurePassword;
                          });
                        },
                        icon: Icon(
                          obscurePassword
                              ? Icons.visibility_outlined
                              : Icons.visibility_off_outlined,
                          color: Colors.grey,
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(height: 24),
                  FilledButton(
                    onPressed: isLoading ? null : _login,
                    child: Padding(
                      padding: const EdgeInsets.symmetric(vertical: 14),
                      child: isLoading
                          ? const SizedBox(
                              height: 20,
                              width: 20,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            )
                          : const Text('LOGIN'),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

// ============================================================
// LANDLORD PASSWORD RESET
// ============================================================

class LandlordResetPasswordPage extends StatefulWidget {
  final Landlord landlord;

  const LandlordResetPasswordPage({super.key, required this.landlord});

  @override
  State<LandlordResetPasswordPage> createState() =>
      _LandlordResetPasswordPageState();
}

class _LandlordResetPasswordPageState extends State<LandlordResetPasswordPage> {
  final passwordController = TextEditingController();
  final confirmController = TextEditingController();

  bool obscurePassword = true;
  bool obscureConfirm = true;
  bool _isSaving = false;

  Future<void> _resetPassword() async {
    final password = passwordController.text;
    final confirm = confirmController.text;

    if (password.length < 8) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Your new password must be at least 8 characters.'),
        ),
      );
      return;
    }

    if (password != confirm) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('The passwords do not match.')),
      );
      return;
    }

    setState(() {
      _isSaving = true;
    });

    try {
      final response = await OpenNestStore.supabase.functions.invoke(
        'update-landlord-password',
        body: {'new_password': password},
      );

      final data = response.data;

      if (data is! Map || data['success'] != true) {
        throw Exception(
          data is Map && data['error'] != null
              ? data['error'].toString()
              : 'Could not update your password.',
        );
      }

      widget.landlord.temporaryPassword = '';
      widget.landlord.mustResetPassword = false;

      await OpenNestStore.saveLandlords();

      if (!mounted) return;

      setState(() {
        _isSaving = false;
      });

      Navigator.pushAndRemoveUntil(
        context,
        MaterialPageRoute(
          builder: (_) => LandlordDashboardPage(
            landlord: widget.landlord,
            isDarkMode: Theme.of(context).brightness == Brightness.dark,
            onDarkModeChanged: (enabled) {
              final state = context
                  .findAncestorStateOfType<_ApartmentAppState>();
              state?._setDarkMode(enabled);
            },
            onLogout: () async {
              await OpenNestStore.supabase.auth.signOut();

              if (!mounted) return;

              Navigator.pushAndRemoveUntil(
                context,
                MaterialPageRoute(builder: (_) => const JUMAAWelcomePage()),
                (route) => false,
              );
            },
          ),
        ),
        (route) => false,
      );
    } catch (e) {
      if (!mounted) return;

      setState(() {
        _isSaving = false;
      });

      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(e.toString().replaceFirst('Exception: ', '')),
          behavior: SnackBarBehavior.floating,
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        automaticallyImplyLeading: false,
        title: const Text('Create New Password'),
      ),
      body: SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(24),
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 450),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  const Icon(Icons.security_outlined, size: 70),
                  const SizedBox(height: 20),
                  const Text(
                    'Secure your account',
                    textAlign: TextAlign.center,
                    style: TextStyle(fontSize: 26, fontWeight: FontWeight.bold),
                  ),
                  const SizedBox(height: 10),
                  Text(
                    'Welcome ${widget.landlord.fullName}. '
                    'Your temporary password has been accepted. '
                    'Create a new password to continue.',
                    textAlign: TextAlign.center,
                  ),
                  const SizedBox(height: 28),
                  TextField(
                    controller: passwordController,
                    obscureText: obscurePassword,
                    decoration: InputDecoration(
                      labelText: 'New password',
                      prefixIcon: const Icon(Icons.lock_outline),
                      border: const OutlineInputBorder(),
                      suffixIcon: IconButton(
                        onPressed: () {
                          setState(() {
                            obscurePassword = !obscurePassword;
                          });
                        },
                        icon: Icon(
                          obscurePassword
                              ? Icons.visibility_outlined
                              : Icons.visibility_off_outlined,
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(height: 16),
                  TextField(
                    controller: confirmController,
                    obscureText: obscureConfirm,
                    decoration: InputDecoration(
                      labelText: 'Confirm new password',
                      prefixIcon: const Icon(Icons.lock_reset_outlined),
                      border: const OutlineInputBorder(),
                      suffixIcon: IconButton(
                        onPressed: () {
                          setState(() {
                            obscureConfirm = !obscureConfirm;
                          });
                        },
                        icon: Icon(
                          obscureConfirm
                              ? Icons.visibility_outlined
                              : Icons.visibility_off_outlined,
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(height: 24),
                  FilledButton(
                    onPressed: _isSaving ? null : _resetPassword,
                    child: const Padding(
                      padding: EdgeInsets.symmetric(vertical: 14),
                      child: Text('SAVE NEW PASSWORD'),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

// ============================================================
// LANDLORD DASHBOARD
// ============================================================

// ============================================================
// LANDLORDS PAGE
// ============================================================

class LandlordsPage extends StatefulWidget {
  const LandlordsPage({super.key});

  @override
  State<LandlordsPage> createState() => _LandlordsPageState();
}

class _LandlordsPageState extends State<LandlordsPage> {
  bool _loadingLandlords = false;

  @override
  void initState() {
    super.initState();
    _loadLandlords();
  }

  Future<void> _loadLandlords() async {
    if (_loadingLandlords) return;

    final user = OpenNestStore.supabase.auth.currentUser;

    if (user == null) {
      debugPrint('LANDLORDS PAGE: skipped - no authenticated user.');
      return;
    }

    final profile = await OpenNestStore.supabase
        .from('profiles')
        .select('role')
        .eq('id', user.id)
        .maybeSingle();

    final role = profile?['role']?.toString().toLowerCase().trim() ?? '';

    if (role != 'owner') {
      debugPrint('LANDLORDS PAGE: skipped because role=$role');
      return;
    }

    if (mounted) {
      setState(() {
        _loadingLandlords = true;
      });
    }

    try {
      debugPrint('LANDLORDS PAGE: Loading owner properties first...');

      // Owner-only page:
      // load the properties belonging to the logged-in owner,
      // then load landlords assigned to those properties.
      await OpenNestStore.loadOwnerPropertiesFromSupabase();

      debugPrint(
        'LANDLORDS PAGE: Owner properties loaded = '
        '${OpenNestStore.ownerProperties.length}',
      );

      for (final property in OpenNestStore.ownerProperties) {
        debugPrint(
          'LANDLORDS PAGE PROPERTY: '
          '${property.name} (${property.id}) '
          'owner=${property.ownerId}',
        );
      }

      // Now load only landlords assigned to those owner properties.
      await OpenNestStore.loadLandlords();

      debugPrint(
        'LANDLORDS PAGE: Landlords loaded = '
        '${OpenNestStore.landlords.length}',
      );

      for (final landlord in OpenNestStore.landlords) {
        debugPrint(
          'LANDLORDS PAGE LANDLORD: '
          '${landlord.fullName} '
          '${landlord.email} '
          'property=${landlord.propertyName}',
        );
      }

      if (mounted) {
        setState(() {});
      }
    } catch (e, stackTrace) {
      debugPrint('LANDLORDS PAGE LOAD ERROR: $e');
      debugPrint('$stackTrace');

      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Failed to load landlords: $e'),
            backgroundColor: Colors.red,
          ),
        );
      }
    } finally {
      if (mounted) {
        setState(() {
          _loadingLandlords = false;
        });
      }
    }
  }

  void _showAddLandlordDialog() {
    final nameController = TextEditingController();
    final emailController = TextEditingController();
    final phoneController = TextEditingController();

    String? selectedPropertyId;

    showDialog(
      context: context,
      builder: (dialogContext) {
        return StatefulBuilder(
          builder: (context, setDialogState) {
            return AlertDialog(
              title: const Text(
                'Create Landlord Account',
                style: TextStyle(fontWeight: FontWeight.bold),
              ),
              content: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    TextField(
                      controller: nameController,
                      textCapitalization: TextCapitalization.words,
                      decoration: const InputDecoration(
                        labelText: 'Full name',
                        prefixIcon: Icon(Icons.person_outline),
                      ),
                    ),
                    const SizedBox(height: 14),
                    TextField(
                      controller: emailController,
                      keyboardType: TextInputType.emailAddress,
                      decoration: const InputDecoration(
                        labelText: 'Email address',
                        prefixIcon: Icon(Icons.email_outlined),
                      ),
                    ),
                    const SizedBox(height: 14),
                    TextField(
                      controller: phoneController,
                      keyboardType: TextInputType.phone,
                      decoration: const InputDecoration(
                        labelText: 'Phone number',
                        prefixIcon: Icon(Icons.phone_outlined),
                      ),
                    ),
                    const SizedBox(height: 14),
                    DropdownButtonFormField<String>(
                      initialValue: selectedPropertyId,
                      decoration: const InputDecoration(
                        labelText: 'Assign property',
                        prefixIcon: Icon(Icons.apartment_outlined),
                      ),
                      items: OpenNestStore.properties
                          .map(
                            (property) => DropdownMenuItem<String>(
                              value: property.id,
                              child: Text(property.name),
                            ),
                          )
                          .toList(),
                      onChanged: (value) {
                        setDialogState(() {
                          selectedPropertyId = value;
                        });
                      },
                    ),
                  ],
                ),
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.pop(dialogContext),
                  child: const Text('Cancel'),
                ),
                FilledButton.icon(
                  icon: const Icon(Icons.person_add),
                  label: const Text('Create Account'),
                  onPressed: () async {
                    final name = nameController.text.trim();
                    final email = emailController.text.trim();
                    final phone = phoneController.text.trim();

                    if (name.isEmpty ||
                        email.isEmpty ||
                        phone.isEmpty ||
                        selectedPropertyId == null) {
                      ScaffoldMessenger.of(context).showSnackBar(
                        const SnackBar(
                          content: Text(
                            'Please complete all landlord details.',
                          ),
                        ),
                      );
                      return;
                    }

                    final alreadyExists = OpenNestStore.landlords.any(
                      (landlord) =>
                          landlord.email.toLowerCase() == email.toLowerCase(),
                    );

                    if (alreadyExists) {
                      ScaffoldMessenger.of(context).showSnackBar(
                        const SnackBar(
                          content: Text(
                            'A landlord with this email already exists.',
                          ),
                        ),
                      );
                      return;
                    }

                    final selectedProperty = OpenNestStore.properties
                        .firstWhere(
                          (property) => property.id == selectedPropertyId,
                        );

                    // ------------------------------------------------------
                    // Create the REAL landlord Supabase Auth account.
                    // The Edge Function generates the actual temporary
                    // password and sends the invitation email.
                    // ------------------------------------------------------
                    final accountResponse = await OpenNestStore
                        .supabase
                        .functions
                        .invoke(
                          'create-landlord-account',
                          body: {
                            'full_name': name,
                            'email': email,
                            'phone': phone,
                            'property_id': selectedProperty.id,
                            'property_name': selectedProperty.name,
                          },
                        );

                    final accountData = accountResponse.data;

                    if (accountResponse.status != 200) {
                      String accountError =
                          'Landlord account could not be created.';

                      if (accountData is Map && accountData['error'] != null) {
                        accountError = accountData['error'].toString();
                      }

                      throw Exception(accountError);
                    }

                    if (accountData is! Map || accountData['success'] != true) {
                      throw Exception(
                        accountData is Map && accountData['error'] != null
                            ? accountData['error'].toString()
                            : 'Landlord account could not be created.',
                      );
                    }

                    final temporaryPassword =
                        accountData['temporary_password']?.toString() ?? '';

                    if (temporaryPassword.isEmpty) {
                      throw Exception(
                        'Landlord account was created but no temporary password was returned.',
                      );
                    }

                    final authUserId =
                        accountData['auth_user_id']?.toString() ?? '';

                    if (authUserId.isEmpty) {
                      throw Exception(
                        'Landlord account was created but no Auth user ID was returned.',
                      );
                    }

                    final landlord = Landlord(
                      id: authUserId,
                      fullName: name,
                      email: email,
                      phone: phone,
                      temporaryPassword: temporaryPassword,
                      mustResetPassword: true,
                      propertyName: selectedProperty.name,
                      propertyId: selectedProperty.id,
                    );

                    // Reload the authoritative landlord list from Supabase.
                    await OpenNestStore.loadLandlords();

                    if (mounted) {
                      setState(() {});
                    }

                    if (!mounted || !dialogContext.mounted) return;

                    Navigator.pop(dialogContext);

                    if (accountData['email_sent'] == false) {
                      ScaffoldMessenger.of(dialogContext).showSnackBar(
                        const SnackBar(
                          content: Text(
                            'Landlord account was created, but the invitation email could not be sent.',
                          ),
                          behavior: SnackBarBehavior.floating,
                        ),
                      );
                    }

                    _showInvitation(landlord);
                  },
                ),
              ],
            );
          },
        );
      },
    );
  }

  void _showInvitation(Landlord landlord) {
    showDialog(
      context: context,
      barrierDismissible: false,
      builder: (context) {
        return AlertDialog(
          title: const Row(
            children: [
              Icon(Icons.mark_email_read_outlined),
              SizedBox(width: 10),
              Expanded(child: Text('Landlord Created')),
            ],
          ),
          content: SingleChildScrollView(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  'Welcome to JUMAA! 🏠',
                  style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
                ),
                const SizedBox(height: 12),
                Text('${landlord.fullName} has been invited as a landlord.'),
                const SizedBox(height: 18),
                _credentialRow('Landlord ID', landlord.id),
                _credentialRow('Email', landlord.email),
                _credentialRow('Phone', landlord.phone),
                _credentialRow(
                  'Temporary password',
                  landlord.temporaryPassword,
                ),
                _credentialRow('Property', landlord.propertyName),
                const SizedBox(height: 16),
                const Text(
                  'This temporary password is for first-time access only. '
                  'The landlord will be required to create a new password '
                  'after signing in.',
                  style: TextStyle(fontSize: 13),
                ),
              ],
            ),
          ),
          actions: [
            FilledButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('Done'),
            ),
          ],
        );
      },
    );
  }

  Widget _credentialRow(String label, String value) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 9),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 125,
            child: Text(
              '$label:',
              style: const TextStyle(fontWeight: FontWeight.w600),
            ),
          ),
          Expanded(child: SelectableText(value)),
        ],
      ),
    );
  }

  void _showLandlordDetails(Landlord landlord) {
    showModalBottomSheet(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (sheetContext) {
        return SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(20, 8, 20, 30),
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      CircleAvatar(
                        radius: 32,
                        child: Text(
                          landlord.fullName.isNotEmpty
                              ? landlord.fullName[0].toUpperCase()
                              : '?',
                          style: const TextStyle(
                            fontSize: 24,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                      ),
                      const SizedBox(width: 14),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              landlord.fullName.isNotEmpty
                                  ? landlord.fullName
                                  : 'Unknown Landlord',
                              style: const TextStyle(
                                fontSize: 20,
                                fontWeight: FontWeight.bold,
                              ),
                            ),
                            const SizedBox(height: 4),
                            Text(
                              'Landlord',
                              style: TextStyle(color: Colors.grey.shade600),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),

                  const SizedBox(height: 24),

                  _landlordDetailRow(
                    Icons.badge_outlined,
                    'Landlord ID',
                    landlord.id,
                  ),

                  _landlordDetailRow(
                    Icons.email_outlined,
                    'Email',
                    landlord.email,
                  ),

                  _landlordDetailRow(
                    Icons.phone_outlined,
                    'Phone',
                    landlord.phone,
                  ),

                  _landlordDetailRow(
                    Icons.apartment_outlined,
                    'Property',
                    landlord.propertyName.isNotEmpty
                        ? landlord.propertyName
                        : 'Not assigned',
                  ),

                  _landlordDetailRow(
                    Icons.vpn_key_outlined,
                    'Password Status',
                    landlord.mustResetPassword
                        ? 'Temporary password — reset required'
                        : 'Password set',
                  ),

                  const SizedBox(height: 10),

                  Row(
                    children: [
                      Expanded(
                        child: OutlinedButton.icon(
                          onPressed: () {
                            Navigator.pop(sheetContext);
                            _deleteLandlord(landlord);
                          },
                          icon: const Icon(
                            Icons.delete_outline,
                            color: Colors.red,
                          ),
                          label: const Text(
                            'Delete',
                            style: TextStyle(color: Colors.red),
                          ),
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: FilledButton.icon(
                          onPressed: () {
                            Navigator.pop(sheetContext);
                          },
                          icon: const Icon(Icons.close),
                          label: const Text('Close'),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }

  Widget _landlordDetailRow(IconData icon, String title, String value) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 16),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, size: 21),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: TextStyle(fontSize: 12, color: Colors.grey.shade600),
                ),
                const SizedBox(height: 2),
                SelectableText(
                  value.isNotEmpty ? value : 'Not provided',
                  style: const TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Future<void> _deleteLandlord(Landlord landlord) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) {
        return AlertDialog(
          title: const Text('Delete Landlord?'),
          content: Text(
            'Are you sure you want to permanently delete '
            '${landlord.fullName}?\n\n'
            'This will remove the landlord account and their '
            'access to the app.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext, false),
              child: const Text('CANCEL'),
            ),
            FilledButton(
              style: FilledButton.styleFrom(backgroundColor: Colors.red),
              onPressed: () => Navigator.pop(dialogContext, true),
              child: const Text('DELETE'),
            ),
          ],
        );
      },
    );

    if (confirmed != true || !mounted) {
      return;
    }

    try {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Deleting landlord...'),
          duration: Duration(seconds: 2),
        ),
      );

      final response = await OpenNestStore.supabase.functions.invoke(
        'delete-landlord-account',
        body: {'landlord_id': landlord.id, 'email': landlord.email},
      );

      final data = response.data;

      final alreadyDeleted =
          response.status == 404 &&
          data is Map &&
          data['success'] == false &&
          data['error']?.toString().contains(
                "Could not find the landlord's Supabase UUID",
              ) ==
              true;

      // A 409 means the backend intentionally blocked the deletion
      // because this landlord is still assigned to a property.
      if (response.status == 409 && data is Map && data['blocked'] == true) {
        final message =
            data['error']?.toString() ??
            'This landlord cannot be deleted while they are managing a property.';

        if (!mounted) return;

        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(message),
            backgroundColor: Colors.orange,
            duration: const Duration(seconds: 5),
          ),
        );

        return;
      }

      if (response.status != 200 && !alreadyDeleted) {
        throw Exception(
          data is Map && data['error'] != null
              ? data['error'].toString()
              : 'Landlord could not be deleted.',
        );
      }

      // Reload the authoritative landlord list from Supabase.
      await OpenNestStore.loadLandlords();

      if (!mounted) return;

      setState(() {});

      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('${landlord.fullName} deleted successfully.'),
          backgroundColor: Colors.green,
        ),
      );
    } catch (e) {
      if (!mounted) return;

      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Failed to delete landlord: $e'),
          backgroundColor: Colors.red,
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final landlords = OpenNestStore.landlords;

    return Scaffold(
      appBar: AppBar(title: const Text('Landlords')),
      body: _loadingLandlords
          ? const Center(child: CircularProgressIndicator())
          : landlords.isEmpty
          ? Center(
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      Icons.people_outline,
                      size: 70,
                      color: Colors.grey.shade400,
                    ),
                    const SizedBox(height: 14),
                    const Text(
                      'No landlords yet',
                      style: TextStyle(
                        fontSize: 20,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                    const SizedBox(height: 6),
                    Text(
                      'Create a landlord account and assign an apartment.',
                      textAlign: TextAlign.center,
                      style: TextStyle(color: Colors.grey.shade600),
                    ),
                    const SizedBox(height: 20),
                    FilledButton.icon(
                      onPressed: _showAddLandlordDialog,
                      icon: const Icon(Icons.person_add),
                      label: const Text('Add Landlord'),
                    ),
                  ],
                ),
              ),
            )
          : ListView.builder(
              padding: const EdgeInsets.all(16),
              itemCount: landlords.length,
              itemBuilder: (context, index) {
                final landlord = landlords[index];

                return Card(
                  margin: const EdgeInsets.only(bottom: 12),
                  child: ListTile(
                    leading: CircleAvatar(
                      child: Text(
                        landlord.fullName.isNotEmpty
                            ? landlord.fullName[0].toUpperCase()
                            : '?',
                      ),
                    ),
                    title: Text(
                      landlord.fullName,
                      style: const TextStyle(fontWeight: FontWeight.bold),
                    ),
                    subtitle: Text(
                      '${landlord.email}\n'
                      '${landlord.propertyName} • ${landlord.id}',
                    ),
                    isThreeLine: true,
                    onTap: () => _showLandlordDetails(landlord),
                    trailing: PopupMenuButton<String>(
                      onSelected: (value) {
                        if (value == 'delete') {
                          _deleteLandlord(landlord);
                        }
                      },
                      itemBuilder: (context) => const [
                        PopupMenuItem<String>(
                          value: 'delete',
                          child: Row(
                            children: [
                              Icon(Icons.delete_outline, color: Colors.red),
                              SizedBox(width: 10),
                              Text(
                                'Delete Landlord',
                                style: TextStyle(color: Colors.red),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                );
              },
            ),
      floatingActionButton: FloatingActionButton.extended(
        heroTag: 'landlords_add',
        onPressed: _showAddLandlordDialog,
        icon: const Icon(Icons.person_add),
        label: const Text('Add Landlord'),
      ),
    );
  }
}

// ============================================================
// TENANT MODEL
class SettingsPage extends StatefulWidget {
  const SettingsPage({
    super.key,
    required this.isDarkMode,
    required this.onDarkModeChanged,
    this.showLogout = false,
    this.tenantProfile,
  });

  final bool isDarkMode;
  final ValueChanged<bool> onDarkModeChanged;
  final bool showLogout;
  final Map<String, dynamic>? tenantProfile;

  @override
  State<SettingsPage> createState() => _SettingsPageState();
}

class _SettingsPageState extends State<SettingsPage> {
  bool notificationsEnabled = true;
  bool _isApartmentOwner = false;
  String selectedLanguage = 'English';
  List<Map<String, dynamic>> _pendingTenantDeletionRequests = [];
  RealtimeChannel? _tenantDeletionChannel;

  String managerName = 'Apartment Manager';
  String managerRole = 'Administrator';
  String apartmentName = '';
  String tenantName = '';
  String assignedUnit = '';

  void _loadTenantSettingsIdentity() {
    final profile = widget.tenantProfile;

    if (profile == null) return;

    final properties = profile['properties'];
    final units = profile['units'];

    final propertyMap = properties is Map
        ? Map<String, dynamic>.from(properties)
        : <String, dynamic>{};

    final unitMap = units is Map
        ? Map<String, dynamic>.from(units)
        : <String, dynamic>{};

    apartmentName = profile['properties'] is Map
        ? propertyMap['name']?.toString().trim() ?? ''
        : '';

    tenantName = profile['full_name']?.toString().trim() ?? '';

    assignedUnit = unitMap['unit_number']?.toString().trim() ?? '';

    if (tenantName.isNotEmpty) {
      managerName = tenantName;
    }

    managerRole = 'Unit Owner';
  }

  String defaultApartmentType = '1 Bedroom';
  bool showVacantFirst = false;
  bool requireApartmentNumber = true;

  int rentDueDay = 5;
  bool paymentReminders = true;
  bool autoMarkOverdue = true;

  // M-PESA payment destination for this property.
  String mpesaTillNumber = '';

  bool requireTenantPhone = true;
  bool preventDuplicateApartments = true;

  @override
  void initState() {
    super.initState();
    _loadTenantSettingsIdentity();
    _loadOwnerRole();
    _loadTenantDeletionRequests();
    _subscribeToTenantDeletionRequests();
  }

  void _subscribeToTenantDeletionRequests() {
    final userId = Supabase.instance.client.auth.currentUser?.id;
    if (userId == null || widget.tenantProfile == null) return;
    _tenantDeletionChannel = Supabase.instance.client
        .channel('tenant_deletion_requests_$userId')
        .onPostgresChanges(
          event: PostgresChangeEvent.insert,
          schema: 'public',
          table: 'tenant_account_deletion_requests',
          callback: (payload) {
            final row = Map<String, dynamic>.from(payload.newRecord);
            if (row['tenant_auth_user_id']?.toString() != userId ||
                row['status']?.toString() != 'pending_tenant_confirmation') {
              return;
            }
            unawaited(_loadTenantDeletionRequests());
            if (mounted) {
              unawaited(_reviewTenantDeletionRequest(row));
            }
          },
        )
        .subscribe();
  }

  @override
  void dispose() {
    final channel = _tenantDeletionChannel;
    if (channel != null) {
      unawaited(Supabase.instance.client.removeChannel(channel));
    }
    super.dispose();
  }

  Future<void> _loadOwnerRole() async {
    final user = Supabase.instance.client.auth.currentUser;

    if (user == null) return;

    try {
      final profile = await Supabase.instance.client
          .from('profiles')
          .select('role')
          .eq('id', user.id)
          .maybeSingle();

      if (!mounted) return;

      setState(() {
        _isApartmentOwner = profile?['role'] == 'owner';
      });
    } catch (_) {
      // Keep the default false value if the role cannot be loaded.
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text(
          'Settings',
          style: TextStyle(fontWeight: FontWeight.bold),
        ),
      ),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Card(
            elevation: 0,
            child: ListTile(
              contentPadding: const EdgeInsets.all(14),
              leading: const CircleAvatar(
                radius: 28,
                child: Icon(Icons.person, size: 28),
              ),
              title: Text(
                apartmentName.isNotEmpty ? apartmentName : managerName,
                style: const TextStyle(fontWeight: FontWeight.bold),
              ),
              subtitle: Text(
                [
                  managerRole,
                  if (tenantName.isNotEmpty) tenantName,
                  if (assignedUnit.isNotEmpty) 'Unit $assignedUnit',
                ].join('\n'),
              ),
              trailing: const Icon(Icons.chevron_right),
              onTap: _showProfileSettings,
            ),
          ),

          const SizedBox(height: 22),
          _sectionTitle('General'),
          const SizedBox(height: 8),
          Card(
            elevation: 0,
            child: Column(
              children: [
                ListTile(
                  leading: const Icon(Icons.notifications_outlined),
                  title: const Text('Notifications'),
                  subtitle: Text(
                    notificationsEnabled
                        ? 'Notifications are enabled'
                        : 'Notifications are disabled',
                  ),
                  trailing: Switch(
                    value: notificationsEnabled,
                    onChanged: (value) {
                      setState(() => notificationsEnabled = value);
                      _showMessage(
                        value
                            ? 'Notifications enabled.'
                            : 'Notifications disabled.',
                      );
                    },
                  ),
                ),
                const Divider(height: 1),
                ListTile(
                  leading: const Icon(Icons.language),
                  title: const Text('Language'),
                  subtitle: Text(selectedLanguage),
                  trailing: const Icon(Icons.chevron_right),
                  onTap: _showLanguageSettings,
                ),
                const Divider(height: 1),
                ListTile(
                  leading: const Icon(Icons.dark_mode_outlined),
                  title: const Text('Dark Mode'),
                  subtitle: Text(
                    widget.isDarkMode
                        ? 'Dark appearance is active'
                        : 'Light appearance is active',
                  ),
                  trailing: Switch(
                    value: widget.isDarkMode,
                    onChanged: (value) {
                      widget.onDarkModeChanged(value);
                    },
                  ),
                ),
              ],
            ),
          ),

          const SizedBox(height: 22),
          _sectionTitle('Management'),
          const SizedBox(height: 8),
          Card(
            elevation: 0,
            child: Column(
              children: [
                ListTile(
                  leading: const Icon(Icons.people_outline),
                  title: const Text('Tenant Settings'),
                  subtitle: Text(
                    requireTenantPhone
                        ? 'Phone number required'
                        : 'Phone number optional',
                  ),
                  trailing: const Icon(Icons.chevron_right),
                  onTap: _showTenantSettings,
                ),
              ],
            ),
          ),

          if (widget.tenantProfile != null) ...[
            const SizedBox(height: 22),
            _sectionTitle('Account & privacy'),
            const SizedBox(height: 8),
            if (_pendingTenantDeletionRequests.isNotEmpty)
              Card(
                color: Theme.of(context).colorScheme.errorContainer.withValues(alpha: 0.35),
                child: Column(
                  children: [
                    for (final request in _pendingTenantDeletionRequests)
                      ListTile(
                        leading: const Icon(Icons.gpp_maybe_outlined, color: Colors.deepOrange),
                        title: Text(
                          request['status']?.toString() == 'pending_tenant_confirmation'
                              ? 'Tenant removal verification'
                              : 'Finish approved account removal',
                          style: TextStyle(fontWeight: FontWeight.bold),
                        ),
                        subtitle: Text(
                          request['status']?.toString() == 'pending_tenant_confirmation'
                              ? 'Your landlord has requested to remove your tenant account. Tap to choose YES or NO.'
                              : 'You already approved this request. Tap to retry account closure.',
                        ),
                        trailing: const Icon(Icons.chevron_right),
                        onTap: () => _reviewTenantDeletionRequest(request),
                      ),
                  ],
                ),
              ),
            Card(
              elevation: 0,
              child: ListTile(
                leading: const Icon(Icons.person_remove_alt_1_outlined, color: Colors.red),
                title: const Text(
                  'Request account deletion',
                  style: TextStyle(color: Colors.red, fontWeight: FontWeight.w600),
                ),
                subtitle: const Text(
                  'Verify your password to request removal of your JUMAA tenant account.',
                ),
                trailing: const Icon(Icons.chevron_right),
                onTap: _requestOwnTenantDeletion,
              ),
            ),
          ],

          const SizedBox(height: 22),
          _sectionTitle('Support'),
          const SizedBox(height: 8),
          Card(
            elevation: 0,
            child: Column(
              children: [
                ListTile(
                  leading: const Icon(Icons.help_outline),
                  title: const Text('Help & Support'),
                  subtitle: const Text('Get help using JUMAA'),
                  trailing: const Icon(Icons.chevron_right),
                  onTap: _showHelpAndSupport,
                ),
                if (_isApartmentOwner) ...[
                  const Divider(height: 1),
                  ListTile(
                    leading: const Icon(Icons.support_agent_rounded),
                    title: const Text('Contact JUMAA Owner'),
                    subtitle: const Text(
                      'Send a request to the JUMAA platform owner',
                    ),
                    trailing: const Icon(Icons.chevron_right),
                    onTap: () {
                      Navigator.of(context).push(
                        MaterialPageRoute(
                          builder: (_) => const ContactJumaaOwnerPage(),
                        ),
                      );
                    },
                  ),
                ],
                const Divider(height: 1),
                ListTile(
                  leading: const Icon(Icons.info_outline),
                  title: const Text('About'),
                  subtitle: const Text('JUMAA v1.0.0'),
                  trailing: const Icon(Icons.chevron_right),
                  onTap: _showAbout,
                ),
              ],
            ),
          ),

          const SizedBox(height: 25),
          Center(
            child: Text(
              'JUMAA',
              style: TextStyle(color: Colors.grey.shade500, fontSize: 12),
            ),
          ),
          const SizedBox(height: 5),
          Center(
            child: Text(
              'Version 1.0.0',
              style: TextStyle(color: Colors.grey.shade400, fontSize: 11),
            ),
          ),
          const SizedBox(height: 20),

          if (widget.showLogout) ...[
            Card(
              elevation: 0,
              child: ListTile(
                leading: const Icon(Icons.logout, color: Colors.red),
                title: const Text(
                  'Log Out',
                  style: TextStyle(
                    color: Colors.red,
                    fontWeight: FontWeight.bold,
                  ),
                ),
                subtitle: const Text('Sign out of your JUMAA account'),
                trailing: const Icon(Icons.chevron_right, color: Colors.red),
                onTap: _logout,
              ),
            ),
            const SizedBox(height: 30),
          ],
        ],
      ),
    );
  }

  Widget _sectionTitle(String title) {
    return Text(
      title,
      style: const TextStyle(fontSize: 14, fontWeight: FontWeight.bold),
    );
  }

  Future<void> _logout() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) {
        return AlertDialog(
          title: const Text('Log out?'),
          content: const Text(
            'Are you sure you want to log out of your JUMAA account?',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext, false),
              child: const Text('CANCEL'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(dialogContext, true),
              child: const Text('LOG OUT'),
            ),
          ],
        );
      },
    );

    if (confirmed != true) return;

    final prefs = await SharedPreferences.getInstance();

    await prefs.remove('jumaa_logged_in');
    await prefs.remove('jumaa_logged_in_email');

    if (!mounted) return;

    Navigator.of(context).pushAndRemoveUntil(
      MaterialPageRoute(builder: (_) => const JUMAAWelcomePage()),
      (route) => false,
    );
  }

  void _showMessage(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(message), behavior: SnackBarBehavior.floating),
    );
  }

  Future<void> _loadTenantDeletionRequests() async {
    final userId = Supabase.instance.client.auth.currentUser?.id;
    if (userId == null || widget.tenantProfile == null) return;
    try {
      final rows = await Supabase.instance.client
          .from('tenant_account_deletion_requests')
          .select('id, tenant_name, tenant_email, property_id, request_type, status, created_at, expires_at')
          .eq('tenant_auth_user_id', userId)
          .inFilter('status', ['pending_tenant_confirmation', 'approved', 'processing'])
          .order('created_at', ascending: false);
      if (!mounted) return;
      setState(() {
        _pendingTenantDeletionRequests =
            rows.map((row) => Map<String, dynamic>.from(row)).toList();
      });
    } catch (e) {
      debugPrint('TENANT DELETION REQUEST LOAD ERROR: $e');
    }
  }

  Future<void> _reviewTenantDeletionRequest(
    Map<String, dynamic> request,
  ) async {
    final requestId = request['id']?.toString() ?? '';
    if (requestId.isEmpty) return;
    var status = request['status']?.toString() ?? 'pending_tenant_confirmation';
    bool approve = true;

    if (status == 'pending_tenant_confirmation') {
      final response = await showDialog<bool>(
        context: context,
        builder: (dialogContext) => AlertDialog(
          title: const Text('Confirm tenant account removal'),
          content: const Text(
            'Your landlord has requested to remove your JUMAA tenant account. '
            'If you choose YES, your login access will be disabled and your email '
            'will become available for registration in another apartment. Your '
            'rent and historical records will be retained. Choose NO to keep '
            'your account active.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext, false),
              child: const Text('NO — Keep my account'),
            ),
            FilledButton(
              style: FilledButton.styleFrom(backgroundColor: Colors.red),
              onPressed: () => Navigator.pop(dialogContext, true),
              child: const Text('YES — Remove my account'),
            ),
          ],
        ),
      );
      if (response == null) return;
      approve = response;
    } else {
      final retry = await showDialog<bool>(
        context: context,
        builder: (dialogContext) => AlertDialog(
          title: const Text('Complete approved account removal?'),
          content: const Text(
            'You already approved this removal request, but the account closure '
            'did not finish. You can retry it now.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext, false),
              child: const Text('Not now'),
            ),
            FilledButton(
              style: FilledButton.styleFrom(backgroundColor: Colors.red),
              onPressed: () => Navigator.pop(dialogContext, true),
              child: const Text('Retry removal'),
            ),
          ],
        ),
      );
      if (retry != true) return;
    }

    try {
      if (status == 'pending_tenant_confirmation') {
        final result = await Supabase.instance.client.rpc(
          'respond_tenant_deletion',
          params: {'p_request_id': requestId, 'p_approve': approve},
        );
        if (result == 'expired') {
          await _loadTenantDeletionRequests();
          _showMessage('This request expired. Your account has not been deleted.');
          return;
        }
        if (!approve) {
          await _loadTenantDeletionRequests();
          _showMessage('Request declined. Your account remains active.');
          return;
        }
      }

      final response = await Supabase.instance.client.functions.invoke(
        'delete-tenant-account',
        body: {'request_id': requestId},
      );
      if (response.data is Map && response.data['success'] == true) {
        await Supabase.instance.client.auth.signOut();
        final prefs = await SharedPreferences.getInstance();
        await prefs.remove('jumaa_logged_in');
        await prefs.remove('jumaa_logged_in_email');
        await prefs.remove('jumaa_logged_in_role');
        if (!mounted) return;
        Navigator.of(context).pushAndRemoveUntil(
          MaterialPageRoute(builder: (_) => const JUMAAWelcomePage()),
          (route) => false,
        );
      } else {
        throw Exception(
          response.data is Map
              ? response.data['error']?.toString() ?? 'Account removal failed.'
              : 'Account removal failed.',
        );
      }
    } catch (e) {
      if (!mounted) return;
      _showMessage('Could not process the request: $e');
      await _loadTenantDeletionRequests();
    }
  }

  Future<void> _requestOwnTenantDeletion() async {
    final user = Supabase.instance.client.auth.currentUser;
    if (user == null) {
      _showMessage('Your session has expired. Please sign in again.');
      return;
    }
    final passwordController = TextEditingController();
    final password = await showDialog<String>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Verify your identity'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              'To request deletion of your tenant account, enter your current password. '
              'Your account access will be disabled and your email released for future registration.',
            ),
            const SizedBox(height: 14),
            TextField(
              controller: passwordController,
              obscureText: true,
              autofocus: true,
              decoration: const InputDecoration(
                labelText: 'Current password',
                prefixIcon: Icon(Icons.lock_outline),
              ),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext),
            child: const Text('Cancel'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: Colors.red),
            onPressed: () => Navigator.pop(dialogContext, passwordController.text),
            child: const Text('Verify and request deletion'),
          ),
        ],
      ),
    );
    passwordController.dispose();
    if (password == null || password.isEmpty) return;

    try {
      final client = Supabase.instance.client;
      final loginIdentifier = (user.email ?? '').isNotEmpty
          ? user.email!
          : (user.phone ?? '');
      if (loginIdentifier.isEmpty) {
        throw Exception('This account has no email or phone login to verify.');
      }
      // Reuse JUMAA's normal email/phone authentication path for re-verification.
      await _signInWithEmailOrPhone(loginIdentifier, password);

      final requestId = await client.rpc(
        'request_own_tenant_account_deletion',
        params: {'p_reason': null},
      );
      final response = await client.functions.invoke(
        'delete-tenant-account',
        body: {'request_id': requestId.toString()},
      );
      if (response.data is Map && response.data['success'] == true) {
        await client.auth.signOut();
        final prefs = await SharedPreferences.getInstance();
        await prefs.remove('jumaa_logged_in');
        await prefs.remove('jumaa_logged_in_email');
        await prefs.remove('jumaa_logged_in_role');
        if (!mounted) return;
        Navigator.of(context).pushAndRemoveUntil(
          MaterialPageRoute(builder: (_) => const JUMAAWelcomePage()),
          (route) => false,
        );
      } else {
        throw Exception(
          response.data is Map
              ? response.data['error']?.toString() ?? 'Account deletion failed.'
              : 'Account deletion failed.',
        );
      }
    } catch (e) {
      if (mounted) {
        _showMessage('Account deletion request failed: $e');
        await _loadTenantDeletionRequests();
      }
    }
  }

  Future<void> _showProfileSettings() async {
    final nameController = TextEditingController(text: managerName);
    final roleController = TextEditingController(text: managerRole);

    await showDialog<void>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Profile Settings'),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(
                controller: nameController,
                decoration: const InputDecoration(
                  labelText: 'Name',
                  prefixIcon: Icon(Icons.person),
                ),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: roleController,
                decoration: const InputDecoration(
                  labelText: 'Role',
                  prefixIcon: Icon(Icons.badge_outlined),
                ),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () {
              final name = nameController.text.trim();
              final role = roleController.text.trim();
              if (name.isEmpty || role.isEmpty) {
                _showMessage('Please enter both name and role.');
                return;
              }
              setState(() {
                managerName = name;
                managerRole = role;
              });
              Navigator.pop(dialogContext);
              _showMessage('Profile updated successfully.');
            },
            child: const Text('Save'),
          ),
        ],
      ),
    );

    nameController.dispose();
    roleController.dispose();
  }

  void _showLanguageSettings() {
    String tempLanguage = selectedLanguage;

    showDialog<void>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (context, setDialogState) => AlertDialog(
          title: const Text('Language'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              RadioGroup<String>(
                groupValue: tempLanguage,
                onChanged: (value) {
                  if (value != null) {
                    setDialogState(() => tempLanguage = value);
                  }
                },
                child: Column(
                  children: [
                    const RadioListTile<String>(
                      value: 'English',
                      title: Text('English'),
                    ),
                    const RadioListTile<String>(
                      value: 'Swahili',
                      title: Text('Kiswahili'),
                    ),
                  ],
                ),
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () {
                setState(() => selectedLanguage = tempLanguage);
                Navigator.pop(dialogContext);
                _showMessage('Language set to $tempLanguage.');
              },
              child: const Text('Save'),
            ),
          ],
        ),
      ),
    );
  }

  void _showTenantSettings() {
    bool tempRequirePhone = requireTenantPhone;
    bool tempPreventDuplicates = preventDuplicateApartments;

    showDialog<void>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (context, setDialogState) => AlertDialog(
          title: const Text('Tenant Settings'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('Require phone number'),
                subtitle: const Text(
                  'Ask for a phone number when adding tenants',
                ),
                value: tempRequirePhone,
                onChanged: (value) {
                  setDialogState(() => tempRequirePhone = value);
                },
              ),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('Prevent duplicate apartments'),
                subtitle: const Text(
                  'Avoid assigning the same apartment twice',
                ),
                value: tempPreventDuplicates,
                onChanged: (value) {
                  setDialogState(() => tempPreventDuplicates = value);
                },
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () {
                setState(() {
                  requireTenantPhone = tempRequirePhone;
                  preventDuplicateApartments = tempPreventDuplicates;
                });
                Navigator.pop(dialogContext);
                _showMessage('Tenant settings saved.');
              },
              child: const Text('Save Changes'),
            ),
          ],
        ),
      ),
    );
  }

  void _showHelpAndSupport() {
    showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      builder: (sheetContext) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 8, 20, 24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                'Help & Support',
                style: TextStyle(fontSize: 20, fontWeight: FontWeight.bold),
              ),
              const SizedBox(height: 8),
              const Text(
                'Need help? Use the options below or contact your application administrator.',
              ),
              const SizedBox(height: 16),
              ListTile(
                leading: const Icon(Icons.menu_book_outlined),
                title: const Text('Getting Started'),
                subtitle: const Text(
                  'Add apartments, then add tenants and manage payments.',
                ),
                onTap: () {
                  Navigator.pop(sheetContext);
                  _showMessage('Start by adding your apartments.');
                },
              ),
              ListTile(
                leading: const Icon(Icons.email_outlined),
                title: const Text('Email Support'),
                subtitle: const Text('support@apartmentapp.local'),
                onTap: () {
                  Navigator.pop(sheetContext);
                  _showMessage('Support email: support@apartmentapp.local');
                },
              ),
              ListTile(
                leading: const Icon(Icons.phone_outlined),
                title: const Text('Call Support'),
                subtitle: const Text('+254 700 000 000'),
                onTap: () {
                  Navigator.pop(sheetContext);
                  _showMessage('Support phone: +254 700 000 000');
                },
              ),
            ],
          ),
        ),
      ),
    );
  }

  void _showAbout() {
    showAboutDialog(
      context: context,
      applicationName: 'JUMAA',
      applicationVersion: '1.0.0',
      applicationIcon: const CircleAvatar(child: Icon(Icons.apartment)),
      children: const [
        SizedBox(height: 12),
        Text(
          'A simple apartment management app for managing apartments, tenants and payment status.',
        ),
      ],
    );
  }
}

// ============================================================
// JUMAA WELCOME / ENTRY SCREEN
// ============================================================

class JUMAAWelcomePage extends StatefulWidget {
  const JUMAAWelcomePage({super.key});

  @override
  State<JUMAAWelcomePage> createState() => _JUMAAWelcomePageState();
}

class _JUMAAWelcomePageState extends State<JUMAAWelcomePage> {
  final List<String> _houseImages = const [
    'assets/houses/house1.jpg',
    'assets/houses/house2.jpg',
    'assets/houses/house3.jpg',
    'assets/houses/house4.jpg',
    'assets/houses/house5.jpg',
    'assets/houses/house6.jpg',
  ];

  int _imageIndex = 0;
  Timer? _imageTimer;

  @override
  void initState() {
    super.initState();

    WidgetsBinding.instance.addPostFrameCallback((_) {
      for (final image in _houseImages) {
        precacheImage(AssetImage(image), context);
      }
    });

    _imageTimer = Timer.periodic(const Duration(seconds: 3), (_) {
      if (!mounted) return;

      setState(() {
        _imageIndex = (_imageIndex + 1) % _houseImages.length;
      });
    });
  }

  @override
  void dispose() {
    _imageTimer?.cancel();
    super.dispose();
  }

  void _getStarted() {
    Navigator.push(
      context,
      MaterialPageRoute(builder: (_) => const JUMAAEntryPage()),
    );
  }

  Widget _jumaaMeaning(String letter, String meaning) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          letter,
          style: const TextStyle(
            color: Colors.white,
            fontSize: 16,
            fontWeight: FontWeight.bold,
          ),
        ),
        const SizedBox(height: 3),
        Text(
          meaning,
          style: TextStyle(
            color: Colors.white.withValues(alpha: 0.65),
            fontSize: 9,
            fontWeight: FontWeight.w600,
          ),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final size = MediaQuery.sizeOf(context);
    final compact = size.width <= 400;

    return Scaffold(
      body: Stack(
        fit: StackFit.expand,
        children: [
          AnimatedSwitcher(
            duration: const Duration(milliseconds: 1000),
            switchInCurve: Curves.easeInOut,
            switchOutCurve: Curves.easeInOut,
            layoutBuilder: (currentChild, previousChildren) {
              return Stack(
                fit: StackFit.expand,
                children: [...previousChildren, ?currentChild],
              );
            },
            child: SizedBox.expand(
              key: ValueKey(_imageIndex),
              child: Image.asset(
                _houseImages[_imageIndex],
                fit: BoxFit.cover,
                alignment: Alignment.center,
                filterQuality: FilterQuality.high,
                errorBuilder: (context, error, stackTrace) {
                  return const SizedBox.expand(
                    child: ColoredBox(color: Color(0xFF24332F)),
                  );
                },
              ),
            ),
          ),

          Container(
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: [
                  Colors.black.withValues(alpha: 0.20),
                  Colors.black.withValues(alpha: 0.35),
                  Colors.black.withValues(alpha: 0.78),
                ],
              ),
            ),
          ),

          SafeArea(
            child: Padding(
              padding: EdgeInsets.symmetric(
                horizontal: compact ? 20 : 28,
                vertical: 18,
              ),
              child: Column(
                children: [
                  const Spacer(),

                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 14,
                      vertical: 8,
                    ),
                    decoration: BoxDecoration(
                      color: Colors.white.withValues(alpha: 0.15),
                      borderRadius: BorderRadius.circular(30),
                      border: Border.all(
                        color: Colors.white.withValues(alpha: 0.25),
                      ),
                    ),
                    child: const Text(
                      'JUMAA',
                      style: TextStyle(
                        color: Colors.white,
                        fontWeight: FontWeight.bold,
                        fontSize: 12,
                        letterSpacing: 2,
                      ),
                    ),
                  ),

                  const SizedBox(height: 16),

                  Text(
                    'Find your next home.',
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      color: Colors.white,
                      fontSize: compact ? 28 : 34,
                      fontWeight: FontWeight.w800,
                      height: 1.1,
                    ),
                  ),

                  const SizedBox(height: 10),

                  Text(
                    'Discover apartments, connect with landlords, '
                    'and manage your home in one place.',
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      color: Colors.white.withValues(alpha: 0.88),
                      fontSize: compact ? 13 : 15,
                      height: 1.45,
                    ),
                  ),

                  const SizedBox(height: 28),

                  SizedBox(
                    width: double.infinity,
                    height: compact ? 50 : 54,
                    child: FilledButton(
                      onPressed: _getStarted,
                      style: FilledButton.styleFrom(
                        backgroundColor: Colors.white,
                        foregroundColor: const Color(0xFF0B3D2E),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(16),
                        ),
                      ),
                      child: Row(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          Text(
                            'GET STARTED',
                            style: TextStyle(
                              fontSize: compact ? 13 : 14,
                              fontWeight: FontWeight.bold,
                              letterSpacing: 1,
                            ),
                          ),
                          const SizedBox(width: 8),
                          const Icon(Icons.arrow_forward_rounded, size: 19),
                        ],
                      ),
                    ),
                  ),

                  const SizedBox(height: 20),

                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                    children: [
                      _jumaaMeaning('J', 'Join'),
                      _jumaaMeaning('U', 'Unite'),
                      _jumaaMeaning('M', 'Move'),
                      _jumaaMeaning('A', 'Access'),
                      _jumaaMeaning('A', 'Anywhere'),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

// ============================================================
// JUMAA ENTRY PAGE
// ============================================================

class JUMAAEntryPage extends StatefulWidget {
  const JUMAAEntryPage({super.key});

  @override
  State<JUMAAEntryPage> createState() => _JUMAAEntryPageState();
}

class _JUMAAEntryPageState extends State<JUMAAEntryPage> {
  final List<String> _houseImages = const [
    'assets/houses/house1.jpg',
    'assets/houses/house2.jpg',
    'assets/houses/house3.jpg',
    'assets/houses/house4.jpg',
    'assets/houses/house5.jpg',
    'assets/houses/house6.jpg',
  ];

  String _backgroundImage = '';

  @override
  void initState() {
    super.initState();

    final random = DateTime.now().millisecondsSinceEpoch;
    _backgroundImage = _houseImages[random % _houseImages.length];

    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      precacheImage(AssetImage(_backgroundImage), context);
    });
  }

  @override
  Widget build(BuildContext context) {
    final width = MediaQuery.sizeOf(context).width;
    final compact = width <= 400;

    return Scaffold(
      body: Stack(
        fit: StackFit.expand,
        children: [
          // RANDOM HOUSE BACKGROUND
          Image.asset(
            _backgroundImage,
            fit: BoxFit.cover,
            errorBuilder: (_, _, _) {
              return Container(color: const Color(0xFF0B3D2E));
            },
          ),

          // DARK OVERLAY FOR READABILITY
          Container(
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: [
                  Colors.black.withValues(alpha: 0.35),
                  Colors.black.withValues(alpha: 0.55),
                  Colors.black.withValues(alpha: 0.78),
                ],
              ),
            ),
          ),

          SafeArea(
            child: ListView(
              padding: EdgeInsets.symmetric(
                horizontal: compact ? 20 : 28,
                vertical: 18,
              ),
              children: [
                // BACK BUTTON
                Align(
                  alignment: Alignment.topLeft,
                  child: Container(
                    decoration: BoxDecoration(
                      color: Colors.black.withValues(alpha: 0.25),
                      shape: BoxShape.circle,
                      border: Border.all(
                        color: Colors.white.withValues(alpha: 0.18),
                      ),
                    ),
                    child: IconButton(
                      onPressed: () => Navigator.pop(context),
                      icon: const Icon(
                        Icons.arrow_back_rounded,
                        color: Colors.white,
                      ),
                    ),
                  ),
                ),

                SizedBox(height: compact ? 35 : 55),

                // BRAND ICON
                Container(
                  width: 72,
                  height: 72,
                  decoration: BoxDecoration(
                    color: Colors.white.withValues(alpha: 0.18),
                    shape: BoxShape.circle,
                    border: Border.all(
                      color: Colors.white.withValues(alpha: 0.35),
                      width: 1.2,
                    ),
                  ),
                  child: Padding(
                    padding: const EdgeInsets.all(10),
                    child: Image.asset(
                      'assets/images/jumaa-logo.jpeg',
                      fit: BoxFit.contain,
                    ),
                  ),
                ),

                const SizedBox(height: 18),

                const Text(
                  'JUMAA',
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    color: Colors.white,
                    fontSize: 36,
                    fontWeight: FontWeight.w900,
                    letterSpacing: 2,
                  ),
                ),

                const SizedBox(height: 8),

                Text(
                  'Your home journey starts here.',
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    color: Colors.white.withValues(alpha: 0.88),
                    fontSize: compact ? 14 : 16,
                    fontWeight: FontWeight.w500,
                  ),
                ),

                SizedBox(height: compact ? 30 : 42),

                // SECTION TITLE
                Text(
                  'What would you like to do?',
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    color: Colors.white.withValues(alpha: 0.95),
                    fontSize: compact ? 16 : 18,
                    fontWeight: FontWeight.bold,
                  ),
                ),

                const SizedBox(height: 18),

                // FIND APARTMENT
                _entryOption(
                  context,
                  icon: Icons.search_rounded,
                  title: 'Find an Apartment',
                  subtitle: 'Discover a place that feels like home',
                  onTap: () {
                    Navigator.push(
                      context,
                      MaterialPageRoute(builder: (_) => const PublicUserPage()),
                    );
                  },
                ),

                const SizedBox(height: 12),

                // REGISTER APARTMENT
                _entryOption(
                  context,
                  icon: Icons.apartment_rounded,
                  title: 'Register an Apartment',
                  subtitle: 'List and manage your property',
                  onTap: () {
                    Navigator.push(
                      context,
                      MaterialPageRoute(
                        builder: (_) => const RegisterApartmentPage(),
                      ),
                    );
                  },
                ),

                const SizedBox(height: 12),

                // LOGIN
                _entryOption(
                  context,
                  icon: Icons.login_rounded,
                  title: 'Login',
                  subtitle: 'Access your JUMAA account',
                  onTap: () {
                    Navigator.push(
                      context,
                      MaterialPageRoute(builder: (_) => const JUMAALoginPage()),
                    );
                  },
                ),

                const SizedBox(height: 30),

                Text(
                  'JOIN • UNITE • MOVE • ACCESS • ANYWHERE',
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    color: Colors.white.withValues(alpha: 0.65),
                    fontSize: 9,
                    letterSpacing: 1.1,
                    fontWeight: FontWeight.w600,
                  ),
                ),

                const SizedBox(height: 12),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _entryOption(
    BuildContext context, {
    required IconData icon,
    required String title,
    required String subtitle,
    required VoidCallback onTap,
  }) {
    return Material(
      color: Colors.white.withValues(alpha: 0.14),
      borderRadius: BorderRadius.circular(20),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(20),
        splashColor: Colors.white.withValues(alpha: 0.12),
        highlightColor: Colors.white.withValues(alpha: 0.08),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 15),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(20),
            border: Border.all(color: Colors.white.withValues(alpha: 0.20)),
          ),
          child: Row(
            children: [
              Container(
                width: 50,
                height: 50,
                decoration: BoxDecoration(
                  color: Colors.white.withValues(alpha: 0.17),
                  borderRadius: BorderRadius.circular(15),
                ),
                child: Icon(icon, color: Colors.white, size: 25),
              ),

              const SizedBox(width: 14),

              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      style: const TextStyle(
                        color: Colors.white,
                        fontWeight: FontWeight.bold,
                        fontSize: 15,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      subtitle,
                      style: TextStyle(
                        color: Colors.white.withValues(alpha: 0.70),
                        fontSize: 11,
                      ),
                    ),
                  ],
                ),
              ),

              Icon(
                Icons.arrow_forward_ios_rounded,
                color: Colors.white.withValues(alpha: 0.75),
                size: 16,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

// ============================================================
// JUMAA - ADD PROPERTY FOR EXISTING OWNER
// ============================================================

// ============================================================

class AddPropertyPage extends StatefulWidget {
  const AddPropertyPage({super.key});

  @override
  State<AddPropertyPage> createState() => _AddPropertyPageState();
}

class _AddPropertyPageState extends State<AddPropertyPage> {
  final _formKey = GlobalKey<FormState>();

  final _propertyNameController = TextEditingController();
  final _unitsController = TextEditingController();
  final _addressController = TextEditingController();

  static const Map<String, Map<String, List<String>>> _kenyaLocations = {
    'Baringo': {
      'Baringo Central': ['Kabarnet', 'Sacho', 'Ewalel', 'Tenges'],
      'Baringo North': ['Kabartonjo', 'Barwessa', 'Sibilo', 'Bartabwa'],
      'East Pokot': ['Chepchoina', 'Chemolingot', 'Kolloa', 'Churo'],
      'Mogotio': ['Mogotio', 'Emining', 'Lembus', 'Solian'],
      'Marigat': ['Marigat', 'Ilchamus', 'Mochongoi', 'Nginyang'],
      'Tiaty': ['Chemolingot', 'Churo', 'Tangulbei', 'Silale'],
    },
    'Bomet': {
      'Bomet Central': ['Bomet Town', 'Longisa', 'Mutarakwa', 'Silibwet'],
      'Bomet East': ['Kaplong', 'Chebunyo', 'Koiwa', 'Merigi'],
      'Chepalungu': ['Sigor', 'Siongiroi', 'Chebunyo', 'Kongasis'],
      'Konoin': ['Chebunyo', 'Mogogosiek', 'Boito', 'Kimulot'],
      'Sotik': ['Sotik Town', 'Chemagel', 'Ndanai', 'Kaplong'],
    },
    'Bungoma': {
      'Bumula': ['Bumula', 'Khasoko', 'Siboti', 'South Bukusu'],
      'Bungoma Central': ['Bungoma Town', 'Kanduyi', 'Township', 'Musikoma'],
      'Bungoma East': ['Chwele', 'Ndivisi', 'Kabuchai', 'Mukuyuni'],
      'Bungoma North': ['Tongaren', 'Naitiri', 'Mbakalo', 'Mukhweya'],
      'Bungoma South': ['Webuye', 'Misikhu', 'Lugari', 'Matete'],
      'Kimilili': ['Kimilili', 'Maeni', 'Kibingei', 'Kamukuywa'],
      'Mt Elgon': ['Kapsokwony', 'Cheptais', 'Kaptama', 'Kaptoboi'],
    },
    'Busia': {
      'Bunyala': ['Bunyala', 'Budalangi', 'Port Victoria', 'Namboboto'],
      'Butula': ['Butula', 'Kingandole', 'Elugulu', 'Marachi'],
      'Samia': ['Funyula', 'Agenga', 'Nangina', 'Namboboto'],
      'Teso North': ['Amagoro', 'Malaba', 'Angurai', 'Malakisi'],
      'Teso South': ['Amukura', 'Angorom', 'Asinge', 'Angorom'],
      'Matayos': ['Matayos', 'Busia Town', 'Burumba', 'Mayenje'],
    },
    'Elgeyo-Marakwet': {
      'Keiyo North': ['Iten', 'Kapsowar', 'Kaptarakwa', 'Chepkorio'],
      'Keiyo South': ['Chepkorio', 'Kaptagat', 'Kamariny', 'Metkei'],
      'Marakwet East': ['Kapyego', 'Kapsowar', 'Arror', 'Tot'],
      'Marakwet West': ['Kapsowar', 'Cheptongei', 'Lelan', 'Kapsait'],
    },
    'Embu': {
      'Manyatta': ['Embu Town', 'Kithimu', 'Nginda', 'Gichiche'],
      'Mbeere North': ['Siakago', 'Nthawa', 'Muminji', 'Evurore'],
      'Mbeere South': ['Kiritiri', 'Gachoka', 'Ishiara', 'Makima'],
      'Runyenjes': ['Runyenjes', 'Kagaari', 'Kyeni', 'Gichiche'],
    },
    'Garissa': {
      'Daadab': ['Daadab', 'Liboi', 'Damajale', 'Abakaile'],
      'Fafi': ['Bura', 'Jarajila', 'Fafi', 'Bura East'],
      'Garissa Township': ['Garissa Town', 'Waberi', 'Galbet', 'Township'],
      'Hulugho': ['Hulugho', 'Sangailu', 'Bura'],
      'Ijara': ['Masalani', 'Ijara', 'Kotile', 'Sangailu'],
      'Lagdera': ['Modogashe', 'Benane', 'Baraki', 'Goreale'],
    },
    'Homa Bay': {
      'Homa Bay Town': ['Homa Bay Town', 'Asego', 'Kanyabala', 'Kojwach'],
      'Kabondo Kasipul': ['Kabondo', 'Kasipul', 'Kokwanyo', 'Kojwach'],
      'Karachuonyo': ['Kendu Bay', 'Wangchieng', 'Kibiri', 'Central'],
      'Kasipul': ['Oyugis', 'Kojwach', 'Kokoth Kat', 'Kabondo'],
      'Mbita': ['Mbita Town', 'Rusinga', 'Mfangano', 'Lambwe'],
      'Ndhiwa': ['Ndhiwa', 'Kandiege', 'Kochia', 'Kabuoch'],
      'Suba': ['Sori', 'Gwassi', 'Kaksingri', 'Magunga'],
    },
    'Isiolo': {
      'Isiolo Central': ['Isiolo Town', 'Burat', 'Ngaremara', 'Bulapesa'],
      'Isiolo North': ['Merti', 'Kinna', 'Oldonyiro', 'Sericho'],
    },
    'Kajiado': {
      'Kajiado Central': ['Kajiado Town', 'Purko', 'Elangata Wuas', 'Namanga'],
      'Kajiado North': ['Ngong', 'Oloolua', 'Olkeri', 'Nkaimurunya'],
      'Kajiado South': ['Loitokitok', 'Kimana', 'Entonet', 'Rombo'],
      'Kajiado East': ['Kitengela', 'Kaputiei', 'Imaroro', 'Kajiado'],
      'Kajiado West': ['Magadi', 'Ewuaso Kedong', 'Ilmarba', 'Keek Onke'],
    },
    'Kakamega': {
      'Butere': ['Butere', 'Marama', 'Shirere', 'Shitoto'],
      'Kakamega Central': ['Kakamega Town', 'Shieywe', 'Bukhungu', 'Lurambi'],
      'Kakamega East': ['Shinyalu', 'Isukha', 'Murhanda', 'Shirere'],
      'Kakamega North': ['Malava', 'Butali', 'Chemuche', 'Shirere'],
      'Kakamega South': ['Khwisero', 'Mumias', 'Shinyalu', 'Lurambi'],
      'Lugari': ['Lugari', 'Mautuma', 'Lumakanda', 'Matete'],
      'Matungu': ['Matungu', 'Koyonzo', 'Kholera', 'Mayoni'],
      'Mumias East': ['Mumias', 'Lubinu', 'Lubao', 'Namamali'],
    },
    'Kericho': {
      'Ainamoi': ['Kericho Town', 'Kapkugerwet', 'Kipchebor', 'Chepseon'],
      'Belgut': ['Sosiot', 'Kabianga', 'Kapkugerwet', 'Chepseon'],
      'Bureti': ['Litein', 'Cheborge', 'Kapkatet', 'Chebunyo'],
      'Kipkelion East': ['Londiani', 'Tendeno', 'Kedowa', 'Kipkelion'],
      'Kipkelion West': ['Kipkelion', 'Kunyak', 'Kamasian', 'Chilchila'],
      'Soin Sigowet': ['Sigowet', 'Soin', 'Soliat', 'Kapkugerwet'],
    },
    'Kiambu': {
      'Gatundu North': ['Gatundu', 'Kiamwangi', 'Kanjuku', 'Githobokoni'],
      'Gatundu South': ['Gatundu South', 'Kiamwangi', 'Ngenda', 'Kiganjo'],
      'Githunguri': ['Githunguri', 'Ikinu', 'Githiga', 'Kiairia'],
      'Juja': ['Juja', 'Kalimoni', 'Murera', 'Theta'],
      'Kabete': ['Kabete', 'Uthiru', 'Wangige', 'Gitaru'],
      'Kiambaa': ['Kiambu', 'Karuri', 'Muchatha', 'Ciiko'],
      'Kiambu Town': ['Kiambu Town', 'Tinganga', 'Ndumberi', 'Ruaka'],
      'Kikuyu': ['Kikuyu', 'Zambezi', 'Karai', 'Nachu'],
      'Limuru': ['Limuru', 'Tigoni', 'Ndeiya', 'Bibirioni'],
      'Ruiru': ['Ruiru', 'Kahawa', 'Githurai', 'Kimbo'],
      'Thika Town': ['Thika Town', 'Makongeni', 'Section 9', 'Gatuanyaga'],
      'Lari': ['Lari', 'Kijabe', 'Kinale', 'Nyanduma'],
    },
    'Kilifi': {
      'Kilifi North': ['Kilifi Town', 'Tezo', 'Mnarani', 'Sokoni'],
      'Kilifi South': ['Shimo la Tewa', 'Mtwapa', 'Chasimba', 'Mtepeni'],
      'Kaloleni': ['Kaloleni', 'Mariakani', 'Mwanamwinga', 'Kayafungo'],
      'Rabai': ['Rabai', 'Ruruma', 'Mwawesa', 'Kambe'],
      'Ganze': ['Ganze', 'Bamba', 'Jaribuni', 'Vitengeni'],
      'Malindi': ['Malindi Town', 'Ganda', 'Shela', 'Watamu'],
      'Magarini': ['Marafa', 'Gongoni', 'Adu', 'Garashi'],
    },
    'Kirinyaga': {
      'Kirinyaga Central': ['Kerugoya', 'Kutus', 'Kibirigwi', 'Mutira'],
      'Kirinyaga East': ['Kagio', 'Kutus', 'Njukiini', 'Kanyekini'],
      'Kirinyaga West': ['Baricho', 'Kiamaina', 'Kibirigwi', 'Ndia'],
      'Mwea East': ['Wanguru', 'Makutano', 'Kangai', 'Murinduko'],
      'Mwea West': ['Kagio', 'Kutus', 'Wamumu', 'Thiba'],
    },
    'Kisii': {
      'Bobasi': ['Ogembo', 'Nyamache', 'Masige', 'Bobasi'],
      'Bomachoge Borabu': ['Etago', 'Nyamache', 'Moticho', 'Boochi'],
      'Bomachoge Chache': ['Kisii Town', 'Mosocho', 'Masige', 'Boochi'],
      'Bonchari': ['Riana', 'Bobaracho', 'Mariba', 'Bonyando'],
      'Kitutu Chache North': ['Kisii Town', 'Keumbu', 'Sensi', 'Birongo'],
      'Kitutu Chache South': ['Masaba', 'Nyatieko', 'Bogeka', 'Mosocho'],
      'Nyaribari Chache': [
        'Kisii Town',
        'Kisii Central',
        'Keumbu',
        'Bobaracho',
      ],
      'Nyaribari Masaba': ['Masimba', 'Gucha', 'Kegogi', 'Gesusu'],
    },
    'Kisumu': {
      'Kisumu Central': ['Kisumu Town', 'Milimani', 'Kibuye', 'Railways'],
      'Kisumu East': ['Manyatta', 'Nyalenda', 'Kajulu', 'Kolwa'],
      'Kisumu West': ['Kisumu Town', 'Kondele', 'Obunga', 'Kibos'],
      'Muhoroni': ['Muhoroni', 'Chemelil', 'Awasi', 'Masogo'],
      'Nyakach': ['Ahero', 'Nyakach', 'Pap Onditi', 'Katito'],
      'Nyando': ['Ahero', 'Awasi', 'Kobura', 'Miwani'],
      'Seme': ['Kombewa', 'North Seme', 'Central Seme', 'East Seme'],
    },
    'Kitui': {
      'Kitui Central': ['Kitui Town', 'Kwa Vonza', 'Kisasi', 'Miambani'],
      'Kitui East': ['Zombe', 'Mutomo', 'Endau', 'Mutha'],
      'Kitui Rural': ['Kisasi', 'Kwa Mutonga', 'Chuluni', 'Kanyangi'],
      'Kitui South': ['Mutomo', 'Ikutha', 'Mutha', 'Kanziko'],
      'Kitui West': ['Kauwi', 'Mutonguni', 'Matinyani', 'Kwa Mutonga'],
      'Kyuso': ['Kyuso', 'Mumoni', 'Ngomeni', 'Tseikuru'],
      'Mwingi Central': ['Mwingi Town', 'Kanzanzu', 'Nguni', 'Kyuso'],
      'Mwingi West': ['Migwani', 'Nguutani', 'Kyuso', 'Kiomo'],
    },
    'Kwale': {
      'Kinango': ['Kinango', 'Mackinnon Road', 'Puma', 'Ndavaya'],
      'Lunga Lunga': ['Lunga Lunga', 'Vanga', 'Pongwe Kikoneni', 'Dzombo'],
      'Matuga': ['Ukunda', 'Kwale Town', 'Tiwi', 'Mkongani'],
      'Msambweni': ['Msambweni', 'Diani', 'Mkongani', 'Golini'],
    },
    'Laikipia': {
      'Laikipia Central': ['Nanyuki', 'Ngobit', 'Tigithi', 'Thingithu'],
      'Laikipia East': ['Nanyuki', 'Timau', 'Umande', 'Mugogodo'],
      'Laikipia North': ['Doldol', 'Mukogodo', 'Il Ngwesi', 'Ewaso'],
      'Laikipia West': ['Nyahururu', 'Rumuruti', 'Ol Moran', 'Sipili'],
    },
    'Lamu': {
      'Lamu East': ['Faza', 'Kiunga', 'Kizingitini', 'Pate'],
      'Lamu West': ['Lamu Town', 'Mpeketoni', 'Hindi', 'Witu'],
    },
    'Machakos': {
      'Kathiani': ['Kathiani', 'Mitaboni', 'Upper Kaewa', 'Lower Kaewa'],
      'Machakos Town': ['Machakos Town', 'Muvuti', 'Kalama', 'Mutituni'],
      'Masinga': ['Masinga', 'Kivaa', 'Ekalakala', 'Muthesya'],
      'Matungulu': ['Tala', 'Joska', 'Matungulu', 'Kyeleni'],
      'Mavoko': ['Athi River', 'Syokimau', 'Mlolongo', 'Kinanie'],
      'Mwala': ['Masii', 'Mbiuni', 'Kibauni', 'Mwala'],
      'Yatta': ['Kithimani', 'Matuu', 'Katangi', 'Ikombe'],
    },
    'Makueni': {
      'Kaiti': ['Wote', 'Kaiti', 'Kilungu', 'Mukaa'],
      'Kibwezi East': ['Makindu', 'Mtito Andei', 'Kibwezi', 'Emali'],
      'Kibwezi West': ['Kibwezi', 'Mbitini', 'Kikumbulyu', 'Nguu'],
      'Kilome': ['Kikima', 'Mukaa', 'Kasikeu', 'Kola'],
      'Makueni': ['Wote', 'Kathonzweni', 'Muvau', 'Nzaui'],
      'Mbooni': ['Tawa', 'Kithungo', 'Mbooni', 'Tulimani'],
    },
    'Mandera': {
      'Banissa': ['Banissa', 'Dandu', 'Guba', 'Malkamari'],
      'Mandera Central': ['Mandera Town', 'Rhamu', 'Ashabito', 'Takaba'],
      'Mandera East': ['El Wak', 'Rhamu', 'Shimbir Fatuma', 'Bambo'],
      'Mandera North': ['Rhamu', 'Ashabito', 'Guticha', 'Warankara'],
      'Mandera South': ['El Wak', 'Shimbir Fatuma', 'Khalalio', 'Wargadud'],
      'Lafey': ['Lafey', 'Sala', 'Fino', 'Warankara'],
    },
    'Marsabit': {
      'Laisamis': ['Laisamis', 'Korr', 'Loglogo', 'North Horr'],
      'Moyale': ['Moyale', 'Sololo', 'Heillu', 'Golbo'],
      'North Horr': ['North Horr', 'Kalacha', 'Maikona', 'Bubisa'],
      'Saku': ['Marsabit Town', 'Karare', 'Sagante', 'Marsabit'],
    },
    'Meru': {
      'Buuri East': ['Timau', 'Kisima', 'Ruiri Rwarera', 'Kiirua'],
      'Buuri West': ['Kibirichia', 'Kiirua', 'Timau', 'Kisima'],
      'Igembe Central': ['Laare', 'Maua', 'Kangeta', 'Amwathi'],
      'Igembe North': ['Antubetwe Kiongo', 'Amwathi', 'Laare', 'Mutuati'],
      'Igembe South': ['Maua', 'Kangeta', 'Athiru', 'Kiegoi'],
      'Imenti Central': ['Mitunguu', 'Abogeta', 'Mwanganthia', 'Kanyakine'],
      'Imenti North': ['Meru Town', 'Municipality', 'Ruiri', 'Timau'],
      'Imenti South': ['Nkubu', 'Mikinduri', 'Abogeta', 'Igoji'],
      'Tigania East': ['Muriri', 'Muthara', 'Mikinduri', 'Tigania'],
      'Tigania West': ['Mau', 'Athwana', 'Nkomo', 'Kianjai'],
    },
    'Migori': {
      'Awendo': ['Awendo', 'Ranen', 'Dede', 'North Sakwa'],
      'Kuria East': ['Kehancha', 'Nyabasi', 'Ntimaru', 'Kegonga'],
      'Kuria West': ['Kehancha', 'Isibania', 'Masaba', 'Tagare'],
      'Migori': ['Migori Town', 'Rongo', 'Suna', 'Nyatike'],
      'Nyatike': ['Migori', 'Macalder', 'Muhuru Bay', 'Nyatike'],
      'Rongo': ['Rongo', 'Awendo', 'Koderobara', 'South Kamagambo'],
      'Uriri': [
        'Uriri',
        'Central Kanyamkago',
        'North Kanyamkago',
        'West Kanyamkago',
      ],
    },
    'Mombasa': {
      'Changamwe': ['Changamwe', 'Port Reitz', 'Chaani', 'Airport'],
      'Jomvu': ['Jomvu Kuu', 'Mikindani', 'Miritini', 'Jomvu'],
      'Kisauni': ['Bamburi', 'Mtopanga', 'Mwakirunge', 'Shanzu'],
      'Likoni': ['Likoni', 'Timbwani', 'Bofu', 'Mtongwe'],
      'Mvita': ['Mombasa Island', 'Old Town', 'Tudor', 'Majengo'],
      'Nyali': ['Nyali', 'Kongowea', 'Frere Town', 'Mkomani'],
    },
    'Murang’a': {
      'Gatanga': ['Kakuzi', 'Gatanga', 'Ithanga', 'Muthithi'],
      'Kandara': ['Kandara', 'Muruka', 'Gaichanjiru', 'Ng’araria'],
      'Kangema': ['Kangema', 'Kanyenyaini', 'Kiharu', 'Rwathia'],
      'Kigumo': ['Kigumo', 'Kahumbu', 'Kangata', 'Muthithi'],
      'Kiharu': ['Murang’a Town', 'Kiharu', 'Mugoiri', 'Gaturi'],
      'Mathioya': ['Kiru', 'Gitugi', 'Kamacharia', 'Mathioya'],
      'Maragua': ['Maragua', 'Ichagaki', 'Makuyu', 'Kambiti'],
    },
    'Nairobi': {
      'Dagoretti North': ['Kilimani', 'Kawangware', 'Gatina', 'Riruta'],
      'Dagoretti South': ['Waithaka', 'Riruta', 'Mutuini', 'Uthiru'],
      'Embakasi Central': ['Fedha', 'Pipeline', 'Kwa Reuben', 'Kayole'],
      'Embakasi East': [
        'Utawala',
        'Mihango',
        'Upper Savannah',
        'Lower Savannah',
      ],
      'Embakasi North': ['Dandora', 'Kariobangi', 'Lucky Summer', 'Korogocho'],
      'Embakasi South': ['Imara Daima', 'Kwa Njenga', 'Kwa Reuben', 'Mukuru'],
      'Kamukunji': ['Eastleigh', 'Pangani', 'Airbase', 'California'],
      'Kasarani': ['Kasarani', 'Mwiki', 'Clay City', 'Roysambu'],
      'Kibra': ['Kibera', 'Laini Saba', 'Makina', 'Woodley'],
      'Lang’ata': ['Karen', 'South C', 'Mugumoini', 'Nairobi West'],
      'Mathare': ['Mathare', 'Huruma', 'Mlango Soko', 'Mabatini'],
      'Roysambu': ['Roysambu', 'Zimmerman', 'Kahawa', 'Githurai'],
      'Ruaraka': ['Baba Dogo', 'Lucky Summer', 'Mathare North', 'Utalii'],
      'Starehe': ['Ngara', 'Pangani', 'Nairobi CBD', 'Ziwani'],
      'Westlands': ['Parklands', 'Kangemi', 'Mountain View', 'Kitisuru'],
    },
    'Nakuru': {
      'Bahati': ['Bahati', 'Dundori', 'Kabatini', 'Wanyororo'],
      'Gilgil': ['Gilgil Town', 'Elementaita', 'Eburu', 'Morendat'],
      'Kuresoi North': ['Mau Summit', 'Amalo', 'Kuresoi', 'Nyota'],
      'Kuresoi South': ['Molo', 'Tinet', 'Kiptororo', 'Amalo'],
      'Molo': ['Molo Town', 'Elburgon', 'Turi', 'Mariashoni'],
      'Naivasha': ['Naivasha Town', 'Hell’s Gate', 'Mai Mahiu', 'Longonot'],
      'Nakuru Town East': ['Biashara', 'Flamingo', 'Kivumbini', 'Menengai'],
      'Nakuru Town West': ['London', 'Kapkures', 'Barut', 'Rhonda'],
      'Njoro': ['Njoro Town', 'Lare', 'Mau Narok', 'Nessuit'],
      'Rongai': ['Rongai', 'Solai', 'Menengai', 'Kampi ya Moto'],
      'Subukia': ['Subukia', 'Waseges', 'Kabazi', 'Sirikwa'],
    },
    'Nandi': {
      'Aldai': ['Kobujoi', 'Kaptumo', 'Kabiyet', 'Aldai'],
      'Chesumei': ['Kapsabet', 'Chemundu', 'Kiptuya', 'Nandi Hills'],
      'Emgwen': ['Kapsabet', 'Chepterwai', 'Kilibwoni', 'Kiptuiya'],
      'Mosop': ['Mosop', 'Kabiyet', 'Kipkaren', 'Kapsisiywa'],
      'Nandi Hills': ['Nandi Hills', 'Chemelil', 'Chepkumia', 'Kapkangani'],
      'Tindiret': ['Songhor', 'Tindiret', 'Kapsimotwo', 'Kamelilo'],
    },
    'Narok': {
      'Emurua Dikirr': ['Emurua Dikirr', 'Ololulunga', 'Mogondo', 'Kilgoris'],
      'Kilgoris': ['Kilgoris', 'Lolgorian', 'Angata Barikoi', 'Mogondo'],
      'Narok East': ['Narok Town', 'Mosiro', 'Suswa', 'Olokurto'],
      'Narok North': ['Narok Town', 'Nkareta', 'Olpusimoru', 'Oletukat'],
      'Narok South': ['Loita', 'Sogoo', 'Maji Moto', 'Naroosura'],
      'Narok West': ['Kilgoris', 'Transmara', 'Ololulunga', 'Ngoswani'],
      'Transmara East': [
        'Emurua Dikirr',
        'Kapsasian',
        'Ololulunga',
        'Kilgoris',
      ],
    },
    'Nyamira': {
      'Borabu': ['Nyansiongo', 'Rigoma', 'Esise', 'Manga'],
      'Manga': ['Manga', 'Kemera', 'Gesima', 'Nyamaiya'],
      'Masaba North': ['Gesima', 'Rigoma', 'Gesabakwa', 'Magombo'],
      'Nyamira North': ['Nyamira Town', 'Bosamaro', 'Bonyando', 'Kiabonyoru'],
      'Nyamira South': ['Nyamira', 'Bogichora', 'Bonyamatuta', 'Nyamaiya'],
    },
    'Nyandarua': {
      'Kinangop': ['Engineer', 'Njabini', 'Githioro', 'North Kinangop'],
      'Kipipiri': ['Wanjohi', 'Kipipiri', 'Geta', 'Githioro'],
      'Ndaragwa': ['Ndaragwa', 'Shamata', 'Leshau', 'Kiriita'],
      'Ol Kalou': ['Ol Kalou', 'Rurii', 'Kaimbaga', 'Kanjuiri Range'],
      'Ol Jorok': ['Ol Jorok', 'Gathaara', 'Gatimu', 'Charagita'],
    },
    'Nyeri': {
      'Kieni East': ['Mweiga', 'Naromoru', 'Endarasha', 'Thegu'],
      'Kieni West': ['Naro Moru', 'Mweiga', 'Mukurweini', 'Solio'],
      'Mathira': ['Karatina', 'Karatina Town', 'Iriaini', 'Kirimukuyu'],
      'Mukurweini': ['Mukurweini', 'Gikondi', 'Muhito', 'Rugi'],
      'Nyeri Town': ['Nyeri Town', 'Rware', 'Kamakwa', 'Majengo'],
      'Othaya': ['Othaya', 'Karima', 'Mahiga', 'Chinga'],
      'Tetu': ['Tetu', 'Wamagana', 'Dedan Kimathi', 'Aguthi'],
    },
    'Samburu': {
      'Samburu Central': ['Maralal', 'Loosuk', 'Suguta Marmar', 'Lodokejek'],
      'Samburu East': ['Wamba', 'Archers Post', 'Waso', 'Nyiro'],
      'Samburu North': ['Baragoi', 'South Horr', 'Lodungokwe', 'Nyiro'],
    },
    'Siaya': {
      'Bondo': ['Bondo Town', 'Usigu', 'Nyamonye', 'Maranda'],
      'Rarieda': ['Rarieda', 'Asembo', 'East Uyoma', 'West Uyoma'],
      'Gem': ['Yala', 'Nyakach', 'Central Gem', 'North Gem'],
      'Ugenya': ['Ukwala', 'Sidindi', 'East Ugenya', 'West Ugenya'],
      'Ugunja': ['Ugunja', 'Sigomre', 'Sidindi', 'West Ugenya'],
      'Alego Usonga': ['Siaya Town', 'Bondo', 'Usonga', 'Uranga'],
    },
    'Taita-Taveta': {
      'Mwatate': ['Mwatate', 'Bura', 'Chawia', 'Wundanyi'],
      'Taveta': ['Taveta', 'Voi', 'Lake Jipe', 'Kimorigo'],
      'Voi': ['Voi Town', 'Maungu', 'Mbololo', 'Kasigau'],
      'Wundanyi': ['Wundanyi', 'Mwanda', 'Werugha', 'Kishushe'],
    },
    'Tana River': {
      'Bura': ['Bura', 'Chewani', 'Hirimani', 'Sala'],
      'Galole': ['Hola', 'Garsen', 'Wayu', 'Tana Delta'],
      'Tana Delta': ['Garsen', 'Ozi', 'Kipini', 'Tana River'],
    },
    'Tharaka-Nithi': {
      'Chuka/Igamba-Ngombe': [
        'Chuka',
        'Igamba Ngombe',
        'Marimanti',
        'Magumoni',
      ],
      'Maara': ['Chogoria', 'Muthambi', 'Manga', 'Mitheru'],
      'Tharaka': ['Marimanti', 'Gatunga', 'Chiakariga', 'Tharaka'],
    },
    'Trans Nzoia': {
      'Cherangany': ['Sabaot', 'Chepchoina', 'Kwanza', 'Suwerwo'],
      'Endebess': ['Endebess', 'Chepchoina', 'Kwanza', 'Saboti'],
      'Kwanza': ['Kwanza', 'Kapomboi', 'Keiyo', 'Nabiswa'],
      'Saboti': ['Kitale', 'Saboti', 'Matisi', 'Tuwan'],
      'Kiminini': ['Kiminini', 'Sirende', 'Waitaluk', 'Hospital'],
    },
    'Turkana': {
      'Loima': ['Lokiriama', 'Lorengippi', 'Nawountos', 'Turkwel'],
      'Turkana Central': [
        'Lodwar',
        'Kerio Delta',
        'Kanamkemer',
        'Lodwar Township',
      ],
      'Turkana East': ['Lokichar', 'Kapedo', 'Katilu', 'Kainuk'],
      'Turkana North': ['Lokichoggio', 'Kakuma', 'Kalobeyei', 'Letea'],
      'Turkana South': ['Lokichar', 'Kainuk', 'Kalapata', 'Lokori'],
      'Turkana West': ['Kakuma', 'Lokichoggio', 'Kalobeyei', 'Letea'],
    },
    'Uasin Gishu': {
      'Ainabkoi': ['Eldoret East', 'Kapseret', 'Chepkoilel', 'Kaptagat'],
      'Kapsaret': ['Kapseret', 'Langas', 'Kimumu', 'Kesses'],
      'Kesses': ['Kesses', 'Cheptiret', 'Racecourse', 'Moiben'],
      'Moiben': ['Moiben', 'Sergoit', 'Karuna', 'Kimumu'],
      'Turbo': ['Turbo Town', 'Huruma', 'Kiplombe', 'Ngenyilel'],
    },
    'Vihiga': {
      'Emuhaya': ['Luanda', 'Emuhaya', 'Ebusakami', 'Kima'],
      'Hamisi': ['Hamisi', 'Shiru', 'Tambua', 'Jepkoyai'],
      'Luanda': ['Luanda Town', 'Wemilabi', 'Ebusakami', 'Mwibona'],
      'Sabatia': ['Wodanga', 'Chavakali', 'Wamuluma', 'Lyaduywa'],
      'Vihiga': ['Mbale', 'Chavakali', 'Luanda', 'Maseno'],
    },
    'Wajir': {
      'Eldas': ['Eldas', 'Lakoley South', 'Elnur', 'Tula Tula'],
      'Tarbaj': ['Tarbaj', 'Barmish', 'Sarman', 'Wajir'],
      'Wajir East': ['Wajir Town', 'Barwako', 'Khorof Harar', 'Wagberi'],
      'Wajir North': ['Batalu', 'Gurar', 'Bute', 'Khorof Harar'],
      'Wajir South': ['Habaswein', 'Diif', 'Buna', 'Wajir Bor'],
      'Wajir West': ['Griftu', 'Hadado', 'Batalu', 'Kulaaley'],
      'Wajir Central': ['Wajir Town', 'Jogbar', 'Dhanaba', 'Wagberi'],
    },
    'West Pokot': {
      'Kipkomo': ['Chepareria', 'Kasei', 'Kaptabuk', 'Lelan'],
      'Pokot South': ['Sigor', 'Chepchoina', 'Kitalakapel', 'Kasei'],
      'Pokot North': ['Alale', 'Kasei', 'Kacheliba', 'Kiwawa'],
      'Pokot Central': ['Kapenguria', 'Mnagei', 'Sook', 'Riwo'],
    },
  };

  String? _selectedCounty;
  String? _selectedSubcounty;
  String? _selectedArea;

  List<String> get _counties => _kenyaLocations.keys.toList();

  List<String> get _subcounties {
    if (_selectedCounty == null) return [];
    return _kenyaLocations[_selectedCounty!]!.keys.toList();
  }

  List<String> get _areas {
    if (_selectedCounty == null || _selectedSubcounty == null) {
      return [];
    }

    return _kenyaLocations[_selectedCounty!]![_selectedSubcounty!] ?? [];
  }

  bool _isSaving = false;

  double? _latitude;
  double? _longitude;
  bool _isGettingLocation = false;

  Future<void> _getCurrentLocation() async {
    setState(() {
      _isGettingLocation = true;
    });

    try {
      final serviceEnabled = await Geolocator.isLocationServiceEnabled();

      if (!serviceEnabled) {
        if (!mounted) return;

        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Please turn on Location/GPS on your phone.'),
            behavior: SnackBarBehavior.floating,
          ),
        );
        return;
      }

      LocationPermission permission = await Geolocator.checkPermission();

      if (permission == LocationPermission.denied) {
        permission = await JumaaPermissionService.instance.requestLocation();
      }

      if (permission == LocationPermission.denied) {
        if (!mounted) return;

        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Location permission was denied.'),
            behavior: SnackBarBehavior.floating,
          ),
        );
        return;
      }

      if (permission == LocationPermission.deniedForever) {
        if (!mounted) return;

        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text(
              'Location permission is permanently denied. Please enable it in app settings.',
            ),
            behavior: SnackBarBehavior.floating,
          ),
        );
        return;
      }

      final position = await Geolocator.getCurrentPosition(
        locationSettings: const LocationSettings(
          accuracy: LocationAccuracy.high,
        ),
      );

      if (!mounted) return;

      setState(() {
        _latitude = position.latitude;
        _longitude = position.longitude;
      });

      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'Location captured: ${position.latitude.toStringAsFixed(6)}, '
            '${position.longitude.toStringAsFixed(6)}',
          ),
          behavior: SnackBarBehavior.floating,
        ),
      );
    } catch (e) {
      if (!mounted) return;

      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Could not get your location: $e'),
          behavior: SnackBarBehavior.floating,
        ),
      );
    } finally {
      if (mounted) {
        setState(() {
          _isGettingLocation = false;
        });
      }
    }
  }

  @override
  void dispose() {
    _propertyNameController.dispose();
    _unitsController.dispose();
    _addressController.dispose();
    super.dispose();
  }

  Future<void> _saveProperty() async {
    if (!_formKey.currentState!.validate()) {
      return;
    }

    if (_selectedCounty == null ||
        _selectedSubcounty == null ||
        _selectedArea == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Please select county, subcounty and area.'),
          behavior: SnackBarBehavior.floating,
        ),
      );
      return;
    }

    final user = OpenNestStore.supabase.auth.currentUser;

    if (user == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Please log in again before adding a property.'),
          behavior: SnackBarBehavior.floating,
        ),
      );
      return;
    }

    final propertyName = _propertyNameController.text.trim();
    final location = _selectedArea!;
    final units = int.parse(_unitsController.text.trim());
    final address = _addressController.text.trim();
    final unitRents = await showUnitRentEntryDialog(
      context,
      unitCount: units,
    );
    if (unitRents == null || !mounted) return;

    setState(() {
      _isSaving = true;
    });

    try {
      final insertedResponse = await OpenNestStore.supabase.rpc(
        'create_owner_property_with_units',
        params: {
          'p_property': {
            'name': propertyName,
            'county': _selectedCounty!,
            'subcounty': _selectedSubcounty!,
            'location': location,
            'address': address,
            'latitude': _latitude,
            'longitude': _longitude,
            'description': '',
            'payment_method': 'till',
            'mpesa_till_number': '',
            'mpesa_paybill_number': '',
            'mpesa_account_number': '',
            'payments_enabled': false,
          },
          'p_unit_rents': unitRents,
        },
      );
      if (insertedResponse is! Map) {
        throw Exception('JUMAA did not return the created property.');
      }
      final inserted = Map<String, dynamic>.from(insertedResponse);
      final propertyId = inserted['id']?.toString() ?? '';
      if (propertyId.isEmpty) {
        throw Exception('The new property ID was not returned.');
      }

      await OpenNestStore.loadOwnerPropertiesFromSupabase();

      if (!mounted) return;

      setState(() {
        _isSaving = false;
      });

      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Property added successfully.'),
          behavior: SnackBarBehavior.floating,
        ),
      );

      Navigator.pop(context);
    } catch (e) {
      if (!mounted) return;

      setState(() {
        _isSaving = false;
      });

      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Could not add property: $e'),
          behavior: SnackBarBehavior.floating,
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text(
          'Add Property',
          style: TextStyle(fontWeight: FontWeight.bold),
        ),
      ),
      body: Form(
        key: _formKey,
        child: ListView(
          padding: const EdgeInsets.all(20),
          children: [
            Container(
              padding: const EdgeInsets.all(20),
              decoration: BoxDecoration(
                gradient: const LinearGradient(
                  colors: [Color(0xFF0B3D2E), Color(0xFF126B4F)],
                ),
                borderRadius: BorderRadius.circular(22),
              ),
              child: const Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Icon(Icons.apartment_rounded, color: Colors.white, size: 36),
                  SizedBox(height: 14),
                  Text(
                    'Add another property',
                    style: TextStyle(
                      color: Colors.white,
                      fontSize: 22,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                  SizedBox(height: 6),
                  Text(
                    'This property will be connected to your current owner account.',
                    style: TextStyle(
                      color: Colors.white70,
                      fontSize: 13,
                      height: 1.4,
                    ),
                  ),
                ],
              ),
            ),

            const SizedBox(height: 28),

            const Text(
              'Property Information',
              style: TextStyle(
                fontSize: 18,
                fontWeight: FontWeight.bold,
                color: Color(0xFF0B3D2E),
              ),
            ),

            const SizedBox(height: 14),

            TextFormField(
              controller: _propertyNameController,
              decoration: const InputDecoration(
                labelText: 'Property / Apartment Name',
                hintText: 'e.g. Green Valley Apartments',
                prefixIcon: Icon(Icons.home_work_outlined),
                border: OutlineInputBorder(),
              ),
              validator: (value) {
                if (value == null || value.trim().isEmpty) {
                  return 'Enter the property name';
                }
                return null;
              },
            ),

            const SizedBox(height: 14),

            DropdownButtonFormField<String>(
              initialValue: _selectedCounty,
              decoration: const InputDecoration(
                labelText: 'County',
                prefixIcon: Icon(Icons.map_outlined),
                border: OutlineInputBorder(),
              ),
              hint: const Text('Select county'),
              items: _counties.map((county) {
                return DropdownMenuItem<String>(
                  value: county,
                  child: Text(county),
                );
              }).toList(),
              onChanged: (value) {
                setState(() {
                  _selectedCounty = value;
                  _selectedSubcounty = null;
                  _selectedArea = null;
                });
              },
              validator: (value) {
                if (value == null || value.isEmpty) {
                  return 'Select a county';
                }
                return null;
              },
            ),

            const SizedBox(height: 14),

            DropdownButtonFormField<String>(
              initialValue: _selectedSubcounty,
              decoration: const InputDecoration(
                labelText: 'Subcounty',
                prefixIcon: Icon(Icons.location_city_outlined),
                border: OutlineInputBorder(),
              ),
              hint: const Text('Select subcounty'),
              items: _subcounties.map((subcounty) {
                return DropdownMenuItem<String>(
                  value: subcounty,
                  child: Text(subcounty),
                );
              }).toList(),
              onChanged: _selectedCounty == null
                  ? null
                  : (value) {
                      setState(() {
                        _selectedSubcounty = value;
                        _selectedArea = null;
                      });
                    },
              validator: (value) {
                if (value == null || value.isEmpty) {
                  return 'Select a subcounty';
                }
                return null;
              },
            ),

            const SizedBox(height: 14),

            DropdownButtonFormField<String>(
              initialValue: _selectedArea,
              decoration: const InputDecoration(
                labelText: 'Area',
                prefixIcon: Icon(Icons.place_outlined),
                border: OutlineInputBorder(),
              ),
              hint: const Text('Select area'),
              items: _areas.map((area) {
                return DropdownMenuItem<String>(value: area, child: Text(area));
              }).toList(),
              onChanged: _selectedSubcounty == null
                  ? null
                  : (value) {
                      setState(() {
                        _selectedArea = value;
                      });
                    },
              validator: (value) {
                if (value == null || value.isEmpty) {
                  return 'Select an area';
                }
                return null;
              },
            ),

            const SizedBox(height: 14),

            TextFormField(
              controller: _unitsController,
              keyboardType: TextInputType.number,
              decoration: const InputDecoration(
                labelText: 'Number of Units',
                hintText: 'e.g. 24',
                prefixIcon: Icon(Icons.grid_view_outlined),
                border: OutlineInputBorder(),
              ),
              validator: (value) {
                if (value == null || value.trim().isEmpty) {
                  return 'Enter number of units';
                }

                final number = int.tryParse(value.trim());

                if (number == null || number < 1) {
                  return 'Enter a valid number of units';
                }

                return null;
              },
            ),

            const SizedBox(height: 14),

            TextFormField(
              controller: _addressController,
              maxLines: 2,
              decoration: const InputDecoration(
                labelText: 'Property Address',
                hintText: 'Enter the full address',
                prefixIcon: Icon(Icons.map_outlined),
                border: OutlineInputBorder(),
              ),
              validator: (value) {
                if (value == null || value.trim().isEmpty) {
                  return 'Enter the property address';
                }
                return null;
              },
            ),

            const SizedBox(height: 14),

            OutlinedButton.icon(
              onPressed: _isGettingLocation ? null : _getCurrentLocation,
              icon: _isGettingLocation
                  ? const SizedBox(
                      width: 20,
                      height: 20,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Icon(Icons.my_location),
              label: Text(
                _isGettingLocation
                    ? 'Getting Current Location...'
                    : _latitude == null
                    ? 'Use My Current Location'
                    : 'Location Captured',
              ),
            ),

            if (_latitude != null && _longitude != null) ...[
              const SizedBox(height: 8),

              Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(12),
                  color: Colors.green.withValues(alpha: 0.08),
                  border: Border.all(
                    color: Colors.green.withValues(alpha: 0.25),
                  ),
                ),
                child: Row(
                  children: [
                    const Icon(Icons.location_on, color: Colors.green),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text(
                        'GPS location captured\n'
                        '${_latitude!.toStringAsFixed(6)}, '
                        '${_longitude!.toStringAsFixed(6)}',
                        style: const TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ],

            const SizedBox(height: 28),

            SizedBox(
              height: 52,
              child: FilledButton.icon(
                onPressed: _isSaving ? null : _saveProperty,
                icon: _isSaving
                    ? const SizedBox(
                        width: 20,
                        height: 20,
                        child: CircularProgressIndicator(
                          strokeWidth: 2,
                          color: Colors.white,
                        ),
                      )
                    : const Icon(Icons.save_outlined),
                label: Text(_isSaving ? 'Saving Property...' : 'Save Property'),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

// ============================================================
// JUMAA - REGISTER APARTMENT / OWNER ACCOUNT
// ============================================================

class RegisterApartmentPage extends StatefulWidget {
  const RegisterApartmentPage({super.key});

  @override
  State<RegisterApartmentPage> createState() => _RegisterApartmentPageState();
}

class _RegisterApartmentPageState extends State<RegisterApartmentPage> {
  final _formKey = GlobalKey<FormState>();

  final _ownerNameController = TextEditingController();
  final _phoneController = TextEditingController();
  final _emailController = TextEditingController();
  final _passwordController = TextEditingController();
  final _confirmPasswordController = TextEditingController();

  final _propertyNameController = TextEditingController();
  final _unitsController = TextEditingController();
  final _addressController = TextEditingController();

  String? _selectedCounty;
  String? _selectedSubcounty;
  String? _selectedArea;
  double? _latitude;
  double? _longitude;
  bool _isGettingLocation = false;

  static const Map<String, Map<String, List<String>>> _kenyaLocations = {
    'Baringo': {
      'Baringo Central': ['Kabarnet', 'Sacho', 'Ewalel', 'Tenges'],
      'Baringo North': ['Kabartonjo', 'Barwessa', 'Sibilo', 'Bartabwa'],
      'East Pokot': ['Chepchoina', 'Chemolingot', 'Kolloa', 'Churo'],
      'Mogotio': ['Mogotio', 'Emining', 'Lembus', 'Solian'],
      'Marigat': ['Marigat', 'Ilchamus', 'Mochongoi', 'Nginyang'],
      'Tiaty': ['Chemolingot', 'Churo', 'Tangulbei', 'Silale'],
    },
    'Bomet': {
      'Bomet Central': ['Bomet Town', 'Longisa', 'Mutarakwa', 'Silibwet'],
      'Bomet East': ['Kaplong', 'Chebunyo', 'Koiwa', 'Merigi'],
      'Chepalungu': ['Sigor', 'Siongiroi', 'Chebunyo', 'Kongasis'],
      'Konoin': ['Chebunyo', 'Mogogosiek', 'Boito', 'Kimulot'],
      'Sotik': ['Sotik Town', 'Chemagel', 'Ndanai', 'Kaplong'],
    },
    'Bungoma': {
      'Bumula': ['Bumula', 'Khasoko', 'Siboti', 'South Bukusu'],
      'Bungoma Central': ['Bungoma Town', 'Kanduyi', 'Township', 'Musikoma'],
      'Bungoma East': ['Chwele', 'Ndivisi', 'Kabuchai', 'Mukuyuni'],
      'Bungoma North': ['Tongaren', 'Naitiri', 'Mbakalo', 'Mukhweya'],
      'Bungoma South': ['Webuye', 'Misikhu', 'Lugari', 'Matete'],
      'Kimilili': ['Kimilili', 'Maeni', 'Kibingei', 'Kamukuywa'],
      'Mt Elgon': ['Kapsokwony', 'Cheptais', 'Kaptama', 'Kaptoboi'],
    },
    'Busia': {
      'Bunyala': ['Bunyala', 'Budalangi', 'Port Victoria', 'Namboboto'],
      'Butula': ['Butula', 'Kingandole', 'Elugulu', 'Marachi'],
      'Samia': ['Funyula', 'Agenga', 'Nangina', 'Namboboto'],
      'Teso North': ['Amagoro', 'Malaba', 'Angurai', 'Malakisi'],
      'Teso South': ['Amukura', 'Angorom', 'Asinge', 'Angorom'],
      'Matayos': ['Matayos', 'Busia Town', 'Burumba', 'Mayenje'],
    },
    'Elgeyo-Marakwet': {
      'Keiyo North': ['Iten', 'Kapsowar', 'Kaptarakwa', 'Chepkorio'],
      'Keiyo South': ['Chepkorio', 'Kaptagat', 'Kamariny', 'Metkei'],
      'Marakwet East': ['Kapyego', 'Kapsowar', 'Arror', 'Tot'],
      'Marakwet West': ['Kapsowar', 'Cheptongei', 'Lelan', 'Kapsait'],
    },
    'Embu': {
      'Manyatta': ['Embu Town', 'Kithimu', 'Nginda', 'Gichiche'],
      'Mbeere North': ['Siakago', 'Nthawa', 'Muminji', 'Evurore'],
      'Mbeere South': ['Kiritiri', 'Gachoka', 'Ishiara', 'Makima'],
      'Runyenjes': ['Runyenjes', 'Kagaari', 'Kyeni', 'Gichiche'],
    },
    'Garissa': {
      'Daadab': ['Daadab', 'Liboi', 'Damajale', 'Abakaile'],
      'Fafi': ['Bura', 'Jarajila', 'Fafi', 'Bura East'],
      'Garissa Township': ['Garissa Town', 'Waberi', 'Galbet', 'Township'],
      'Hulugho': ['Hulugho', 'Sangailu', 'Bura'],
      'Ijara': ['Masalani', 'Ijara', 'Kotile', 'Sangailu'],
      'Lagdera': ['Modogashe', 'Benane', 'Baraki', 'Goreale'],
    },
    'Homa Bay': {
      'Homa Bay Town': ['Homa Bay Town', 'Asego', 'Kanyabala', 'Kojwach'],
      'Kabondo Kasipul': ['Kabondo', 'Kasipul', 'Kokwanyo', 'Kojwach'],
      'Karachuonyo': ['Kendu Bay', 'Wangchieng', 'Kibiri', 'Central'],
      'Kasipul': ['Oyugis', 'Kojwach', 'Kokoth Kat', 'Kabondo'],
      'Mbita': ['Mbita Town', 'Rusinga', 'Mfangano', 'Lambwe'],
      'Ndhiwa': ['Ndhiwa', 'Kandiege', 'Kochia', 'Kabuoch'],
      'Suba': ['Sori', 'Gwassi', 'Kaksingri', 'Magunga'],
    },
    'Isiolo': {
      'Isiolo Central': ['Isiolo Town', 'Burat', 'Ngaremara', 'Bulapesa'],
      'Isiolo North': ['Merti', 'Kinna', 'Oldonyiro', 'Sericho'],
    },
    'Kajiado': {
      'Kajiado Central': ['Kajiado Town', 'Purko', 'Elangata Wuas', 'Namanga'],
      'Kajiado North': ['Ngong', 'Oloolua', 'Olkeri', 'Nkaimurunya'],
      'Kajiado South': ['Loitokitok', 'Kimana', 'Entonet', 'Rombo'],
      'Kajiado East': ['Kitengela', 'Kaputiei', 'Imaroro', 'Kajiado'],
      'Kajiado West': ['Magadi', 'Ewuaso Kedong', 'Ilmarba', 'Keek Onke'],
    },
    'Kakamega': {
      'Butere': ['Butere', 'Marama', 'Shirere', 'Shitoto'],
      'Kakamega Central': ['Kakamega Town', 'Shieywe', 'Bukhungu', 'Lurambi'],
      'Kakamega East': ['Shinyalu', 'Isukha', 'Murhanda', 'Shirere'],
      'Kakamega North': ['Malava', 'Butali', 'Chemuche', 'Shirere'],
      'Kakamega South': ['Khwisero', 'Mumias', 'Shinyalu', 'Lurambi'],
      'Lugari': ['Lugari', 'Mautuma', 'Lumakanda', 'Matete'],
      'Matungu': ['Matungu', 'Koyonzo', 'Kholera', 'Mayoni'],
      'Mumias East': ['Mumias', 'Lubinu', 'Lubao', 'Namamali'],
    },
    'Kericho': {
      'Ainamoi': ['Kericho Town', 'Kapkugerwet', 'Kipchebor', 'Chepseon'],
      'Belgut': ['Sosiot', 'Kabianga', 'Kapkugerwet', 'Chepseon'],
      'Bureti': ['Litein', 'Cheborge', 'Kapkatet', 'Chebunyo'],
      'Kipkelion East': ['Londiani', 'Tendeno', 'Kedowa', 'Kipkelion'],
      'Kipkelion West': ['Kipkelion', 'Kunyak', 'Kamasian', 'Chilchila'],
      'Soin Sigowet': ['Sigowet', 'Soin', 'Soliat', 'Kapkugerwet'],
    },
    'Kiambu': {
      'Gatundu North': ['Gatundu', 'Kiamwangi', 'Kanjuku', 'Githobokoni'],
      'Gatundu South': ['Gatundu South', 'Kiamwangi', 'Ngenda', 'Kiganjo'],
      'Githunguri': ['Githunguri', 'Ikinu', 'Githiga', 'Kiairia'],
      'Juja': ['Juja', 'Kalimoni', 'Murera', 'Theta'],
      'Kabete': ['Kabete', 'Uthiru', 'Wangige', 'Gitaru'],
      'Kiambaa': ['Kiambu', 'Karuri', 'Muchatha', 'Ciiko'],
      'Kiambu Town': ['Kiambu Town', 'Tinganga', 'Ndumberi', 'Ruaka'],
      'Kikuyu': ['Kikuyu', 'Zambezi', 'Karai', 'Nachu'],
      'Limuru': ['Limuru', 'Tigoni', 'Ndeiya', 'Bibirioni'],
      'Ruiru': ['Ruiru', 'Kahawa', 'Githurai', 'Kimbo'],
      'Thika Town': ['Thika Town', 'Makongeni', 'Section 9', 'Gatuanyaga'],
      'Lari': ['Lari', 'Kijabe', 'Kinale', 'Nyanduma'],
    },
    'Kilifi': {
      'Kilifi North': ['Kilifi Town', 'Tezo', 'Mnarani', 'Sokoni'],
      'Kilifi South': ['Shimo la Tewa', 'Mtwapa', 'Chasimba', 'Mtepeni'],
      'Kaloleni': ['Kaloleni', 'Mariakani', 'Mwanamwinga', 'Kayafungo'],
      'Rabai': ['Rabai', 'Ruruma', 'Mwawesa', 'Kambe'],
      'Ganze': ['Ganze', 'Bamba', 'Jaribuni', 'Vitengeni'],
      'Malindi': ['Malindi Town', 'Ganda', 'Shela', 'Watamu'],
      'Magarini': ['Marafa', 'Gongoni', 'Adu', 'Garashi'],
    },
    'Kirinyaga': {
      'Kirinyaga Central': ['Kerugoya', 'Kutus', 'Kibirigwi', 'Mutira'],
      'Kirinyaga East': ['Kagio', 'Kutus', 'Njukiini', 'Kanyekini'],
      'Kirinyaga West': ['Baricho', 'Kiamaina', 'Kibirigwi', 'Ndia'],
      'Mwea East': ['Wanguru', 'Makutano', 'Kangai', 'Murinduko'],
      'Mwea West': ['Kagio', 'Kutus', 'Wamumu', 'Thiba'],
    },
    'Kisii': {
      'Bobasi': ['Ogembo', 'Nyamache', 'Masige', 'Bobasi'],
      'Bomachoge Borabu': ['Etago', 'Nyamache', 'Moticho', 'Boochi'],
      'Bomachoge Chache': ['Kisii Town', 'Mosocho', 'Masige', 'Boochi'],
      'Bonchari': ['Riana', 'Bobaracho', 'Mariba', 'Bonyando'],
      'Kitutu Chache North': ['Kisii Town', 'Keumbu', 'Sensi', 'Birongo'],
      'Kitutu Chache South': ['Masaba', 'Nyatieko', 'Bogeka', 'Mosocho'],
      'Nyaribari Chache': [
        'Kisii Town',
        'Kisii Central',
        'Keumbu',
        'Bobaracho',
      ],
      'Nyaribari Masaba': ['Masimba', 'Gucha', 'Kegogi', 'Gesusu'],
    },
    'Kisumu': {
      'Kisumu Central': ['Kisumu Town', 'Milimani', 'Kibuye', 'Railways'],
      'Kisumu East': ['Manyatta', 'Nyalenda', 'Kajulu', 'Kolwa'],
      'Kisumu West': ['Kisumu Town', 'Kondele', 'Obunga', 'Kibos'],
      'Muhoroni': ['Muhoroni', 'Chemelil', 'Awasi', 'Masogo'],
      'Nyakach': ['Ahero', 'Nyakach', 'Pap Onditi', 'Katito'],
      'Nyando': ['Ahero', 'Awasi', 'Kobura', 'Miwani'],
      'Seme': ['Kombewa', 'North Seme', 'Central Seme', 'East Seme'],
    },
    'Kitui': {
      'Kitui Central': ['Kitui Town', 'Kwa Vonza', 'Kisasi', 'Miambani'],
      'Kitui East': ['Zombe', 'Mutomo', 'Endau', 'Mutha'],
      'Kitui Rural': ['Kisasi', 'Kwa Mutonga', 'Chuluni', 'Kanyangi'],
      'Kitui South': ['Mutomo', 'Ikutha', 'Mutha', 'Kanziko'],
      'Kitui West': ['Kauwi', 'Mutonguni', 'Matinyani', 'Kwa Mutonga'],
      'Kyuso': ['Kyuso', 'Mumoni', 'Ngomeni', 'Tseikuru'],
      'Mwingi Central': ['Mwingi Town', 'Kanzanzu', 'Nguni', 'Kyuso'],
      'Mwingi West': ['Migwani', 'Nguutani', 'Kyuso', 'Kiomo'],
    },
    'Kwale': {
      'Kinango': ['Kinango', 'Mackinnon Road', 'Puma', 'Ndavaya'],
      'Lunga Lunga': ['Lunga Lunga', 'Vanga', 'Pongwe Kikoneni', 'Dzombo'],
      'Matuga': ['Ukunda', 'Kwale Town', 'Tiwi', 'Mkongani'],
      'Msambweni': ['Msambweni', 'Diani', 'Mkongani', 'Golini'],
    },
    'Laikipia': {
      'Laikipia Central': ['Nanyuki', 'Ngobit', 'Tigithi', 'Thingithu'],
      'Laikipia East': ['Nanyuki', 'Timau', 'Umande', 'Mugogodo'],
      'Laikipia North': ['Doldol', 'Mukogodo', 'Il Ngwesi', 'Ewaso'],
      'Laikipia West': ['Nyahururu', 'Rumuruti', 'Ol Moran', 'Sipili'],
    },
    'Lamu': {
      'Lamu East': ['Faza', 'Kiunga', 'Kizingitini', 'Pate'],
      'Lamu West': ['Lamu Town', 'Mpeketoni', 'Hindi', 'Witu'],
    },
    'Machakos': {
      'Kathiani': ['Kathiani', 'Mitaboni', 'Upper Kaewa', 'Lower Kaewa'],
      'Machakos Town': ['Machakos Town', 'Muvuti', 'Kalama', 'Mutituni'],
      'Masinga': ['Masinga', 'Kivaa', 'Ekalakala', 'Muthesya'],
      'Matungulu': ['Tala', 'Joska', 'Matungulu', 'Kyeleni'],
      'Mavoko': ['Athi River', 'Syokimau', 'Mlolongo', 'Kinanie'],
      'Mwala': ['Masii', 'Mbiuni', 'Kibauni', 'Mwala'],
      'Yatta': ['Kithimani', 'Matuu', 'Katangi', 'Ikombe'],
    },
    'Makueni': {
      'Kaiti': ['Wote', 'Kaiti', 'Kilungu', 'Mukaa'],
      'Kibwezi East': ['Makindu', 'Mtito Andei', 'Kibwezi', 'Emali'],
      'Kibwezi West': ['Kibwezi', 'Mbitini', 'Kikumbulyu', 'Nguu'],
      'Kilome': ['Kikima', 'Mukaa', 'Kasikeu', 'Kola'],
      'Makueni': ['Wote', 'Kathonzweni', 'Muvau', 'Nzaui'],
      'Mbooni': ['Tawa', 'Kithungo', 'Mbooni', 'Tulimani'],
    },
    'Mandera': {
      'Banissa': ['Banissa', 'Dandu', 'Guba', 'Malkamari'],
      'Mandera Central': ['Mandera Town', 'Rhamu', 'Ashabito', 'Takaba'],
      'Mandera East': ['El Wak', 'Rhamu', 'Shimbir Fatuma', 'Bambo'],
      'Mandera North': ['Rhamu', 'Ashabito', 'Guticha', 'Warankara'],
      'Mandera South': ['El Wak', 'Shimbir Fatuma', 'Khalalio', 'Wargadud'],
      'Lafey': ['Lafey', 'Sala', 'Fino', 'Warankara'],
    },
    'Marsabit': {
      'Laisamis': ['Laisamis', 'Korr', 'Loglogo', 'North Horr'],
      'Moyale': ['Moyale', 'Sololo', 'Heillu', 'Golbo'],
      'North Horr': ['North Horr', 'Kalacha', 'Maikona', 'Bubisa'],
      'Saku': ['Marsabit Town', 'Karare', 'Sagante', 'Marsabit'],
    },
    'Meru': {
      'Buuri East': ['Timau', 'Kisima', 'Ruiri Rwarera', 'Kiirua'],
      'Buuri West': ['Kibirichia', 'Kiirua', 'Timau', 'Kisima'],
      'Igembe Central': ['Laare', 'Maua', 'Kangeta', 'Amwathi'],
      'Igembe North': ['Antubetwe Kiongo', 'Amwathi', 'Laare', 'Mutuati'],
      'Igembe South': ['Maua', 'Kangeta', 'Athiru', 'Kiegoi'],
      'Imenti Central': ['Mitunguu', 'Abogeta', 'Mwanganthia', 'Kanyakine'],
      'Imenti North': ['Meru Town', 'Municipality', 'Ruiri', 'Timau'],
      'Imenti South': ['Nkubu', 'Mikinduri', 'Abogeta', 'Igoji'],
      'Tigania East': ['Muriri', 'Muthara', 'Mikinduri', 'Tigania'],
      'Tigania West': ['Mau', 'Athwana', 'Nkomo', 'Kianjai'],
    },
    'Migori': {
      'Awendo': ['Awendo', 'Ranen', 'Dede', 'North Sakwa'],
      'Kuria East': ['Kehancha', 'Nyabasi', 'Ntimaru', 'Kegonga'],
      'Kuria West': ['Kehancha', 'Isibania', 'Masaba', 'Tagare'],
      'Migori': ['Migori Town', 'Rongo', 'Suna', 'Nyatike'],
      'Nyatike': ['Migori', 'Macalder', 'Muhuru Bay', 'Nyatike'],
      'Rongo': ['Rongo', 'Awendo', 'Koderobara', 'South Kamagambo'],
      'Uriri': [
        'Uriri',
        'Central Kanyamkago',
        'North Kanyamkago',
        'West Kanyamkago',
      ],
    },
    'Mombasa': {
      'Changamwe': ['Changamwe', 'Port Reitz', 'Chaani', 'Airport'],
      'Jomvu': ['Jomvu Kuu', 'Mikindani', 'Miritini', 'Jomvu'],
      'Kisauni': ['Bamburi', 'Mtopanga', 'Mwakirunge', 'Shanzu'],
      'Likoni': ['Likoni', 'Timbwani', 'Bofu', 'Mtongwe'],
      'Mvita': ['Mombasa Island', 'Old Town', 'Tudor', 'Majengo'],
      'Nyali': ['Nyali', 'Kongowea', 'Frere Town', 'Mkomani'],
    },
    'Murang’a': {
      'Gatanga': ['Kakuzi', 'Gatanga', 'Ithanga', 'Muthithi'],
      'Kandara': ['Kandara', 'Muruka', 'Gaichanjiru', 'Ng’araria'],
      'Kangema': ['Kangema', 'Kanyenyaini', 'Kiharu', 'Rwathia'],
      'Kigumo': ['Kigumo', 'Kahumbu', 'Kangata', 'Muthithi'],
      'Kiharu': ['Murang’a Town', 'Kiharu', 'Mugoiri', 'Gaturi'],
      'Mathioya': ['Kiru', 'Gitugi', 'Kamacharia', 'Mathioya'],
      'Maragua': ['Maragua', 'Ichagaki', 'Makuyu', 'Kambiti'],
    },
    'Nairobi': {
      'Dagoretti North': ['Kilimani', 'Kawangware', 'Gatina', 'Riruta'],
      'Dagoretti South': ['Waithaka', 'Riruta', 'Mutuini', 'Uthiru'],
      'Embakasi Central': ['Fedha', 'Pipeline', 'Kwa Reuben', 'Kayole'],
      'Embakasi East': [
        'Utawala',
        'Mihango',
        'Upper Savannah',
        'Lower Savannah',
      ],
      'Embakasi North': ['Dandora', 'Kariobangi', 'Lucky Summer', 'Korogocho'],
      'Embakasi South': ['Imara Daima', 'Kwa Njenga', 'Kwa Reuben', 'Mukuru'],
      'Kamukunji': ['Eastleigh', 'Pangani', 'Airbase', 'California'],
      'Kasarani': ['Kasarani', 'Mwiki', 'Clay City', 'Roysambu'],
      'Kibra': ['Kibera', 'Laini Saba', 'Makina', 'Woodley'],
      'Lang’ata': ['Karen', 'South C', 'Mugumoini', 'Nairobi West'],
      'Mathare': ['Mathare', 'Huruma', 'Mlango Soko', 'Mabatini'],
      'Roysambu': ['Roysambu', 'Zimmerman', 'Kahawa', 'Githurai'],
      'Ruaraka': ['Baba Dogo', 'Lucky Summer', 'Mathare North', 'Utalii'],
      'Starehe': ['Ngara', 'Pangani', 'Nairobi CBD', 'Ziwani'],
      'Westlands': ['Parklands', 'Kangemi', 'Mountain View', 'Kitisuru'],
    },
    'Nakuru': {
      'Bahati': ['Bahati', 'Dundori', 'Kabatini', 'Wanyororo'],
      'Gilgil': ['Gilgil Town', 'Elementaita', 'Eburu', 'Morendat'],
      'Kuresoi North': ['Mau Summit', 'Amalo', 'Kuresoi', 'Nyota'],
      'Kuresoi South': ['Molo', 'Tinet', 'Kiptororo', 'Amalo'],
      'Molo': ['Molo Town', 'Elburgon', 'Turi', 'Mariashoni'],
      'Naivasha': ['Naivasha Town', 'Hell’s Gate', 'Mai Mahiu', 'Longonot'],
      'Nakuru Town East': ['Biashara', 'Flamingo', 'Kivumbini', 'Menengai'],
      'Nakuru Town West': ['London', 'Kapkures', 'Barut', 'Rhonda'],
      'Njoro': ['Njoro Town', 'Lare', 'Mau Narok', 'Nessuit'],
      'Rongai': ['Rongai', 'Solai', 'Menengai', 'Kampi ya Moto'],
      'Subukia': ['Subukia', 'Waseges', 'Kabazi', 'Sirikwa'],
    },
    'Nandi': {
      'Aldai': ['Kobujoi', 'Kaptumo', 'Kabiyet', 'Aldai'],
      'Chesumei': ['Kapsabet', 'Chemundu', 'Kiptuya', 'Nandi Hills'],
      'Emgwen': ['Kapsabet', 'Chepterwai', 'Kilibwoni', 'Kiptuiya'],
      'Mosop': ['Mosop', 'Kabiyet', 'Kipkaren', 'Kapsisiywa'],
      'Nandi Hills': ['Nandi Hills', 'Chemelil', 'Chepkumia', 'Kapkangani'],
      'Tindiret': ['Songhor', 'Tindiret', 'Kapsimotwo', 'Kamelilo'],
    },
    'Narok': {
      'Emurua Dikirr': ['Emurua Dikirr', 'Ololulunga', 'Mogondo', 'Kilgoris'],
      'Kilgoris': ['Kilgoris', 'Lolgorian', 'Angata Barikoi', 'Mogondo'],
      'Narok East': ['Narok Town', 'Mosiro', 'Suswa', 'Olokurto'],
      'Narok North': ['Narok Town', 'Nkareta', 'Olpusimoru', 'Oletukat'],
      'Narok South': ['Loita', 'Sogoo', 'Maji Moto', 'Naroosura'],
      'Narok West': ['Kilgoris', 'Transmara', 'Ololulunga', 'Ngoswani'],
      'Transmara East': [
        'Emurua Dikirr',
        'Kapsasian',
        'Ololulunga',
        'Kilgoris',
      ],
    },
    'Nyamira': {
      'Borabu': ['Nyansiongo', 'Rigoma', 'Esise', 'Manga'],
      'Manga': ['Manga', 'Kemera', 'Gesima', 'Nyamaiya'],
      'Masaba North': ['Gesima', 'Rigoma', 'Gesabakwa', 'Magombo'],
      'Nyamira North': ['Nyamira Town', 'Bosamaro', 'Bonyando', 'Kiabonyoru'],
      'Nyamira South': ['Nyamira', 'Bogichora', 'Bonyamatuta', 'Nyamaiya'],
    },
    'Nyandarua': {
      'Kinangop': ['Engineer', 'Njabini', 'Githioro', 'North Kinangop'],
      'Kipipiri': ['Wanjohi', 'Kipipiri', 'Geta', 'Githioro'],
      'Ndaragwa': ['Ndaragwa', 'Shamata', 'Leshau', 'Kiriita'],
      'Ol Kalou': ['Ol Kalou', 'Rurii', 'Kaimbaga', 'Kanjuiri Range'],
      'Ol Jorok': ['Ol Jorok', 'Gathaara', 'Gatimu', 'Charagita'],
    },
    'Nyeri': {
      'Kieni East': ['Mweiga', 'Naromoru', 'Endarasha', 'Thegu'],
      'Kieni West': ['Naro Moru', 'Mweiga', 'Mukurweini', 'Solio'],
      'Mathira': ['Karatina', 'Karatina Town', 'Iriaini', 'Kirimukuyu'],
      'Mukurweini': ['Mukurweini', 'Gikondi', 'Muhito', 'Rugi'],
      'Nyeri Town': ['Nyeri Town', 'Rware', 'Kamakwa', 'Majengo'],
      'Othaya': ['Othaya', 'Karima', 'Mahiga', 'Chinga'],
      'Tetu': ['Tetu', 'Wamagana', 'Dedan Kimathi', 'Aguthi'],
    },
    'Samburu': {
      'Samburu Central': ['Maralal', 'Loosuk', 'Suguta Marmar', 'Lodokejek'],
      'Samburu East': ['Wamba', 'Archers Post', 'Waso', 'Nyiro'],
      'Samburu North': ['Baragoi', 'South Horr', 'Lodungokwe', 'Nyiro'],
    },
    'Siaya': {
      'Bondo': ['Bondo Town', 'Usigu', 'Nyamonye', 'Maranda'],
      'Rarieda': ['Rarieda', 'Asembo', 'East Uyoma', 'West Uyoma'],
      'Gem': ['Yala', 'Nyakach', 'Central Gem', 'North Gem'],
      'Ugenya': ['Ukwala', 'Sidindi', 'East Ugenya', 'West Ugenya'],
      'Ugunja': ['Ugunja', 'Sigomre', 'Sidindi', 'West Ugenya'],
      'Alego Usonga': ['Siaya Town', 'Bondo', 'Usonga', 'Uranga'],
    },
    'Taita-Taveta': {
      'Mwatate': ['Mwatate', 'Bura', 'Chawia', 'Wundanyi'],
      'Taveta': ['Taveta', 'Voi', 'Lake Jipe', 'Kimorigo'],
      'Voi': ['Voi Town', 'Maungu', 'Mbololo', 'Kasigau'],
      'Wundanyi': ['Wundanyi', 'Mwanda', 'Werugha', 'Kishushe'],
    },
    'Tana River': {
      'Bura': ['Bura', 'Chewani', 'Hirimani', 'Sala'],
      'Galole': ['Hola', 'Garsen', 'Wayu', 'Tana Delta'],
      'Tana Delta': ['Garsen', 'Ozi', 'Kipini', 'Tana River'],
    },
    'Tharaka-Nithi': {
      'Chuka/Igamba-Ngombe': [
        'Chuka',
        'Igamba Ngombe',
        'Marimanti',
        'Magumoni',
      ],
      'Maara': ['Chogoria', 'Muthambi', 'Manga', 'Mitheru'],
      'Tharaka': ['Marimanti', 'Gatunga', 'Chiakariga', 'Tharaka'],
    },
    'Trans Nzoia': {
      'Cherangany': ['Sabaot', 'Chepchoina', 'Kwanza', 'Suwerwo'],
      'Endebess': ['Endebess', 'Chepchoina', 'Kwanza', 'Saboti'],
      'Kwanza': ['Kwanza', 'Kapomboi', 'Keiyo', 'Nabiswa'],
      'Saboti': ['Kitale', 'Saboti', 'Matisi', 'Tuwan'],
      'Kiminini': ['Kiminini', 'Sirende', 'Waitaluk', 'Hospital'],
    },
    'Turkana': {
      'Loima': ['Lokiriama', 'Lorengippi', 'Nawountos', 'Turkwel'],
      'Turkana Central': [
        'Lodwar',
        'Kerio Delta',
        'Kanamkemer',
        'Lodwar Township',
      ],
      'Turkana East': ['Lokichar', 'Kapedo', 'Katilu', 'Kainuk'],
      'Turkana North': ['Lokichoggio', 'Kakuma', 'Kalobeyei', 'Letea'],
      'Turkana South': ['Lokichar', 'Kainuk', 'Kalapata', 'Lokori'],
      'Turkana West': ['Kakuma', 'Lokichoggio', 'Kalobeyei', 'Letea'],
    },
    'Uasin Gishu': {
      'Ainabkoi': ['Eldoret East', 'Kapseret', 'Chepkoilel', 'Kaptagat'],
      'Kapsaret': ['Kapseret', 'Langas', 'Kimumu', 'Kesses'],
      'Kesses': ['Kesses', 'Cheptiret', 'Racecourse', 'Moiben'],
      'Moiben': ['Moiben', 'Sergoit', 'Karuna', 'Kimumu'],
      'Turbo': ['Turbo Town', 'Huruma', 'Kiplombe', 'Ngenyilel'],
    },
    'Vihiga': {
      'Emuhaya': ['Luanda', 'Emuhaya', 'Ebusakami', 'Kima'],
      'Hamisi': ['Hamisi', 'Shiru', 'Tambua', 'Jepkoyai'],
      'Luanda': ['Luanda Town', 'Wemilabi', 'Ebusakami', 'Mwibona'],
      'Sabatia': ['Wodanga', 'Chavakali', 'Wamuluma', 'Lyaduywa'],
      'Vihiga': ['Mbale', 'Chavakali', 'Luanda', 'Maseno'],
    },
    'Wajir': {
      'Eldas': ['Eldas', 'Lakoley South', 'Elnur', 'Tula Tula'],
      'Tarbaj': ['Tarbaj', 'Barmish', 'Sarman', 'Wajir'],
      'Wajir East': ['Wajir Town', 'Barwako', 'Khorof Harar', 'Wagberi'],
      'Wajir North': ['Batalu', 'Gurar', 'Bute', 'Khorof Harar'],
      'Wajir South': ['Habaswein', 'Diif', 'Buna', 'Wajir Bor'],
      'Wajir West': ['Griftu', 'Hadado', 'Batalu', 'Kulaaley'],
      'Wajir Central': ['Wajir Town', 'Jogbar', 'Dhanaba', 'Wagberi'],
    },
    'West Pokot': {
      'Kipkomo': ['Chepareria', 'Kasei', 'Kaptabuk', 'Lelan'],
      'Pokot South': ['Sigor', 'Chepchoina', 'Kitalakapel', 'Kasei'],
      'Pokot North': ['Alale', 'Kasei', 'Kacheliba', 'Kiwawa'],
      'Pokot Central': ['Kapenguria', 'Mnagei', 'Sook', 'Riwo'],
    },
  };

  List<String> get _counties => _kenyaLocations.keys.toList();

  List<String> get _subcounties {
    if (_selectedCounty == null) return [];
    return _kenyaLocations[_selectedCounty!]!.keys.toList();
  }

  List<String> get _areas {
    if (_selectedCounty == null || _selectedSubcounty == null) {
      return [];
    }

    return _kenyaLocations[_selectedCounty!]![_selectedSubcounty!] ?? [];
  }

  Future<void> _capturePropertyLocation() async {
    if (_isGettingLocation) return;
    setState(() => _isGettingLocation = true);

    try {
      if (!await Geolocator.isLocationServiceEnabled()) {
        if (!mounted) return;
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Turn on GPS/location services and try again.')),
        );
        return;
      }

      var permission = await Geolocator.checkPermission();
      if (permission == LocationPermission.denied) {
        permission = await JumaaPermissionService.instance.requestLocation();
      }

      if (permission == LocationPermission.denied ||
          permission == LocationPermission.deniedForever) {
        if (!mounted) return;
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              permission == LocationPermission.deniedForever
                  ? 'Location permission is blocked. Enable it in app settings.'
                  : 'Location permission is needed to save the apartment pin.',
            ),
            action: permission == LocationPermission.deniedForever
                ? SnackBarAction(
                    label: 'Settings',
                    onPressed: () => JumaaPermissionService.instance.openSettings(),
                  )
                : null,
          ),
        );
        return;
      }

      final position = await Geolocator.getCurrentPosition(
        locationSettings: const LocationSettings(accuracy: LocationAccuracy.high),
      );

      if (!mounted) return;
      setState(() {
        _latitude = position.latitude;
        _longitude = position.longitude;
      });
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Apartment GPS location captured.')),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Could not capture apartment location: $e')),
      );
    } finally {
      if (mounted) setState(() => _isGettingLocation = false);
    }
  }

  bool _obscurePassword = true;
  bool _isCreating = false;
  bool _acceptedTerms = false;

  @override
  void dispose() {
    _ownerNameController.dispose();
    _phoneController.dispose();
    _emailController.dispose();
    _passwordController.dispose();
    _confirmPasswordController.dispose();
    _propertyNameController.dispose();
    _unitsController.dispose();
    _addressController.dispose();
    super.dispose();
  }

  Future<void> _createOwnerAccount() async {
    if (!_formKey.currentState!.validate()) {
      return;
    }

    if (!_acceptedTerms) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Please accept the Terms & Conditions to continue.'),
          behavior: SnackBarBehavior.floating,
        ),
      );
      return;
    }

    final ownerName = _ownerNameController.text.trim();
    final email = _emailController.text.trim().toLowerCase();
    final phone = _phoneController.text.trim();
    final password = _passwordController.text.trim();

    final propertyName = _propertyNameController.text.trim();
    final location = _selectedArea!;
    final address = _addressController.text.trim();
    final numberOfUnits = int.tryParse(_unitsController.text.trim()) ?? 0;
    if (numberOfUnits < 1 || numberOfUnits > 500) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Enter between 1 and 500 units.')),
      );
      return;
    }
    final unitRents = await showUnitRentEntryDialog(
      context,
      unitCount: numberOfUnits,
    );
    if (unitRents == null || !mounted) return;

    setState(() {
      _isCreating = true;
    });

    try {
      // ----------------------------------------------------------
      // 1. Create the Supabase Auth account.
      // ----------------------------------------------------------
      final authResponse = await OpenNestStore.supabase.auth.signUp(
        email: email,
        password: password,
        data: {'full_name': ownerName, 'phone': phone, 'role': 'owner'},
      );

      final user = authResponse.user;

      if (user == null) {
        throw Exception(
          'Supabase did not return a user. Check your Supabase Auth settings.',
        );
      }

      // When email confirmation is enabled in Supabase, a successful
      // signup normally has no session until the user verifies their email.
      if (authResponse.session == null) {
        if (!mounted) return;

        setState(() {
          _isCreating = false;
        });

        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text(
              'Account created successfully. Please check your email to verify your account.',
            ),
            behavior: SnackBarBehavior.floating,
            duration: Duration(seconds: 6),
          ),
        );

        debugPrint(
          'REGISTRATION: Account created. Waiting for email verification.',
        );

        return;
      }

      debugPrint('REGISTRATION STEP 1: Auth successful');

      debugPrint('REGISTRATION STEP 2: Promoting profile to owner');

      await OpenNestStore.supabase.rpc(
        'promote_current_user_to_owner',
        params: {
          'p_full_name': ownerName,
          'p_phone': phone,
        },
      );

      debugPrint('REGISTRATION STEP 2: Profile promoted to owner');

      // ----------------------------------------------------------
      // 2. Create the property belonging to this owner.
      // ----------------------------------------------------------
      debugPrint('PROPERTY INSERT: START');

      final insertedPropertyResponse = await OpenNestStore.supabase.rpc(
        'create_owner_property_with_units',
        params: {
          'p_property': {
            'name': propertyName,
            'county': _selectedCounty!,
            'subcounty': _selectedSubcounty!,
            'location': location,
            'address': address,
            'latitude': _latitude,
            'longitude': _longitude,
            'description': '',
            'payment_method': 'till',
            'mpesa_till_number': '',
            'mpesa_paybill_number': '',
            'mpesa_account_number': '',
            'payments_enabled': false,
          },
          'p_unit_rents': unitRents,
        },
      );
      if (insertedPropertyResponse is! Map) {
        throw Exception('JUMAA did not return the created property.');
      }
      final insertedProperty =
          Map<String, dynamic>.from(insertedPropertyResponse);
      final propertyId = insertedProperty['id']?.toString() ?? '';
      if (propertyId.isEmpty) {
        throw Exception('The new property ID was not returned.');
      }

      debugPrint('PROPERTY INSERT: SUCCESS');
      debugPrint('PROPERTY INSERT RESULT: $insertedProperty');
      debugPrint('REGISTRATION STEP 3: Property and units created');

      // ----------------------------------------------------------
      // 5. Keep the existing local owner system working.
      // ----------------------------------------------------------
      final owner = Owner(
        id: user.id,
        fullName: ownerName,
        email: email,
        phone: phone,
        propertyName: propertyName,
        location: location,
        units: _unitsController.text.trim(),
        address: address,
      );

      debugPrint('REGISTRATION STEP 3A: Adding owner to local state');
      OpenNestStore.owners.add(owner);
      debugPrint('REGISTRATION STEP 3A: Owner added');

      debugPrint('REGISTRATION STEP 3B: Saving owner locally');
      await OpenNestStore.saveOwners();
      debugPrint('REGISTRATION STEP 3B: Owner saved locally');

      // ----------------------------------------------------------
      // 6. Reload properties and units from Supabase.
      // ----------------------------------------------------------
      debugPrint('REGISTRATION STEP 3C: Loading owner properties');
      await OpenNestStore.loadOwnerPropertiesFromSupabase();
      debugPrint('REGISTRATION STEP 3C: Owner properties loaded');

      debugPrint('REGISTRATION STEP 3D: Loading units');
      await OpenNestStore.loadUnitsFromSupabase();
      debugPrint('REGISTRATION STEP 3D: Units loaded');

      if (!mounted) return;

      setState(() {
        _isCreating = false;
      });

      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Account and property created successfully.'),
          behavior: SnackBarBehavior.floating,
        ),
      );

      debugPrint('REGISTRATION STEP 4: Units created');
      debugPrint('REGISTRATION STEP 5: Opening Dashboard');

      // Open the existing Owner/Admin Dashboard.
      Navigator.pushAndRemoveUntil(
        context,
        MaterialPageRoute(
          builder: (_) => DashboardPage(
            isDarkMode: Theme.of(context).brightness == Brightness.dark,
            onDarkModeChanged: (enabled) {
              final state = context
                  .findAncestorStateOfType<_ApartmentAppState>();
              state?._setDarkMode(enabled);
            },
          ),
        ),
        (route) => false,
      );
    } on AuthException catch (e) {
      if (!mounted) return;

      setState(() {
        _isCreating = false;
      });

      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Account creation failed: ${e.message}'),
          behavior: SnackBarBehavior.floating,
        ),
      );
    } catch (e, stackTrace) {
      debugPrint('REGISTRATION ERROR TYPE: ${e.runtimeType}');
      debugPrint('REGISTRATION ERROR: $e');
      debugPrint('REGISTRATION STACK TRACE: $stackTrace');

      if (!mounted) return;

      setState(() {
        _isCreating = false;
      });

      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Registration failed: $e'),
          behavior: SnackBarBehavior.floating,
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final lightTheme = ThemeData(
      useMaterial3: true,
      brightness: Brightness.light,
      applyElevationOverlayColor: false,
      colorScheme: ColorScheme.fromSeed(
        seedColor: const Color(0xFF0B3D2E),
        brightness: Brightness.light,
        surface: Colors.white,
      ),
      scaffoldBackgroundColor: Colors.white,
      canvasColor: Colors.white,
      cardColor: Colors.white,
      appBarTheme: const AppBarTheme(
        backgroundColor: Colors.white,
        foregroundColor: Color(0xFF0B3D2E),
        elevation: 0,
        surfaceTintColor: Colors.transparent,
      ),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: const Color(0xFFF5F8F6),
        labelStyle: const TextStyle(color: Color(0xFF52615A)),
        hintStyle: const TextStyle(color: Color(0xFF7A8580)),
        prefixIconColor: const Color(0xFF0B3D2E),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(16),
          borderSide: const BorderSide(color: Color(0xFFDCE5DF)),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(16),
          borderSide: const BorderSide(color: Color(0xFFDCE5DF)),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(16),
          borderSide: const BorderSide(color: Color(0xFF0B3D2E), width: 1.5),
        ),
      ),
      dropdownMenuTheme: const DropdownMenuThemeData(
        textStyle: TextStyle(color: Color(0xFF17211D)),
        menuStyle: MenuStyle(
          backgroundColor: WidgetStatePropertyAll(Colors.white),
        ),
      ),
    );

    return MediaQuery(
      data: MediaQuery.of(context).copyWith(platformBrightness: Brightness.light),
      child: Theme(
        data: lightTheme,
        child: Scaffold(
          backgroundColor: Colors.white,
      appBar: AppBar(
        backgroundColor: Colors.white,
        elevation: 0,
        foregroundColor: const Color(0xFF0B3D2E),
        title: const Text(
          'Register Apartment',
          style: TextStyle(fontWeight: FontWeight.bold),
        ),
      ),
      body: Form(
        key: _formKey,
        child: ListView(
          padding: const EdgeInsets.fromLTRB(20, 10, 20, 30),
          children: [
            // Header
            Container(
              padding: const EdgeInsets.all(22),
              decoration: BoxDecoration(
                gradient: const LinearGradient(
                  colors: [Color(0xFF0B3D2E), Color(0xFF126B4F)],
                ),
                borderRadius: BorderRadius.circular(24),
              ),
              child: const Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Icon(Icons.apartment_rounded, color: Colors.white, size: 34),
                  SizedBox(height: 16),
                  Text(
                    'Create your JUMAA property',
                    style: TextStyle(
                      color: Colors.white,
                      fontSize: 19,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                  SizedBox(height: 7),
                  Text(
                    'Register your property and create your Owner account.',
                    style: TextStyle(
                      color: Colors.white70,
                      fontSize: 13,
                      height: 1.4,
                    ),
                  ),
                ],
              ),
            ),

            const SizedBox(height: 26),

            const Text(
              'Owner Information',
              style: TextStyle(
                fontSize: 16,
                fontWeight: FontWeight.bold,
                color: Color(0xFF0B3D2E),
              ),
            ),

            const SizedBox(height: 12),

            _field(
              controller: _ownerNameController,
              label: 'Full Name',
              hint: 'e.g. John Kamau',
              icon: Icons.person_outline,
              validator: (value) {
                if (value == null || value.trim().isEmpty) {
                  return 'Enter your full name';
                }
                return null;
              },
            ),

            _field(
              controller: _phoneController,
              label: 'Phone Number',
              hint: 'e.g. 0712345678',
              icon: Icons.phone_outlined,
              keyboardType: TextInputType.phone,
              validator: (value) {
                if (value == null || value.trim().isEmpty) {
                  return 'Enter your phone number';
                }
                if (!_isValidKenyanMobileNumber(value)) {
                  return 'Enter a valid Kenyan mobile number, e.g. 0712345678 or +254712345678.';
                }
                return null;
              },
            ),

            _field(
              controller: _emailController,
              label: 'Email Address',
              hint: 'you@example.com',
              icon: Icons.email_outlined,
              keyboardType: TextInputType.emailAddress,
              validator: (value) {
                if (value == null || value.trim().isEmpty) {
                  return 'Enter your email';
                }

                if (!value.contains('@')) {
                  return 'Enter a valid email';
                }

                return null;
              },
            ),

            _field(
              controller: _passwordController,
              label: 'Password',
              hint: 'Create a secure password',
              icon: Icons.lock_outline,
              obscureText: _obscurePassword,
              suffixIcon: IconButton(
                onPressed: () {
                  setState(() {
                    _obscurePassword = !_obscurePassword;
                  });
                },
                icon: Icon(
                  _obscurePassword
                      ? Icons.visibility_outlined
                      : Icons.visibility_off_outlined,
                ),
              ),
              validator: (value) {
                if (value == null || value.length < 6) {
                  return 'Password must be at least 6 characters';
                }
                return null;
              },
            ),

            _field(
              controller: _confirmPasswordController,
              label: 'Confirm Password',
              hint: 'Re-enter your password',
              icon: Icons.lock_reset_outlined,
              obscureText: _obscurePassword,
              suffixIcon: IconButton(
                onPressed: () {
                  setState(() {
                    _obscurePassword = !_obscurePassword;
                  });
                },
                icon: Icon(
                  _obscurePassword
                      ? Icons.visibility_outlined
                      : Icons.visibility_off_outlined,
                ),
              ),
              validator: (value) {
                if (value == null || value.isEmpty) {
                  return 'Please confirm your password';
                }

                if (value != _passwordController.text) {
                  return 'Passwords do not match';
                }

                return null;
              },
            ),

            const SizedBox(height: 5),

            StatefulBuilder(
              builder: (context, setLocalState) {
                return CheckboxListTile(
                  contentPadding: EdgeInsets.zero,
                  controlAffinity: ListTileControlAffinity.leading,
                  value: _acceptedTerms,
                  onChanged: (value) {
                    setState(() {
                      _acceptedTerms = value ?? false;
                    });
                  },
                  title: Wrap(
                    children: [
                      const Text(
                        'I agree to the ',
                        style: TextStyle(
                          fontSize: 14,
                          color: Color(0xFF263238),
                        ),
                      ),
                      GestureDetector(
                        onTap: () {
                          showDialog(
                            context: context,
                            builder: (context) {
                              return AlertDialog(
                                title: const Text(
                                  'Terms & Conditions',
                                  style: TextStyle(
                                    fontWeight: FontWeight.bold,
                                    color: Color(0xFF0B3D2E),
                                  ),
                                ),
                                content: const SingleChildScrollView(
                                  child: Text(
                                    'By creating an JUMAA account, you agree to use the platform responsibly and provide accurate information. '
                                    'You are responsible for keeping your account credentials secure. '
                                    'Property information submitted to JUMAA should be accurate and up to date. '
                                    'JUMAA reserves the right to review or remove information that violates the platform rules.',
                                    style: TextStyle(fontSize: 14, height: 1.5),
                                  ),
                                ),
                                actions: [
                                  TextButton(
                                    onPressed: () {
                                      Navigator.pop(context);
                                    },
                                    child: const Text('Close'),
                                  ),
                                ],
                              );
                            },
                          );
                        },
                        child: const Text(
                          'Terms & Conditions',
                          style: TextStyle(
                            fontSize: 14,
                            color: Color(0xFF0B3D2E),
                            fontWeight: FontWeight.bold,
                            decoration: TextDecoration.underline,
                          ),
                        ),
                      ),
                    ],
                  ),
                );
              },
            ),

            const SizedBox(height: 16),

            const Text(
              'Property Information',
              style: TextStyle(
                fontSize: 16,
                fontWeight: FontWeight.bold,
                color: Color(0xFF0B3D2E),
              ),
            ),

            const SizedBox(height: 12),

            _field(
              controller: _propertyNameController,
              label: 'Property / Apartment Name',
              hint: 'e.g. Green Valley Apartments',
              icon: Icons.home_work_outlined,
              validator: (value) {
                if (value == null || value.trim().isEmpty) {
                  return 'Enter the property name';
                }
                return null;
              },
            ),

            DropdownButtonFormField<String>(
              initialValue: _selectedCounty,
              decoration: const InputDecoration(
                contentPadding: EdgeInsets.symmetric(
                  horizontal: 14,
                  vertical: 11,
                ),
                labelText: 'County',
                prefixIcon: Icon(Icons.location_city_outlined),
                border: OutlineInputBorder(),
              ),
              hint: const Text('Select county'),
              items: _counties.map((county) {
                return DropdownMenuItem<String>(
                  value: county,
                  child: Text(county),
                );
              }).toList(),
              onChanged: (value) {
                setState(() {
                  _selectedCounty = value;
                  _selectedSubcounty = null;
                  _selectedArea = null;
                });
              },
              validator: (value) {
                if (value == null || value.isEmpty) {
                  return 'Select a county';
                }
                return null;
              },
            ),

            const SizedBox(height: 9),

            DropdownButtonFormField<String>(
              initialValue: _selectedSubcounty,
              decoration: const InputDecoration(
                contentPadding: EdgeInsets.symmetric(
                  horizontal: 14,
                  vertical: 11,
                ),
                labelText: 'Subcounty',
                prefixIcon: Icon(Icons.map_outlined),
                border: OutlineInputBorder(),
              ),
              hint: const Text('Select subcounty'),
              items: _subcounties.map((subcounty) {
                return DropdownMenuItem<String>(
                  value: subcounty,
                  child: Text(subcounty),
                );
              }).toList(),
              onChanged: _selectedCounty == null
                  ? null
                  : (value) {
                      setState(() {
                        _selectedSubcounty = value;
                        _selectedArea = null;
                      });
                    },
              validator: (value) {
                if (value == null || value.isEmpty) {
                  return 'Select a subcounty';
                }
                return null;
              },
            ),

            const SizedBox(height: 9),

            DropdownButtonFormField<String>(
              initialValue: _selectedArea,
              decoration: const InputDecoration(
                contentPadding: EdgeInsets.symmetric(
                  horizontal: 14,
                  vertical: 11,
                ),
                labelText: 'Area',
                prefixIcon: Icon(Icons.place_outlined),
                border: OutlineInputBorder(),
              ),
              hint: const Text('Select area'),
              items: _areas.map((area) {
                return DropdownMenuItem<String>(value: area, child: Text(area));
              }).toList(),
              onChanged: _selectedSubcounty == null
                  ? null
                  : (value) {
                      setState(() {
                        _selectedArea = value;
                      });
                    },
              validator: (value) {
                if (value == null || value.isEmpty) {
                  return 'Select an area';
                }
                return null;
              },
            ),

            _field(
              controller: _unitsController,
              label: 'Number of Units',
              hint: 'e.g. 24',
              icon: Icons.grid_view_outlined,
              keyboardType: TextInputType.number,
              validator: (value) {
                if (value == null || value.trim().isEmpty) {
                  return 'Enter number of units';
                }

                if (int.tryParse(value) == null) {
                  return 'Enter a valid number';
                }

                return null;
              },
            ),

            _field(
              controller: _addressController,
              label: 'Property Address',
              hint: 'Enter the full address',
              icon: Icons.map_outlined,
              maxLines: 2,
              validator: (value) {
                if (value == null || value.trim().isEmpty) {
                  return 'Enter the property address';
                }
                return null;
              },
            ),

            const SizedBox(height: 12),
            OutlinedButton.icon(
              onPressed: _isGettingLocation ? null : _capturePropertyLocation,
              icon: _isGettingLocation
                  ? const SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Icon(Icons.my_location_rounded),
              label: Text(
                _isGettingLocation
                    ? 'Capturing apartment GPS...'
                    : _latitude == null
                        ? 'Pin apartment location with GPS'
                        : 'Apartment GPS captured • Update pin',
              ),
            ),
            if (_latitude != null && _longitude != null)
              Padding(
                padding: const EdgeInsets.only(top: 6),
                child: Text(
                  'Map pin: ${_latitude!.toStringAsFixed(6)}, ${_longitude!.toStringAsFixed(6)}',
                  style: const TextStyle(fontSize: 12, color: Color(0xFF0B3D2E)),
                ),
              ),

            const SizedBox(height: 18),

            // Information card
            Container(
              padding: const EdgeInsets.all(15),
              decoration: BoxDecoration(
                color: const Color(0xFFE8F3EF),
                borderRadius: BorderRadius.circular(16),
              ),
              child: const Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Icon(Icons.info_outline, color: Color(0xFF0B3D2E)),
                  SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      'Your Owner account will give you access to the JUMAA property management dashboard.',
                      style: TextStyle(
                        color: Color(0xFF285548),
                        fontSize: 12,
                        height: 1.4,
                      ),
                    ),
                  ),
                ],
              ),
            ),

            const SizedBox(height: 24),

            SizedBox(
              height: 56,
              child: ElevatedButton(
                onPressed: _isCreating ? null : _createOwnerAccount,
                style: ElevatedButton.styleFrom(
                  backgroundColor: const Color(0xFF0B3D2E),
                  foregroundColor: Colors.white,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(18),
                  ),
                ),
                child: _isCreating
                    ? const SizedBox(
                        width: 23,
                        height: 23,
                        child: CircularProgressIndicator(
                          strokeWidth: 2.5,
                          color: Colors.white,
                        ),
                      )
                    : const Text(
                        'CREATE OWNER ACCOUNT',
                        style: TextStyle(
                          fontWeight: FontWeight.bold,
                          letterSpacing: .4,
                        ),
                      ),
              ),
            ),

            const SizedBox(height: 12),

            const Text(
              'By continuing, you agree to use JUMAA responsibly.',
              textAlign: TextAlign.center,
              style: TextStyle(color: Colors.black45, fontSize: 11),
            ),
          ],
        ),
      ),
        ),
      ),
    );
  }

  Widget _field({
    required TextEditingController controller,
    required String label,
    required String hint,
    required IconData icon,
    String? Function(String?)? validator,
    TextInputType? keyboardType,
    bool obscureText = false,
    Widget? suffixIcon,
    int maxLines = 1,
  }) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 14),
      child: TextFormField(
        controller: controller,
        validator: validator,
        keyboardType: keyboardType,
        obscureText: obscureText,
        maxLines: obscureText ? 1 : maxLines,
        style: const TextStyle(color: Color(0xFF17211D), fontSize: 15),
        cursorColor: const Color(0xFF0B3D2E),
        decoration: InputDecoration(
          labelText: label,
          hintText: hint,
          labelStyle: const TextStyle(color: Colors.black54),
          floatingLabelStyle: const TextStyle(
            color: Color(0xFF0B3D2E),
            fontWeight: FontWeight.w600,
          ),
          hintStyle: const TextStyle(color: Colors.black38),
          prefixIcon: Icon(icon, color: Color(0xFF0B3D2E)),
          suffixIcon: suffixIcon,
          filled: true,
          fillColor: const Color(0xFFF5F8F6),
          contentPadding: const EdgeInsets.symmetric(
            horizontal: 18,
            vertical: 17,
          ),
          border: OutlineInputBorder(
            borderRadius: BorderRadius.circular(16),
            borderSide: const BorderSide(color: Color(0xFFDCE5DF)),
          ),
          enabledBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(16),
            borderSide: const BorderSide(color: Color(0xFFDCE5DF)),
          ),
          focusedBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(16),
            borderSide: const BorderSide(color: Color(0xFF0B3D2E), width: 1.5),
          ),
        ),
      ),
    );
  }
}
// ============================================================
// JUMAA - PUBLIC USER / APARTMENT SEARCH
// ============================================================

class _PropertyImageCarousel extends StatefulWidget {
  final List<String> images;
  final Widget placeholder;
  final double height;

  const _PropertyImageCarousel({
    required this.images,
    required this.placeholder,
    this.height = 220,
  });

  @override
  State<_PropertyImageCarousel> createState() => _PropertyImageCarouselState();
}

class _PropertyImageCarouselState extends State<_PropertyImageCarousel> {
  late final PageController _pageController;
  Timer? _imageTimer;
  int _currentPage = 0;

  @override
  void initState() {
    super.initState();

    _pageController = PageController();

    if (widget.images.length > 1) {
      _imageTimer = Timer.periodic(const Duration(seconds: 3), (_) {
        if (!mounted || !_pageController.hasClients) return;

        final nextPage = _currentPage + 1;

        _pageController.animateToPage(
          nextPage >= widget.images.length ? 0 : nextPage,
          duration: const Duration(milliseconds: 600),
          curve: Curves.easeInOut,
        );
      });
    }
  }

  @override
  void dispose() {
    _imageTimer?.cancel();
    _pageController.dispose();
    super.dispose();
  }

  Widget _buildImage(String imagePath) {
    final isNetworkImage =
        imagePath.startsWith('http://') || imagePath.startsWith('https://');

    if (isNetworkImage) {
      return Image.network(
        imagePath,
        fit: BoxFit.cover,
        width: double.infinity,
        height: double.infinity,
        errorBuilder: (_, _, _) => widget.placeholder,
      );
    }

    return Image.file(
      File(imagePath),
      fit: BoxFit.cover,
      width: double.infinity,
      height: double.infinity,
      errorBuilder: (_, _, _) => widget.placeholder,
    );
  }

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: widget.height,
      width: double.infinity,
      child: ClipRRect(
        borderRadius: BorderRadius.circular(18),
        child: Stack(
          children: [
            PageView.builder(
              controller: _pageController,
              itemCount: widget.images.length,
              onPageChanged: (index) {
                if (mounted) {
                  setState(() {
                    _currentPage = index;
                  });
                }
              },
              itemBuilder: (context, index) {
                return _buildImage(widget.images[index]);
              },
            ),
            if (widget.images.length > 1)
              Positioned(
                bottom: 5,
                left: 0,
                right: 0,
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: List.generate(widget.images.length, (index) {
                    final isActive = index == _currentPage;

                    return AnimatedContainer(
                      duration: const Duration(milliseconds: 250),
                      margin: const EdgeInsets.symmetric(horizontal: 2),
                      width: isActive ? 7 : 5,
                      height: isActive ? 7 : 5,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        color: isActive
                            ? Colors.white
                            : Colors.white.withValues(alpha: 0.55),
                      ),
                    );
                  }),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _PublicPropertyListing {
  final Property property;
  final List<Apartment> vacantUnits;

  _PublicPropertyListing({required this.property, required this.vacantUnits});

  int get vacantCount => vacantUnits.length;

  int get likeCount {
    if (vacantUnits.isEmpty) return 0;

    return vacantUnits
        .map((unit) => unit.likeCount)
        .fold<int>(0, (highest, value) => value > highest ? value : highest);
  }

  bool get isLiked {
    return vacantUnits.any((unit) => unit.isLiked);
  }

  bool get isBoosted {
    return vacantUnits.any((unit) => unit.boostIsActive);
  }

  DateTime? get boostExpiresAt {
    DateTime? latest;

    for (final unit in vacantUnits) {
      if (!unit.boostIsActive || unit.boostExpiresAt == null) {
        continue;
      }

      if (latest == null || unit.boostExpiresAt!.isAfter(latest)) {
        latest = unit.boostExpiresAt;
      }
    }

    return latest;
  }

  String get lowestRent {
    if (vacantUnits.isEmpty) return '0';

    double? lowest;

    for (final unit in vacantUnits) {
      final cleaned = unit.rent
          .replaceAll(',', '')
          .replaceAll('KSh', '')
          .replaceAll('KES', '')
          .trim();

      final value = double.tryParse(cleaned);

      if (value == null) continue;

      if (lowest == null || value < lowest) {
        lowest = value;
      }
    }

    if (lowest == null) {
      return vacantUnits.first.rent;
    }

    return lowest.roundToDouble() == lowest
        ? lowest.toInt().toString()
        : lowest.toStringAsFixed(0);
  }

  List<String> get unitTypes {
    final types = <String>{};

    for (final unit in vacantUnits) {
      final type = unit.type.trim();

      if (type.isNotEmpty) {
        types.add(type);
      }
    }

    return types.toList();
  }
}

class PublicUserPage extends StatefulWidget {
  const PublicUserPage({super.key});

  @override
  State<PublicUserPage> createState() => _PublicUserPageState();
}

class PublicPropertyRoutePage extends StatefulWidget {
  final Property property;

  const PublicPropertyRoutePage({super.key, required this.property});

  @override
  State<PublicPropertyRoutePage> createState() =>
      _PublicPropertyRoutePageState();
}

class _PublicPropertyRoutePageState extends State<PublicPropertyRoutePage> {
  Position? _currentPosition;
  double? _distanceMeters;
  bool _loading = true;
  String? _error;

  @override
  void initState() {
    super.initState();
    _loadRoute();
  }

  Future<void> _loadRoute() async {
    final property = widget.property;
    final latitude = property.latitude;
    final longitude = property.longitude;

    try {
      // Always obtain the user's location first.
      // This is needed even when the property only has an area/address
      // and does not have exact GPS coordinates.
      final serviceEnabled = await Geolocator.isLocationServiceEnabled();

      if (!serviceEnabled) {
        if (!mounted) return;

        setState(() {
          _loading = false;
          _error =
              'Location/GPS is turned off. Please enable it and try again.';
        });

        return;
      }

      LocationPermission permission = await Geolocator.checkPermission();

      if (permission == LocationPermission.denied) {
        permission = await JumaaPermissionService.instance.requestLocation();
      }

      if (permission == LocationPermission.denied) {
        if (!mounted) return;

        setState(() {
          _loading = false;
          _error = 'Location permission was denied.';
        });

        return;
      }

      if (permission == LocationPermission.deniedForever) {
        if (!mounted) return;

        setState(() {
          _loading = false;
          _error = 'Location permission is permanently denied. Enable it in app settings.';
        });

        return;
      }

      // Get the user's current GPS position regardless of whether the
      // property has exact GPS coordinates.
      final position = await Geolocator.getCurrentPosition(
        locationSettings: const LocationSettings(
          accuracy: LocationAccuracy.high,
        ),
      );

      if (!mounted) return;

      _currentPosition = position;

      // The property has no exact GPS coordinates.
      // Keep the user's location so the area fallback can navigate from
      // the user's current position to the property's general area.
      if (latitude == null || longitude == null) {
        setState(() {
          _distanceMeters = null;
          _loading = false;
          _error = null;
        });

        return;
      }

      // Exact property GPS is available, so calculate the real distance.
      final distance = Geolocator.distanceBetween(
        position.latitude,
        position.longitude,
        latitude,
        longitude,
      );

      setState(() {
        _distanceMeters = distance;
        _loading = false;
        _error = null;
      });
    } catch (e) {
      if (!mounted) return;

      setState(() {
        _loading = false;
        _error = 'Could not get your current location.';
      });

      debugPrint('PUBLIC ROUTE LOCATION ERROR: $e');
    }
  }

  String _distanceText() {
    final distance = _distanceMeters;

    if (distance == null) {
      return '--';
    }

    if (distance >= 1000) {
      return '${(distance / 1000).toStringAsFixed(1)} km';
    }

    return '${distance.round()} m';
  }

  Future<void> _openGoogleMaps() async {
    final property = widget.property;
    final position = _currentPosition;
    final latitude = property.latitude;
    final longitude = property.longitude;

    // ----------------------------------------------------------
    // EXACT PROPERTY GPS AVAILABLE
    // ----------------------------------------------------------
    if (latitude != null && longitude != null) {
      // If JUMAA location permission is unavailable, let Google Maps use
      // the device's own current location as the route origin.
      final origin = position == null
          ? ''
          : '&origin=${position.latitude},${position.longitude}';
      final mapsUrl = Uri.parse(
        'https://www.google.com/maps/dir/?api=1'
        '$origin'
        '&destination=$latitude,$longitude'
        '&travelmode=driving',
      );

      try {
        final launched = await launchUrl(
          mapsUrl,
          mode: LaunchMode.externalApplication,
        );

        if (!launched && mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(
              content: Text('Could not open Google Maps.'),
              behavior: SnackBarBehavior.floating,
            ),
          );
        }
      } catch (e) {
        debugPrint('JUMAA GOOGLE MAPS ERROR: $e');

        if (!mounted) return;

        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Could not open Google Maps.'),
            behavior: SnackBarBehavior.floating,
          ),
        );
      }

      return;
    }

    // ----------------------------------------------------------
    // NO EXACT GPS — USE PROPERTY AREA / ADDRESS
    // ----------------------------------------------------------
    final parts = [
      property.address,
      property.location,
      property.subcounty,
      property.county,
    ].where((value) => value.trim().isNotEmpty).toList();

    if (parts.isEmpty) {
      if (!mounted) return;

      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'This property does not have enough location information for directions.',
          ),
          behavior: SnackBarBehavior.floating,
        ),
      );

      return;
    }

    final destination = Uri.encodeComponent(parts.join(', '));

    Uri mapsUrl;

    if (position != null) {
      // User location is available, so route from the user
      // to the property's general area.
      mapsUrl = Uri.parse(
        'https://www.google.com/maps/dir/?api=1'
        '&origin=${position.latitude},${position.longitude}'
        '&destination=$destination'
        '&travelmode=driving',
      );
    } else {
      // No user GPS available — search for the property area.
      mapsUrl = Uri.parse(
        'https://www.google.com/maps/dir/?api=1'
        '&destination=$destination'
        '&travelmode=driving',
      );
    }

    try {
      final launched = await launchUrl(
        mapsUrl,
        mode: LaunchMode.externalApplication,
      );

      if (!launched && mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Could not open Google Maps.'),
            behavior: SnackBarBehavior.floating,
          ),
        );
      }
    } catch (e) {
      debugPrint('JUMAA AREA MAPS ERROR: $e');

      if (!mounted) return;

      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Could not open Google Maps.'),
          behavior: SnackBarBehavior.floating,
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final property = widget.property;

    return Scaffold(
      appBar: AppBar(
        title: const Text(
          'Directions',
          style: TextStyle(fontWeight: FontWeight.w800),
        ),
        centerTitle: true,
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : RefreshIndicator(
              onRefresh: _loadRoute,
              child: ListView(
                padding: const EdgeInsets.all(20),
                children: [
                  Container(
                    width: double.infinity,
                    padding: const EdgeInsets.all(22),
                    decoration: BoxDecoration(
                      gradient: LinearGradient(
                        colors: [
                          Theme.of(context).colorScheme.primary
                              .withValues(alpha: 0.95),
                          Theme.of(context).colorScheme.secondary
                              .withValues(alpha: 0.85),
                        ],
                        begin: Alignment.topLeft,
                        end: Alignment.bottomRight,
                      ),
                      borderRadius: BorderRadius.circular(24),
                    ),
                    child: const Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Icon(
                          Icons.route_rounded,
                          color: Colors.white,
                          size: 42,
                        ),
                        SizedBox(height: 14),
                        Text(
                          'Find your way to this apartment',
                          style: TextStyle(
                            color: Colors.white,
                            fontSize: 23,
                            fontWeight: FontWeight.w900,
                          ),
                        ),
                        SizedBox(height: 6),
                        Text(
                          'JUMAA will use your current location to '
                          'create a route to the property.',
                          style: TextStyle(
                            color: Colors.white70,
                            fontSize: 14,
                            height: 1.4,
                          ),
                        ),
                      ],
                    ),
                  ),

                  const SizedBox(height: 20),

                  Card(
                    elevation: 2,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(20),
                    ),
                    child: Padding(
                      padding: const EdgeInsets.all(18),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const Text(
                            'Destination',
                            style: TextStyle(
                              fontSize: 13,
                              color: Colors.black54,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                          const SizedBox(height: 8),
                          Text(
                            property.name,
                            style: const TextStyle(
                              fontSize: 21,
                              fontWeight: FontWeight.w900,
                            ),
                          ),
                          const SizedBox(height: 6),
                          Text(
                            [
                                  property.location,
                                  property.subcounty,
                                  property.county,
                                ]
                                .where((value) => value.trim().isNotEmpty)
                                .join(', '),
                            style: const TextStyle(
                              color: Colors.black54,
                              height: 1.4,
                            ),
                          ),
                          if (property.address.trim().isNotEmpty) ...[
                            const SizedBox(height: 4),
                            Text(
                              property.address,
                              style: const TextStyle(color: Colors.black54),
                            ),
                          ],
                        ],
                      ),
                    ),
                  ),

                  const SizedBox(height: 14),
                  if (_error != null)
                    Card(
                      color: Theme.of(context).colorScheme.surface,
                      elevation: 2,
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(20),
                        side: BorderSide(
                          color: Theme.of(context).colorScheme.outline
                              .withValues(alpha: 0.15),
                        ),
                      ),
                      child: Padding(
                        padding: const EdgeInsets.all(20),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              children: [
                                Container(
                                  width: 48,
                                  height: 48,
                                  decoration: BoxDecoration(
                                    color: Theme.of(context).colorScheme.primary
                                        .withValues(alpha: 0.10),
                                    shape: BoxShape.circle,
                                  ),
                                  child: Icon(
                                    Icons.location_on_rounded,
                                    color: Theme.of(context)
                                        .colorScheme
                                        .primary,
                                  ),
                                ),
                                const SizedBox(width: 14),
                                Expanded(
                                  child: Text(
                                    property.latitude != null && property.longitude != null
                                        ? 'Apartment GPS pin'
                                        : 'Property Area',
                                    style: const TextStyle(
                                      fontSize: 19,
                                      fontWeight: FontWeight.w900,
                                    ),
                                  ),
                                ),
                              ],
                            ),

                            const SizedBox(height: 18),

                            Text(
                              [
                                    property.location,
                                    property.subcounty,
                                    property.county,
                                  ]
                                  .where((value) => value.trim().isNotEmpty)
                                  .join(', '),
                              style: const TextStyle(
                                fontSize: 16,
                                fontWeight: FontWeight.w700,
                                height: 1.4,
                              ),
                            ),

                            if (property.address.trim().isNotEmpty) ...[
                              const SizedBox(height: 6),
                              Text(
                                property.address,
                                style: const TextStyle(
                                  color: Colors.black54,
                                  fontSize: 14,
                                ),
                              ),
                            ],

                            const SizedBox(height: 16),

                            Container(
                              width: double.infinity,
                              padding: const EdgeInsets.all(14),
                              decoration: BoxDecoration(
                                color: Colors.orange.withValues(alpha: 0.08),
                                borderRadius: BorderRadius.circular(14),
                              ),
                              child: Text(
                                property.latitude != null && property.longitude != null
                                    ? 'The apartment has an exact GPS pin. JUMAA could not read your current location; Google Maps can use your device location to create directions.'
                                    : 'The property has no exact GPS pin. Google Maps will route to the supplied address or general area.',
                                style: const TextStyle(fontSize: 14, height: 1.5),
                              ),
                            ),

                            const SizedBox(height: 16),

                            SizedBox(
                              width: double.infinity,
                              child: FilledButton.icon(
                                onPressed: _openGoogleMaps,
                                icon: const Icon(Icons.directions_rounded),
                                label: Text(
                                  property.latitude != null && property.longitude != null
                                      ? 'GET DIRECTIONS IN MAPS'
                                      : 'ROUTE TO PROPERTY AREA',
                                ),
                              ),
                            ),

                            const SizedBox(height: 8),

                            SizedBox(
                              width: double.infinity,
                              child: OutlinedButton.icon(
                                onPressed: _loadRoute,
                                icon: const Icon(Icons.refresh_rounded),
                                label: const Text('TRY AGAIN'),
                              ),
                            ),
                          ],
                        ),
                      ),
                    )
                  else ...[
                    Card(
                      elevation: 1,
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(20),
                      ),
                      child: Padding(
                        padding: const EdgeInsets.all(20),
                        child: Column(
                          children: [
                            Row(
                              children: [
                                Container(
                                  width: 48,
                                  height: 48,
                                  decoration: BoxDecoration(
                                    color: Colors.blue.withValues(alpha: 0.10),
                                    shape: BoxShape.circle,
                                  ),
                                  child: const Icon(
                                    Icons.my_location_rounded,
                                    color: Colors.blue,
                                  ),
                                ),
                                const SizedBox(width: 14),
                                const Expanded(
                                  child: Text(
                                    'Your current location',
                                    style: TextStyle(
                                      fontWeight: FontWeight.w700,
                                      fontSize: 16,
                                    ),
                                  ),
                                ),
                              ],
                            ),

                            const Padding(
                              padding: EdgeInsets.symmetric(vertical: 12),
                              child: Icon(
                                Icons.arrow_downward_rounded,
                                size: 28,
                              ),
                            ),

                            Row(
                              children: [
                                Container(
                                  width: 48,
                                  height: 48,
                                  decoration: BoxDecoration(
                                    color: Colors.red.withValues(alpha: 0.10),
                                    shape: BoxShape.circle,
                                  ),
                                  child: const Icon(
                                    Icons.home_rounded,
                                    color: Colors.red,
                                  ),
                                ),
                                const SizedBox(width: 14),
                                Expanded(
                                  child: Text(
                                    property.name,
                                    style: const TextStyle(
                                      fontWeight: FontWeight.w700,
                                      fontSize: 16,
                                    ),
                                  ),
                                ),
                              ],
                            ),

                            const SizedBox(height: 20),

                            Container(
                              width: double.infinity,
                              padding: const EdgeInsets.all(16),
                              decoration: BoxDecoration(
                                color: Colors.grey.shade100,
                                borderRadius: BorderRadius.circular(16),
                              ),
                              child: Row(
                                children: [
                                  const Icon(Icons.straighten_rounded),
                                  const SizedBox(width: 12),
                                  const Expanded(
                                    child: Text(
                                      'Approx. distance',
                                      style: TextStyle(color: Colors.black54),
                                    ),
                                  ),
                                  Text(
                                    _distanceText(),
                                    style: const TextStyle(
                                      fontSize: 20,
                                      fontWeight: FontWeight.w900,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),

                    const SizedBox(height: 14),

                    Container(
                      padding: const EdgeInsets.all(16),
                      decoration: BoxDecoration(
                        color: Colors.blue.shade50,
                        borderRadius: BorderRadius.circular(18),
                      ),
                      child: const Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Icon(Icons.info_outline_rounded, color: Colors.blue),
                          SizedBox(width: 12),
                          Expanded(
                            child: Text(
                              'The distance above is a straight-line '
                              'estimate. Google Maps will calculate the '
                              'actual road route, driving distance and '
                              'travel time.',
                              style: TextStyle(
                                color: Colors.black87,
                                height: 1.4,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),

                    const SizedBox(height: 20),

                    SizedBox(
                      width: double.infinity,
                      child: FilledButton.icon(
                        onPressed: _openGoogleMaps,
                        icon: const Icon(Icons.directions_rounded),
                        label: const Text(
                          'SHOW ROUTE TO APARTMENT',
                          style: TextStyle(fontWeight: FontWeight.w800),
                        ),
                        style: FilledButton.styleFrom(
                          padding: const EdgeInsets.symmetric(vertical: 17),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(15),
                          ),
                        ),
                      ),
                    ),

                    const SizedBox(height: 10),

                    SizedBox(
                      width: double.infinity,
                      child: OutlinedButton.icon(
                        onPressed: _loadRoute,
                        icon: const Icon(Icons.refresh_rounded),
                        label: const Text('REFRESH MY LOCATION'),
                        style: OutlinedButton.styleFrom(
                          padding: const EdgeInsets.symmetric(vertical: 15),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(15),
                          ),
                        ),
                      ),
                    ),
                  ],
                ],
              ),
            ),
    );
  }
}

class _PublicUserPageState extends State<PublicUserPage> {
  final TextEditingController _searchController = TextEditingController();

  String _search = '';
  bool _loadingApartments = true;
  bool _accountActionBusy = false;
  String? _loadError;

  String? _selectedCounty;
  String? _selectedSubcounty;
  String? _selectedHouseType;

  double? _minRent;
  double? _maxRent;

  bool _boostedOnly = false;
  bool _mostLikedFirst = false;
  bool _lowestRentFirst = false;

  @override
  void initState() {
    super.initState();

    _searchController.addListener(() {
      if (!mounted) return;

      setState(() {
        _search = _searchController.text.trim().toLowerCase();
      });
    });

    // Open the marketplace immediately.
    // If data is already cached in memory, show it without waiting.
    _loadingApartments =
        OpenNestStore.apartments.isEmpty && OpenNestStore.properties.isEmpty;

    // Refresh marketplace data in the background.
    _loadApartmentsInBackground();
  }

  Future<void> _handleAccountAction() async {
    final user = OpenNestStore.supabase.auth.currentUser;
    if (user == null) {
      unawaited(
        Navigator.push(
          context,
          MaterialPageRoute(builder: (_) => const JUMAALoginPage()),
        ),
      );
      return;
    }

    if (_accountActionBusy) return;
    setState(() => _accountActionBusy = true);

    try {
      await OpenNestStore.supabase.auth.signOut();
      final prefs = await SharedPreferences.getInstance();
      await prefs.remove('jumaa_logged_in');
      await prefs.remove('jumaa_logged_in_email');
      await prefs.remove('jumaa_logged_in_role');

      if (mounted) {
        setState(() {});
      }
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Could not sign out: $e')),
      );
    } finally {
      if (mounted) setState(() => _accountActionBusy = false);
    }
  }

  Future<void> _loadApartmentsInBackground() async {
    try {
      await OpenNestStore.loadMarketplaceDataFromSupabase();

      if (!mounted) return;

      setState(() {
        _loadingApartments = false;
        _loadError = null;
      });
    } catch (e) {
      debugPrint('PUBLIC FIND APARTMENT LOAD ERROR: $e');

      if (!mounted) return;

      setState(() {
        _loadingApartments = false;

        // Only show an error if we have no marketplace data at all.
        if (OpenNestStore.apartments.isEmpty) {
          _loadError = 'Could not load apartments.';
        }
      });
    }
  }

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  double? _parseRent(String value) {
    final cleaned = value
        .replaceAll(',', '')
        .replaceAll('KSh', '')
        .replaceAll('KES', '')
        .trim();

    return double.tryParse(cleaned);
  }

  bool get _hasMarketplaceFilters {
    return _selectedCounty != null ||
        _selectedSubcounty != null ||
        _selectedHouseType != null ||
        _minRent != null ||
        _maxRent != null ||
        _boostedOnly ||
        _mostLikedFirst ||
        _lowestRentFirst;
  }

  void _clearMarketplaceFilters() {
    setState(() {
      _selectedCounty = null;
      _selectedSubcounty = null;
      _selectedHouseType = null;
      _minRent = null;
      _maxRent = null;
      _boostedOnly = false;
      _mostLikedFirst = false;
      _lowestRentFirst = false;
    });
  }

  Future<void> _openMarketplaceFilters() async {
    String? county = _selectedCounty;
    String? subcounty = _selectedSubcounty;
    String? houseType = _selectedHouseType;

    final minRentController = TextEditingController(
      text: _minRent?.toStringAsFixed(0) ?? '',
    );

    final maxRentController = TextEditingController(
      text: _maxRent?.toStringAsFixed(0) ?? '',
    );

    bool boostedOnly = _boostedOnly;
    bool mostLikedFirst = _mostLikedFirst;
    bool lowestRentFirst = _lowestRentFirst;

    final counties = kenyaCountiesAndSubcounties.keys.toList()..sort();

    final houseTypes =
        OpenNestStore.apartments
            .where((a) => a.status.toLowerCase() == 'vacant')
            .map((a) => a.type.trim())
            .where((v) => v.isNotEmpty)
            .toSet()
            .toList()
          ..sort();

    await showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (sheetContext) {
        return StatefulBuilder(
          builder: (context, setSheetState) {
            final filteredSubcounties =
                county == null
                      ? <String>[]
                      : (kenyaCountiesAndSubcounties[county] ?? <String>[])
                            .toList()
                  ..sort();

            return Container(
              height: MediaQuery.of(context).size.height * 0.82,
              decoration: const BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
              ),
              child: SafeArea(
                child: Column(
                  children: [
                    Padding(
                      padding: const EdgeInsets.fromLTRB(20, 18, 12, 8),
                      child: Row(
                        children: [
                          Container(
                            width: 44,
                            height: 44,
                            decoration: BoxDecoration(
                              color: const Color(0xFF0B3D2E)
                                  .withValues(alpha: 0.10),
                              borderRadius: BorderRadius.circular(14),
                            ),
                            child: const Icon(
                              Icons.tune_rounded,
                              color: Color(0xFF0B3D2E),
                            ),
                          ),
                          const SizedBox(width: 12),
                          const Expanded(
                            child: Text(
                              'Filter Apartments',
                              style: TextStyle(
                                fontSize: 22,
                                fontWeight: FontWeight.w800,
                              ),
                            ),
                          ),
                          IconButton(
                            onPressed: () => Navigator.pop(sheetContext),
                            icon: const Icon(Icons.close_rounded),
                          ),
                        ],
                      ),
                    ),

                    const Divider(),

                    Expanded(
                      child: ListView(
                        padding: const EdgeInsets.fromLTRB(20, 12, 20, 20),
                        children: [
                          const Text(
                            'LOCATION',
                            style: TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.w800,
                              color: Colors.black54,
                              letterSpacing: 1,
                            ),
                          ),

                          const SizedBox(height: 10),

                          DropdownButtonFormField<String>(
                            initialValue: county,
                            decoration: InputDecoration(
                              labelText: 'County',
                              prefixIcon: const Icon(
                                Icons.location_city_rounded,
                              ),
                              border: OutlineInputBorder(
                                borderRadius: BorderRadius.circular(14),
                              ),
                            ),
                            items: [
                              const DropdownMenuItem<String>(
                                value: null,
                                child: Text('All counties'),
                              ),
                              ...counties.map(
                                (value) => DropdownMenuItem<String>(
                                  value: value,
                                  child: Text(value),
                                ),
                              ),
                            ],
                            onChanged: (value) {
                              setSheetState(() {
                                county = value;
                                subcounty = null;
                              });
                            },
                          ),

                          const SizedBox(height: 12),

                          DropdownButtonFormField<String>(
                            initialValue: subcounty,
                            decoration: InputDecoration(
                              labelText: 'Subcounty',
                              prefixIcon: const Icon(Icons.map_rounded),
                              border: OutlineInputBorder(
                                borderRadius: BorderRadius.circular(14),
                              ),
                            ),
                            items: [
                              const DropdownMenuItem<String>(
                                value: null,
                                child: Text('All subcounties'),
                              ),
                              ...filteredSubcounties.map(
                                (value) => DropdownMenuItem<String>(
                                  value: value,
                                  child: Text(value),
                                ),
                              ),
                            ],
                            onChanged: (value) {
                              setSheetState(() {
                                subcounty = value;
                              });
                            },
                          ),

                          const SizedBox(height: 24),

                          const Text(
                            'APARTMENT',
                            style: TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.w800,
                              color: Colors.black54,
                              letterSpacing: 1,
                            ),
                          ),

                          const SizedBox(height: 10),

                          DropdownButtonFormField<String>(
                            initialValue: houseType,
                            decoration: InputDecoration(
                              labelText: 'House type',
                              prefixIcon: const Icon(Icons.home_work_rounded),
                              border: OutlineInputBorder(
                                borderRadius: BorderRadius.circular(14),
                              ),
                            ),
                            items: [
                              const DropdownMenuItem<String>(
                                value: null,
                                child: Text('All house types'),
                              ),
                              ...houseTypes.map(
                                (value) => DropdownMenuItem<String>(
                                  value: value,
                                  child: Text(value),
                                ),
                              ),
                            ],
                            onChanged: (value) {
                              setSheetState(() {
                                houseType = value;
                              });
                            },
                          ),

                          const SizedBox(height: 20),

                          Row(
                            children: [
                              Expanded(
                                child: TextField(
                                  controller: minRentController,
                                  keyboardType: TextInputType.number,
                                  decoration: InputDecoration(
                                    labelText: 'Min rent',
                                    prefixText: 'KSh ',
                                    border: OutlineInputBorder(
                                      borderRadius: BorderRadius.circular(14),
                                    ),
                                  ),
                                ),
                              ),
                              const SizedBox(width: 12),
                              Expanded(
                                child: TextField(
                                  controller: maxRentController,
                                  keyboardType: TextInputType.number,
                                  decoration: InputDecoration(
                                    labelText: 'Max rent',
                                    prefixText: 'KSh ',
                                    border: OutlineInputBorder(
                                      borderRadius: BorderRadius.circular(14),
                                    ),
                                  ),
                                ),
                              ),
                            ],
                          ),

                          const SizedBox(height: 24),

                          const Text(
                            'SORT & PROMOTION',
                            style: TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.w800,
                              color: Colors.black54,
                              letterSpacing: 1,
                            ),
                          ),

                          SwitchListTile(
                            contentPadding: EdgeInsets.zero,
                            title: const Text(
                              'Boosted apartments only',
                              style: TextStyle(fontWeight: FontWeight.w600),
                            ),
                            subtitle: const Text(
                              'Show currently promoted properties',
                            ),
                            secondary: const Icon(
                              Icons.local_fire_department_rounded,
                              color: Colors.deepOrange,
                            ),
                            value: boostedOnly,
                            onChanged: (value) {
                              setSheetState(() {
                                boostedOnly = value;
                              });
                            },
                          ),

                          SwitchListTile(
                            contentPadding: EdgeInsets.zero,
                            title: const Text(
                              'Most liked first',
                              style: TextStyle(fontWeight: FontWeight.w600),
                            ),
                            secondary: const Icon(
                              Icons.favorite_rounded,
                              color: Colors.red,
                            ),
                            value: mostLikedFirst,
                            onChanged: (value) {
                              setSheetState(() {
                                mostLikedFirst = value;
                                if (value) {
                                  lowestRentFirst = false;
                                }
                              });
                            },
                          ),

                          SwitchListTile(
                            contentPadding: EdgeInsets.zero,
                            title: const Text(
                              'Lowest rent first',
                              style: TextStyle(fontWeight: FontWeight.w600),
                            ),
                            secondary: const Icon(
                              Icons.payments_rounded,
                              color: Colors.green,
                            ),
                            value: lowestRentFirst,
                            onChanged: (value) {
                              setSheetState(() {
                                lowestRentFirst = value;
                                if (value) {
                                  mostLikedFirst = false;
                                }
                              });
                            },
                          ),
                        ],
                      ),
                    ),

                    Padding(
                      padding: const EdgeInsets.fromLTRB(20, 8, 20, 16),
                      child: Row(
                        children: [
                          Expanded(
                            child: OutlinedButton(
                              onPressed: () {
                                county = null;
                                subcounty = null;
                                houseType = null;
                                minRentController.clear();
                                maxRentController.clear();
                                boostedOnly = false;
                                mostLikedFirst = false;
                                lowestRentFirst = false;

                                setSheetState(() {});
                              },
                              style: OutlinedButton.styleFrom(
                                padding: const EdgeInsets.symmetric(
                                  vertical: 16,
                                ),
                                shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(14),
                                ),
                              ),
                              child: const Text('RESET'),
                            ),
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            flex: 2,
                            child: FilledButton(
                              onPressed: () {
                                final min = double.tryParse(
                                  minRentController.text.trim(),
                                );

                                final max = double.tryParse(
                                  maxRentController.text.trim(),
                                );

                                Navigator.pop(sheetContext);

                                if (!mounted) return;

                                setState(() {
                                  _selectedCounty = county;
                                  _selectedSubcounty = subcounty;
                                  _selectedHouseType = houseType;
                                  _minRent = min;
                                  _maxRent = max;
                                  _boostedOnly = boostedOnly;
                                  _mostLikedFirst = mostLikedFirst;
                                  _lowestRentFirst = lowestRentFirst;
                                });
                              },
                              style: FilledButton.styleFrom(
                                backgroundColor: const Color(0xFF0B3D2E),
                                foregroundColor: Colors.white,
                                padding: const EdgeInsets.symmetric(
                                  vertical: 16,
                                ),
                                shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(14),
                                ),
                              ),
                              child: const Text(
                                'APPLY FILTERS',
                                style: TextStyle(fontWeight: FontWeight.w800),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            );
          },
        );
      },
    );

    minRentController.dispose();
    maxRentController.dispose();
  }

  List<_PublicPropertyListing> get _properties {
    final grouped = <String, List<Apartment>>{};

    for (final apartment in OpenNestStore.apartments) {
      if (apartment.status.toLowerCase() != 'vacant') {
        continue;
      }

      final propertyId = apartment.propertyId.trim();

      if (propertyId.isEmpty) {
        continue;
      }

      if (_search.isNotEmpty) {
        Property? property;

        for (final item in OpenNestStore.properties) {
          if (item.id == propertyId) {
            property = item;
            break;
          }
        }

        final propertyMatches =
            property != null &&
            (property.name.toLowerCase().contains(_search) ||
                property.county.toLowerCase().contains(_search) ||
                property.subcounty.toLowerCase().contains(_search) ||
                property.location.toLowerCase().contains(_search) ||
                property.address.toLowerCase().contains(_search) ||
                property.description.toLowerCase().contains(_search));

        final unitMatches =
            apartment.number.toLowerCase().contains(_search) ||
            apartment.type.toLowerCase().contains(_search) ||
            apartment.rent.toLowerCase().contains(_search) ||
            apartment.location.toLowerCase().contains(_search);

        if (!propertyMatches && !unitMatches) {
          continue;
        }
      }

      Property? filterProperty;

      for (final item in OpenNestStore.properties) {
        if (item.id == propertyId) {
          filterProperty = item;
          break;
        }
      }

      if (filterProperty == null) {
        continue;
      }

      if (_selectedCounty != null && filterProperty.county != _selectedCounty) {
        continue;
      }

      if (_selectedSubcounty != null &&
          filterProperty.subcounty != _selectedSubcounty) {
        continue;
      }

      if (_selectedHouseType != null &&
          !apartment.type.trim().toLowerCase().contains(
            _selectedHouseType!.toLowerCase(),
          )) {
        continue;
      }

      final rent = _parseRent(apartment.rent);

      if (_minRent != null && (rent == null || rent < _minRent!)) {
        continue;
      }

      if (_maxRent != null && (rent == null || rent > _maxRent!)) {
        continue;
      }

      if (_boostedOnly && !apartment.boostIsActive) {
        continue;
      }

      grouped.putIfAbsent(propertyId, () => <Apartment>[]).add(apartment);
    }

    final listings = <_PublicPropertyListing>[];

    for (final entry in grouped.entries) {
      Property? property;

      for (final item in OpenNestStore.properties) {
        if (item.id == entry.key) {
          property = item;
          break;
        }
      }

      if (property == null) {
        continue;
      }

      listings.add(
        _PublicPropertyListing(property: property, vacantUnits: entry.value),
      );
    }

    listings.sort((a, b) {
      if (a.isBoosted && !b.isBoosted) {
        return -1;
      }

      if (!a.isBoosted && b.isBoosted) {
        return 1;
      }

      if (_mostLikedFirst) {
        final likeComparison = b.likeCount.compareTo(a.likeCount);

        if (likeComparison != 0) {
          return likeComparison;
        }
      }

      if (_lowestRentFirst) {
        final aRent = _parseRent(a.lowestRent) ?? double.infinity;
        final bRent = _parseRent(b.lowestRent) ?? double.infinity;

        final rentComparison = aRent.compareTo(bRent);

        if (rentComparison != 0) {
          return rentComparison;
        }
      }

      if (!_mostLikedFirst && !_lowestRentFirst) {
        final likeComparison = b.likeCount.compareTo(a.likeCount);

        if (likeComparison != 0) {
          return likeComparison;
        }
      }

      return a.property.name.toLowerCase().compareTo(
        b.property.name.toLowerCase(),
      );
    });

    return listings;
  }

  @override
  Widget build(BuildContext context) {
    final properties = _properties;

    return Scaffold(
      appBar: AppBar(
        title: const Text(
          'Find an Apartment',
          style: TextStyle(fontWeight: FontWeight.bold),
        ),
        actions: [
          TextButton.icon(
            onPressed: _accountActionBusy ? null : _handleAccountAction,
            icon: _accountActionBusy
                ? const SizedBox(
                    width: 16,
                    height: 16,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : Icon(
                    OpenNestStore.supabase.auth.currentUser == null
                        ? Icons.login_rounded
                        : Icons.logout_rounded,
                  ),
            label: Text(
              OpenNestStore.supabase.auth.currentUser == null
                  ? 'Sign in'
                  : 'Sign out',
            ),
          ),
          const SizedBox(width: 8),
        ],
      ),
      body: LayoutBuilder(
        builder: (context, constraints) {
          final crossAxisCount = constraints.maxWidth < 850
              ? 2
              : constraints.maxWidth < 1200
                  ? 3
                  : 4;

          return CustomScrollView(
            slivers: [
              SliverPadding(
                padding: const EdgeInsets.fromLTRB(16, 18, 16, 10),
                sliver: SliverList(
                  delegate: SliverChildListDelegate([
                    const Text(
                      'Find your next home',
                      style: TextStyle(
                        fontSize: 27,
                        fontWeight: FontWeight.w800,
                        color: Color(0xFF0B3D2E),
                      ),
                    ),
                    const SizedBox(height: 6),
                    const Text(
                      'Search apartments and connect with landlords.',
                      style: TextStyle(color: Colors.black54, height: 1.4),
                    ),
                    const SizedBox(height: 18),
                    Row(
                      children: [
                        Expanded(
                          child: TextField(
                            controller: _searchController,
                            textInputAction: TextInputAction.search,
                            decoration: InputDecoration(
                              hintText: 'Search apartments...',
                              prefixIcon: const Icon(Icons.search_rounded),
                              suffixIcon: _search.isNotEmpty
                                  ? IconButton(
                                      tooltip: 'Clear search',
                                      icon: const Icon(Icons.close_rounded),
                                      onPressed: _searchController.clear,
                                    )
                                  : null,
                              filled: true,
                              fillColor: Colors.white,
                              contentPadding: const EdgeInsets.symmetric(
                                horizontal: 14,
                                vertical: 13,
                              ),
                              border: OutlineInputBorder(
                                borderRadius: BorderRadius.circular(15),
                                borderSide: const BorderSide(
                                  color: Color(0xFFDCE5DF),
                                ),
                              ),
                              enabledBorder: OutlineInputBorder(
                                borderRadius: BorderRadius.circular(15),
                                borderSide: const BorderSide(
                                  color: Color(0xFFDCE5DF),
                                ),
                              ),
                              focusedBorder: OutlineInputBorder(
                                borderRadius: BorderRadius.circular(15),
                                borderSide: const BorderSide(
                                  color: Color(0xFF0B3D2E),
                                  width: 1.5,
                                ),
                              ),
                            ),
                          ),
                        ),
                        const SizedBox(width: 9),
                        Material(
                          color: _hasMarketplaceFilters
                              ? const Color(0xFF0B3D2E)
                              : const Color(0xFFEAF2ED),
                          borderRadius: BorderRadius.circular(15),
                          child: InkWell(
                            onTap: _openMarketplaceFilters,
                            borderRadius: BorderRadius.circular(15),
                            child: SizedBox(
                              width: 52,
                              height: 52,
                              child: Stack(
                                alignment: Alignment.center,
                                children: [
                                  Icon(
                                    Icons.tune_rounded,
                                    color: _hasMarketplaceFilters
                                        ? Colors.white
                                        : const Color(0xFF0B3D2E),
                                    size: 24,
                                  ),
                                  if (_hasMarketplaceFilters)
                                    Positioned(
                                      top: 9,
                                      right: 9,
                                      child: Container(
                                        width: 7,
                                        height: 7,
                                        decoration: const BoxDecoration(
                                          color: Color(0xFF72D6A6),
                                          shape: BoxShape.circle,
                                        ),
                                      ),
                                    ),
                                ],
                              ),
                            ),
                          ),
                        ),
                        if (_hasMarketplaceFilters) ...[
                          const SizedBox(width: 5),
                          IconButton(
                            tooltip: 'Clear filters',
                            onPressed: _clearMarketplaceFilters,
                            icon: const Icon(
                              Icons.filter_alt_off_rounded,
                              color: Colors.red,
                            ),
                          ),
                        ],
                      ],
                    ),
                    const SizedBox(height: 14),
                    Text(
                      '${properties.length} propert${properties.length == 1 ? 'y' : 'ies'} found',
                      style: const TextStyle(
                        fontWeight: FontWeight.w700,
                        color: Color(0xFF34443B),
                      ),
                    ),
                  ]),
                ),
              ),
              if (_loadingApartments)
                const SliverFillRemaining(
                  hasScrollBody: false,
                  child: Center(
                    child: CircularProgressIndicator(
                      color: Color(0xFF0B3D2E),
                    ),
                  ),
                )
              else if (_loadError != null)
                SliverFillRemaining(
                  hasScrollBody: false,
                  child: Center(
                    child: Padding(
                      padding: const EdgeInsets.all(24),
                      child: Column(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          Icon(
                            Icons.error_outline,
                            size: 56,
                            color: Colors.red.shade300,
                          ),
                          const SizedBox(height: 12),
                          const Text(
                            'Could not load apartments',
                            style: TextStyle(
                              fontSize: 18,
                              fontWeight: FontWeight.bold,
                            ),
                          ),
                          const SizedBox(height: 8),
                          Text(
                            _loadError!,
                            textAlign: TextAlign.center,
                            style: const TextStyle(color: Colors.black54),
                          ),
                          const SizedBox(height: 16),
                          ElevatedButton.icon(
                            onPressed: _loadApartmentsInBackground,
                            icon: const Icon(Icons.refresh),
                            label: const Text('Retry'),
                            style: ElevatedButton.styleFrom(
                              backgroundColor: const Color(0xFF0B3D2E),
                              foregroundColor: Colors.white,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                )
              else if (properties.isEmpty)
                const SliverFillRemaining(
                  hasScrollBody: false,
                  child: Center(
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Icon(
                          Icons.home_work_outlined,
                          size: 64,
                          color: Colors.black26,
                        ),
                        SizedBox(height: 14),
                        Text(
                          'No apartments found',
                          style: TextStyle(
                            fontSize: 18,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                        SizedBox(height: 6),
                        Text(
                          'Try another search or filter.',
                          style: TextStyle(color: Colors.black54),
                        ),
                      ],
                    ),
                  ),
                )
              else
                SliverPadding(
                  padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
                  sliver: SliverGrid(
                    gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                      crossAxisCount: crossAxisCount,
                      crossAxisSpacing: 12,
                      mainAxisSpacing: 12,
                      childAspectRatio: constraints.maxWidth < 850
                          ? 0.66
                          : constraints.maxWidth < 1200
                              ? 0.72
                              : 0.78,
                    ),
                    delegate: SliverChildBuilderDelegate(
                      (context, index) => _propertyCard(properties[index]),
                      childCount: properties.length,
                    ),
                  ),
                ),
            ],
          );
        },
      ),
    );
  }

  Future<String> _getAnonymousVisitorId() async {
    final prefs = await SharedPreferences.getInstance();

    const key = 'jumaa_anonymous_like_id';

    final existing = prefs.getString(key);

    if (existing != null && existing.trim().isNotEmpty) {
      return existing;
    }

    final now = DateTime.now().microsecondsSinceEpoch;
    final randomPart = DateTime.now().millisecondsSinceEpoch.remainder(1000000);

    final anonymousId = 'visitor_${now}_$randomPart';

    await prefs.setString(key, anonymousId);

    return anonymousId;
  }

  Future<void> _togglePropertyLike(Apartment apartment) async {
    final userId = OpenNestStore.supabase.auth.currentUser?.id;
    final propertyId = apartment.propertyId.trim();

    if (propertyId.isEmpty) {
      if (!mounted) return;

      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('This property is missing its property information.'),
        ),
      );

      return;
    }

    final anonymousId = userId == null ? await _getAnonymousVisitorId() : null;

    final propertyApartments = OpenNestStore.apartments
        .where((unit) => unit.propertyId == propertyId)
        .toList();

    final currentlyLiked = apartment.isLiked;

    for (final unit in propertyApartments) {
      unit.isLiked = !currentlyLiked;

      unit.likeCount = currentlyLiked
          ? (unit.likeCount > 0 ? unit.likeCount - 1 : 0)
          : unit.likeCount + 1;
    }

    if (mounted) {
      setState(() {});
    }

    try {
      if (currentlyLiked) {
        final query = OpenNestStore.supabase
            .from('property_likes')
            .delete()
            .eq('property_id', propertyId);

        if (userId != null) {
          await query.eq('user_id', userId);
        } else {
          await query.eq('anonymous_id', anonymousId!);
        }
      } else {
        final payload = <String, dynamic>{'property_id': propertyId};

        if (userId != null) {
          payload['user_id'] = userId;
        } else {
          payload['anonymous_id'] = anonymousId;
        }

        await OpenNestStore.supabase.from('property_likes').insert(payload);
      }

      debugPrint(
        'PUBLIC PROPERTY LIKE UPDATED: '
        'property=$propertyId '
        'liked=${!currentlyLiked} '
        'identity=${userId != null ? 'authenticated' : 'anonymous'}',
      );
    } catch (e) {
      debugPrint('PUBLIC PROPERTY LIKE ERROR: $e');

      for (final unit in propertyApartments) {
        unit.isLiked = currentlyLiked;

        unit.likeCount = currentlyLiked
            ? unit.likeCount + 1
            : (unit.likeCount > 0 ? unit.likeCount - 1 : 0);
      }

      if (mounted) {
        setState(() {});

        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Could not update your like. Please try again.'),
          ),
        );
      }
    }
  }

  Widget _propertyCard(_PublicPropertyListing listing) {
    final property = listing.property;
    final compact = MediaQuery.sizeOf(context).width < 850;
    final images = <String>[
      ...property.imagePaths,
      ...listing.vacantUnits.expand((unit) => unit.imagePaths),
    ].where((image) => image.trim().isNotEmpty).toSet().toList();

    final photo = _PropertyImageCarousel(
      images: images,
      height: compact ? 126 : 220,
      placeholder: Container(
        color: const Color(0xFFE8F3EE),
        child: const Center(
          child: Icon(Icons.apartment, size: 52, color: Color(0xFF0B3D2E)),
        ),
      ),
    );

    if (compact) {
      return Card(
        margin: EdgeInsets.zero,
        elevation: 2,
        clipBehavior: Clip.antiAlias,
        color: Colors.white,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(16),
          side: BorderSide(color: Colors.grey.withValues(alpha: 0.12)),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            SizedBox(
              height: 126,
              child: images.isEmpty
                  ? Container(
                      color: const Color(0xFFE8F3EE),
                      child: const Center(
                        child: Icon(Icons.apartment,
                            size: 52, color: Color(0xFF0B3D2E)),
                      ),
                    )
                  : photo,
            ),
            Expanded(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(9, 8, 9, 8),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            property.name,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              fontSize: 13,
                              fontWeight: FontWeight.w800,
                              color: Color(0xFF17211D),
                            ),
                          ),
                        ),
                        if (listing.isBoosted)
                          const Icon(Icons.local_fire_department,
                              size: 15, color: Colors.deepOrange),
                      ],
                    ),
                    const SizedBox(height: 4),
                    Row(
                      children: [
                        const Icon(Icons.location_on_outlined,
                            size: 13, color: Colors.black54),
                        const SizedBox(width: 3),
                        Expanded(
                          child: Text(
                            property.location.isNotEmpty
                                ? property.location
                                : property.address.isNotEmpty
                                    ? property.address
                                    : 'Location not provided',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                                fontSize: 10, color: Colors.black54),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 6),
                    Text(
                      'From KSh ${listing.lowestRent}',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        color: Color(0xFF0B3D2E),
                        fontWeight: FontWeight.w800,
                        fontSize: 12,
                      ),
                    ),
                    const Spacer(),
                    Row(
                      children: [
                        InkWell(
                          onTap: listing.vacantUnits.isEmpty
                              ? null
                              : () => _togglePropertyLike(listing.vacantUnits.first),
                          borderRadius: BorderRadius.circular(20),
                          child: Padding(
                            padding: const EdgeInsets.symmetric(
                                horizontal: 3, vertical: 4),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Icon(
                                  listing.isLiked
                                      ? Icons.favorite
                                      : Icons.favorite_border,
                                  color: listing.isLiked
                                      ? Colors.red
                                      : Colors.grey.shade700,
                                  size: 17,
                                ),
                                const SizedBox(width: 3),
                                Text(
                                  '${listing.likeCount}',
                                  style: const TextStyle(
                                      fontSize: 10,
                                      fontWeight: FontWeight.w700),
                                ),
                              ],
                            ),
                          ),
                        ),
                        const Spacer(),
                        SizedBox(
                          height: 31,
                          child: FilledButton(
                            onPressed: () {
                              Navigator.push(
                                context,
                                MaterialPageRoute(
                                  builder: (_) => PublicPropertyDetailsPage(
                                      property: property),
                                ),
                              );
                            },
                            style: FilledButton.styleFrom(
                              backgroundColor: const Color(0xFF0B3D2E),
                              foregroundColor: Colors.white,
                              padding:
                                  const EdgeInsets.symmetric(horizontal: 11),
                              visualDensity: VisualDensity.compact,
                              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(9),
                              ),
                            ),
                            child: const Text('VIEW',
                                style: TextStyle(
                                    fontSize: 10,
                                    fontWeight: FontWeight.bold)),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      );
    }

    return Card(
      margin: EdgeInsets.zero,
      elevation: 2,
      clipBehavior: Clip.antiAlias,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (images.isNotEmpty)
            photo
          else
            Container(
              height: 190,
              width: double.infinity,
              color: const Color(0xFFE8F3EE),
              child: const Icon(Icons.apartment,
                  size: 60, color: Color(0xFF0B3D2E)),
            ),
          Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(
                      child: Text(property.name,
                          style: const TextStyle(
                              fontSize: 20, fontWeight: FontWeight.bold),
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis),
                    ),
                    if (listing.isBoosted)
                      const Icon(Icons.local_fire_department,
                          color: Colors.deepOrange),
                  ],
                ),
                const SizedBox(height: 8),
                Row(
                  children: [
                    const Icon(Icons.location_on_outlined,
                        size: 18, color: Colors.grey),
                    const SizedBox(width: 5),
                    Expanded(
                      child: Text(
                        property.location.isNotEmpty
                            ? property.location
                            : property.address.isNotEmpty
                                ? property.address
                                : 'Location not provided',
                        style: const TextStyle(
                            color: Colors.black54, fontSize: 14),
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                Wrap(
                  spacing: 5,
                  runSpacing: 5,
                  children: [
                    _propertyInfoChip(
                      Icons.home_work_outlined,
                      '${listing.vacantCount} vacant ${listing.vacantCount == 1 ? 'unit' : 'units'}',
                    ),
                    _propertyInfoChip(
                        Icons.payments_outlined,
                        'From KSh ${listing.lowestRent}'),
                  ],
                ),
                if (listing.unitTypes.isNotEmpty) ...[
                  const SizedBox(height: 10),
                  Text(listing.unitTypes.join(' • '),
                      style: const TextStyle(
                          color: Colors.black54, fontSize: 13)),
                ],
                if (property.description.trim().isNotEmpty) ...[
                  const SizedBox(height: 10),
                  Text(property.description,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                          color: Colors.black54, height: 1.35)),
                ],
                const SizedBox(height: 14),
                Row(
                  children: [
                    InkWell(
                      onTap: listing.vacantUnits.isEmpty
                          ? null
                          : () => _togglePropertyLike(listing.vacantUnits.first),
                      borderRadius: BorderRadius.circular(22),
                      child: Padding(
                        padding: const EdgeInsets.all(8),
                        child: Row(
                          children: [
                            Icon(
                                listing.isLiked
                                    ? Icons.favorite
                                    : Icons.favorite_border,
                                color: listing.isLiked
                                    ? Colors.red
                                    : Colors.grey.shade700),
                            const SizedBox(width: 4),
                            Text('${listing.likeCount} likes'),
                          ],
                        ),
                      ),
                    ),
                    const Spacer(),
                    OutlinedButton.icon(
                      onPressed: () {
                        Navigator.push(
                          context,
                          MaterialPageRoute(
                            builder: (_) =>
                                PublicPropertyRoutePage(property: property),
                          ),
                        );
                      },
                      icon: const Icon(Icons.location_on_outlined),
                      label: const Text('Location'),
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                SizedBox(
                  width: double.infinity,
                  child: ElevatedButton.icon(
                    onPressed: () {
                      Navigator.push(
                        context,
                        MaterialPageRoute(
                          builder: (_) =>
                              PublicPropertyDetailsPage(property: property),
                        ),
                      );
                    },
                    icon: const Icon(Icons.visibility_outlined),
                    label: const Text('VIEW APARTMENT'),
                    style: ElevatedButton.styleFrom(
                      backgroundColor: const Color(0xFF0B3D2E),
                      foregroundColor: Colors.white,
                      padding: const EdgeInsets.symmetric(vertical: 13),
                      shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(12)),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _propertyInfoChip(IconData icon, String text) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
      decoration: BoxDecoration(
        color: const Color(0xFFF2F7F4),
        borderRadius: BorderRadius.circular(10),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 16, color: const Color(0xFF0B3D2E)),
          const SizedBox(width: 5),
          Text(
            text,
            style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 12),
          ),
        ],
      ),
    );
  }
}

// ============================================================
// JUMAA - LOGIN
// ============================================================

class JUMAALoginPage extends StatefulWidget {
  const JUMAALoginPage({super.key});

  @override
  State<JUMAALoginPage> createState() => _JUMAALoginPageState();
}

class _JUMAALoginPageState extends State<JUMAALoginPage> {
  final _emailController = TextEditingController();
  final _passwordController = TextEditingController();

  bool _obscurePassword = true;
  bool _isLoggingIn = false;

  Future<void> _forgotPassword() async {
    Navigator.push(
      context,
      MaterialPageRoute(builder: (_) => const JUMAAForgotPasswordPage()),
    );
  }

  @override
  void dispose() {
    _emailController.dispose();
    _passwordController.dispose();
    super.dispose();
  }

  Future<void> _navigateAfterLogin(Widget destination) async {
    final prefs = await SharedPreferences.getInstance();
    final permissionsSeen = prefs.getBool('jumaa_permissions_seen') ?? false;

    if (!mounted) return;

    if (!permissionsSeen) {
      Navigator.pushReplacement(
        context,
        MaterialPageRoute(
          builder: (_) =>
              JumaaPermissionsPage(destinationBuilder: (_) => destination),
        ),
      );
      return;
    }

    Navigator.pushReplacement(
      context,
      MaterialPageRoute(builder: (_) => destination),
    );
  }

  Future<void> _login() async {
    final identifier = _emailController.text.trim();
    // Passwords are not trimmed: leading/trailing spaces may be intentional.
    final password = _passwordController.text;

    if (identifier.isEmpty || password.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Enter your email or phone number and password.')),
      );
      return;
    }

    setState(() {
      _isLoggingIn = true;
    });

    try {
      // ----------------------------------------------------------
      // JUMAA LOGIN — SUPABASE AUTH
      // ----------------------------------------------------------
      await _signInWithEmailOrPhone(identifier, password);

      final user = OpenNestStore.supabase.auth.currentUser;

      if (user == null) {
        throw Exception('Supabase did not return a user.');
      }

      // ============================================================

      // FCM REGISTRATION
      // Only happens after password authentication succeeds.
      try {
        await NotificationService.instance.registerCurrentDevice();
      } catch (e) {
        debugPrint('JUMAA LOGIN: Push token registration failed: $e');
      }

      debugPrint('JUMAA LOGIN: Supabase authentication successful.');
      debugPrint('JUMAA LOGIN: user=${user.id}');
      debugPrint('JUMAA LOGIN: email=${user.email}');

      // ----------------------------------------------------------
      // Determine the account role.
      //
      // Owner accounts are created with role = owner.
      // Landlord accounts are created with role = landlord.
      // ----------------------------------------------------------
      // Read the server-owned profile before routing to any account area.
      // Never trust the user-editable Auth metadata role as a fallback.
      final profile = await OpenNestStore.supabase
          .from('profiles')
          .select('role,account_status,suspension_reason')
          .eq('id', user.id)
          .maybeSingle();

      final role = profile?['role']?.toString().toLowerCase().trim();
      if (role == null || role.isEmpty) {
        await OpenNestStore.supabase.auth.signOut();
        throw Exception('Your JUMAA account role is not configured. Contact support.');
      }

      final accountStatus =
          profile?['account_status']?.toString().toLowerCase().trim() ?? 'active';
      final suspensionReason =
          profile?['suspension_reason']?.toString().trim() ?? '';

      debugPrint(
        'JUMAA LOGIN: verified profile role=$role '
        'accountStatus=$accountStatus',
      );

      // ----------------------------------------------------------
      // BLOCK SUSPENDED ACCOUNTS.
      //
      // The JUMAA Owner account is intentionally excluded because
      // it is the platform administrator and is not controlled by
      // apartment-owner suspension.
      // ----------------------------------------------------------
      if (role != 'jumaa_owner' &&
          role != 'owner' &&
          accountStatus == 'suspended') {
        debugPrint(
          'JUMAA LOGIN: BLOCKED suspended account '
          'user=${user.id} role=$role',
        );

        await OpenNestStore.supabase.auth.signOut();

        if (!mounted) return;

        final reason = suspensionReason.isNotEmpty
            ? '\nReason: $suspensionReason'
            : '';

        setState(() {
          _isLoggingIn = false;
        });

        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            duration: const Duration(seconds: 6),
            content: Text('Your JUMAA account is suspended.$reason'),
          ),
        );

        return;
      }

      // ----------------------------------------------------------
      // LANDLORD LOGIN
      // ----------------------------------------------------------
      if (role == 'landlord') {
        debugPrint('JUMAA LOGIN: Landlord account detected.');

        final landlord = await OpenNestStore.loadLandlordProfile();

        if (!mounted) return;

        if (landlord == null) {
          await OpenNestStore.supabase.auth.signOut();

          if (!mounted) return;

          throw Exception(
            'This landlord account does not have a valid landlord profile.',
          );
        }

        final prefs = await SharedPreferences.getInstance();

        await prefs.setBool('jumaa_logged_in', true);
        await prefs.setString('jumaa_logged_in_email', user.email ?? identifier);
        await prefs.setString('jumaa_logged_in_role', 'landlord');

        if (!mounted) return;

        setState(() {
          _isLoggingIn = false;
        });

        // ----------------------------------------------------------
        // FIRST LOGIN — FORCE TEMPORARY PASSWORD CHANGE
        // ----------------------------------------------------------
        if (landlord.mustResetPassword) {
          debugPrint(
            'JUMAA LOGIN: Temporary password detected. '
            'Opening password reset page.',
          );

          Navigator.pushReplacement(
            context,
            MaterialPageRoute(
              builder: (_) => LandlordResetPasswordPage(landlord: landlord),
            ),
          );

          return;
        }

        final landlordDashboard = LandlordDashboardPage(
          landlord: landlord,
          isDarkMode: Theme.of(context).brightness == Brightness.dark,
          onDarkModeChanged: (enabled) {
            final state = context.findAncestorStateOfType<_ApartmentAppState>();

            state?._setDarkMode(enabled);
          },
          onLogout: () async {
            await OpenNestStore.supabase.auth.signOut();

            if (!mounted) return;

            Navigator.pushAndRemoveUntil(
              context,
              MaterialPageRoute(builder: (_) => const JUMAAWelcomePage()),
              (route) => false,
            );
          },
        );

        await _navigateAfterLogin(landlordDashboard);

        return;
      }

      // ----------------------------------------------------------
      // TENANT LOGIN
      // ----------------------------------------------------------
      if (role == 'tenant') {
        debugPrint('JUMAA LOGIN: Tenant account detected.');

        final tenantProfile = await OpenNestStore.loadTenantProfile();

        if (!mounted) return;

        if (tenantProfile == null) {
          await OpenNestStore.supabase.auth.signOut();

          if (!mounted) return;

          throw Exception(
            'This tenant account does not have a valid tenant profile.',
          );
        }

        final prefs = await SharedPreferences.getInstance();

        await prefs.setBool('jumaa_logged_in', true);
        await prefs.setString('jumaa_logged_in_email', user.email ?? identifier);
        await prefs.setString('jumaa_logged_in_role', 'tenant');

        if (!mounted) return;

        setState(() {
          _isLoggingIn = false;
        });

        if (tenantProfile['must_reset_password'] == true) {
          Navigator.pushReplacement(
            context,
            MaterialPageRoute(
              builder: (_) => TenantResetPasswordPage(
                tenantProfile: tenantProfile,
              ),
            ),
          );
          return;
        }

        final tenantDashboard = TenantDashboardPage(
          tenantProfile: tenantProfile,
        );

        await _navigateAfterLogin(tenantDashboard);

        return;
      }

      // ----------------------------------------------------------
      // JUMAA OWNER LOGIN
      // ----------------------------------------------------------
      if (role == 'jumaa_owner') {
        debugPrint('JUMAA LOGIN: JUMAA Owner account detected.');

        if (!mounted) return;

        final prefs = await SharedPreferences.getInstance();
        await prefs.setBool('jumaa_logged_in', true);
        await prefs.setString('jumaa_logged_in_email', user.email ?? identifier);
        await prefs.setString('jumaa_logged_in_role', 'jumaa_owner');

        if (!mounted) return;

        const jumaaOwnerDashboard = JumaaOwnerDashboard();

        await _navigateAfterLogin(jumaaOwnerDashboard);

        return;
      }

      // ----------------------------------------------------------
      // PUBLIC MARKETPLACE USER LOGIN
      //
      // Public users can sign in to keep their account session and
      // contact a property's assigned landlord through the marketplace.
      // The database messaging permissions explicitly support these
      // roles, so route them to the existing public marketplace page.
      // ----------------------------------------------------------
      if (role == 'user' || role == 'public' || role == 'customer') {
        debugPrint('JUMAA LOGIN: Public marketplace user detected.');

        final prefs = await SharedPreferences.getInstance();
        await prefs.setBool('jumaa_logged_in', true);
        await prefs.setString(
          'jumaa_logged_in_email',
          user.email ?? identifier,
        );
        await prefs.setString('jumaa_logged_in_role', role);

        await _navigateAfterLogin(const PublicUserPage());
        return;
      }

      // ----------------------------------------------------------
      // PROPERTY OWNER LOGIN
      // ----------------------------------------------------------
      if (role == 'owner') {
        debugPrint('JUMAA LOGIN: Owner account detected.');

        await OpenNestStore.loadOwners();

        if (!mounted) return;

        final prefs = await SharedPreferences.getInstance();

        await prefs.setBool('jumaa_logged_in', true);
        await prefs.setString('jumaa_logged_in_email', user.email ?? identifier);
        await prefs.setString('jumaa_logged_in_role', 'owner');

        if (!mounted) return;

        setState(() {
          _isLoggingIn = false;
        });

        final ownerDashboard = DashboardPage(
          isDarkMode: Theme.of(context).brightness == Brightness.dark,
          onDarkModeChanged: (enabled) {
            final state = context.findAncestorStateOfType<_ApartmentAppState>();

            state?._setDarkMode(enabled);
          },
        );

        await _navigateAfterLogin(ownerDashboard);

        return;
      }

      // ----------------------------------------------------------
      // UNKNOWN ROLE
      // ----------------------------------------------------------
      await OpenNestStore.supabase.auth.signOut();

      throw Exception(
        'This account is not registered as a JUMAA owner or landlord account.',
      );
    } on AuthException catch (e) {
      await OpenNestStore.supabase.auth.signOut();
      if (!mounted) return;

      setState(() {
        _isLoggingIn = false;
      });

      debugPrint('JUMAA LOGIN ERROR: ${e.message}');

      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            e.message.isNotEmpty ? e.message : 'Invalid email or password.',
          ),
          behavior: SnackBarBehavior.floating,
        ),
      );
    } catch (e) {
      await OpenNestStore.supabase.auth.signOut();
      if (!mounted) return;

      setState(() {
        _isLoggingIn = false;
      });

      debugPrint('JUMAA LOGIN ERROR: $e');

      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(e.toString().replaceFirst('Exception: ', '')),
          behavior: SnackBarBehavior.floating,
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xFFF7F9F8),
      appBar: AppBar(
        title: const Text('Login'),
        backgroundColor: Colors.transparent,
        elevation: 0,
      ),
      body: ListView(
        padding: const EdgeInsets.all(24),
        children: [
          const SizedBox(height: 25),

          Container(
            width: 75,
            height: 75,
            decoration: BoxDecoration(
              color: const Color(0xFF0B3D2E),
              borderRadius: BorderRadius.circular(22),
            ),
            child: const Icon(
              Icons.home_work_rounded,
              color: Colors.white,
              size: 38,
            ),
          ),

          const SizedBox(height: 25),

          const Text(
            'Welcome back',
            style: TextStyle(
              fontSize: 30,
              fontWeight: FontWeight.w800,
              color: Color(0xFF0B3D2E),
            ),
          ),

          const SizedBox(height: 8),

          const Text(
            'Login to your JUMAA account.',
            style: TextStyle(color: Colors.black54, fontSize: 15),
          ),

          const SizedBox(height: 35),

          TextField(
            controller: _emailController,
            keyboardType: TextInputType.text,
            autocorrect: false,
            style: const TextStyle(color: Colors.black, fontSize: 16),
            decoration: InputDecoration(
              labelText: 'Email or phone number',
              hintText: 'Enter your registered email or phone number',
              prefixIcon: const Icon(Icons.email_outlined),
              filled: true,
              fillColor: Colors.white,
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(16),
                borderSide: BorderSide.none,
              ),
            ),
          ),

          const SizedBox(height: 15),

          TextField(
            controller: _passwordController,
            obscureText: _obscurePassword,
            style: const TextStyle(color: Colors.black, fontSize: 16),
            decoration: InputDecoration(
              labelText: 'Password',
              prefixIcon: const Icon(Icons.lock_outline),
              suffixIcon: IconButton(
                onPressed: () {
                  setState(() {
                    _obscurePassword = !_obscurePassword;
                  });
                },
                icon: Icon(
                  _obscurePassword
                      ? Icons.visibility_outlined
                      : Icons.visibility_off_outlined,
                ),
              ),
              filled: true,
              fillColor: Colors.white,
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(16),
                borderSide: BorderSide.none,
              ),
            ),
          ),

          const SizedBox(height: 12),

          Align(
            alignment: Alignment.centerRight,
            child: TextButton(
              onPressed: _forgotPassword,
              child: const Text('Forgot password?'),
            ),
          ),

          const SizedBox(height: 10),

          SizedBox(
            height: 55,
            child: ElevatedButton(
              onPressed: _isLoggingIn ? null : _login,
              style: ElevatedButton.styleFrom(
                backgroundColor: const Color(0xFF0B3D2E),
                foregroundColor: Colors.white,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(17),
                ),
              ),
              child: _isLoggingIn
                  ? const SizedBox(
                      width: 23,
                      height: 23,
                      child: CircularProgressIndicator(
                        strokeWidth: 2.5,
                        color: Colors.white,
                      ),
                    )
                  : const Text(
                      'LOGIN',
                      style: TextStyle(fontWeight: FontWeight.bold),
                    ),
            ),
          ),

          const SizedBox(height: 22),

          TextButton(
            onPressed: () {
              Navigator.pop(context);
            },
            child: const Text('Create an account'),
          ),
        ],
      ),
    );
  }
}

// ============================================================
// JUMAA - SECURE PASSWORD RESET
// ============================================================

class JUMAAPasswordResetService {
  static const String _functionUrl =
      'https://pdezijwjfqyulkkuhoun.supabase.co/functions/v1/reset-jumaa-owner-password';

  static Future<Map<String, dynamic>> _call(Map<String, dynamic> body) async {
    try {
      final response = await http.post(
        Uri.parse(_functionUrl),
        headers: {'Content-Type': 'application/json'},
        body: jsonEncode(body),
      );

      // Never log password-reset responses: verification responses may
      // contain short-lived reset credentials.
      debugPrint('PASSWORD RESET: HTTP ${response.statusCode}');

      Map<String, dynamic> data;

      try {
        data = jsonDecode(response.body) as Map<String, dynamic>;
      } catch (_) {
        return {
          'success': false,
          'error': 'Invalid response from password reset service.',
        };
      }

      if (response.statusCode >= 200 && response.statusCode < 300) {
        return data;
      }

      return {
        'success': false,
        'error': data['error']?.toString() ?? 'Password reset request failed.',
      };
    } catch (e) {
      debugPrint('PASSWORD RESET: request could not be completed.');

      return {
        'success': false,
        'error': 'Unable to connect to the password reset service.',
      };
    }
  }

  static Future<Map<String, dynamic>> requestCode({required String email}) {
    return _call({
      'action': 'request_code',
      'email': email.trim().toLowerCase(),
    });
  }

  static Future<Map<String, dynamic>> verifyCode({
    required String email,
    required String code,
  }) {
    return _call({
      'action': 'verify_code',
      'email': email.trim().toLowerCase(),
      'code': code.trim(),
    });
  }

  static Future<Map<String, dynamic>> resetPassword({
    required String resetToken,
    required String newPassword,
  }) {
    return _call({
      'action': 'reset_password',
      'reset_token': resetToken,
      'new_password': newPassword,
    });
  }
}

// ============================================================
// JUMAA - FORGOT PASSWORD
// ============================================================

class JUMAAForgotPasswordPage extends StatefulWidget {
  const JUMAAForgotPasswordPage({super.key});

  @override
  State<JUMAAForgotPasswordPage> createState() =>
      _JUMAAForgotPasswordPageState();
}

class _JUMAAForgotPasswordPageState extends State<JUMAAForgotPasswordPage> {
  final _emailController = TextEditingController();

  bool _loading = false;

  @override
  void dispose() {
    _emailController.dispose();
    super.dispose();
  }

  Future<void> _sendCode() async {
    final email = _emailController.text.trim().toLowerCase();

    if (email.isEmpty || !email.contains('@')) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Enter a valid email address.')),
      );
      return;
    }

    setState(() {
      _loading = true;
    });

    final result = await JUMAAPasswordResetService.requestCode(email: email);

    if (!mounted) return;

    setState(() {
      _loading = false;
    });

    if (result['success'] != true) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            result['error']?.toString() ??
                'We could not process your request. Please try again.',
          ),
          behavior: SnackBarBehavior.floating,
        ),
      );
      return;
    }

    Navigator.push(
      context,
      MaterialPageRoute(builder: (_) => JUMAAVerifyCodePage(email: email)),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xFFF7F9F8),
      appBar: AppBar(
        title: const Text('Reset Password'),
        backgroundColor: Colors.transparent,
        elevation: 0,
      ),
      body: ListView(
        padding: const EdgeInsets.all(24),
        children: [
          const SizedBox(height: 30),

          const Icon(
            Icons.lock_reset_rounded,
            size: 70,
            color: Color(0xFF0B3D2E),
          ),

          const SizedBox(height: 25),

          const Text(
            'Forgot your password?',
            textAlign: TextAlign.center,
            style: TextStyle(
              fontSize: 27,
              fontWeight: FontWeight.w800,
              color: Color(0xFF0B3D2E),
            ),
          ),

          const SizedBox(height: 10),

          const Text(
            'Enter your JUMAA email address and we will send you a verification code.',
            textAlign: TextAlign.center,
            style: TextStyle(color: Colors.black54, height: 1.4),
          ),

          const SizedBox(height: 30),

          TextField(
            controller: _emailController,
            keyboardType: TextInputType.emailAddress,
            autocorrect: false,
            style: const TextStyle(color: Colors.black, fontSize: 16),
            decoration: InputDecoration(
              labelText: 'Email address',
              prefixIcon: const Icon(Icons.email_outlined),
              filled: true,
              fillColor: Colors.white,
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(16),
                borderSide: BorderSide.none,
              ),
            ),
          ),

          const SizedBox(height: 22),

          SizedBox(
            height: 55,
            child: ElevatedButton(
              onPressed: _loading ? null : _sendCode,
              style: ElevatedButton.styleFrom(
                backgroundColor: const Color(0xFF0B3D2E),
                foregroundColor: Colors.white,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(17),
                ),
              ),
              child: _loading
                  ? const SizedBox(
                      height: 24,
                      width: 24,
                      child: CircularProgressIndicator(
                        color: Colors.white,
                        strokeWidth: 2.5,
                      ),
                    )
                  : const Text(
                      'SEND VERIFICATION CODE',
                      style: TextStyle(fontWeight: FontWeight.bold),
                    ),
            ),
          ),

          const SizedBox(height: 18),

          const Text(
            'If an account exists for this email, a verification code will be sent.',
            textAlign: TextAlign.center,
            style: TextStyle(color: Colors.black45, fontSize: 12, height: 1.4),
          ),
        ],
      ),
    );
  }
}

// ============================================================
// JUMAA - VERIFY RESET CODE
// ============================================================

class JUMAAVerifyCodePage extends StatefulWidget {
  const JUMAAVerifyCodePage({super.key, required this.email});

  final String email;

  @override
  State<JUMAAVerifyCodePage> createState() => _JUMAAVerifyCodePageState();
}

class _JUMAAVerifyCodePageState extends State<JUMAAVerifyCodePage> {
  final _codeController = TextEditingController();

  bool _verifying = false;

  @override
  void dispose() {
    _codeController.dispose();
    super.dispose();
  }

  Future<void> _verify() async {
    final code = _codeController.text.trim();

    if (!RegExp(r'^\d{5}$').hasMatch(code)) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Enter the 5-digit verification code.'),
          behavior: SnackBarBehavior.floating,
        ),
      );
      return;
    }

    setState(() {
      _verifying = true;
    });

    final result = await JUMAAPasswordResetService.verifyCode(
      email: widget.email,
      code: code,
    );

    if (!mounted) return;

    setState(() {
      _verifying = false;
    });

    if (result['success'] != true) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            result['error']?.toString() ?? 'Invalid verification code.',
          ),
          behavior: SnackBarBehavior.floating,
        ),
      );
      return;
    }

    final resetToken = result['reset_token']?.toString();

    if (resetToken == null || resetToken.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'Verification succeeded, but the reset session could not be created.',
          ),
          behavior: SnackBarBehavior.floating,
        ),
      );
      return;
    }

    Navigator.pushReplacement(
      context,
      MaterialPageRoute(
        builder: (_) => JUMAACreateNewPasswordPage(
          email: widget.email,
          resetToken: resetToken,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xFFF7F9F8),
      appBar: AppBar(
        title: const Text('Verify Email'),
        backgroundColor: Colors.transparent,
        elevation: 0,
      ),
      body: ListView(
        padding: const EdgeInsets.all(24),
        children: [
          const SizedBox(height: 25),

          const Icon(
            Icons.mark_email_read_outlined,
            size: 70,
            color: Color(0xFF0B3D2E),
          ),

          const SizedBox(height: 22),

          const Text(
            'Check your email',
            textAlign: TextAlign.center,
            style: TextStyle(
              fontSize: 28,
              fontWeight: FontWeight.w800,
              color: Color(0xFF0B3D2E),
            ),
          ),

          const SizedBox(height: 10),

          Text(
            'Enter the 5-digit verification code sent to ${widget.email}.',
            textAlign: TextAlign.center,
            style: const TextStyle(color: Colors.black54, height: 1.4),
          ),

          const SizedBox(height: 30),

          Container(
            padding: const EdgeInsets.all(18),
            decoration: BoxDecoration(
              color: const Color(0xFFE8F3EF),
              borderRadius: BorderRadius.circular(18),
            ),
            child: const Column(
              children: [
                Icon(
                  Icons.security_rounded,
                  size: 38,
                  color: Color(0xFF0B3D2E),
                ),
                SizedBox(height: 10),
                Text(
                  'A verification code has been sent to your email.',
                  textAlign: TextAlign.center,
                  style: TextStyle(color: Color(0xFF285548)),
                ),
                SizedBox(height: 6),
                Text(
                  'The code expires in 10 minutes.',
                  textAlign: TextAlign.center,
                  style: TextStyle(color: Colors.black54, fontSize: 12),
                ),
              ],
            ),
          ),

          const SizedBox(height: 25),

          TextField(
            controller: _codeController,
            keyboardType: TextInputType.number,
            maxLength: 5,
            textAlign: TextAlign.center,
            autocorrect: false,
            style: const TextStyle(
              color: Colors.black,
              fontSize: 24,
              fontWeight: FontWeight.w700,
              letterSpacing: 5,
            ),
            cursorColor: const Color(0xFF0B3D2E),
            decoration: InputDecoration(
              labelText: 'Verification code',
              prefixIcon: const Icon(Icons.pin_outlined),
              filled: true,
              fillColor: Colors.white,
              counterText: '',
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(16),
                borderSide: BorderSide.none,
              ),
            ),
          ),

          const SizedBox(height: 20),

          SizedBox(
            height: 55,
            child: ElevatedButton(
              onPressed: _verifying ? null : _verify,
              style: ElevatedButton.styleFrom(
                backgroundColor: const Color(0xFF0B3D2E),
                foregroundColor: Colors.white,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(17),
                ),
              ),
              child: _verifying
                  ? const SizedBox(
                      height: 24,
                      width: 24,
                      child: CircularProgressIndicator(
                        color: Colors.white,
                        strokeWidth: 2.5,
                      ),
                    )
                  : const Text(
                      'VERIFY CODE',
                      style: TextStyle(fontWeight: FontWeight.bold),
                    ),
            ),
          ),
        ],
      ),
    );
  }
}

// ============================================================
// JUMAA - CREATE NEW PASSWORD
// ============================================================

class JUMAACreateNewPasswordPage extends StatefulWidget {
  const JUMAACreateNewPasswordPage({
    super.key,
    required this.email,
    required this.resetToken,
  });

  final String email;
  final String resetToken;

  @override
  State<JUMAACreateNewPasswordPage> createState() =>
      _JUMAACreateNewPasswordPageState();
}

class _JUMAACreateNewPasswordPageState
    extends State<JUMAACreateNewPasswordPage> {
  final _passwordController = TextEditingController();
  final _confirmController = TextEditingController();

  bool _obscurePassword = true;
  bool _obscureConfirm = true;
  bool _saving = false;

  @override
  void dispose() {
    _passwordController.dispose();
    _confirmController.dispose();
    super.dispose();
  }

  Future<void> _resetPassword() async {
    final password = _passwordController.text;
    final confirm = _confirmController.text;

    if (password.length < 8) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Password must be at least 8 characters.'),
          behavior: SnackBarBehavior.floating,
        ),
      );
      return;
    }

    if (password != confirm) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Passwords do not match.'),
          behavior: SnackBarBehavior.floating,
        ),
      );
      return;
    }

    setState(() {
      _saving = true;
    });

    final result = await JUMAAPasswordResetService.resetPassword(
      resetToken: widget.resetToken,
      newPassword: password,
    );

    if (!mounted) return;

    setState(() {
      _saving = false;
    });

    if (result['success'] != true) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            result['error']?.toString() ?? 'Could not reset your password.',
          ),
          behavior: SnackBarBehavior.floating,
        ),
      );
      return;
    }

    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(
        content: Text(
          'Password reset successfully. Please log in with your new password.',
        ),
        behavior: SnackBarBehavior.floating,
      ),
    );

    await Future.delayed(const Duration(milliseconds: 900));

    if (!mounted) return;

    Navigator.pushAndRemoveUntil(
      context,
      MaterialPageRoute(builder: (_) => const JUMAALoginPage()),
      (route) => false,
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xFFF7F9F8),
      appBar: AppBar(
        title: const Text('Create New Password'),
        backgroundColor: Colors.transparent,
        elevation: 0,
      ),
      body: ListView(
        padding: const EdgeInsets.all(24),
        children: [
          const SizedBox(height: 30),

          const Icon(
            Icons.password_rounded,
            size: 70,
            color: Color(0xFF0B3D2E),
          ),

          const SizedBox(height: 22),

          const Text(
            'Create a new password',
            textAlign: TextAlign.center,
            style: TextStyle(
              fontSize: 27,
              fontWeight: FontWeight.w800,
              color: Color(0xFF0B3D2E),
            ),
          ),

          const SizedBox(height: 10),

          const Text(
            'Choose a strong password for your JUMAA account.',
            textAlign: TextAlign.center,
            style: TextStyle(color: Colors.black54),
          ),

          const SizedBox(height: 30),

          TextField(
            controller: _passwordController,
            obscureText: _obscurePassword,
            style: const TextStyle(color: Colors.black, fontSize: 16),
            cursorColor: const Color(0xFF0B3D2E),
            decoration: InputDecoration(
              labelText: 'New password',
              prefixIcon: const Icon(Icons.lock_outline),
              suffixIcon: IconButton(
                onPressed: () {
                  setState(() {
                    _obscurePassword = !_obscurePassword;
                  });
                },
                icon: Icon(
                  _obscurePassword
                      ? Icons.visibility_outlined
                      : Icons.visibility_off_outlined,
                ),
              ),
              filled: true,
              fillColor: Colors.white,
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(16),
                borderSide: BorderSide.none,
              ),
            ),
          ),

          const SizedBox(height: 15),

          TextField(
            controller: _confirmController,
            obscureText: _obscureConfirm,
            style: const TextStyle(color: Colors.black, fontSize: 16),
            decoration: InputDecoration(
              labelText: 'Confirm new password',
              prefixIcon: const Icon(Icons.lock_reset_outlined),
              suffixIcon: IconButton(
                onPressed: () {
                  setState(() {
                    _obscureConfirm = !_obscureConfirm;
                  });
                },
                icon: Icon(
                  _obscureConfirm
                      ? Icons.visibility_outlined
                      : Icons.visibility_off_outlined,
                ),
              ),
              filled: true,
              fillColor: Colors.white,
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(16),
                borderSide: BorderSide.none,
              ),
            ),
          ),

          const SizedBox(height: 12),

          const Text(
            'Use at least 8 characters. Do not reuse an old password.',
            textAlign: TextAlign.center,
            style: TextStyle(color: Colors.black45, fontSize: 12),
          ),

          const SizedBox(height: 25),

          SizedBox(
            height: 55,
            child: ElevatedButton(
              onPressed: _saving ? null : _resetPassword,
              style: ElevatedButton.styleFrom(
                backgroundColor: const Color(0xFF0B3D2E),
                foregroundColor: Colors.white,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(17),
                ),
              ),
              child: _saving
                  ? const SizedBox(
                      height: 24,
                      width: 24,
                      child: CircularProgressIndicator(
                        color: Colors.white,
                        strokeWidth: 2.5,
                      ),
                    )
                  : const Text(
                      'RESET PASSWORD',
                      style: TextStyle(fontWeight: FontWeight.bold),
                    ),
            ),
          ),
        ],
      ),
    );
  }
}

class ChatListScreen extends StatefulWidget {
  final Map<String, dynamic>? tenantProfile;
  final String? landlordId;
  final String? landlordName;
  final String? propertyId;
  final String? propertyName;

  const ChatListScreen({
    super.key,
    this.tenantProfile,
    this.landlordId,
    this.landlordName,
    this.propertyId,
    this.propertyName,
  });

  @override
  State<ChatListScreen> createState() => _ChatListScreenState();
}

class _ChatListScreenState extends State<ChatListScreen> {
  bool _loading = true;
  bool _creatingChat = false;

  // Used by the owner messaging flow.
  String? _ownerPropertyId;

  final List<Map<String, dynamic>> _contacts = [];
  final List<Map<String, dynamic>> _conversations = [];
  RealtimeChannel? _inboxChannel;
  bool _refreshingInbox = false;

  String get _currentUserId =>
      OpenNestStore.supabase.auth.currentUser?.id ?? '';

  String get _propertyId {
    final suppliedPropertyId = widget.propertyId?.trim() ?? '';
    if (suppliedPropertyId.isNotEmpty) return suppliedPropertyId;

    final tenantPropertyId =
        widget.tenantProfile?['property_id']?.toString().trim() ?? '';
    if (tenantPropertyId.isNotEmpty) return tenantPropertyId;

    return _ownerPropertyId ?? '';
  }

  @override
  void initState() {
    super.initState();
    unawaited(_initializeMessaging());
  }

  Future<void> _initializeMessaging() async {
    await _loadMessagingData();
    _subscribeToInboxUpdates();
  }

  void _subscribeToInboxUpdates() {
    if (_currentUserId.isEmpty) return;
    _inboxChannel = OpenNestStore.supabase
        .channel('jumaa_inbox_$_currentUserId')
        .onPostgresChanges(
          event: PostgresChangeEvent.insert,
          schema: 'public',
          table: 'messages',
          callback: (payload) {
            final row = payload.newRecord;
            if (row['receiver_id']?.toString() == _currentUserId) {
              unawaited(_markMessageDelivered(row['id']?.toString() ?? ''));
            }
            if (row['sender_id']?.toString() == _currentUserId ||
                row['receiver_id']?.toString() == _currentUserId) {
              unawaited(_refreshInbox());
            }
          },
        )
        .onPostgresChanges(
          event: PostgresChangeEvent.update,
          schema: 'public',
          table: 'messages',
          callback: (payload) {
            final row = payload.newRecord;
            if (row['sender_id']?.toString() == _currentUserId ||
                row['receiver_id']?.toString() == _currentUserId) {
              unawaited(_refreshInbox());
            }
          },
        )
        .subscribe();
  }

  Future<void> _markMessageDelivered(String messageId) async {
    if (messageId.isEmpty || _currentUserId.isEmpty) return;
    try {
      await OpenNestStore.supabase
          .from('messages')
          .update({
            'status': 'delivered',
            'delivered_at': DateTime.now().toUtc().toIso8601String(),
          })
          .eq('id', messageId)
          .eq('receiver_id', _currentUserId)
          .eq('status', 'sent');
    } catch (e) {
      debugPrint('JUMAA INBOX DELIVERY RECEIPT ERROR: $e');
    }
  }

  Future<void> _refreshInbox() async {
    if (!mounted || _refreshingInbox) return;
    _refreshingInbox = true;
    try {
      await _loadMessagingData();
    } finally {
      _refreshingInbox = false;
    }
  }

  Future<void> _loadMessagingData() async {
    if (_currentUserId.isEmpty) {
      if (mounted) {
        setState(() => _loading = false);
      }
      return;
    }

    try {
      _contacts.clear();
      _conversations.clear();

      final user = OpenNestStore.supabase.auth.currentUser;

      if (user == null) {
        throw Exception('Your session has expired. Please log in again.');
      }

      // Database profile is authoritative. Auth user_metadata is client-editable
      // and must never decide which messaging directory a user can see.
      final profile = await OpenNestStore.supabase
          .from('profiles')
          .select('role')
          .eq('id', user.id)
          .maybeSingle();

      final role = profile?['role']?.toString().trim().toLowerCase() ?? '';

      debugPrint('MESSAGING: current user = $_currentUserId');
      debugPrint('MESSAGING: verified database role = $role');

      if (role.isEmpty) {
        throw Exception('Your account role could not be verified.');
      }

      /*
       * OWNER MESSAGING
       *
       * A property owner can only chat with landlords assigned
       * to the owner's own properties.
       *
       * Owners do NOT see:
       * - tenants
       * - other owners
       * - JUMAA owner/admin
       */
      if (role == 'owner') {
        debugPrint('OWNER MESSAGES: loading owner landlords...');

        final propertyRows = await OpenNestStore.supabase
            .from('properties')
            .select('id, name, landlord_id')
            .eq('owner_id', _currentUserId);

        final properties = List<Map<String, dynamic>>.from(propertyRows);

        debugPrint(
          'OWNER MESSAGES: found ${properties.length} owned properties',
        );

        if (properties.isNotEmpty) {
          _ownerPropertyId = properties.first['id']?.toString();

          // Use the same database-approved contact directory as every other
          // role so stale landlord assignments are never shown as chat targets.
          for (final property in properties) {
            final propertyId = property['id']?.toString() ?? '';
            if (propertyId.isEmpty) continue;

            final propertyName = property['name']?.toString() ?? 'Property';
            final response = await OpenNestStore.supabase.rpc(
              'get_messaging_contacts',
              params: {'p_property_id': propertyId},
            );

            for (final row in response) {
              final contact = Map<String, dynamic>.from(row);
              final profileId = contact['profile_id']?.toString() ?? '';
              final contactRole =
                  contact['role']?.toString().trim().toLowerCase() ?? '';

              if (profileId.isEmpty ||
                  profileId == _currentUserId ||
                  contactRole != 'landlord' ||
                  contact['can_chat'] != true) {
                continue;
              }

              _contacts.add({
                'id': profileId,
                'profile_id': profileId,
                'name': contact['display_name']?.toString() ?? 'Landlord',
                'email': '',
                'phone': '',
                'type': 'landlord',
                'unit_id': '',
                'tenant_id': '',
                'property_id': propertyId,
                'property_name': propertyName,
                'can_chat': true,
              });
            }
          }
        }

        debugPrint(
          'OWNER MESSAGES: loaded '
          '${_contacts.length} landlord contact(s)',
        );

        if (!mounted) return;

        await _loadExistingConversations();

        if (!mounted) return;
        setState(() {
          _loading = false;
        });

        return;
      }

      /*
       * TENANT / OTHER USER MESSAGING
       *
       * Keep the existing secure messaging directory.
       */
      if (_propertyId.isEmpty) {
        debugPrint('MESSAGING: property ID is empty for non-owner user');

        if (mounted) {
          setState(() => _loading = false);
        }

        return;
      }

      debugPrint('MESSAGING: property = $_propertyId');

      final response = await OpenNestStore.supabase.rpc(
        'get_messaging_contacts',
        params: {'p_property_id': _propertyId},
      );

      debugPrint('MESSAGING: secure contacts response = $response');

      for (final row in response) {
        final contact = Map<String, dynamic>.from(row);

        final profileId = contact['profile_id']?.toString() ?? '';

        if (profileId.isEmpty || profileId == _currentUserId) {
          continue;
        }

        final contactRole = contact['role']?.toString().toLowerCase() ?? '';

        final canChat = contact['can_chat'] == true;

        _contacts.add({
          'id': profileId,
          'profile_id': profileId,
          'name':
              contact['display_name']?.toString() ??
              (contactRole == 'landlord'
                  ? 'Landlord'
                  : contactRole == 'owner'
                  ? 'Owner'
                  : 'Tenant'),
          'email': '',
          'type': contactRole,
          'unit_id': '',
          'tenant_id': '',
          'can_chat': canChat,
          'property_id': _propertyId,
        });
      }

      debugPrint(
        'MESSAGING: loaded '
        '${_contacts.length} secure contacts',
      );

      await _loadExistingConversations();

      if (!mounted) return;

      setState(() {
        _loading = false;
      });
    } catch (e, stackTrace) {
      debugPrint('MESSAGING LOAD ERROR: $e');
      debugPrint('MESSAGING LOAD STACK: $stackTrace');

      if (!mounted) return;

      setState(() => _loading = false);

      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text('Could not load messages: $e')));
    }
  }

  Future<void> _loadExistingConversations() async {
    final propertyIds = _contacts
        .map((contact) => contact['property_id']?.toString() ?? '')
        .where((id) => id.isNotEmpty)
        .toSet()
        .toList();

    if (_currentUserId.isEmpty || propertyIds.isEmpty) {
      return;
    }

    try {
      final participantRows = await OpenNestStore.supabase
          .from('conversation_participants')
          .select('conversation_id, profile_id, joined_at')
          .eq('profile_id', _currentUserId);

      if (participantRows.isEmpty) {
        return;
      }

      final conversationIds = participantRows
          .map((row) => row['conversation_id']?.toString())
          .whereType<String>()
          .toSet()
          .toList();

      for (final conversationId in conversationIds) {
        final conversation = await OpenNestStore.supabase
            .from('conversations')
            .select('id, property_id, unit_id, created_at')
            .eq('id', conversationId)
            .inFilter('property_id', propertyIds)
            .maybeSingle();

        if (conversation == null) {
          continue;
        }

        final participants = await OpenNestStore.supabase
            .from('conversation_participants')
            .select('profile_id')
            .eq('conversation_id', conversationId);

        final otherIds = participants
            .map((row) => row['profile_id']?.toString())
            .whereType<String>()
            .where((id) => id != _currentUserId)
            .toList();

        // This inbox is for direct one-to-one conversations only.
        if (otherIds.length != 1) {
          continue;
        }

        final otherId = otherIds.single;

        final conversationPropertyId =
            conversation['property_id']?.toString() ?? '';
        final contact = _contacts.cast<Map<String, dynamic>?>().firstWhere(
          (item) =>
              item?['id']?.toString() == otherId &&
              item?['property_id']?.toString() == conversationPropertyId,
          orElse: () => null,
        );

        /*
         * Only display conversations with permitted contacts.
         * This automatically prevents tenant access to JUMAA owner/admin
         * accounts because they are never added to _contacts.
         */
        if (contact == null) {
          continue;
        }

        final latestMessage = await OpenNestStore.supabase
            .from('messages')
            .select('id, sender_id, receiver_id, message, status, created_at')
            .eq('conversation_id', conversationId)
            .order('created_at', ascending: false)
            .limit(1)
            .maybeSingle();

        final unreadMessages = await OpenNestStore.supabase
            .from('messages')
            .select('id')
            .eq('conversation_id', conversationId)
            .eq('receiver_id', _currentUserId)
            .inFilter('status', ['sent', 'delivered'])
            .limit(1);

        _conversations.add({
          'conversation_id': conversationId,
          'contact': contact,
          'property_id': conversationPropertyId,
          'latest_message': latestMessage,
          'has_unread': unreadMessages.isNotEmpty,
          'created_at': conversation['created_at'],
        });
      }

      _conversations.sort((a, b) {
        final aMessage = a['latest_message'];
        final bMessage = b['latest_message'];

        final aDate =
            DateTime.tryParse(aMessage?['created_at']?.toString() ?? '') ??
            DateTime.tryParse(a['created_at']?.toString() ?? '') ??
            DateTime(1970);

        final bDate =
            DateTime.tryParse(bMessage?['created_at']?.toString() ?? '') ??
            DateTime.tryParse(b['created_at']?.toString() ?? '') ??
            DateTime(1970);

        return bDate.compareTo(aDate);
      });
    } catch (e) {
      debugPrint('TENANT CONVERSATIONS LOAD ERROR: $e');
    }
  }

  Future<String?> _getOrCreateConversation(Map<String, dynamic> contact) async {
    final receiverId = contact['id']?.toString() ?? '';
    final propertyId = contact['property_id']?.toString() ?? _propertyId;

    if (_currentUserId.isEmpty || receiverId.isEmpty || propertyId.isEmpty) {
      return null;
    }

    debugPrint('===== CHAT RPC =====');
    debugPrint('Current user: $_currentUserId');
    debugPrint('Property: $propertyId');
    debugPrint('Receiver: $receiverId');
    debugPrint('===================');

    final response = await OpenNestStore.supabase.rpc(
      'get_or_create_apartment_conversation',
      params: {'p_property_id': propertyId, 'p_receiver_id': receiverId},
    );

    final conversationId = response?.toString();

    if (conversationId == null || conversationId.isEmpty) {
      return null;
    }

    debugPrint('CHAT: conversation ready = $conversationId');

    return conversationId;
  }

  Future<void> _openContact(Map<String, dynamic> contact) async {
    if (_creatingChat) return;

    setState(() {
      _creatingChat = true;
    });

    try {
      final conversationId = await _getOrCreateConversation(contact);

      if (!mounted) return;

      if (conversationId == null) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Could not create this conversation.')),
        );
        return;
      }

      await Navigator.of(context).push(
        MaterialPageRoute(
          builder: (_) => TenantChatConversationScreen(
            conversationId: conversationId,
            currentUserId: _currentUserId,
            contact: contact,
            propertyId: contact['property_id']?.toString() ?? _propertyId,
          ),
        ),
      );

      await _loadMessagingData();
    } catch (e) {
      debugPrint('TENANT OPEN CHAT ERROR: $e');

      if (!mounted) return;

      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text('Could not open chat: $e')));
    } finally {
      if (mounted) {
        setState(() {
          _creatingChat = false;
        });
      }
    }
  }

  Widget _contactAvatar(Map<String, dynamic> contact, {double radius = 25}) {
    final type = contact['type']?.toString().toLowerCase() ?? 'tenant';

    final isLandlord = type == 'landlord';
    final isOwner = type == 'owner';

    return CircleAvatar(
      radius: radius,
      backgroundColor: isOwner
          ? const Color(0xFF6A1B9A)
          : isLandlord
          ? const Color(0xFF075E54)
          : const Color(0xFF128C7E),
      child: Icon(
        isOwner
            ? Icons.admin_panel_settings_outlined
            : isLandlord
            ? Icons.home_work_outlined
            : Icons.person_outline,
        color: Colors.white,
        size: radius,
      ),
    );
  }

  String _formatTime(dynamic value) {
    final date = DateTime.tryParse(value?.toString() ?? '');

    if (date == null) return '';

    final local = date.toLocal();

    return '${local.hour.toString().padLeft(2, '0')}:'
        '${local.minute.toString().padLeft(2, '0')}';
  }

  @override
  void dispose() {
    final channel = _inboxChannel;
    if (channel != null) {
      unawaited(OpenNestStore.supabase.removeChannel(channel));
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.white,
      appBar: AppBar(
        elevation: 0,
        backgroundColor: const Color(0xFF075E54),
        foregroundColor: Colors.white,
        title: const Text(
          'Messages',
          style: TextStyle(fontWeight: FontWeight.bold),
        ),
        actions: [
          IconButton(
            tooltip: 'Refresh',
            icon: const Icon(Icons.refresh),
            onPressed: _loadMessagingData,
          ),
        ],
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : RefreshIndicator(
              onRefresh: _loadMessagingData,
              child: _contacts.isEmpty
                  ? _buildEmptyMessages()
                  : ListView(
                      physics: const AlwaysScrollableScrollPhysics(),
                      padding: const EdgeInsets.only(bottom: 20),
                      children: [
                        const Padding(
                          padding: EdgeInsets.fromLTRB(18, 20, 18, 10),
                          child: Text(
                            'Apartment members',
                            style: TextStyle(
                              fontSize: 18,
                              fontWeight: FontWeight.bold,
                            ),
                          ),
                        ),

                        ..._contacts.map((contact) {
                          final conversation = _conversations
                              .cast<Map<String, dynamic>?>()
                              .firstWhere(
                                (item) =>
                                    item?['contact']?['id']?.toString() ==
                                        contact['id']?.toString() &&
                                    item?['property_id']?.toString() ==
                                        contact['property_id']?.toString(),
                                orElse: () => null,
                              );

                          final latestMessage = conversation?['latest_message'];

                          final hasMessage = latestMessage != null;
                          final hasUnread =
                              conversation?['has_unread'] == true;

                          final canChat = contact['can_chat'] == true;

                          final type =
                              contact['type']?.toString().toLowerCase() ??
                              'tenant';

                          final roleLabel = type == 'landlord'
                              ? 'Landlord'
                              : type == 'owner'
                              ? 'Owner'
                              : 'Tenant';

                          final propertyName =
                              contact['property_name']?.toString() ?? '';
                          final latestText =
                              latestMessage?['message']?.toString() ?? 'Message';
                          final subtitle = hasMessage
                              ? propertyName.isNotEmpty
                                  ? '$propertyName · $latestText'
                                  : latestText
                              : canChat
                                  ? propertyName.isNotEmpty
                                      ? 'Property · $propertyName'
                                      : 'Tap to start chatting'
                                  : 'Messaging unavailable';

                          return Column(
                            children: [
                              ListTile(
                                contentPadding: const EdgeInsets.symmetric(
                                  horizontal: 18,
                                  vertical: 7,
                                ),
                                leading: Opacity(
                                  opacity: canChat ? 1.0 : 0.55,
                                  child: _contactAvatar(contact, radius: 28),
                                ),
                                title: Row(
                                  children: [
                                    Expanded(
                                      child: Text(
                                        contact['name']?.toString() ?? 'Member',
                                        style: TextStyle(
                                          fontWeight: FontWeight.w700,
                                          fontSize: 16,
                                          color: canChat
                                              ? Colors.black87
                                              : Colors.grey.shade600,
                                        ),
                                      ),
                                    ),
                                    if (hasMessage)
                                      Text(
                                        _formatTime(
                                          latestMessage['created_at'],
                                        ),
                                        style: TextStyle(
                                          fontSize: 11,
                                          color: Colors.grey.shade600,
                                        ),
                                      ),
                                  ],
                                ),
                                subtitle: Padding(
                                  padding: const EdgeInsets.only(top: 5),
                                  child: Row(
                                    children: [
                                      Expanded(
                                        child: Text(
                                          subtitle,
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: TextStyle(
                                            color: canChat
                                                ? (hasMessage
                                                      ? Colors.grey.shade700
                                                      : Colors.grey.shade500)
                                                : Colors.grey.shade500,
                                          ),
                                        ),
                                      ),
                                      const SizedBox(width: 8),
                                      Container(
                                        padding: const EdgeInsets.symmetric(
                                          horizontal: 8,
                                          vertical: 3,
                                        ),
                                        decoration: BoxDecoration(
                                          color: type == 'owner'
                                              ? const Color(0xFF6A1B9A)
                                                    .withValues(alpha: 0.10)
                                              : type == 'landlord'
                                              ? const Color(0xFF075E54)
                                                    .withValues(alpha: 0.10)
                                              : const Color(0xFF128C7E)
                                                    .withValues(alpha: 0.10),
                                          borderRadius: BorderRadius.circular(
                                            12,
                                          ),
                                        ),
                                        child: Text(
                                          roleLabel,
                                          style: TextStyle(
                                            fontSize: 11,
                                            fontWeight: FontWeight.w600,
                                            color: type == 'owner'
                                                ? const Color(0xFF6A1B9A)
                                                : type == 'landlord'
                                                ? const Color(0xFF075E54)
                                                : const Color(0xFF128C7E),
                                          ),
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                                trailing: canChat
                                    ? Row(
                                        mainAxisSize: MainAxisSize.min,
                                        children: [
                                          if (hasUnread)
                                            Container(
                                              width: 9,
                                              height: 9,
                                              decoration: const BoxDecoration(
                                                color: Color(0xFF20A464),
                                                shape: BoxShape.circle,
                                              ),
                                            ),
                                          const SizedBox(width: 8),
                                          const Icon(
                                            Icons.chevron_right,
                                            color: Colors.grey,
                                          ),
                                        ],
                                      )
                                    : Icon(
                                        Icons.lock_outline_rounded,
                                        color: Colors.grey.shade400,
                                        size: 20,
                                      ),
                                onTap: canChat
                                    ? () => _openContact(contact)
                                    : null,
                              ),
                              const Divider(height: 1, indent: 82),
                            ],
                          );
                        }),
                      ],
                    ),
            ),
    );
  }

  Widget _buildEmptyMessages() {
    return RefreshIndicator(
      onRefresh: _loadMessagingData,
      child: ListView(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.all(28),
        children: [
          const SizedBox(height: 80),
          CircleAvatar(
            radius: 45,
            backgroundColor: const Color(0xFF075E54).withValues(alpha: 0.10),
            child: const Icon(
              Icons.people_outline,
              size: 48,
              color: Color(0xFF075E54),
            ),
          ),
          const SizedBox(height: 22),
          const Center(
            child: Text(
              'No apartment members yet',
              style: TextStyle(fontSize: 21, fontWeight: FontWeight.bold),
            ),
          ),
          const SizedBox(height: 8),
          Center(
            child: Text(
              'Your landlord and other tenants will appear here when they are available.',
              textAlign: TextAlign.center,
              style: TextStyle(color: Colors.grey.shade600, fontSize: 14),
            ),
          ),
        ],
      ),
    );
  }
}

class TenantChatConversationScreen extends StatefulWidget {
  final String conversationId;
  final String currentUserId;
  final Map<String, dynamic> contact;
  final String propertyId;

  const TenantChatConversationScreen({
    super.key,
    required this.conversationId,
    required this.currentUserId,
    required this.contact,
    required this.propertyId,
  });

  @override
  State<TenantChatConversationScreen> createState() =>
      _TenantChatConversationScreenState();
}

class _TenantChatConversationScreenState
    extends State<TenantChatConversationScreen> {
  final TextEditingController _messageController = TextEditingController();
  final ScrollController _scrollController = ScrollController();

  final SupabaseClient _supabase = OpenNestStore.supabase;
  RealtimeChannel? _messageChannel;

  List<Map<String, dynamic>> _messages = [];
  bool _loading = true;
  bool _sending = false;
  Map<String, dynamic>? _replyingTo;
  Map<String, dynamic>? _editingMessage;
  String? _loadError;

  String get _receiverId => widget.contact['id']?.toString() ?? '';
  String get _contactName => widget.contact['name']?.toString() ?? 'Member';
  String get _contactRole =>
      widget.contact['type']?.toString().toLowerCase() ?? 'member';
  String get _currentUserId =>
      _supabase.auth.currentUser?.id ?? widget.currentUserId;

  bool get _isLandlord => _contactRole == 'landlord';
  bool get _isOwner => _contactRole == 'owner';

  @override
  void initState() {
    super.initState();
    _subscribeToMessages();
    _loadMessages();
  }

  @override
  void dispose() {
    _messageController.dispose();
    _scrollController.dispose();
    final channel = _messageChannel;
    if (channel != null) {
      unawaited(_supabase.removeChannel(channel));
    }
    super.dispose();
  }

  void _subscribeToMessages() {
    _messageChannel = _supabase
        .channel('jumaa_chat_${widget.conversationId}_${widget.currentUserId}')
        .onPostgresChanges(
          event: PostgresChangeEvent.insert,
          schema: 'public',
          table: 'messages',
          callback: (payload) {
            final row = Map<String, dynamic>.from(payload.newRecord);
            if (row['conversation_id']?.toString() != widget.conversationId) {
              return;
            }
            _upsertMessage(row);
            if (row['receiver_id']?.toString() == _currentUserId) {
              unawaited(_markMessageRead(row['id']?.toString() ?? ''));
            }
          },
        )
        .onPostgresChanges(
          event: PostgresChangeEvent.update,
          schema: 'public',
          table: 'messages',
          callback: (payload) {
            final row = Map<String, dynamic>.from(payload.newRecord);
            if (row['conversation_id']?.toString() == widget.conversationId) {
              _upsertMessage(row);
            }
          },
        )
        .subscribe();
  }

  int _messageStatusRank(dynamic value) {
    switch (value?.toString().toLowerCase()) {
      case 'read':
        return 2;
      case 'delivered':
        return 1;
      default:
        return 0;
    }
  }

  void _upsertMessage(Map<String, dynamic> message) {
    if (!mounted) return;
    final id = message['id']?.toString() ?? '';
    if (id.isEmpty) return;

    setState(() {
      final index = _messages.indexWhere(
        (existing) => existing['id']?.toString() == id,
      );
      if (index == -1) {
        _messages.add(message);
      } else {
        _messages[index] = {..._messages[index], ...message};
      }
      _messages.sort((a, b) {
        final aDate = DateTime.tryParse(a['created_at']?.toString() ?? '') ??
            DateTime.fromMillisecondsSinceEpoch(0);
        final bDate = DateTime.tryParse(b['created_at']?.toString() ?? '') ??
            DateTime.fromMillisecondsSinceEpoch(0);
        return aDate.compareTo(bDate);
      });
    });
    _scrollToBottom();
  }

  Future<void> _loadMessages() async {
    try {
      final response = await _supabase
          .from('messages')
          .select(
            'id, sender_id, receiver_id, conversation_id, message, status, '
            'created_at, delivered_at, read_at, deleted_for_everyone_at, '
            'reply_to_message_id, edited_at',
          )
          .eq('conversation_id', widget.conversationId)
          .order('created_at', ascending: true);

      if (!mounted) return;
      final mergedById = <String, Map<String, dynamic>>{
        for (final message in response)
          message['id'].toString(): Map<String, dynamic>.from(message),
      };
      // Keep realtime events received while the history query was in flight.
      for (final message in _messages) {
        final id = message['id']?.toString() ?? '';
        if (id.isEmpty) continue;
        final loadedMessage = mergedById[id];
        if (loadedMessage == null ||
            _messageStatusRank(message['status']) >=
                _messageStatusRank(loadedMessage['status'])) {
          mergedById[id] = {...?loadedMessage, ...message};
        }
      }
      final mergedMessages = mergedById.values.toList()
        ..sort((a, b) {
          final aDate = DateTime.tryParse(a['created_at']?.toString() ?? '') ??
              DateTime.fromMillisecondsSinceEpoch(0);
          final bDate = DateTime.tryParse(b['created_at']?.toString() ?? '') ??
              DateTime.fromMillisecondsSinceEpoch(0);
          return aDate.compareTo(bDate);
        });
      setState(() {
        _messages = mergedMessages;
        _loading = false;
        _loadError = null;
      });
      _scrollToBottom();
      await _markVisibleMessagesRead();
    } catch (e) {
      debugPrint('JUMAA CHAT LOAD ERROR: $e');
      if (!mounted) return;
      setState(() {
        _loading = false;
        _loadError = 'Could not load this conversation. Check your connection and try again.';
      });
    }
  }

  Future<void> _markVisibleMessagesRead() async {
    final unreadIds = _messages
        .where(
          (message) =>
              message['receiver_id']?.toString() == _currentUserId &&
              message['status']?.toString() != 'read',
        )
        .map((message) => message['id']?.toString() ?? '')
        .where((id) => id.isNotEmpty)
        .toList();

    for (final id in unreadIds) {
      await _markMessageRead(id);
    }
  }

  Future<void> _markMessageRead(String messageId) async {
    if (messageId.isEmpty || _currentUserId.isEmpty) return;
    try {
      final updated = await _supabase
          .from('messages')
          .update({
            'status': 'read',
            'read_at': DateTime.now().toUtc().toIso8601String(),
          })
          .eq('id', messageId)
          .eq('receiver_id', _currentUserId)
          .inFilter('status', ['sent', 'delivered'])
          .select('id, status')
          .maybeSingle();

      if (updated == null || !mounted) return;
      final index = _messages.indexWhere(
        (message) => message['id']?.toString() == messageId,
      );
      if (index >= 0) {
        setState(() {
          _messages[index] = {
            ..._messages[index],
            'status': 'read',
            'read_at': DateTime.now().toUtc().toIso8601String(),
          };
        });
      }
    } catch (e) {
      debugPrint('JUMAA CHAT READ RECEIPT ERROR: $e');
    }
  }

  Future<void> _sendMessage() async {
    final text = _messageController.text.trim();
    if (text.isEmpty || _sending) return;
    if (_editingMessage != null) {
      await _saveEditedMessage(text);
      return;
    }

    final authenticatedUserId = _supabase.auth.currentUser?.id;
    if (authenticatedUserId == null || authenticatedUserId != widget.currentUserId) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Your session has changed. Please sign in again.')),
      );
      return;
    }
    if (_receiverId.isEmpty || _receiverId == authenticatedUserId) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('This contact is not available for messaging.')),
      );
      return;
    }

    setState(() => _sending = true);
    try {
      await _supabase.from('messages').insert({
        'sender_id': authenticatedUserId,
        'receiver_id': _receiverId,
        'conversation_id': widget.conversationId,
        'message': text,
        'status': 'sent',
        if (_replyingTo != null)
          'reply_to_message_id': _replyingTo!['id'],
      });
      if (!mounted) return;
      _messageController.clear();
      setState(() => _replyingTo = null);
      await _loadMessages();
    } catch (e) {
      debugPrint('JUMAA CHAT SEND ERROR: $e');
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Message was not sent. Your text is still here. ($e)'),
          behavior: SnackBarBehavior.floating,
        ),
      );
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  void _replyToConversationMessage(Map<String, dynamic> message) {
    setState(() {
      _editingMessage = null;
      _replyingTo = message;
      _messageController.clear();
    });
  }

  void _editConversationMessage(Map<String, dynamic> message) {
    setState(() {
      _replyingTo = null;
      _editingMessage = message;
      _messageController.text = message['message']?.toString() ?? '';
    });
  }

  Future<void> _saveEditedMessage(String text) async {
    final message = _editingMessage;
    if (message == null) return;
    try {
      await _supabase.rpc('edit_chat_message', params: {
        'p_message_id': message['id'],
        'p_new_message': text,
      });
      if (!mounted) return;
      _upsertMessage({
        ...message,
        'message': text,
        'edited_at': DateTime.now().toUtc().toIso8601String(),
      });
      setState(() {
        _editingMessage = null;
        _replyingTo = null;
      });
      _messageController.clear();
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Could not edit message: $e')),
      );
    }
  }

  Future<void> _deleteTenantChatMessage(
    Map<String, dynamic> message,
    String scope,
  ) async {
    final messageId = message['id']?.toString() ?? '';
    if (messageId.isEmpty) return;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Delete message?'),
        content: Text(
          scope == 'for_everyone'
              ? 'Delete this message for both people? This can only be done within 15 minutes of sending.'
              : 'Remove this message from your view only?',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            child: const Text('Delete'),
          ),
        ],
      ),
    );
    if (confirmed != true) return;
    try {
      await _supabase.rpc(
        'delete_chat_message',
        params: {'p_message_id': messageId, 'p_scope': scope},
      );
      if (!mounted) return;
      if (scope == 'for_me') {
        setState(() {
          _messages.removeWhere((item) => item['id']?.toString() == messageId);
        });
      } else {
        setState(() {
          final index = _messages.indexWhere((item) => item['id']?.toString() == messageId);
          if (index >= 0) {
            _messages[index] = {
              ..._messages[index],
              'message': 'This message was deleted',
              'deleted_for_everyone_at': DateTime.now().toUtc().toIso8601String(),
            };
          }
        });
      }
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Could not delete message: $e')),
      );
    }
  }

  void _scrollToBottom() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!_scrollController.hasClients) return;
      _scrollController.animateTo(
        _scrollController.position.maxScrollExtent,
        duration: const Duration(milliseconds: 220),
        curve: Curves.easeOut,
      );
    });
  }

  String _formatTime(dynamic value) {
    final date = DateTime.tryParse(value?.toString() ?? '');
    if (date == null) return '';
    final local = date.toLocal();
    final hour = local.hour % 12 == 0 ? 12 : local.hour % 12;
    final minute = local.minute.toString().padLeft(2, '0');
    final period = local.hour >= 12 ? 'PM' : 'AM';
    return '$hour:$minute $period';
  }

  Widget _buildStatus(Map<String, dynamic> message) {
    final status = message['status']?.toString().toLowerCase() ?? 'sent';
    final isRead = status == 'read';
    final isDelivered = status == 'delivered' || isRead;
    final icon = isDelivered ? Icons.done_all_rounded : Icons.done_rounded;
    final color = isRead ? const Color(0xFF53BDEB) : Colors.white70;
    final label = isRead ? 'Read' : isDelivered ? 'Delivered' : 'Sent';

    return Tooltip(
      message: label,
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 14, color: color),
          const SizedBox(width: 2),
          Text(label, style: TextStyle(fontSize: 9, color: color)),
        ],
      ),
    );
  }

  Widget _buildBubble(Map<String, dynamic> message, bool isDark) {
    final isMine = message['sender_id']?.toString() == _currentUserId;
    final wasDeleted = message['deleted_for_everyone_at'] != null;
    final text = wasDeleted
        ? 'This message was deleted'
        : (message['message']?.toString() ?? '');
    final bubbleColor = isMine
        ? const Color(0xFF075E54)
        : (isDark ? const Color(0xFF263432) : Colors.white);
    final textColor = isMine
        ? Colors.white
        : (isDark ? Colors.white : const Color(0xFF17211F));

    return Align(
      alignment: isMine ? Alignment.centerRight : Alignment.centerLeft,
      child: Container(
        constraints: BoxConstraints(
          maxWidth: MediaQuery.sizeOf(context).width * 0.78,
        ),
        margin: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
        padding: const EdgeInsets.fromLTRB(13, 9, 10, 7),
        decoration: BoxDecoration(
          color: bubbleColor,
          borderRadius: BorderRadius.only(
            topLeft: const Radius.circular(17),
            topRight: const Radius.circular(17),
            bottomLeft: Radius.circular(isMine ? 17 : 5),
            bottomRight: Radius.circular(isMine ? 5 : 17),
          ),
          boxShadow: [
            BoxShadow(
              color: Colors.black.withValues(alpha: isDark ? 0.12 : 0.045),
              blurRadius: 5,
              offset: const Offset(0, 2),
            ),
          ],
        ),
        child: Column(
          crossAxisAlignment: isMine ? CrossAxisAlignment.end : CrossAxisAlignment.start,
          children: [
            if (message['reply_to_message_id'] != null)
              _buildConversationQuote(message['reply_to_message_id'].toString(), isMine),
            if (message['edited_at'] != null)
              Text('(edited)', style: TextStyle(fontSize: 10, color: isMine ? Colors.white70 : Colors.grey.shade600)),
            Text(
              text,
              style: TextStyle(fontSize: 14.5, height: 1.38, color: textColor),
            ),
            const SizedBox(height: 5),
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  _formatTime(message['created_at']),
                  style: TextStyle(
                    fontSize: 10,
                    color: isMine
                        ? Colors.white70
                        : (isDark ? Colors.white54 : Colors.grey.shade600),
                  ),
                ),
                if (isMine) ...[
                  const SizedBox(width: 7),
                  _buildStatus(message),
                ],
                if (!wasDeleted)
                  PopupMenuButton<String>(
                    tooltip: 'Message options',
                    padding: EdgeInsets.zero,
                    iconSize: 17,
                    icon: Icon(
                      Icons.more_horiz,
                      color: isMine ? Colors.white70 : (isDark ? Colors.white54 : Colors.grey.shade600),
                    ),
                    onSelected: (action) {
                      if (action == 'reply') _replyToConversationMessage(message);
                      if (action == 'edit') _editConversationMessage(message);
                      if (action == 'for_me' || action == 'for_everyone') {
                        _deleteTenantChatMessage(message, action);
                      }
                    },
                    itemBuilder: (context) => [
                      const PopupMenuItem(value: 'reply', child: Text('Reply')),
                      if (isMine &&
                          DateTime.tryParse(message['created_at']?.toString() ?? '') != null &&
                          DateTime.now().toUtc().difference(DateTime.parse(message['created_at'].toString()).toUtc()) <= const Duration(minutes: 15))
                        const PopupMenuItem(value: 'edit', child: Text('Edit')),
                      const PopupMenuItem(
                        value: 'for_me',
                        child: Text('Delete for me'),
                      ),
                      if (isMine &&
                          DateTime.tryParse(message['created_at']?.toString() ?? '') != null &&
                          DateTime.now().toUtc().difference(
                            DateTime.parse(message['created_at'].toString()).toUtc(),
                          ) <= const Duration(minutes: 15))
                        const PopupMenuItem(
                          value: 'for_everyone',
                          child: Text('Delete for everyone'),
                        ),
                    ],
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildConversationQuote(String replyId, bool isMine) {
    Map<String, dynamic>? original;
    for (final item in _messages) {
      if (item['id']?.toString() == replyId) { original = item; break; }
    }
    return Container(
      width: double.infinity,
      margin: const EdgeInsets.only(bottom: 7),
      padding: const EdgeInsets.all(8),
      decoration: BoxDecoration(
        color: Colors.black.withValues(alpha: isMine ? 0.14 : 0.06),
        borderRadius: BorderRadius.circular(8),
        border: const Border(left: BorderSide(color: Color(0xFF128C7E), width: 3)),
      ),
      child: Text(original?['message']?.toString() ?? 'Original message',
        maxLines: 2, overflow: TextOverflow.ellipsis,
        style: TextStyle(fontSize: 12, color: isMine ? Colors.white70 : Colors.grey.shade700)),
    );
  }

  Widget _buildReplyEditBanner() {
    final target = _editingMessage ?? _replyingTo!;
    final editing = _editingMessage != null;
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 15, vertical: 8),
      color: Theme.of(context).colorScheme.surfaceContainerHighest,
      child: Row(children: [
        Icon(editing ? Icons.edit : Icons.reply, size: 18),
        const SizedBox(width: 8),
        Expanded(child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(editing ? 'Editing message' : 'Replying to message',
              style: const TextStyle(fontWeight: FontWeight.bold)),
            Text(target['message']?.toString() ?? '', maxLines: 1, overflow: TextOverflow.ellipsis),
          ],
        )),
        IconButton(
          tooltip: 'Cancel',
          onPressed: () => setState(() {
            _editingMessage = null;
            _replyingTo = null;
            _messageController.clear();
          }),
          icon: const Icon(Icons.close),
        ),
      ]),
    );
  }

  Widget _buildComposer(bool isDark) {
    return Container(
      padding: const EdgeInsets.fromLTRB(12, 9, 12, 10),
      decoration: BoxDecoration(
        color: isDark ? const Color(0xFF151D1B) : Colors.white,
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.06),
            blurRadius: 9,
            offset: const Offset(0, -2),
          ),
        ],
      ),
      child: SafeArea(
        top: false,
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.end,
          children: [
            Expanded(
              child: TextField(
                controller: _messageController,
                minLines: 1,
                maxLines: 5,
                textCapitalization: TextCapitalization.sentences,
                textInputAction: TextInputAction.newline,
                decoration: InputDecoration(
                  hintText: 'Write a message...',
                  filled: true,
                  fillColor: isDark ? const Color(0xFF263432) : const Color(0xFFF2F5F4),
                  contentPadding: const EdgeInsets.symmetric(horizontal: 17, vertical: 12),
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(24),
                    borderSide: BorderSide.none,
                  ),
                  enabledBorder: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(24),
                    borderSide: BorderSide.none,
                  ),
                  focusedBorder: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(24),
                    borderSide: const BorderSide(color: Color(0xFF128C7E)),
                  ),
                ),
              ),
            ),
            const SizedBox(width: 9),
            Material(
              color: _sending ? const Color(0xFF6F918B) : const Color(0xFF075E54),
              shape: const CircleBorder(),
              child: InkWell(
                customBorder: const CircleBorder(),
                onTap: _sending ? null : _sendMessage,
                child: Padding(
                  padding: const EdgeInsets.all(13),
                  child: _sending
                      ? const SizedBox(
                          height: 20,
                          width: 20,
                          child: CircularProgressIndicator(color: Colors.white, strokeWidth: 2),
                        )
                      : const Icon(Icons.send_rounded, color: Colors.white, size: 21),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final roleLabel = _isOwner
        ? 'Property owner'
        : _isLandlord
            ? 'Landlord'
            : _contactRole == 'tenant'
                ? 'Tenant'
                : 'Member';

    return Scaffold(
      backgroundColor: isDark ? const Color(0xFF101716) : const Color(0xFFF1F5F3),
      appBar: AppBar(
        elevation: 0,
        backgroundColor: const Color(0xFF075E54),
        foregroundColor: Colors.white,
        titleSpacing: 4,
        title: Row(
          children: [
            CircleAvatar(
              radius: 19,
              backgroundColor: const Color(0xFF128C7E),
              child: Icon(
                _isOwner
                    ? Icons.apartment_rounded
                    : _isLandlord
                        ? Icons.home_work_outlined
                        : Icons.person_outline_rounded,
                color: Colors.white,
                size: 20,
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    _contactName,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w700),
                  ),
                  Text(
                    '$roleLabel • Private apartment chat',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontSize: 10, color: Colors.white70),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
      body: Column(
        children: [
          Expanded(
            child: _loading
                ? const Center(child: CircularProgressIndicator())
                : _loadError != null
                    ? Center(
                        child: Padding(
                          padding: const EdgeInsets.all(24),
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              const Icon(Icons.cloud_off_rounded, size: 42, color: Colors.grey),
                              const SizedBox(height: 12),
                              Text(_loadError!, textAlign: TextAlign.center),
                              const SizedBox(height: 12),
                              FilledButton.icon(
                                onPressed: _loadMessages,
                                icon: const Icon(Icons.refresh_rounded),
                                label: const Text('Try again'),
                              ),
                            ],
                          ),
                        ),
                      )
                    : RefreshIndicator(
                        onRefresh: _loadMessages,
                        child: _messages.isEmpty
                            ? ListView(
                                physics: const AlwaysScrollableScrollPhysics(),
                                children: const [
                                  SizedBox(height: 190),
                                  Icon(Icons.forum_outlined, size: 44, color: Colors.grey),
                                  SizedBox(height: 12),
                                  Center(child: Text('No messages yet', style: TextStyle(color: Colors.grey))),
                                  SizedBox(height: 6),
                                  Center(
                                    child: Text(
                                      'Send a message to start the conversation.',
                                      style: TextStyle(color: Colors.grey, fontSize: 12),
                                    ),
                                  ),
                                ],
                              )
                            : ListView.builder(
                                controller: _scrollController,
                                physics: const AlwaysScrollableScrollPhysics(),
                                padding: const EdgeInsets.only(top: 12, bottom: 14),
                                itemCount: _messages.length,
                                itemBuilder: (context, index) =>
                                    _buildBubble(_messages[index], isDark),
                              ),
                      ),
          ),
          if (_replyingTo != null || _editingMessage != null)
            _buildReplyEditBanner(),
          _buildComposer(isDark),
        ],
      ),
    );
  }
}
