import 'dart:async';
import 'dart:convert';
import 'dart:ui' show DartPluginRegistrant;

import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../firebase_options.dart';
import 'api_service.dart';
import '../screens/incoming_video_call_screen.dart';

final FlutterLocalNotificationsPlugin _localNotifications =
    FlutterLocalNotificationsPlugin();

@pragma('vm:entry-point')
Future<void> healthHomeFcmBackgroundHandler(RemoteMessage message) async {
  DartPluginRegistrant.ensureInitialized();
  await Firebase.initializeApp(options: DefaultFirebaseOptions.currentPlatform);
  await IncomingCallService.initializeLocalNotifications(
      requestPermissions: false);
  await IncomingCallService.showIncomingNotification(message.data);
}

class IncomingCallService {
  static const MethodChannel _nativeCallChannel =
      MethodChannel('healthhome_tgcalls');
  static GlobalKey<NavigatorState>? _navigatorKey;
  static final Set<String> _shownCalls = <String>{};
  static Timer? _ringTimeout;
  static Timer? _activeCallPoll;
  static Timer? _deviceRegistrationRetry;
  static Duration _deviceRegistrationRetryDelay =
      const Duration(seconds: 5);
  static String? _ringingCallId;
  static bool _isForeground = true;
  static bool _checkingActiveCalls = false;
  static final _IncomingCallLifecycleObserver _lifecycleObserver =
      _IncomingCallLifecycleObserver();
  static const AndroidNotificationChannel _channel = AndroidNotificationChannel(
    'incoming_calls',
    'Incoming calls',
    description: 'Audible alerts for incoming HealthHome video consultations',
    importance: Importance.max,
    playSound: true,
    enableVibration: true,
  );
  // Order, lab and prescription updates sent by the server through Firebase
  // Cloud Messaging (replaces OneSignal).
  static const AndroidNotificationChannel _updatesChannel =
      AndroidNotificationChannel(
    'healthhome_updates',
    'Order and health updates',
    description: 'Updates about your orders, lab bookings and prescriptions',
    importance: Importance.high,
  );

