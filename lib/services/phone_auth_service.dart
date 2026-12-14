import 'dart:async';

import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/foundation.dart';
import 'package:google_sign_in/google_sign_in.dart';

class PhoneOtpChallenge {
  const PhoneOtpChallenge({
    this.verificationId,
    this.resendToken,
    this.webConfirmation,
  });

  final String? verificationId;
  final int? resendToken;
  final ConfirmationResult? webConfirmation;

  bool get isWeb => webConfirmation != null;
}

class PhoneAuthService {
  static final FirebaseAuth _auth = FirebaseAuth.instance;

  // Web client ID of the HealthHome Firebase project. It is a public
  // identifier (not a secret); Google needs it to issue an ID token that
  // Firebase accepts.
  static const String _googleWebClientId =
      '241364579734-ielrvnhaa4s396cmhh969pbulejk6aj5.apps.googleusercontent.com';
  static final GoogleSignIn _googleSignIn = GoogleSignIn(
    serverClientId: kIsWeb ? null : _googleWebClientId,
    scopes: const ['email'],
  );

  // The Google credential from the last Google sign-in, kept so it can be
  // attached to an existing phone account (see _linkPhoneCredential).
  static AuthCredential? _pendingGoogleCredential;

  /// True when the signed-in Firebase user already has a verified phone.
  /// Google sign-in for such a user needs no SMS.
  static bool get currentUserHasVerifiedPhone =>
      (_auth.currentUser?.phoneNumber ?? '').trim().isNotEmpty;

  static String? get currentUserPhone => _auth.currentUser?.phoneNumber;

  static String? get currentUserEmail => _auth.currentUser?.email;

  /// Google sign-in (the main login). Returns null if the user closed the
  /// account picker. OTP is only needed once per account to attach the
  /// phone number; after that Google sign-in alone is enough.
  static Future<UserCredential?> signInWithGoogle() async {
    try {
      if (kIsWeb) {
        final provider = GoogleAuthProvider()
          ..setCustomParameters({'prompt': 'select_account'});
        final result = await _auth.signInWithPopup(provider);
        _pendingGoogleCredential = result.credential;
        return result;
      }

      // Show the account picker every time instead of silently reusing the
      // last account, so a shared phone can switch accounts.
      try {
        await _googleSignIn.signOut();
      } catch (_) {}
      final account = await _googleSignIn.signIn();
      if (account == null) return null;
      final tokens = await account.authentication;
      final credential = GoogleAuthProvider.credential(
        idToken: tokens.idToken,
        accessToken: tokens.accessToken,
      );
      _pendingGoogleCredential = credential;
      final result = await _auth.signInWithCredential(credential);
      debugPrint('GOOGLE SIGN-IN SUCCEEDED');
      return result;
    } catch (error) {
      _logError('GOOGLE', error);
      rethrow;
    }
  }

  // Attaches a verified phone number to the signed-in Google account. If the
  // number already belongs to another Firebase user (someone who used OTP
  // before), sign in as that user and attach Google to it instead, so the
  // existing HealthHome account keeps working with Google from now on.
  static Future<User> _linkPhoneCredential(PhoneAuthCredential credential) async {
    final user = _auth.currentUser;
    if (user == null) {
      final result = await _auth.signInWithCredential(credential);
      return result.user!;
    }
    try {
      final result = await user.linkWithCredential(credential);
      debugPrint('PHONE LINKED TO GOOGLE ACCOUNT');
      return result.user ?? user;
    } on FirebaseAuthException catch (error) {
      if (error.code == 'provider-already-linked') {
        await user.reload();
        return _auth.currentUser ?? user;
      }
      if (error.code != 'credential-already-in-use' &&
          error.code != 'account-exists-with-different-credential') {
        rethrow;
      }
      final phoneCredential = error.credential ?? credential;
      final googleCredential = _pendingGoogleCredential;
      final signedIn = await _auth.signInWithCredential(phoneCredential);
      if (googleCredential != null) {
        try {
          await signedIn.user?.linkWithCredential(googleCredential);
          debugPrint('GOOGLE LINKED TO EXISTING PHONE ACCOUNT');
        } catch (linkError) {
          // Login still works with the phone account; Google can be linked
          // on a later attempt.
          _logError('LINK/GOOGLE', linkError);
        }
      }
      return signedIn.user!;
    }
  }

  // Log only Firebase error codes/messages. Never log ID tokens, verification
  // IDs, or phone numbers here.
  static void _logError(String phase, Object error) {
    if (error is FirebaseAuthException) {
      debugPrint(
        'PHONE AUTH $phase FAILED code=${error.code} message=${error.message}',
      );
      return;
    }
    debugPrint('PHONE AUTH $phase FAILED error=$error');
  }

