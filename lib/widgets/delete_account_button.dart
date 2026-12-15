import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../login_screen.dart';
import '../screens/onboarding_screen.dart';
import '../services/api_service.dart';
import '../services/incoming_call_service.dart';
import '../services/phone_auth_service.dart';

class DeleteAccountButton extends StatefulWidget {
  const DeleteAccountButton({
    super.key,
    required this.role,
    this.loginRole,
  });

  final String role;
  final String? loginRole;

  @override
  State<DeleteAccountButton> createState() => _DeleteAccountButtonState();
}

class _DeleteAccountButtonState extends State<DeleteAccountButton> {
  bool _deleting = false;

  Future<void> _confirmAndDelete() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) {
        return AlertDialog(
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(18),
          ),
          title: Text('deleteAccountConfirmTitle'.tr()),
          content: Text('deleteAccountConfirmBody'.tr()),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext, false),
              child: Text('deleteAccountCancel'.tr()),
            ),
            ElevatedButton(
              onPressed: () => Navigator.pop(dialogContext, true),
              style: ElevatedButton.styleFrom(
                backgroundColor: Colors.red,
                foregroundColor: Colors.white,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(12),
                ),
              ),
              child: Text('deleteAccountConfirm'.tr()),
            ),
          ],
        );
      },
    );

    if (confirmed != true || !mounted) return;

    setState(() => _deleting = true);

    try {
      final prefs = await SharedPreferences.getInstance();
      final email = prefs.getString('userEmail') ?? '';
      if (prefs.getString('authMethod') == 'email' && email.isNotEmpty) {
        // Email accounts confirm with a fresh code sent to their email.
        final emailToken = await _confirmWithEmailCode(email);
        if (emailToken == null) return; // cancelled
        await ApiService.deleteAccount(emailToken: emailToken);
      } else {
        final idToken = await PhoneAuthService.currentIdToken();
        await ApiService.deleteAccount(idToken: idToken);
      }

      await PhoneAuthService.signOut();

      try {
        await IncomingCallService.unregisterCurrentDevice();
      } catch (_) {
        // Local device cleanup must not block account deletion.
      }

      await prefs.clear();

      if (!mounted) return;

      Navigator.pushAndRemoveUntil(
        context,
        MaterialPageRoute(
          builder: (_) => widget.loginRole != null
              ? LoginScreen(role: widget.loginRole!)
              : const OnboardingScreen(),
        ),
        (route) => false,
      );
    } catch (error) {
      if (!mounted) return;
      final message = error.toString().replaceFirst('Exception: ', '');
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            message.trim().isEmpty ? 'deleteAccountError'.tr() : message,
          ),
        ),
      );
    } finally {
      if (mounted) setState(() => _deleting = false);
    }
  }

  // Sends a code to the account email and asks for it. Returns the email
  // token, or null if the user cancelled.
  Future<String?> _confirmWithEmailCode(String email) async {
    final sent = await ApiService.sendEmailCode(email);
    if (sent['success'] != true) {
      throw Exception(sent['message']?.toString() ?? 'Could not send the code.');
    }
    if (!mounted) return null;
    final codeController = TextEditingController();
    try {
      while (true) {
        final code = await showDialog<String>(
          context: context,
          barrierDismissible: false,
          builder: (dialogContext) => AlertDialog(
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
            title: const Text('Confirm with email code'),
            content: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('We sent a 6-digit code to $email.'),
                const SizedBox(height: 12),
                TextField(
                  controller: codeController,
                  keyboardType: TextInputType.number,
                  maxLength: 6,
                  autofocus: true,
                  decoration: const InputDecoration(hintText: '6-digit code'),
                ),
              ],
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(dialogContext),
                child: Text('deleteAccountCancel'.tr()),
              ),
              ElevatedButton(
                onPressed: () => Navigator.pop(dialogContext, codeController.text.trim()),
                style: ElevatedButton.styleFrom(
                  backgroundColor: Colors.red,
                  foregroundColor: Colors.white,
                ),
                child: Text('deleteAccountConfirm'.tr()),
              ),
            ],
          ),
        );
        if (code == null) return null;
        final result = await ApiService.verifyEmailCode(email: email, code: code);
        if (result['success'] == true) return result['emailToken']?.toString();
        if (!mounted) return null;
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(result['message']?.toString() ?? 'Wrong code.')),
        );
        if (result['code'] == 'EMAIL_CODE_EXPIRED') return null;
        codeController.clear();
      }
    } finally {
      // Wait for the dialog's closing animation before disposing, otherwise
      // the closing text field uses a disposed controller (red screen).
      Future.delayed(const Duration(milliseconds: 500), codeController.dispose);
    }
  }

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: double.infinity,
      height: 52,
      child: OutlinedButton.icon(
        onPressed: _deleting ? null : _confirmAndDelete,
        icon: _deleting
            ? const SizedBox(
                width: 18,
                height: 18,
                child: CircularProgressIndicator(strokeWidth: 2),
              )
            : const Icon(Icons.delete_forever, color: Colors.red),
        label: Text(
          _deleting ? 'deleteAccountDeleting'.tr() : 'deleteAccount'.tr(),
          style: const TextStyle(
            color: Colors.red,
            fontWeight: FontWeight.bold,
          ),
        ),
        style: OutlinedButton.styleFrom(
          side: const BorderSide(color: Colors.red),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(15),
          ),
        ),
      ),
    );
  }
}
