import 'dart:async';

import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:easy_localization/easy_localization.dart';
import 'services/api_service.dart';
import 'services/incoming_call_service.dart';
import 'services/phone_auth_service.dart';
import 'terms_acceptance_screen.dart';

import 'screens/onboarding_screen.dart';

import 'pharmacy_dashboard.dart';
import 'lab_dashboard.dart';
import 'screens/doctor_dashboard.dart';

import 'screens/patient/patient_main.dart';
import 'screens/patient/profile_setup_page.dart';

import 'doctor_profile_setup.dart';
import 'lab_profile_setup.dart';
import 'pharmacy_profile_setup.dart';
import 'professional_verification_screen.dart';
import 'screens/admin/admin_dashboard.dart';

class LoginScreen extends StatefulWidget {
  final String role;

  const LoginScreen({
    super.key,
    required this.role,
  });

  @override
  State<LoginScreen> createState() => _LoginScreenState();
}

class _LoginScreenState extends State<LoginScreen> {
  // ================= CONTROLLERS =================

  final TextEditingController phoneController = TextEditingController();

  final TextEditingController otpController = TextEditingController();

  // Admin signs in with email/phone + password instead of phone OTP.
  final TextEditingController adminIdentifierController =
      TextEditingController();
  final TextEditingController adminPasswordController =
      TextEditingController();
  bool hideAdminPassword = true;

  bool get _isAdmin => widget.role.trim().toLowerCase() == "admin";

  final TextEditingController nameController = TextEditingController();

  // ================= ADDRESS CONTROLLERS =================

  final TextEditingController fullAddressController = TextEditingController();

  final TextEditingController landmarkController = TextEditingController();

  final TextEditingController cityController = TextEditingController();

  final TextEditingController stateController = TextEditingController();

  final TextEditingController pincodeController = TextEditingController();

  String selectedAddressLabel = "Home";

  // Address is typed by the user; no map or GPS lookup is used.
  double? selectedLatitude;
  double? selectedLongitude;


  // ================= VARIABLES =================

  bool isLogin = true;

  bool isLoading = false;
  bool isCompletingPhoneVerification = false;

  // Sign-in method chosen on this screen: one or the other.
  //   null    -> show "Continue with mobile number" / "Continue with email"
  //   'phone' -> mobile number + code by SMS (Firebase)
  //   'email' -> email address + code by email (HealthHome server); a new
  //              account then adds its details and mobile number once
  String? authMethod;

  // Email sign-in state.
  final TextEditingController emailController = TextEditingController();
  final TextEditingController emailCodeController = TextEditingController();
  bool emailCodeSent = false;
  String? emailCodeSentTo;
  String? verifiedEmail;
  String? verifiedEmailToken;
  DateTime? emailResendAllowedAt;
  PhoneOtpChallenge? phoneOtpChallenge;
  int? otpResendToken;
  int otpRequestGeneration = 0;
  // Client-side throttle for SMS requests. Repeated sends from one device are
  // what make Firebase return too-many-requests (Android error 17010).
  DateTime? otpRequestBlockedUntil;
  static const Duration _otpResendCooldown = Duration(seconds: 60);
  static const Duration _otpTooManyRequestsBackoff = Duration(minutes: 15);
  String? otpPhoneNumber;
  String? verifiedFirebaseIdToken;
  String? verifiedPhoneNumber;

  // ================= DISPOSE =================

  @override
  void dispose() {
    phoneController.dispose();
    emailController.dispose();
    emailCodeController.dispose();

    otpController.dispose();

    adminIdentifierController.dispose();
    adminPasswordController.dispose();

    nameController.dispose();

    fullAddressController.dispose();
    landmarkController.dispose();
    cityController.dispose();
    stateController.dispose();
    pincodeController.dispose();

    super.dispose();
  }

