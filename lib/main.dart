import 'dart:async';

import 'package:flutter/foundation.dart' show kReleaseMode;
import 'package:flutter/material.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:easy_localization/easy_localization.dart';

import 'firebase_options.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'services/incoming_call_service.dart';
import 'services/api_service.dart';
import 'services/phone_auth_service.dart';

import 'screens/onboarding_screen.dart';
import 'screens/patient/patient_main.dart';

import 'screens/doctor_dashboard.dart';
import 'lab_dashboard.dart';
import 'pharmacy_dashboard.dart';
import 'responsive/responsive_wrapper.dart';
import 'screens/admin/admin_dashboard.dart';
import 'professional_verification_screen.dart';

// ======================================================
// MAIN
// ======================================================

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();

  // Many screens debugPrint API bodies, phone numbers and OTP results. Keep
  // that output in debug/profile builds only; release logcat is readable by
  // anyone with USB debugging access to the device.
  if (kReleaseMode) {
    debugPrint = (String? message, {int? wrapWidth}) {};
  }

  // ====================================================
  // EASY LOCALIZATION
  // ====================================================

  await EasyLocalization.ensureInitialized();

  // ====================================================
  // FIREBASE
  // ====================================================

  await Firebase.initializeApp(
    options: DefaultFirebaseOptions.currentPlatform,
  );

  final appNavigatorKey = GlobalKey<NavigatorState>();

  // ====================================================
  // RUN APP
  // ====================================================

  runApp(
    EasyLocalization(
      supportedLocales: const [
        Locale('en'),
        Locale('hi'),
        Locale('gu'),
      ],

      path: 'lib/l10n',

      fallbackLocale: const Locale('en'),

      // Show English instead of a raw key when a Hindi/Gujarati text is missing.
      useFallbackTranslations: true,

      startLocale: const Locale('en'),

      child: HealthHomeApp(
        navigatorKey: appNavigatorKey,
        initialPage: const CheckLoginScreen(),
      ),
    ),
  );

  // Start the app before permissions, token registration, or other network
  // notification setup. These services must not block the first visible frame.
  // Start waking the server immediately, before any screen needs it.
  unawaited(ApiService.warmUpServer());

  // Sessions: active users get a fresh 30-day login each time the app opens,
  // so they are never logged out. A login that has really expired sends the
  // user back to the start with a clear message instead of failing screens.
  ApiService.onSessionExpired = (message) => _handleSessionExpired(
        appNavigatorKey,
        message,
      );
  unawaited(ApiService.refreshSession());

  WidgetsBinding.instance.addPostFrameCallback((_) {
    // Push notifications (calls, orders, prescriptions) use Firebase Cloud
    // Messaging, which is free and already part of the app.
    unawaited(IncomingCallService.initialize(appNavigatorKey));
  });
}

// ======================================================
// SESSION EXPIRED
// ======================================================

Future<void> _handleSessionExpired(
  GlobalKey<NavigatorState> navigatorKey,
  String message,
) async {
  final prefs = await SharedPreferences.getInstance();
  if (prefs.getBool('isLoggedIn') != true &&
      (prefs.getString('token') ?? '').isEmpty) {
    return; // already logged out
  }
  // Try to stop notifications for this device before the login is removed.
  await IncomingCallService.unregisterCurrentDevice();
  for (final key in const [
    'isLoggedIn',
    'userRole',
    'userPhone',
    'userName',
    'token',
    'patientName',
    'patientPhone',
  ]) {
    await prefs.remove(key);
  }
  await PhoneAuthService.signOut();

  final navigator = navigatorKey.currentState;
  if (navigator == null) return;
  navigator.pushAndRemoveUntil(
    MaterialPageRoute(builder: (_) => const OnboardingScreen()),
    (_) => false,
  );
  final context = navigatorKey.currentContext;
  if (context != null && context.mounted) {
    ScaffoldMessenger.maybeOf(context)?.showSnackBar(
      SnackBar(content: Text(message)),
    );
  }
}

// ======================================================
// HEALTHHOME APP
// ======================================================

class HealthHomeApp extends StatelessWidget {
  final GlobalKey<NavigatorState> navigatorKey;
  final Widget initialPage;

  const HealthHomeApp({
    super.key,
    required this.navigatorKey,
    required this.initialPage,
  });

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      navigatorKey: navigatorKey,
      builder: (context, child) {
  return ResponsiveWrapper(
    child: child ?? const SizedBox.shrink(),
  );
},
      debugShowCheckedModeBanner: false,

      // ==================================================
      // EASY LOCALIZATION
      // ==================================================

      localizationsDelegates: [
        ...context.localizationDelegates,
        GlobalMaterialLocalizations.delegate,
        GlobalWidgetsLocalizations.delegate,
        GlobalCupertinoLocalizations.delegate,
      ],

      supportedLocales: context.supportedLocales,

      locale: context.locale,