  static Future<PhoneOtpChallenge> sendCode(
    String e164Phone, {
    int? forceResendingToken,
    bool linkToCurrentUser = false,
    void Function(PhoneAuthCredential credential)? onAutoVerified,
  }) async {
    if (kIsWeb) {
      try {
        final currentUser = _auth.currentUser;
        final confirmation = linkToCurrentUser && currentUser != null
            ? await currentUser.linkWithPhoneNumber(e164Phone)
            : await _auth.signInWithPhoneNumber(e164Phone);
        debugPrint('PHONE AUTH REQUEST/WEB SUCCEEDED');
        return PhoneOtpChallenge(webConfirmation: confirmation);
      } catch (error) {
        _logError('REQUEST/WEB', error);
        rethrow;
      }
    }
    if (defaultTargetPlatform != TargetPlatform.android &&
        defaultTargetPlatform != TargetPlatform.iOS) {
      throw FirebaseAuthException(
        code: 'phone-auth-unsupported-platform',
        message: 'Phone OTP is available in the mobile app and web browser.',
      );
    }

    final result = Completer<PhoneOtpChallenge>();
    await _auth.verifyPhoneNumber(
      phoneNumber: e164Phone,
      forceResendingToken: forceResendingToken,
      verificationCompleted: (credential) {
        onAutoVerified?.call(credential);
      },
      verificationFailed: (error) {
        _logError('REQUEST/NATIVE', error);
        if (!result.isCompleted) result.completeError(error);
      },
      codeSent: (verificationId, resendToken) {
        debugPrint('PHONE AUTH REQUEST/NATIVE SUCCEEDED');
        if (!result.isCompleted) {
          result.complete(PhoneOtpChallenge(
            verificationId: verificationId,
            resendToken: resendToken,
          ));
        }
      },
      codeAutoRetrievalTimeout: (verificationId) {
        if (!result.isCompleted) {
          result.complete(PhoneOtpChallenge(verificationId: verificationId));
        }
      },
    );

    return result.future.timeout(
      const Duration(seconds: 60),
      onTimeout: () => throw FirebaseAuthException(
        code: 'otp-request-timeout',
        message: 'The OTP request timed out. Please try again.',
      ),
    );
  }

  static Future<User> confirmCode(
    PhoneOtpChallenge challenge,
    String smsCode, {
    bool linkToCurrentUser = false,
  }) async {
    try {
      if (challenge.webConfirmation != null) {
        final result = await challenge.webConfirmation!.confirm(smsCode);
        debugPrint('PHONE AUTH VERIFY/WEB SUCCEEDED');
        return result.user!;
      }

      final verificationId = challenge.verificationId;
      if (verificationId == null || verificationId.isEmpty) {
        throw FirebaseAuthException(
          code: 'missing-verification-id',
          message: 'Request a new OTP before verifying.',
        );
      }

      final credential = PhoneAuthProvider.credential(
        verificationId: verificationId,
        smsCode: smsCode,
      );
      if (linkToCurrentUser) {
        final linked = await _linkPhoneCredential(credential);
        debugPrint('PHONE AUTH VERIFY/LINK SUCCEEDED');
        return linked;
      }
      final result = await _auth.signInWithCredential(credential);
      debugPrint('PHONE AUTH VERIFY/NATIVE SUCCEEDED');
      return result.user!;
    } catch (error) {
      _logError('VERIFY', error);
      rethrow;
    }
  }

  static Future<User> signInAutomatically(
    PhoneAuthCredential credential, {
    bool linkToCurrentUser = false,
  }) async {
    try {
      if (linkToCurrentUser) {
        return await _linkPhoneCredential(credential);
      }
      final result = await _auth.signInWithCredential(credential);
      debugPrint('PHONE AUTH VERIFY/AUTO SUCCEEDED');
      return result.user!;
    } catch (error) {
      _logError('VERIFY/AUTO', error);
      rethrow;
    }
  }

  static Future<String> currentIdToken() async {
    final user = _auth.currentUser;
    if (user == null) {
      throw FirebaseAuthException(
        code: 'phone-auth-session-missing',
        message: 'Verify your phone number before continuing.',
      );
    }
    final token = await user.getIdToken(true);
    if (token == null || token.isEmpty) {
      throw FirebaseAuthException(
        code: 'phone-auth-token-missing',
        message: 'Could not create a verified phone session. Please try again.',
      );
    }
    return token;
  }

  static Future<void> signOut() async {
    _pendingGoogleCredential = null;
    if (!kIsWeb) {
      try {
        await _googleSignIn.signOut();
      } catch (_) {}
    }
    try {
      await _auth.signOut();
    } catch (error) {
      debugPrint('Firebase sign-out failed: $error');
    }
  }
}