  // =========================================================
  // ======================== BUILD ==========================
  // =========================================================

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.white,
      body: SafeArea(
        child: SingleChildScrollView(
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const SizedBox(height: 10),

                // ================= BACK BUTTON =================

                GestureDetector(
                  onTap: () {
                    Navigator.pushReplacement(
                      context,
                      MaterialPageRoute(
                        builder: (_) => const OnboardingScreen(),
                      ),
                    );
                  },
                  child: const Icon(
                    Icons.arrow_back_ios,
                    size: 28,
                    color: Color(0xff111827),
                  ),
                ),

                const SizedBox(height: 25),

                // ================= TITLE =================

                Text(
                  isLogin ? "welcomeBack".tr() : "createAccount".tr(),
                  style: const TextStyle(
                    fontSize: 34,
                    fontWeight: FontWeight.bold,
                    color: Color(0xff111827),
                  ),
                ),

                const SizedBox(height: 10),

                // ================= SUBTITLE =================

                Text(
                  isLogin
                      ? 'loginAs'.tr(namedArgs: {'role': widget.role})
                      : "signUpToGetStarted".tr(),
                  style: const TextStyle(
                    color: Colors.grey,
                    fontSize: 17,
                  ),
                ),

                const SizedBox(height: 35),

                // =================================================
                // ================= LOGIN / SIGNUP TAB ============
                // =================================================

                Row(
                  children: [
                    // ================= LOGIN =================

                    GestureDetector(
                      onTap: () {
                    _setLoginMode(true);
                      },
                      child: Column(
                        children: [
                          Text(
                            "login".tr(),
                            style: TextStyle(
                              fontSize: 20,
                              fontWeight: FontWeight.bold,
                              color: isLogin
                                  ? const Color(
                                      0xff00C2CB,
                                    )
                                  : Colors.grey,
                            ),
                          ),
                          const SizedBox(height: 6),
                          Container(
                            height: 3,
                            width: 55,
                            decoration: BoxDecoration(
                              color: isLogin
                                  ? const Color(
                                      0xff00C2CB,
                                    )
                                  : Colors.transparent,
                              borderRadius: BorderRadius.circular(
                                20,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),

                    const SizedBox(width: 35),

                    // ================= SIGN UP =================
                  ],
                ),

                const SizedBox(height: 40),

                // =================================================
                // ================= FULL NAME =====================
                // =================================================

                if (_showEmailDetailsStep) _buildEmailVerifiedBanner(),

                if (_showSignUpDetails)
                  buildField(
                    controller: nameController,
                    hint: "fullName".tr(),
                    icon: Icons.person,
                    keyboardType: TextInputType.name,
                  ),

                // =================================================
                // ================= ADDRESS =======================
                // =================================================

                if (_showSignUpDetails) ...[
                  const SizedBox(height: 5),
                  DropdownButtonFormField<String>(
                    initialValue: selectedAddressLabel,
                    decoration: InputDecoration(
                      hintText: "addressType".tr(),
                      prefixIcon: const Icon(
                        Icons.label_outline,
                        color: Color(0xff00C2CB),
                      ),
                      filled: true,
                      fillColor: const Color(0xffF5F7FB),
                      contentPadding: const EdgeInsets.symmetric(
                        vertical: 20,
                        horizontal: 18,
                      ),
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(18),
                        borderSide: BorderSide.none,
                      ),
                    ),
                    items: [
                      DropdownMenuItem(
                        value: "Home",
                        child: Text("home".tr()),
                      ),
                      DropdownMenuItem(
                        value: "Work",
                        child: Text("work".tr()),
                      ),
                      DropdownMenuItem(
                        value: "College",
                        child: Text("college".tr()),
                      ),
                      DropdownMenuItem(
                        value: "Other",
                        child: Text("other".tr()),
                      ),
                    ],
                    onChanged: (value) {
                      if (value == null) return;
                      setState(() {
                        selectedAddressLabel = value;
                      });
                    },
                  ),
                  const SizedBox(height: 20),
                  buildField(
                    controller: fullAddressController,
                    hint: "fullAddress".tr(),
                    icon: Icons.home_outlined,
                    keyboardType: TextInputType.streetAddress,
                  ),
                  buildField(
                    controller: landmarkController,
                    hint: "landmarkOptional".tr(),
                    icon: Icons.location_on_outlined,
                    keyboardType: TextInputType.streetAddress,
                  ),
                  buildField(
                    controller: cityController,
                    hint: "city".tr(),
                    icon: Icons.location_city,
                    keyboardType: TextInputType.text,
                  ),
                  buildField(
                    controller: stateController,
                    hint: "state".tr(),
                    icon: Icons.map_outlined,
                    keyboardType: TextInputType.text,
                  ),
                  buildField(
                    controller: pincodeController,
                    hint: "pincode".tr(),
                    icon: Icons.pin_drop_outlined,
                    keyboardType: TextInputType.number,
                  ),
                ],

                // =================================================
                // ================= PHONE =========================
                // =================================================

                if (_isAdmin) ...[
                  buildField(
                    controller: adminIdentifierController,
                    hint: "Admin email or phone",
                    icon: Icons.admin_panel_settings_outlined,
                    keyboardType: TextInputType.emailAddress,
                  ),
                  Padding(
                    padding: const EdgeInsets.only(bottom: 20),
                    child: TextField(
                      controller: adminPasswordController,
                      obscureText: hideAdminPassword,
                      enableSuggestions: false,
                      autocorrect: false,
                      onSubmitted: (_) {
                        if (!isLoading) _handleAdminLogin();
                      },
                      decoration: InputDecoration(
                        hintText: "Password",
                        prefixIcon: const Icon(
                          Icons.lock_outline,
                          color: Color(0xff00C2CB),
                        ),
                        suffixIcon: IconButton(
                          tooltip: hideAdminPassword
                              ? "Show password"
                              : "Hide password",
                          icon: Icon(
                            hideAdminPassword
                                ? Icons.visibility_outlined
                                : Icons.visibility_off_outlined,
                          ),
                          onPressed: () => setState(
                            () => hideAdminPassword = !hideAdminPassword,
                          ),
                        ),
                        filled: true,
                        fillColor: const Color(0xffF5F7FB),
                        contentPadding: const EdgeInsets.symmetric(
                          vertical: 20,
                        ),
                        border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(18),
                          borderSide: BorderSide.none,
                        ),
                      ),
                    ),
                  ),
                ],

                if (!_isAdmin && authMethod == null) _buildMethodChooser(),

                if (_showEmailDetailsStep) ...[
                  buildField(
                    controller: phoneController,
                    hint: "mobileNumber".tr(),
                    icon: Icons.phone,
                    keyboardType: TextInputType.phone,
                    helperText:
                        "Used for appointments, orders and deliveries. No SMS code needed.",
                  ),
                ],

                if (_showPhoneStep || _showEmailStep) _buildSwitchMethodLink(),

                if (_showEmailStep) _buildEmailStep(),

                if (_showPhoneStep)
                buildField(
                  controller: phoneController,
                  hint: "mobileNumber".tr(),
                  icon: Icons.phone,
                  keyboardType: TextInputType.phone,
                  onChanged: _handlePhoneChanged,
                ),

                if (_showPhoneStep &&
                    phoneOtpChallenge != null &&
                    verifiedFirebaseIdToken == null) ...[
                  buildField(
                    controller: otpController,
                    hint: "enterOtp".tr(),
                    icon: Icons.sms_outlined,
                    keyboardType: TextInputType.number,
                    maxLength: 6,
                  ),
                  Row(
                    children: [
                      TextButton(
                        onPressed: isLoading ? null : _resendOtp,
                        child: Text("resendOtp".tr()),
                      ),
                      const Spacer(),
                      TextButton(
                        onPressed: isLoading ? null : _clearPhoneVerification,
                        child: Text("changePhone".tr()),
                      ),
                    ],
                  ),
                  // Some networks delay or block SMS codes; offer email.
                  Align(
                    alignment: Alignment.centerLeft,
                    child: TextButton.icon(
                      onPressed: isLoading ? null : () => _switchMethod('email'),
                      icon: const Icon(Icons.email_outlined, size: 18),
                      label: const Text("Didn't get the SMS? Get a code by email"),
                    ),
                  ),
                ],
                if (_showPhoneStep &&
                    (phoneOtpChallenge != null ||
                        verifiedFirebaseIdToken != null))
                  Padding(
                    padding: const EdgeInsets.only(bottom: 20),
                    child: Text(
                      "otpSentTo".tr(namedArgs: {
                        "phone": otpPhoneNumber ?? verifiedPhoneNumber ?? "",
                      }),
                      style: const TextStyle(color: Colors.grey),
                    ),
                  ),

                const SizedBox(height: 30),

                // =================================================
// ================= LOGIN BUTTON ==================
// =================================================

                if (_isAdmin || authMethod != null)
                SizedBox(
                  width: double.infinity,
                  height: 60,
                  child: ElevatedButton(
                    style: ElevatedButton.styleFrom(
                      elevation: 0,
                      backgroundColor: const Color(0xff00C2CB),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(18),
                      ),
                    ),
                    onPressed: isLoading
                        ? null
                        : () async {
                            // =================================================
                            // LOGIN / SIGNUP → EXISTING FLOW
                            // =================================================

                            if (_isAdmin) {
                              await _handleAdminLogin();
                            } else if (authMethod == 'email') {
                              await _handleEmailSubmit();
                            } else {
                              await handleSubmit();
                            }
                          },
                    child: isLoading
                        ? const SizedBox(
                            width: 25,
                            height: 25,
                            child: CircularProgressIndicator(
                              color: Colors.white,
                              strokeWidth: 3,
                            ),
                          )
                        : Text(
                            _isAdmin
                                ? "login".tr()
                                : authMethod == 'email'
                                    ? _emailButtonLabel
                                    : _buttonLabel.tr(),
                            style: const TextStyle(
                              color: Colors.white,
                              fontSize: 20,
                              fontWeight: FontWeight.bold,
                            ),
                          ),
                  ),
                ),

                const SizedBox(height: 35),

                const SizedBox(height: 30),

                // =================================================
                // ================= BOTTOM SWITCH =================
                // =================================================

                if (widget.role.toLowerCase() != "admin")
                  Center(
                    child: GestureDetector(
                      onTap: () {
                        _setLoginMode(!isLogin);
                      },
                      child: RichText(
                        text: TextSpan(
                          text: isLogin
                              ? "newHere".tr()
                              : "alreadyHaveAccount".tr(),
                          style: const TextStyle(
                            color: Colors.grey,
                            fontSize: 16,
                          ),
                          children: [
                            TextSpan(
                              text: isLogin ? "signUp".tr() : "login".tr(),
                              style: const TextStyle(
                                color: Color(
                                  0xff00C2CB,
                                ),
                                fontWeight: FontWeight.bold,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),

                const SizedBox(height: 25),
              ],
            ),
          ),
        ),
      ),
    );
  }

  // =========================================================
  // ====================== HANDLE SUBMIT ====================
  // =========================================================

  bool get _showPhoneStep => !_isAdmin && authMethod == 'phone';
  bool get _showEmailStep =>
      !_isAdmin && authMethod == 'email' && verifiedEmailToken == null;
  // A verified email with no account yet: add details + mobile number.
  bool get _showEmailDetailsStep =>
      !_isAdmin && !isLogin && authMethod == 'email' && verifiedEmailToken != null;
  bool get _showSignUpDetails =>
      !isLogin && (authMethod == 'phone' || _showEmailDetailsStep);

  String get _emailButtonLabel {
    if (verifiedEmailToken != null) return "Create account";
    final email = emailController.text.trim().toLowerCase();
    return emailCodeSent && emailCodeSentTo == email ? "Verify code" : "Send code";
  }

  String get _buttonLabel {
    final currentPhone = _toE164Phone(phoneController.text);
    if (verifiedFirebaseIdToken != null &&
        currentPhone != null &&
        currentPhone == verifiedPhoneNumber) {
      return isLogin ? "continue" : "signUp";
    }
    return phoneOtpChallenge == null ? "sendOtp" : "verifyOtp";
  }

  String? _toE164Phone(String rawPhone) {
    final trimmed = rawPhone.trim();
    final digits = trimmed.replaceAll(RegExp(r'\D'), '');
    if (RegExp(r'^[6-9]\d{9}$').hasMatch(digits)) return '+91$digits';
    if (RegExp(r'^91[6-9]\d{9}$').hasMatch(digits)) return '+$digits';
    if (digits.length < 8 || digits.length > 15 || digits.startsWith('0')) {
      return null;
    }
    return '+$digits';
  }

  void _handlePhoneChanged(String value) {
    final normalizedPhone = _toE164Phone(value);
    if ((otpPhoneNumber != null && otpPhoneNumber != normalizedPhone) ||
        (verifiedPhoneNumber != null && verifiedPhoneNumber != normalizedPhone)) {
      _clearPhoneVerification();
    }
  }

  void _setLoginMode(bool value) {
    // Admin has no sign-up; admin accounts come only from the server .env.
    if (_isAdmin && !value) return;
    if (isLogin == value) return;
    // Close the keyboard so the next field opens with its own keyboard type.
    FocusManager.instance.primaryFocus?.unfocus();
    otpRequestGeneration++;
    setState(() {
      isLogin = value;
      authMethod = null;
      _resetEmailState();
      phoneOtpChallenge = null;
      otpResendToken = null;
      otpPhoneNumber = null;
      verifiedFirebaseIdToken = null;
      verifiedPhoneNumber = null;
      otpController.clear();
    });
  }

  void _clearPhoneVerification() {
    otpRequestGeneration++;
    setState(() {
      phoneOtpChallenge = null;
      otpResendToken = null;
      otpPhoneNumber = null;
      verifiedFirebaseIdToken = null;
      verifiedPhoneNumber = null;
      otpController.clear();
    });
  }

  Future<void> _requestOtp(String e164Phone, {bool resend = false}) async {
    final blockedUntil = otpRequestBlockedUntil;
    if (blockedUntil != null && DateTime.now().isBefore(blockedUntil)) {
      final seconds = blockedUntil.difference(DateTime.now()).inSeconds + 1;
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              'Please wait $seconds seconds before requesting another OTP.',
            ),
          ),
        );
      }
      return;
    }
    // Block immediately so double taps cannot send two SMS requests.
    otpRequestBlockedUntil = DateTime.now().add(_otpResendCooldown);
    final generation = ++otpRequestGeneration;
    try {
      final challenge = await PhoneAuthService.sendCode(
        e164Phone,
        forceResendingToken: resend ? otpResendToken : null,
        onAutoVerified: (credential) {
          unawaited(_completeAutomatically(credential, e164Phone, generation));
        },
      );
      if (!mounted || generation != otpRequestGeneration) return;
      setState(() {
        phoneOtpChallenge = challenge;
        otpPhoneNumber = e164Phone;
        otpResendToken = challenge.resendToken ?? otpResendToken;
        otpController.clear();
      });
    } catch (error) {
      otpRequestBlockedUntil = error is FirebaseAuthException &&
              error.code == 'too-many-requests'
          ? DateTime.now().add(_otpTooManyRequestsBackoff)
          // Let the user correct a bad number or retry a network failure.
          : null;
      _showAuthError(error);
    }
  }

  Future<void> _resendOtp() async {
    final e164Phone = _toE164Phone(phoneController.text);
    if (e164Phone == null) return;
    setState(() => isLoading = true);
    try {
      await _requestOtp(e164Phone, resend: true);
    } finally {
      if (mounted && !isCompletingPhoneVerification) {
        setState(() => isLoading = false);
      }
    }
  }

  Future<void> _completeAutomatically(
    PhoneAuthCredential credential,
    String e164Phone,
    int generation,
  ) async {
    if (!mounted || generation != otpRequestGeneration || isCompletingPhoneVerification) {
      return;
    }
    setState(() {
      isCompletingPhoneVerification = true;
      isLoading = true;
    });
    try {
      final verifiedUser = await PhoneAuthService.signInAutomatically(
        credential,
      );
      await _acceptVerifiedCredential(verifiedUser, e164Phone, generation);
    } catch (error) {
      _showAuthError(error);
    } finally {
      isCompletingPhoneVerification = false;
      if (mounted) setState(() => isLoading = false);
    }
  }

  Future<void> _acceptVerifiedCredential(
    User user,
    String e164Phone,
    int generation,
  ) async {
    if (!mounted || generation != otpRequestGeneration) return;
    final idToken = await user.getIdToken(true);
    if (!mounted) return;
    if (idToken == null || idToken.isEmpty) {
      throw FirebaseAuthException(
        code: 'phone-auth-token-missing',
        message: 'Could not create a verified phone session. Please try again.',
      );
    }

    otpRequestGeneration++;
    setState(() {
      verifiedFirebaseIdToken = idToken;
      verifiedPhoneNumber = e164Phone;
      otpPhoneNumber = e164Phone;
      phoneOtpChallenge = null;
      otpResendToken = null;
      otpController.clear();
    });
    await _submitVerifiedPhone(e164Phone, idToken);
  }

  Future<void> _submitVerifiedPhone(String e164Phone, String idToken) async {
    final inputPhone = phoneController.text.trim();
    if (isLogin) {
      // An existing account is logged in straight away; a new number
      // continues to sign-up (from the sign-up page) with the same token.
      await handleLogin(
        inputPhone.isEmpty ? e164Phone : inputPhone,
        idToken,
        continueToSignUp: !isLogin,
      );
    } else {
      await handleSignUp(inputPhone.isEmpty ? e164Phone : inputPhone, idToken);
    }
  }

  void _showAuthError(Object error) {
    if (!mounted) return;
    String message = error.toString();
    if (error is FirebaseAuthException) {
      // Keep the exact Firebase code visible in logs. It distinguishes quota,
      // region-policy, reCAPTCHA/domain, and Android app-verification failures.
      debugPrint(
        'PHONE AUTH UI ERROR code=${error.code} message=${error.message}',
      );
      final firebaseMessage = error.message?.trim() ?? '';
      message = switch (error.code) {
        'invalid-phone-number' => 'Enter a valid phone number.',
        'invalid-verification-code' => 'The OTP is incorrect. Check the code and try again.',
        'session-expired' => 'The OTP expired. Request a new code.',
        'too-many-requests' =>
          'Firebase temporarily blocked OTP requests from this device due to unusual activity. Stop retrying and try again later. During development, use a Firebase test phone number and code.',
        'quota-exceeded' => 'SMS quota is unavailable. Check Firebase billing/quota or try again later.',
        'billing-not-enabled' => 'Cloud Billing is not enabled for the Firebase project. SMS sign-in cannot work until billing is linked.',
        'network-request-failed' => 'Check your internet connection and try again.',
        'app-not-authorized' =>
          'This Android app is not authorized in Firebase. Check that com.healthhome.in is registered and Phone sign-in is enabled.',
        'missing-client-identifier' =>
          'Firebase could not verify this Android build. Add its SHA-1 and SHA-256 under Firebase Project settings > Your apps, then retry. For Play installs, add the Play app-signing fingerprints too.',
        'operation-not-allowed' => 'Phone sign-in is disabled in Firebase Authentication.',
        'captcha-check-failed' => 'reCAPTCHA verification failed. Please try again.',
        'web-context-cancelled' => 'reCAPTCHA was closed before verification. Please try again.',
        'invalid-app-credential' => 'reCAPTCHA token was rejected or expired. On web, check Authorized domains and reCAPTCHA/App Check settings; on Android, check SHA fingerprints.',
        'phone-auth-unsupported-platform' =>
          'Phone OTP is available in the mobile app and web browser.',
        _ => firebaseMessage.isNotEmpty
            ? '$firebaseMessage (${error.code})'
            : 'Phone verification failed (${error.code}).',
      };
    } else {
      debugPrint('PHONE AUTH UI ERROR error=$error');
    }
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(message)));
  }

  // =========================================================
  // ==================== EMAIL SIGN-IN ======================
  // =========================================================
  // The HealthHome server emails a 6-digit code. Existing email accounts
  // log in straight away; new users add their details and mobile number
  // once (no SMS needed).

  void _showMessage(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(message)));
  }

  bool _isValidEmail(String email) =>
      RegExp(r'^[^\s@]+@[^\s@]+\.[a-zA-Z]{2,}$').hasMatch(email);

  void _resetEmailState() {
    emailCodeController.clear();
    emailCodeSent = false;
    emailCodeSentTo = null;
    verifiedEmail = null;
    verifiedEmailToken = null;
  }

  void _handleEmailChanged(String value) {
    final email = value.trim().toLowerCase();
    if (emailCodeSent && emailCodeSentTo != email) {
      setState(() {
        emailCodeSent = false;
        emailCodeController.clear();
      });
    } else {
      setState(() {}); // refresh the button label
    }
  }

  Future<void> _sendEmailCode(String email) async {
    final waitUntil = emailResendAllowedAt;
    if (waitUntil != null && DateTime.now().isBefore(waitUntil)) {
      final seconds = waitUntil.difference(DateTime.now()).inSeconds + 1;
      _showMessage('Please wait $seconds seconds before asking for another code.');
      return;
    }
    setState(() => isLoading = true);
    try {
      final response = await ApiService.sendEmailCode(email);
      if (!mounted) return;
      final retry = response['retryAfterSeconds'] ?? response['resendAfterSeconds'];
      if (retry is num) {
        emailResendAllowedAt = DateTime.now().add(Duration(seconds: retry.toInt()));
      }
      if (response['success'] == true) {
        setState(() {
          emailCodeSent = true;
          emailCodeSentTo = email;
          emailCodeController.clear();
        });
        _showMessage(
          '${response['message'] ?? 'We sent a code to $email.'} Check your inbox and spam folder.',
        );
      } else {
        _showMessage(response['message']?.toString() ?? 'Could not send the code. Please try again.');
      }
    } finally {
      if (mounted) setState(() => isLoading = false);
    }
  }

  Future<void> _handleEmailSubmit() async {
    if (verifiedEmailToken != null) {
      await _handleEmailSignUp();
      return;
    }
    final email = emailController.text.trim().toLowerCase();
    if (!_isValidEmail(email)) {
      _showMessage('Enter a valid email address.');
      return;
    }
    if (!emailCodeSent || emailCodeSentTo != email) {
      await _sendEmailCode(email);
      return;
    }
    final code = emailCodeController.text.trim();
    if (!RegExp(r'^\d{6}$').hasMatch(code)) {
      _showMessage('Enter the 6-digit code from your email.');
      return;
    }
    setState(() => isLoading = true);
    try {
      final response = await ApiService.verifyEmailCode(email: email, code: code);
      if (!mounted) return;
      if (response['success'] != true) {
        if (response['code'] == 'EMAIL_CODE_EXPIRED') {
          setState(() {
            emailCodeSent = false;
            emailCodeController.clear();
          });
        }
        _showMessage(response['message']?.toString() ?? 'The code is incorrect.');
        return;
      }
      setState(() {
        verifiedEmail = email;
        verifiedEmailToken = response['emailToken']?.toString();
      });
      // Logs in if this email has an account; otherwise opens sign-up.
      await handleLogin('', verifiedEmailToken!);
    } catch (error) {
      _showMessage('Something went wrong. Please try again.');
    } finally {
      if (mounted) setState(() => isLoading = false);
    }
  }

  // New email account: details + mobile number entered once (no SMS).
  Future<void> _handleEmailSignUp() async {
    final digits = phoneController.text.replaceAll(RegExp(r'\D'), '');
    final local = digits.length == 12 && digits.startsWith('91')
        ? digits.substring(2)
        : digits;
    if (!RegExp(r'^[6-9]\d{9}$').hasMatch(local)) {
      _showMessage("validMobileNumber".tr());
      return;
    }
    setState(() => isLoading = true);
    try {
      await handleSignUp(local, verifiedEmailToken!);
    } catch (error) {
      _showMessage('Something went wrong. Please try again.');
    } finally {
      if (mounted) setState(() => isLoading = false);
    }
  }

  void _emailTokenExpired() {
    setState(() {
      isLogin = true;
      _resetEmailState();
    });
  }

  Widget _buildEmailStep() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        buildField(
          controller: emailController,
          hint: "Email address",
          icon: Icons.email_outlined,
          keyboardType: TextInputType.emailAddress,
          onChanged: _handleEmailChanged,
        ),
        if (emailCodeSent) ...[
          buildField(
            controller: emailCodeController,
            hint: "Enter the 6-digit code",
            icon: Icons.mark_email_read_outlined,
            keyboardType: TextInputType.number,
            maxLength: 6,
          ),
          Row(
            children: [
              TextButton(
                onPressed: isLoading
                    ? null
                    : () => _sendEmailCode(emailController.text.trim().toLowerCase()),
                child: const Text("Resend code"),
              ),
              const Spacer(),
              TextButton(
                onPressed: isLoading
                    ? null
                    : () => setState(() {
                          emailCodeSent = false;
                          emailCodeController.clear();
                        }),
                child: const Text("Change email"),
              ),
            ],
          ),
          Padding(
            padding: const EdgeInsets.only(bottom: 20),
            child: Text(
              "Code sent to ${emailCodeSentTo ?? ''}. Check your inbox and spam folder.",
              style: const TextStyle(color: Colors.grey),
            ),
          ),
        ],
      ],
    );
  }

  Widget _methodButton({
    required String label,
    required Widget leading,
    required VoidCallback? onPressed,
    bool loading = false,
    bool filled = false,
  }) {
    return SizedBox(
      height: 58,
      child: OutlinedButton(
        onPressed: onPressed,
        style: OutlinedButton.styleFrom(
          backgroundColor: filled ? const Color(0xff00C2CB) : Colors.white,
          foregroundColor: filled ? Colors.white : Colors.black87,
          side: BorderSide(
            color: filled ? const Color(0xff00C2CB) : Colors.grey.shade300,
          ),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(18),
          ),
        ),
        child: loading
            ? const SizedBox(
                width: 22,
                height: 22,
                child: CircularProgressIndicator(strokeWidth: 2.5),
              )
            : Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  leading,
                  const SizedBox(width: 12),
                  Text(
                    label,
                    style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w600),
                  ),
                ],
              ),
      ),
    );
  }

  Widget _buildMethodChooser() {
    final busy = isLoading;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _methodButton(
          label: isLogin ? 'Continue with mobile number' : 'Sign up with mobile number',
          filled: true,
          onPressed: busy ? null : () => _switchMethod('phone'),
          leading: const Icon(Icons.phone_iphone, color: Colors.white),
        ),
        const SizedBox(height: 14),
        _methodButton(
          label: isLogin ? 'Continue with email' : 'Sign up with email',
          onPressed: busy ? null : () => _switchMethod('email'),
          leading: const Icon(Icons.email_outlined, color: Color(0xff00A3AB)),
        ),
        const SizedBox(height: 14),
        Text(
          isLogin
              ? 'Use the same method you signed up with.'
              : 'Choose one. You will use the same method to log in next time.',
          textAlign: TextAlign.center,
          style: TextStyle(color: Colors.grey.shade600, fontSize: 13),
        ),
        const SizedBox(height: 22),
      ],
    );
  }

  Widget _buildEmailVerifiedBanner() {
    return Container(
      margin: const EdgeInsets.only(bottom: 18),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: const Color(0xffE6FAFB),
        borderRadius: BorderRadius.circular(14),
      ),
      child: Row(
        children: [
          const Icon(Icons.verified_user, color: Color(0xff00A3AB)),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              'Email verified: ${verifiedEmail ?? ''}. Add your details and mobile number to finish.',
              style: const TextStyle(fontSize: 14, color: Color(0xff00727A)),
            ),
          ),
          TextButton(
            onPressed: isLoading ? null : () => _switchMethod(null),
            child: const Text('Change'),
          ),
        ],
      ),
    );
  }

  Widget _buildSwitchMethodLink() {
    final toEmail = authMethod == 'phone';
    return Align(
      alignment: Alignment.centerRight,
      child: TextButton.icon(
        onPressed: isLoading ? null : () => _switchMethod(toEmail ? 'email' : 'phone'),
        icon: const Icon(Icons.swap_horiz, size: 18),
        label: Text(toEmail ? 'Use email instead' : 'Use mobile number instead'),
      ),
    );
  }

  // Switches between mobile number, email, or back to the choice buttons.
  Future<void> _switchMethod(String? method) async {
    FocusManager.instance.primaryFocus?.unfocus();
    otpRequestGeneration++;
    if (authMethod == 'phone') await PhoneAuthService.signOut();
    if (!mounted) return;
    setState(() {
      authMethod = method;
      _resetEmailState();
      phoneOtpChallenge = null;
      otpResendToken = null;
      otpPhoneNumber = null;
      verifiedFirebaseIdToken = null;
      verifiedPhoneNumber = null;
      otpController.clear();
    });
  }

  Future<void> handleSubmit() async {
    final phone = phoneController.text.trim();
    final e164Phone = _toE164Phone(phone);
    if (e164Phone == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text("validMobileNumber".tr())),
      );
      return;
    }

    setState(() => isLoading = true);

    try {
      if (verifiedFirebaseIdToken != null && verifiedPhoneNumber == e164Phone) {
        await _submitVerifiedPhone(e164Phone, verifiedFirebaseIdToken!);
      } else if (phoneOtpChallenge == null || otpPhoneNumber != e164Phone) {
        await _requestOtp(e164Phone);
      } else {
        final code = otpController.text.trim();
        if (!RegExp(r'^\d{6}$').hasMatch(code)) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text("enterOtp".tr())),
          );
          return;
        }
        final generation = otpRequestGeneration;
        isCompletingPhoneVerification = true;
        try {
          final verifiedUser = await PhoneAuthService.confirmCode(
            phoneOtpChallenge!,
            code,
          );
          await _acceptVerifiedCredential(verifiedUser, e164Phone, generation);
        } finally {
          isCompletingPhoneVerification = false;
        }
      }
    } catch (error) {
      _showAuthError(error);
    } finally {
      if (mounted && !isCompletingPhoneVerification) {
        setState(() => isLoading = false);
      }
    }
  }

  // =========================================================
  // ======================== LOGIN ==========================
  // =========================================================

  Future<void> handleLogin(
    String phone,
    String firebaseIdToken, {
    bool retryAfterTerms = false,
    bool continueToSignUp = false,
  }) async {
    final prefs = await SharedPreferences.getInstance();
    final viaEmail = authMethod == 'email';
    final response = await ApiService.loginUser(
      // Email sign-in reuses its email token; phone sign-in asks Firebase
      // for a fresh ID token on retry.
      idToken: retryAfterTerms && !viaEmail
          ? await PhoneAuthService.currentIdToken()
          : firebaseIdToken,
      viaEmail: viaEmail,
      role: widget.role,
      termsAcceptanceToken:
          prefs.getString('termsAcceptanceToken_${widget.role.toLowerCase()}'),
    );

    // ================= LOGIN FAILED =================

    if (response["success"] != true) {
      if (!mounted) return;
      if (response['code'] == 'TERMS_ACCEPTANCE_REQUIRED' &&
          widget.role.toLowerCase() != 'admin') {
        if (retryAfterTerms) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(
              content: Text(
                'Terms acceptance could not be applied. Please try again.',
              ),
            ),
          );
          return;
        }

        await _clearSavedTermsAcceptance(prefs);
        if (!mounted) return;
        final accepted = await _openCurrentTerms();
        if (accepted && mounted) {
          await handleLogin(
            phone,
            firebaseIdToken,
            retryAfterTerms: true,
            continueToSignUp: continueToSignUp,
          );
        }
        return;
      }

      if (response['code'] == 'ACCOUNT_NOT_FOUND' && viaEmail) {
        setState(() => isLogin = false);
        _showMessage('Email verified. Add your details and mobile number to create your account.');
        return;
      }

      if (response['code'] == 'EMAIL_TOKEN_INVALID') {
        _emailTokenExpired();
      }

      if (response['code'] == 'ACCOUNT_NOT_FOUND') {
        if (continueToSignUp) {
          await handleSignUp(phone, firebaseIdToken);
          return;
        }
        setState(() {
          isLogin = false;
          phoneOtpChallenge = null;
          otpResendToken = null;
          verifiedFirebaseIdToken = firebaseIdToken;
          verifiedPhoneNumber = otpPhoneNumber ?? _toE164Phone(phone);
        });
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Phone verified. Complete your details to create an account.')),
        );
        return;
      }

      if (response['code'] == 'FIREBASE_ID_TOKEN_INVALID') {
        _clearPhoneVerification();
      }

      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            response["message"]?.toString() ?? "loginFailed".tr(),
          ),
        ),
      );

      return;
    }

    if (!mounted) return;

    await _finishSuccessfulLogin(response);
  }

  // =========================================================
  // ================== ADMIN PASSWORD LOGIN =================
  // =========================================================

  Future<void> _handleAdminLogin() async {
    final identifier = adminIdentifierController.text.trim();
    final password = adminPasswordController.text;
    if (identifier.isEmpty || password.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text("Enter your admin email or phone and password."),
        ),
      );
      return;
    }

    setState(() => isLoading = true);
    try {
      final response = await ApiService.adminLogin(
        identifier: identifier,
        password: password,
      );
      if (!mounted) return;
      if (response["success"] != true) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              response["message"]?.toString() ?? "loginFailed".tr(),
            ),
          ),
        );
        return;
      }
      adminPasswordController.clear();
      await _finishSuccessfulLogin(response);
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text("Unable to sign in right now. Please try again."),
        ),
      );
    } finally {
      if (mounted) setState(() => isLoading = false);
    }
  }

  // Shared by phone-OTP login and admin password login once the server has
  // accepted the sign-in and returned a token and user.
  // Remembered so that confirming account deletion uses the same method
  // (a code by SMS or a code by email).
  Future<void> _rememberSignInMethod(SharedPreferences prefs, dynamic user) async {
    if (_isAdmin) return;
    await prefs.setString("authMethod", authMethod == 'email' ? 'email' : 'phone');
    final email = user is Map ? user["email"]?.toString() ?? '' : '';
    if (authMethod == 'email' && email.isNotEmpty) {
      await prefs.setString("userEmail", email);
    } else {
      await prefs.remove("userEmail");
    }
  }

  Future<void> _finishSuccessfulLogin(Map<String, dynamic> response) async {
    final prefs = await SharedPreferences.getInstance();

    // ================= GET USER DATA =================

    final user = response["user"];

    if (user == null) {
      throw Exception(
        "userDataNotReceived".tr(),
      );
    }

    final String userRole = user["role"].toString().toLowerCase();

    final String userName = user["name"].toString();

    final String userPhone = user["phone"].toString();

    // =====================================================
    // ================= SHARED PREFERENCES =================
    // =====================================================

    // =====================================================
    // SAVE LOGIN TOKEN BEFORE VERIFICATION CHECK
    // =====================================================

    final String loginToken = response["token"]?.toString() ?? "";

    if (loginToken.isEmpty) {
      throw Exception(
        "Login token not received from server",
      );
    }

    await prefs.setString(
      "token",
      loginToken,
    );
    await _rememberSignInMethod(prefs, user);
    await _clearSavedTermsAcceptance(prefs);

    await prefs.setBool(
      "isLoggedIn",
      true,
    );

    // Persist identity before the pending-professional early return so the
    // verification page can route to the correct profile/dashboard later.
    await prefs.setString("userName", userName);
    await prefs.setString("userPhone", userPhone);
    await prefs.setString("userRole", userRole);
    await IncomingCallService.registerCurrentDevice();

    debugPrint(
      "LOGIN TOKEN SAVED BEFORE VERIFICATION CHECK",
    );
    // =====================================================
    // PROFESSIONAL VERIFICATION CHECK
    // =====================================================

    final String verificationStatus =
        user["verificationStatus"]?.toString().toUpperCase() ?? "NOT_REQUIRED";

    final String verificationId = user["verificationId"]?.toString() ?? "";

    debugPrint(
      "VERIFICATION STATUS = $verificationStatus",
    );

    debugPrint(
      "VERIFICATION ID = $verificationId",
    );

    // =====================================================
    // CHECK PROFESSIONAL ACCOUNT
    // =====================================================

    final bool isProfessional = userRole == "doctor" ||
        userRole == "laboratory" ||
        userRole == "lab" ||
        userRole == "pharmacy";

    // =====================================================
    // BLOCK PROFESSIONAL IF NOT APPROVED
    // =====================================================

    if (isProfessional && verificationStatus != "APPROVED") {
      if (!mounted) return;

      Navigator.pushReplacement(
        context,
        MaterialPageRoute(
          builder: (_) => ProfessionalVerificationScreen(
            role: userRole,
          ),
        ),
      );

      return;
    }

    debugPrint(
      "================================",
    );

    debugPrint(
      "LOGIN SUCCESS",
    );

    debugPrint(
      "USER NAME  = $userName",
    );

    debugPrint(
      "USER PHONE = $userPhone",
    );

    debugPrint(
      "USER ROLE  = $userRole",
    );

    debugPrint(
      "================================",
    );

    // =====================================================
    // ================= SHARED PREFERENCES =================
    // =====================================================

    // Token and login state were already saved before the
    // professional verification check. Continue saving the
    // remaining user information here.

    await prefs.setString(
      "token",
      response["token"]?.toString() ?? "",
    );

    await prefs.setBool(
      "isLoggedIn",
      true,
    );

    await prefs.setString(
      "userName",
      userName,
    );

    await prefs.setString(
      "userPhone",
      userPhone,
    );

    await prefs.setString(
      "userRole",
      userRole,
    );

    // =====================================================
    // ================= ROLE DATA ==========================
    // =====================================================

    if (userRole == "patient") {
      await prefs.setString(
        "patientName",
        userName,
      );

      await prefs.setString(
        "patientPhone",
        userPhone,
      );
    } else if (userRole == "doctor") {
      await prefs.setString(
        "doctorName",
        userName,
      );

      await prefs.setString(
        "doctorPhone",
        userPhone,
      );
    } else if (userRole == "lab" || userRole == "laboratory") {
      await prefs.setString(
        "labName",
        userName,
      );

      await prefs.setString(
        "labPhone",
        userPhone,
      );
    } else if (userRole == "pharmacy") {
      await prefs.setString(
        "pharmacyName",
        userName,
      );

      await prefs.setString(
        "pharmacyPhone",
        userPhone,
      );
    }


    // =====================================================
    // ================= LOGIN MESSAGE =====================
    // =====================================================

    if (!mounted) return;

    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          "loginSuccessful".tr(),
        ),
      ),
    );

    // =====================================================
    // ================= PROFILE ROUTING ===================
    // =====================================================

    await navigateAfterLogin(
      userRole,
      userPhone,
    );
  }