  static Future<void> initialize(GlobalKey<NavigatorState> navigatorKey) async {
    _navigatorKey = navigatorKey;
    if (kIsWeb) return;
    WidgetsBinding.instance.addObserver(_lifecycleObserver);
    _activeCallPoll ??= Timer.periodic(const Duration(seconds: 5), (_) {
      if (_isForeground) unawaited(checkActivePatientCalls());
    });
    FirebaseMessaging.onBackgroundMessage(healthHomeFcmBackgroundHandler);
    await initializeLocalNotifications();
    await FirebaseMessaging.instance.requestPermission(
      alert: true,
      badge: true,
      sound: true,
    );
    // Register the FCM token even when notification display permission is
    // denied. The permission controls whether Android can show the alert; it
    // should not leave the patient's device missing from the call registry.
    unawaited(registerCurrentDevice());
    FirebaseMessaging.instance.onTokenRefresh.listen(registerToken);
    FirebaseMessaging.onMessage.listen((message) async {
      if (message.data['type'] == 'incoming_call') {
        await showIncomingNotification(message.data);
        _openIncoming(message.data);
      } else if (message.notification != null) {
        // Android shows these automatically only when the app is in the
        // background, so show them here while the app is open.
        await showUpdateNotification(message);
      }
    });
    FirebaseMessaging.onMessageOpenedApp
        .listen((message) => _openIncoming(message.data));
    final initial = await FirebaseMessaging.instance.getInitialMessage();
    if (initial != null && initial.data['type'] == 'incoming_call') {
      WidgetsBinding.instance
          .addPostFrameCallback((_) => _openIncoming(initial.data));
    }
    final launch = await _localNotifications.getNotificationAppLaunchDetails();
    final payload = launch?.notificationResponse?.payload;
    if (launch?.didNotificationLaunchApp == true && payload != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        try {
          _openIncoming(Map<String, dynamic>.from(jsonDecode(payload)));
        } catch (_) {}
      });
    }
  }

  static Future<void> initializeLocalNotifications(
      {bool requestPermissions = true}) async {
    const settings = InitializationSettings(
      android: AndroidInitializationSettings('@mipmap/ic_launcher'),
      iOS: DarwinInitializationSettings(
          requestAlertPermission: false,
          requestBadgePermission: false,
          requestSoundPermission: false),
    );
    await _localNotifications.initialize(
      settings,
      onDidReceiveNotificationResponse: (response) {
        final payload = response.payload;
        if (payload == null) return;
        try {
          _openIncoming(Map<String, dynamic>.from(jsonDecode(payload)));
        } catch (_) {}
      },
    );
    final android = _localNotifications.resolvePlatformSpecificImplementation<
        AndroidFlutterLocalNotificationsPlugin>();
    await android?.createNotificationChannel(_channel);
    await android?.createNotificationChannel(_updatesChannel);
    if (requestPermissions) {
      await android?.requestNotificationsPermission();
      await android?.requestFullScreenIntentPermission();
    }
  }

  static Future<void> showUpdateNotification(RemoteMessage message) async {
    final notification = message.notification;
    if (notification == null) return;
    await _localNotifications.show(
      message.messageId.hashCode,
      notification.title,
      notification.body,
      NotificationDetails(
        android: AndroidNotificationDetails(
          _updatesChannel.id,
          _updatesChannel.name,
          channelDescription: _updatesChannel.description,
          importance: Importance.high,
          priority: Priority.high,
        ),
      ),
      payload: jsonEncode(message.data),
    );
  }

  static Future<void> showIncomingNotification(
      Map<String, dynamic> data) async {
    if (data['type'] != 'incoming_call' || data['callId'] == null) return;
    final details = NotificationDetails(
      android: AndroidNotificationDetails(
        _channel.id,
        _channel.name,
        channelDescription: _channel.description,
        importance: Importance.max,
        priority: Priority.max,
        category: AndroidNotificationCategory.call,
        fullScreenIntent: true,
        ongoing: true,
        autoCancel: false,
        playSound: true,
        enableVibration: true,
        showWhen: false,
        visibility: NotificationVisibility.public,
        timeoutAfter: 45000,
      ),
      iOS: const DarwinNotificationDetails(
          presentAlert: true,
          presentSound: true,
          interruptionLevel: InterruptionLevel.timeSensitive),
    );
    await _localNotifications.show(
      data['callId'].hashCode,
      'Incoming video consultation',
      '${data['doctorName'] ?? 'Your doctor'} is ready to consult',
      details,
      payload: jsonEncode(data),
    );
  }

  static Future<void> cancelNotification(String callId) async {
    await _localNotifications.cancel(callId.hashCode);
  }

  static Future<bool> requestVideoCallPermissions() async {
    if (defaultTargetPlatform != TargetPlatform.android) return true;
    try {
      return await _nativeCallChannel
              .invokeMethod<bool>('requestAvPermissions') ??
          false;
    } on PlatformException catch (error) {
      debugPrint(
          'Camera/microphone permission request failed: ${error.message}');
      return false;
    }
  }

  static Future<void> stopIncomingRingtone() async {
    _ringTimeout?.cancel();
    _ringTimeout = null;
    _ringingCallId = null;
    if (defaultTargetPlatform != TargetPlatform.android) return;
    try {
      await _nativeCallChannel.invokeMethod<void>('stopIncomingRingtone');
    } catch (error) {
      debugPrint('Unable to stop incoming-call ringtone: $error');
    }
  }

  static void _startIncomingRingtone(String callId) {
    if (defaultTargetPlatform != TargetPlatform.android) return;
    _ringTimeout?.cancel();
    _ringingCallId = callId;
    _nativeCallChannel
        .invokeMethod<bool>('startIncomingRingtone')
        .catchError((error) {
      debugPrint('Unable to play incoming-call ringtone: $error');
      return false;
    });
    _ringTimeout = Timer(const Duration(seconds: 45), () {
      if (_ringingCallId == callId) unawaited(stopIncomingRingtone());
    });
  }

  static Future<void> registerToken(String token) async {
    if (kIsWeb) return;
    final prefs = await SharedPreferences.getInstance();
    final jwt = prefs.getString('token');
    if (jwt == null || jwt.isEmpty) return;
    final platform =
        defaultTargetPlatform == TargetPlatform.iOS ? 'ios' : 'android';
    try {
      await ApiService.registerCallDevice(token: token, platform: platform);
      _deviceRegistrationRetry?.cancel();
      _deviceRegistrationRetry = null;
      _deviceRegistrationRetryDelay = const Duration(seconds: 5);
    } catch (error) {
      debugPrint('Call push registration failed: $error');
      _scheduleDeviceRegistrationRetry();
    }
  }

  static void _scheduleDeviceRegistrationRetry() {
    if (kIsWeb || _deviceRegistrationRetry != null) return;
    final delay = _deviceRegistrationRetryDelay;
    _deviceRegistrationRetryDelay = Duration(
      seconds: (_deviceRegistrationRetryDelay.inSeconds * 2)
          .clamp(5, 300)
          .toInt(),
    );
    _deviceRegistrationRetry = Timer(delay, () {
      _deviceRegistrationRetry = null;
      unawaited(registerCurrentDevice());
    });
  }

  // Firebase can take very long (or never answer) when asked for a push
  // token on a weak network, so every caller gets a time limit.
  static Future<String?> _pushToken() => FirebaseMessaging.instance
      .getToken()
      .timeout(const Duration(seconds: 15), onTimeout: () => null);

  static Future<void> registerCurrentDevice() async {
    if (kIsWeb) return;
    try {
      final token = await _pushToken();
      if (token != null && token.isNotEmpty) {
        await registerToken(token);
      } else {
        _scheduleDeviceRegistrationRetry();
      }
      await checkActivePatientCalls();
    } catch (error) {
      debugPrint('Unable to obtain FCM token: $error');
      _scheduleDeviceRegistrationRetry();
    }
  }

  static Future<void> checkActivePatientCalls() async {
    if (_checkingActiveCalls || !_isForeground || kIsWeb) return;
    _checkingActiveCalls = true;
    try {
      final prefs = await SharedPreferences.getInstance();
      if ((prefs.getString('userRole') ?? '').toLowerCase() != 'patient' ||
          (prefs.getString('token') ?? '').isEmpty) {
        return;
      }
      final calls = await ApiService.getActiveVideoCalls();
      for (final call in calls) {
        if (call['status']?.toString().toUpperCase() != 'RINGING') continue;
        presentIncomingCall({
          'type': 'incoming_call',
          'callId': call['callId']?.toString() ?? '',
          'appointmentId': call['appointmentId']?.toString() ?? '',
          'doctorName': call['doctorName']?.toString() ?? 'Your doctor',
        });
      }
    } catch (error) {
      debugPrint('Active incoming-call check failed: $error');
    } finally {
      _checkingActiveCalls = false;
    }
  }

  static void _setForeground(bool foreground) {
    _isForeground = foreground;
    if (foreground) unawaited(checkActivePatientCalls());
  }

  // Used on logout: never keep the user waiting more than a few seconds.
  static Future<void> unregisterCurrentDevice() async {
    if (kIsWeb) return;
    _deviceRegistrationRetry?.cancel();
    _deviceRegistrationRetry = null;
    try {
      await () async {
        final token = await _pushToken();
        if (token != null) await ApiService.removeCallDevice(token: token);
      }()
          .timeout(const Duration(seconds: 6));
    } catch (error) {
      debugPrint('Call push unregistration failed: $error');
    }
  }

  static void _openIncoming(Map<String, dynamic> data) {
    final callId = data['callId']?.toString() ?? '';
    final appointmentId = data['appointmentId']?.toString() ?? '';
    if (callId.isEmpty ||
        appointmentId.isEmpty ||
        _navigatorKey?.currentState == null ||
        !_shownCalls.add(callId)) {
      return;
    }
    _startIncomingRingtone(callId);
    _navigatorKey!.currentState!.push(MaterialPageRoute<void>(
      builder: (_) => IncomingVideoCallScreen(
        callId: callId,
        appointmentId: appointmentId,
        doctorName: data['doctorName']?.toString() ?? 'Your doctor',
        doctorImage: data['doctorImage']?.toString() ?? '',
        onClosed: () => _shownCalls.remove(callId),
      ),
      fullscreenDialog: true,
    ));
  }

  static void presentIncomingCall(Map<String, dynamic> data) {
    _openIncoming(data);
  }
}

class _IncomingCallLifecycleObserver extends WidgetsBindingObserver {
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    IncomingCallService._setForeground(state == AppLifecycleState.resumed);
    if (state == AppLifecycleState.resumed) {
      unawaited(ApiService.warmUpServer());
      unawaited(ApiService.refreshSession());
      unawaited(IncomingCallService.registerCurrentDevice());
    }
  }
}