      // ==================================================
      // APP TITLE
      // ==================================================

      title: "HealthHome",

      // ==================================================
      // THEME
      // ==================================================

      theme: ThemeData(
        useMaterial3: true,

        fontFamily: 'Poppins',

        scaffoldBackgroundColor:
            Colors.white,

        colorScheme:
            ColorScheme.fromSeed(
          seedColor:
              const Color(0xFF18C5C5),
          brightness:
              Brightness.light,
        ),

        // ==================================================
        // APP BAR
        // ==================================================

        appBarTheme:
            const AppBarTheme(
          backgroundColor:
              Colors.white,

          foregroundColor:
              Colors.black,

          elevation: 0,

          centerTitle: true,
        ),

        // ==================================================
        // BUTTON
        // ==================================================

        elevatedButtonTheme:
            ElevatedButtonThemeData(
          style:
              ElevatedButton.styleFrom(
            backgroundColor:
                const Color(0xFF18C5C5),

            foregroundColor:
                Colors.white,

            minimumSize:
                const Size(
              double.infinity,
              55,
            ),

            shape:
                RoundedRectangleBorder(
              borderRadius:
                  const BorderRadius.all(
                Radius.circular(12),
              ),
            ),
          ),
        ),

        // ==================================================
        // CARD
        // ==================================================

        cardTheme:
            const CardThemeData(
          color: Colors.white,
          elevation: 2,
        ),

        // ==================================================
        // TEXT THEME
        // ==================================================

        textTheme:
            const TextTheme(
          bodyLarge: TextStyle(
            color: Colors.black,
          ),

          bodyMedium: TextStyle(
            color: Colors.black,
          ),

          titleLarge: TextStyle(
            color: Colors.black,
            fontWeight:
                FontWeight.bold,
          ),
        ),
      ),

      // ==================================================
      // INITIAL SCREEN
      // ==================================================

      home: initialPage,
    );
  }
}

// ======================================================
// CHECK LOGIN SCREEN
// ======================================================

class CheckLoginScreen
    extends StatefulWidget {
  const CheckLoginScreen({
    super.key,
  });

  @override
  State<CheckLoginScreen>
      createState() =>
          _CheckLoginScreenState();
}