// =========================================================
// ================= PROFILE NAVIGATION ===================
// =========================================================

  Future<void> navigateAfterLogin(
    String userRole,
    String phone,
  ) async {
    final role = userRole.trim().toLowerCase();

    final cleanPhone = phone.trim();

    if (role == "admin") {
      if (!mounted) return;

      Navigator.pushAndRemoveUntil(
        context,
        MaterialPageRoute(
          builder: (_) => const AdminDashboard(),
        ),
        (route) => false,
      );

      return;
    }
    debugPrint("================================");
    debugPrint("PROFILE NAVIGATION");
    debugPrint("ROLE  = $role");
    debugPrint("PHONE = $cleanPhone");
    debugPrint("================================");

    // =====================================================
    // ====================== PATIENT =======================
    // =====================================================

    if (role == "patient") {
      try {
        final profile = await ApiService.getProfile(
          cleanPhone,
        );

        debugPrint(
          "PATIENT PROFILE RESPONSE = $profile",
        );

        if (!mounted) return;

        if (profile["success"] == true) {
          Navigator.pushAndRemoveUntil(
            context,
            MaterialPageRoute(
              builder: (_) => const PatientMain(),
            ),
            (route) => false,
          );
        } else {
          Navigator.pushReplacement(
            context,
            MaterialPageRoute(
              builder: (_) => const ProfileSetupPage(),
            ),
          );
        }
      } catch (e) {
        debugPrint(
          "PATIENT PROFILE ERROR = $e",
        );

        if (!mounted) return;

        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              "Unable to check patient profile: $e",
            ),
          ),
        );
      }

      return;
    }

    // =====================================================
    // ======================== LAB =========================
    // =====================================================

    if (role == "lab" || role == "laboratory") {
      try {
        debugPrint(
          "CHECKING LAB PROFILE",
        );

        debugPrint(
          "LAB PHONE = $cleanPhone",
        );

        final profile = await ApiService.getLabProfile(
          cleanPhone,
        );

        debugPrint(
          "LAB PROFILE RESPONSE = $profile",
        );

        if (!mounted) return;

        if (profile["success"] == true && profile["lab"] != null) {
          debugPrint(
            "✅ EXISTING LAB FOUND",
          );

          final prefs = await SharedPreferences.getInstance();

          final lab = Map<String, dynamic>.from(
            profile["lab"],
          );

          await prefs.setString(
            "labName",
            lab["name"]?.toString() ?? "",
          );

          await prefs.setString(
            "labPhone",
            lab["phone"]?.toString() ?? cleanPhone,
          );

          Navigator.pushAndRemoveUntil(
            context,
            MaterialPageRoute(
              builder: (_) => const LaboratoryDashboard(),
            ),
            (route) => false,
          );
        } else {
          debugPrint(
            "❌ LAB PROFILE NOT FOUND",
          );

          Navigator.pushReplacement(
            context,
            MaterialPageRoute(
              builder: (_) => const LabProfileSetup(),
            ),
          );
        }
      } catch (e) {
        debugPrint(
          "❌ LAB PROFILE ERROR = $e",
        );

        if (!mounted) return;

        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              "Unable to check lab profile: $e",
            ),
          ),
        );
      }

      return;
    }

    // =====================================================
    // ====================== DOCTOR ========================
    // =====================================================

    if (role == "doctor") {
      try {
        debugPrint(
          "CHECKING DOCTOR PROFILE",
        );

        debugPrint(
          "DOCTOR PHONE = $cleanPhone",
        );

        final profile = await ApiService.getDoctorProfile(
          cleanPhone,
        );

        debugPrint(
          "DOCTOR PROFILE RESPONSE = $profile",
        );

        if (!mounted) return;

        if (profile["success"] == true && profile["doctor"] != null) {
          debugPrint(
            "✅ EXISTING DOCTOR FOUND",
          );

          final prefs = await SharedPreferences.getInstance();

          final doctor = Map<String, dynamic>.from(
            profile["doctor"],
          );

          await prefs.setString(
            "doctorName",
            doctor["name"]?.toString() ?? "",
          );

          await prefs.setString(
            "doctorPhone",
            doctor["phone"]?.toString() ?? cleanPhone,
          );

          Navigator.pushAndRemoveUntil(
            context,
            MaterialPageRoute(
              builder: (_) => DoctorDashboard(),
            ),
            (route) => false,
          );
        } else {
          debugPrint(
            "❌ DOCTOR PROFILE NOT FOUND",
          );

          Navigator.pushReplacement(
            context,
            MaterialPageRoute(
              builder: (_) => DoctorProfileSetup(),
            ),
          );
        }
      } catch (e) {
        debugPrint(
          "❌ DOCTOR PROFILE ERROR = $e",
        );

        if (!mounted) return;

        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              "Unable to check doctor profile: $e",
            ),
          ),
        );
      }

      return;
    }

    // =====================================================
    // ===================== PHARMACY =======================
    // =====================================================

    if (role == "pharmacy") {
      try {
        debugPrint(
          "================================",
        );

        debugPrint(
          "CHECKING PHARMACY PROFILE",
        );

        debugPrint(
          "PHARMACY PHONE = $cleanPhone",
        );

        debugPrint(
          "================================",
        );

        // ===============================================
        // GET PHARMACY FROM MONGODB
        // ===============================================

        final profile = await ApiService.getPharmacyProfile(
          cleanPhone,
        );

        debugPrint(
          "PHARMACY PROFILE RESPONSE = $profile",
        );

        if (!mounted) return;

        // ===============================================
        // EXISTING PHARMACY
        // ===============================================

        if (profile["success"] == true && profile["pharmacy"] != null) {
          debugPrint(
            "✅ EXISTING PHARMACY FOUND",
          );

          final prefs = await SharedPreferences.getInstance();

          final pharmacy = Map<String, dynamic>.from(
            profile["pharmacy"],
          );

          // =============================================
          // SAVE REAL MONGODB DATA
          // =============================================

          await prefs.setString(
            "pharmacyName",
            pharmacy["name"]?.toString() ?? "",
          );

          await prefs.setString(
            "pharmacyPhone",
            pharmacy["phone"]?.toString() ?? cleanPhone,
          );

          debugPrint(
            "PHARMACY NAME = "
            "${pharmacy["name"]}",
          );

          debugPrint(
            "PHARMACY PHONE = "
            "${pharmacy["phone"]}",
          );

          debugPrint(
            "PHARMACY ADDRESS = "
            "${pharmacy["address"]}",
          );

          debugPrint(
            "PHARMACY SHOP TYPE = "
            "${pharmacy["shopType"]}",
          );

          debugPrint(
            "PHARMACY EXPERIENCE = "
            "${pharmacy["experience"]}",
          );

          debugPrint(
            "PHARMACY RATING = "
            "${pharmacy["rating"]}",
          );

          debugPrint(
            "➡️ OPENING PHARMACY DASHBOARD",
          );

          Navigator.pushAndRemoveUntil(
            context,
            MaterialPageRoute(
              builder: (_) => const PharmacyDashboard(),
            ),
            (route) => false,
          );
        }

        // ===============================================
        // NEW PHARMACY
        // ===============================================

        else {
          debugPrint(
            "❌ PHARMACY PROFILE NOT FOUND",
          );

          debugPrint(
            "➡️ OPENING PHARMACY PROFILE SETUP",
          );

          Navigator.pushReplacement(
            context,
            MaterialPageRoute(
              builder: (_) => const PharmacyProfileSetup(),
            ),
          );
        }
      } catch (e) {
        debugPrint(
          "❌ PHARMACY PROFILE ERROR = $e",
        );

        if (!mounted) return;

        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              "Unable to check pharmacy profile: $e",
            ),
          ),
        );
      }

      return;
    }

    // =====================================================
    // ================= UNKNOWN ROLE ======================
    // =====================================================

    if (!mounted) return;

    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          "Unknown user role: $userRole",
        ),
      ),
    );
  }

  // =========================================================
  // ======================== SIGN UP ========================
  // =========================================================

  Future<void> handleSignUp(
    String phone,
    String firebaseIdToken, {
    bool retryAfterTerms = false,
  }) async {
    final name = nameController.text.trim();

    if (name.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            "Please enter your full name",
          ),
        ),
      );

      return;
    }

    // ================= ADDRESS VALIDATION =================

    final fullAddress = fullAddressController.text.trim();

    final city = cityController.text.trim();

    final state = stateController.text.trim();

    final pincode = pincodeController.text.trim();

    if (fullAddress.isEmpty ||
        city.isEmpty ||
        state.isEmpty ||
        pincode.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            "Please enter complete address details",
          ),
        ),
      );
      return;
    }

    if (!RegExp(r'^\d{6}$').hasMatch(pincode)) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            "Enter a valid 6 digit pincode",
          ),
        ),
      );
      return;
    }

    final prefs = await SharedPreferences.getInstance();
    final viaEmail = authMethod == 'email';
    final initiation = await ApiService.registerUser(
      idToken: retryAfterTerms && !viaEmail
          ? await PhoneAuthService.currentIdToken()
          : firebaseIdToken,
      viaEmail: viaEmail,
      name: name,
      role: widget.role.toLowerCase(),
      label: selectedAddressLabel,
      fullAddress: fullAddressController.text.trim(),
      landmark: landmarkController.text.trim(),
      city: cityController.text.trim(),
      state: stateController.text.trim(),
      pincode: pincodeController.text.trim(),
      latitude: selectedLatitude,
      longitude: selectedLongitude,
      // Email accounts send the mobile number entered once at sign-up;
      // phone accounts use the number Firebase verified by SMS.
      phone: viaEmail ? phone : null,
      termsAcceptanceToken:
          prefs.getString('termsAcceptanceToken_${widget.role.toLowerCase()}'),
    );

    // ================= SIGNUP FAILED =================

    if (initiation["success"] != true) {
      if (!mounted) return;
      if (initiation['code'] == 'TERMS_ACCEPTANCE_REQUIRED') {
        if (retryAfterTerms) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(
              content: Text(
                'Terms acceptance could not be applied. Please try again.',
              ),
            ),
          );
          return;
        }

        await _clearSavedTermsAcceptance(prefs);
        if (!mounted) return;
        final accepted = await _openCurrentTerms();
        if (accepted && mounted) {
          await handleSignUp(phone, firebaseIdToken, retryAfterTerms: true);
        }
        return;
      }

      if (initiation['code'] == 'ACCOUNT_ALREADY_EXISTS') {
        setState(() {
          isLogin = true;
          authMethod = null;
          _resetEmailState();
        });
      }
      if (initiation['code'] == 'EMAIL_TOKEN_INVALID') {
        _emailTokenExpired();
      }
      if (initiation['code'] == 'FIREBASE_ID_TOKEN_INVALID') {
        _clearPhoneVerification();
      }
      final errorMessage = initiation['message']?.toString() ?? 'Registration failed';
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(errorMessage),
        ),
      );

      return;
    }

    if (initiation['registered'] != true) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
              'The sign-up service needs to be updated. Please try again shortly.'),
        ),
      );
      return;
    }

    await _clearSavedTermsAcceptance(prefs);
    final roleKey = widget.role.trim().toLowerCase();
    final isProfessional =
        ["doctor", "laboratory", "lab", "pharmacy"].contains(roleKey);
    final user = initiation["user"] is Map
        ? Map<String, dynamic>.from(initiation["user"] as Map)
        : <String, dynamic>{};
    final token = initiation["token"]?.toString().trim() ?? "";
    if (token.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text("Account created, but sign-in could not be completed. Please try again.")),
      );
      return;
    }

    final storedRole = roleKey == "lab" ? "laboratory" : roleKey;
    final userName = user["name"]?.toString() ?? name;
    final userPhone = user["phone"]?.toString() ?? phone;
    await prefs.setString("token", token);
    await _rememberSignInMethod(prefs, user);
    await prefs.setBool("isLoggedIn", true);
    await prefs.setString("userName", userName);
    await prefs.setString("userPhone", userPhone);
    await prefs.setString("userRole", storedRole);
    await prefs.setBool("profileCompleted_$userPhone", false);

    if (storedRole == "patient") {
      await prefs.setString("patientName", userName);
      await prefs.setString("patientPhone", userPhone);
    }
    await IncomingCallService.registerCurrentDevice();

    if (!mounted) return;
    if (isProfessional) {
      Navigator.pushReplacement(
        context,
        MaterialPageRoute(
          builder: (_) => ProfessionalVerificationScreen(
            role: storedRole,
          ),
        ),
      );
      return;
    }

    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(initiation['message']?.toString() ?? "Account Created Successfully")),
    );
    await navigateAfterLogin(storedRole, userPhone);
  }

  Future<bool> _openCurrentTerms() async {
    final accepted = await Navigator.push<bool>(
      context,
      MaterialPageRoute<bool>(
        builder: (_) => TermsAcceptanceScreen(
          selectedRole: widget.role.toLowerCase(),
          roleLabel: widget.role,
          returnToCaller: true,
        ),
      ),
    );
    return accepted ?? false;
  }

  Future<void> _clearSavedTermsAcceptance(SharedPreferences prefs) async {
    final roleKey = widget.role.toLowerCase();
    await prefs.remove('termsAcceptanceToken_$roleKey');
    await prefs.remove('termsAcceptanceVersion_$roleKey');
  }

  // =========================================================
  // ======================= TEXT FIELD ======================
  // =========================================================

  Widget buildField({
    required TextEditingController controller,
    required String hint,
    required IconData icon,
    bool obscure = false,
    TextInputType keyboardType = TextInputType.text,
    int? maxLength,
    String? helperText,
    ValueChanged<String>? onChanged,
  }) {
    return Padding(
      // A key per field stops Flutter from reusing another field's text box
      // when fields appear/disappear (Login <-> Sign Up). Without it, Full
      // Name inherited the phone field's number keyboard.
      key: ObjectKey(controller),
      padding: const EdgeInsets.only(
        bottom: 20,
      ),
      child: TextField(
        controller: controller,
        obscureText: obscure,
        keyboardType: keyboardType,
        maxLength: maxLength,
        onChanged: onChanged,
        decoration: InputDecoration(
          hintText: hint,
          helperText: helperText,
          helperMaxLines: 2,
          prefixIcon: Icon(
            icon,
            color: const Color(
              0xff00C2CB,
            ),
          ),
          filled: true,
          fillColor: const Color(
            0xffF5F7FB,
          ),
          contentPadding: const EdgeInsets.symmetric(
            vertical: 20,
          ),
          border: OutlineInputBorder(
            borderRadius: BorderRadius.circular(
              18,
            ),
            borderSide: BorderSide.none,
          ),
        ),
      ),
    );
  }
}
