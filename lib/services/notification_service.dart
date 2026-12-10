import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

class NotificationService {
  NotificationService._();

  static final NotificationService instance = NotificationService._();

  static const AndroidNotificationChannel _channel = AndroidNotificationChannel(
    'jumaa_alerts',
    'JUMAA notifications',
    description: 'Important updates about your property, rent, bookings and messages.',
    importance: Importance.high,
    playSound: true,
  );

  final FirebaseMessaging _messaging = FirebaseMessaging.instance;
  final SupabaseClient _supabase = Supabase.instance.client;
  final FlutterLocalNotificationsPlugin _localNotifications =
      FlutterLocalNotificationsPlugin();

  bool _initialized = false;

  static final StreamController<Map<String, dynamic>> _notificationTapController =
      StreamController<Map<String, dynamic>>.broadcast();
  static Map<String, dynamic>? _pendingNotificationTap;

  Stream<Map<String, dynamic>> get notificationTapStream =>
      _notificationTapController.stream;

  Map<String, dynamic>? takePendingNotificationTap() {
    final pending = _pendingNotificationTap;
    _pendingNotificationTap = null;
    return pending;
  }

  static void _emitNotificationTap(Map<String, dynamic> data) {
    if (data.isEmpty) return;
    if (_notificationTapController.hasListener) {
      _notificationTapController.add(data);
    } else {
      _pendingNotificationTap = data;
    }
  }

  Future<void> initialize() async {
    if (_initialized) return;

    try {
      const initializationSettings = InitializationSettings(
        android: AndroidInitializationSettings('@mipmap/ic_launcher'),
        iOS: DarwinInitializationSettings(
          requestAlertPermission: false,
          requestBadgePermission: false,
          requestSoundPermission: false,
        ),
      );

      await _localNotifications.initialize(
        settings: initializationSettings,
        onDidReceiveNotificationResponse: (response) {
          final payload = response.payload;
          if (payload == null || payload.isEmpty) return;
          try {
            final decoded = jsonDecode(payload);
            if (decoded is Map) {
              _emitNotificationTap(Map<String, dynamic>.from(decoded));
            }
          } catch (error) {
            debugPrint('Could not decode notification action payload: $error');
          }
        },
      );

      final androidPlugin = _localNotifications
          .resolvePlatformSpecificImplementation<
              AndroidFlutterLocalNotificationsPlugin>();
      await androidPlugin?.createNotificationChannel(_channel);

      // Show a local notification while the app is open. Android uses the
      // same high-importance channel as background FCM messages.
      FirebaseMessaging.onMessage.listen(_showForegroundNotification);

      FirebaseMessaging.onMessageOpenedApp.listen((message) {
        _emitNotificationTap(Map<String, dynamic>.from(message.data));
      });
      final localLaunch = await _localNotifications.getNotificationAppLaunchDetails();
      final localPayload = localLaunch?.notificationResponse?.payload;
      if (localLaunch?.didNotificationLaunchApp == true &&
          localPayload != null &&
          localPayload.isNotEmpty) {
        try {
          final decoded = jsonDecode(localPayload);
          if (decoded is Map) {
            _emitNotificationTap(Map<String, dynamic>.from(decoded));
          }
        } catch (error) {
          debugPrint('Could not decode cold-start notification action: $error');
        }
      }

      final initialMessage = await _messaging.getInitialMessage();
      if (initialMessage != null) {
        _emitNotificationTap(Map<String, dynamic>.from(initialMessage.data));
      }

      _messaging.onTokenRefresh.listen((token) async {
        if (_supabase.auth.currentUser != null) {
          await _saveToken(token);
        }
      });

      _initialized = true;
    } catch (e) {
      debugPrint('Notification initialization failed: $e');
    }
  }

  Future<void> _showForegroundNotification(RemoteMessage message) async {
    final title = message.notification?.title ??
        message.data['title']?.toString() ??
        'JUMAA update';
    final body = message.notification?.body ??
        message.data['body']?.toString() ??
        'You have a new update.';

    try {
      await _localNotifications.show(
        id: message.messageId?.hashCode ?? DateTime.now().millisecondsSinceEpoch.remainder(100000),
        title: title,
        body: body,
        notificationDetails: NotificationDetails(
          android: AndroidNotificationDetails(
            _channel.id,
            _channel.name,
            channelDescription: _channel.description,
            importance: Importance.high,
            priority: Priority.high,
            playSound: true,
            icon: '@mipmap/ic_launcher',
          ),
          iOS: const DarwinNotificationDetails(
            presentAlert: true,
            presentBadge: true,
            presentSound: true,
          ),
        ),
        payload: message.data.isEmpty ? null : jsonEncode(message.data),
      );
    } catch (e) {
      debugPrint('Foreground notification display failed: $e');
    }
  }

  Future<AuthorizationStatus> requestPermission() async {
    try {
      final settings = await _messaging.requestPermission(
        alert: true,
        badge: true,
        sound: true,
        provisional: false,
      );

      // Android 13+ asks through the native notification permission API.
      final androidPlugin = _localNotifications
          .resolvePlatformSpecificImplementation<
              AndroidFlutterLocalNotificationsPlugin>();
      await androidPlugin?.requestNotificationsPermission();

      debugPrint('FCM permission status: ${settings.authorizationStatus}');
      return settings.authorizationStatus;
    } catch (e) {
      debugPrint('Notification permission request failed: $e');
      return AuthorizationStatus.denied;
    }
  }

  Future<void> registerCurrentDevice() async {
    try {
      final user = _supabase.auth.currentUser;
      if (user == null) return;

      final token = await _messaging.getToken();
      if (token == null || token.isEmpty) return;

      await _saveToken(token);
      debugPrint('JUMAA push device registered.');
    } catch (e) {
      debugPrint('Failed to register FCM device: $e');
    }
  }

  Future<void> _saveToken(String token) async {
    final user = _supabase.auth.currentUser;
    if (user == null) return;

    final platform = kIsWeb
        ? 'web'
        : Platform.isIOS
            ? 'ios'
            : 'android';

    await _supabase.rpc(
      'register_push_token',
      params: {
        'p_token': token,
        'p_platform': platform,
      },
    );
  }

  Future<void> removeCurrentDevice() async {
    try {
      final user = _supabase.auth.currentUser;
      if (user == null) return;

      final token = await _messaging.getToken();
      if (token == null || token.isEmpty) return;

      await _supabase
          .from('push_tokens')
          .delete()
          .eq('user_id', user.id)
          .eq('token', token);

      await _messaging.deleteToken();
      debugPrint('FCM device token removed.');
    } catch (e) {
      debugPrint('Failed to remove FCM device token: $e');
    }
  }
}