class _CheckLoginScreenState
    extends State<CheckLoginScreen> {

  // ====================================================
  // INIT
  // ====================================================

  @override
  void initState() {
    super.initState();

    checkLogin();
  }

  // ====================================================
  // RESTORE LAST LOGGED-IN USER
  // ====================================================

  Future<void> checkLogin() async {
    // ignore: avoid_print
    print('HH STARTUP: checking saved login');

    final prefs =
        await SharedPreferences
            .getInstance();

    if (!mounted) return;

    // ==================================================
    // LOGIN STATUS
    // ==================================================

    final bool isLoggedIn =
        prefs.getBool(
              "isLoggedIn",
            ) ??
            false;

    // ==================================================
    // ROLE
    // ==================================================

    final String role =
        prefs.getString(
              "userRole",
            ) ??
            "";

    // ==================================================
    // PHONE
    // ==================================================

    final String phone =
        prefs.getString(
              "userPhone",
            ) ??
            "";

    final String token = prefs.getString("token") ?? "";

    // ==================================================
    // DEBUG
    // ==================================================

    debugPrint(
      "================================",
    );

    debugPrint(
      "RESTORING LAST LOGIN",
    );

    debugPrint(
      "isLoggedIn = $isLoggedIn",
    );

    debugPrint(
      "role       = $role",
    );

    debugPrint(
      "================================",
    );

    // ==================================================
    // NO LOGIN SESSION
    // ==================================================

    if (!isLoggedIn ||
        role.trim().isEmpty ||
        phone.trim().isEmpty) {

      debugPrint(
        "❌ NO VALID ACTIVE LOGIN",
      );

      _openOnboarding();

      return;
    }

    // ==================================================
    // NORMALIZE ROLE
    // ==================================================

    final normalizedRole =
        role.trim().toLowerCase();

    // Provider sessions must always re-check the server's latest review
    // status before opening a dashboard. The verification screen redirects
    // approved accounts to their dashboard and keeps the others in review.
    if (["doctor", "lab", "laboratory", "pharmacy"]
            .contains(normalizedRole)) {
      if (token.trim().isEmpty) {
        await _clearSession();
        _openOnboarding();
        return;
      }
      final professionalRole =
          normalizedRole == "lab" ? "laboratory" : normalizedRole;
      final readyKey = professionalReadyKey(professionalRole, phone);
      if (prefs.getBool(readyKey) == true) {
        // Approved before and profile set up: open the dashboard straight
        // away and re-check approval in the background.
        final navigator = Navigator.of(context);
        _openPage(_professionalDashboard(professionalRole));
        unawaited(_recheckProfessionalApproval(
          navigator,
          professionalRole,
          token,
          readyKey,
        ));
        return;
      }
      _openPage(ProfessionalVerificationScreen(role: normalizedRole));
      return;
    }

    debugPrint(
      "✅ ACTIVE SESSION FOUND",
    );

    debugPrint(
      "➡️ RESTORING MODULE = $normalizedRole",
    );

    // ==================================================
    // PATIENT
    // ==================================================

    if (normalizedRole ==
        "patient") {

      debugPrint(
        "👤 RESTORING PATIENT DASHBOARD",
      );

      _openPage(
        const PatientMain(),
      );

      return;
    }

    // ==================================================
    // DOCTOR
    // ==================================================

    if (normalizedRole ==
        "doctor") {

      debugPrint(
        "👨‍⚕️ RESTORING DOCTOR DASHBOARD",
      );

      _openPage(
        const DoctorDashboard(),
      );

      return;
    }

    // ==================================================
    // LABORATORY
    // ==================================================

    if (normalizedRole ==
            "lab" ||
        normalizedRole ==
            "laboratory") {

      debugPrint(
        "🧪 RESTORING LAB DASHBOARD",
      );

      _openPage(
        const LaboratoryDashboard(),
      );

      return;
    }

    // ==================================================
    // PHARMACY
    // ==================================================

    if (normalizedRole ==
        "pharmacy") {

      debugPrint(
        "💊 RESTORING PHARMACY DASHBOARD",
      );

      _openPage(
        const PharmacyDashboard(),
      );

      return;
    }

// ==================================================
// ADMIN
// ==================================================

if (normalizedRole == "admin") {

  debugPrint(
    "🛡️ RESTORING ADMIN DASHBOARD",
  );

  _openPage(
    const AdminDashboard(),
  );

  return;
}
    // ==================================================
    // UNKNOWN ROLE
    // ==================================================

    debugPrint(
      "❌ UNKNOWN ROLE = $normalizedRole",
    );

    await _clearSession();

    _openOnboarding();
  }

  // ====================================================
  // OPEN DASHBOARD
  // ====================================================

  void _openPage(
    Widget page,
  ) {
    // ignore: avoid_print
    print('HH STARTUP: opening ${page.runtimeType}');

    if (!mounted) return;

    Navigator.pushAndRemoveUntil(
      context,

      MaterialPageRoute(
        builder: (_) => page,
      ),

      (route) => false,
    );
  }

  // ====================================================
  // OPEN ONBOARDING
  // ====================================================

  void _openOnboarding() {
    // ignore: avoid_print
    print('HH STARTUP: opening onboarding');

    if (!mounted) return;

    Navigator.pushAndRemoveUntil(
      context,

      MaterialPageRoute(
        builder: (_) =>
            const OnboardingScreen(),
      ),

      (route) => false,
    );
  }

  // ====================================================
  // CLEAR LOGIN SESSION
  // ====================================================

  Future<void> _clearSession() async {

    final prefs =
        await SharedPreferences
            .getInstance();

    await prefs.remove(
      "isLoggedIn",
    );

    await prefs.remove(
      "userRole",
    );

    await prefs.remove(
      "userPhone",
    );

    await prefs.remove(
      "userName",
    );

    await prefs.remove(
      "token",
    );

    debugPrint(
      "🔴 LOGIN SESSION CLEARED",
    );
  }

  // ====================================================
  // UI
  // ====================================================

  @override
  Widget build(
    BuildContext context,
  ) {

    return const Scaffold(
      backgroundColor:
          Colors.white,

      body: Center(
        child:
            CircularProgressIndicator(
          color:
              Color(0xFF18C5C5),
        ),
      ),
    );
  }
}

// Saved once a doctor, lab or pharmacy is approved and has a profile, so the
// next app open skips the verification screen and opens the dashboard.
String professionalReadyKey(String role, String phone) {
  final normalized = role.trim().toLowerCase() == "lab"
      ? "laboratory"
      : role.trim().toLowerCase();
  return "professionalReady_${normalized}_$phone";
}

Widget _professionalDashboard(String role) {
  if (role == "doctor") return const DoctorDashboard();
  if (role == "pharmacy") return const PharmacyDashboard();
  return const LaboratoryDashboard();
}

// If approval was withdrawn, go back to the verification screen. Network
// errors keep the dashboard open; the server still checks every request.
Future<void> _recheckProfessionalApproval(
  NavigatorState navigator,
  String role,
  String token,
  String readyKey,
) async {
  try {
    final response = await ApiService.getMyVerification(token: token);
    final verification = response["verification"];
    if (response["success"] != true || verification is! Map) return;
    final status = verification["status"]?.toString().toUpperCase() ?? "";
    if (status == "APPROVED") return;
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(readyKey);
    if (!navigator.mounted) return;
    navigator.pushAndRemoveUntil(
      MaterialPageRoute(
        builder: (_) => ProfessionalVerificationScreen(role: role),
      ),
      (route) => false,
    );
  } catch (_) {}
}
