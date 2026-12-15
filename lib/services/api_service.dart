import 'dart:async';
import 'dart:io';
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
import 'package:http_parser/http_parser.dart';
import 'package:dio/dio.dart';
import 'package:path_provider/path_provider.dart';
import 'package:open_filex/open_filex.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../models/patient_report_upload.dart';

class _CacheEntry<T> {
  const _CacheEntry(this.value, this.createdAt);

  final T value;
  final DateTime createdAt;

  bool isFresh(Duration ttl) =>
      DateTime.now().difference(createdAt) < ttl;
}

class ApiService {
  // Injectable client used only by the Terms endpoints and their widget tests.
  static http.Client? _termsClient;
  static http.Client get termsClient => _termsClient ??= http.Client();
  static set termsClient(http.Client client) {
    _termsClient = client;
    // Injecting a client means a new flow/session, so cached terms must not leak.
    _termsCache.clear();
    _termsValidationCache.clear();
    _termsInFlight.clear();
  }

  // One long-lived client reuses connections across every request.
  static final http.Client _apiClient = http.Client();
  static const Duration _requestTimeout = Duration(seconds: 90);

  static Future<void>? _warmUp;

  /// Wakes the server as soon as the app opens. On the free hosting plan the
  /// server sleeps when idle and takes 30-60 s to start; starting it while the
  /// first screen is shown makes the first real request much faster.
  /// Never throws and never blocks the UI.
  static Future<void> warmUpServer() {
    return _warmUp ??= _apiClient
        .get(Uri.parse(baseUrl))
        .timeout(const Duration(seconds: 75))
        .then<void>((_) {})
        .catchError((Object _) {})
        .whenComplete(() => _warmUp = null);
  }

  // ------------------------------------------------------------
  // SESSION EXPIRY
  // ------------------------------------------------------------
  // main.dart sets this. It is called once when the server says the saved
  // login is no longer valid (expired after 30 days unused, or suspended),
  // so the app goes back to the login screen instead of showing errors.
  static Future<void> Function(String message)? onSessionExpired;
  static bool _handlingSessionExpiry = false;

  static Future<http.Response> _checked(
    Future<http.Response> request,
    Map<String, String>? headers,
  ) async {
    final response = await request;
    final sentLogin = (headers?['Authorization'] ?? '').trim().isNotEmpty;
    if (response.statusCode == 401 && sentLogin) {
      String code = '';
      try {
        final data = jsonDecode(utf8.decode(response.bodyBytes));
        if (data is Map) code = data['code']?.toString() ?? '';
      } catch (_) {}
      if (code == 'SESSION_EXPIRED') {
        unawaited(_expireSession());
      }
    }
    return response;
  }

  static Future<void> _expireSession() async {
    final handler = onSessionExpired;
    if (handler == null || _handlingSessionExpiry) return;
    _handlingSessionExpiry = true;
    try {
      await handler('Your session expired. Please log in again.');
    } finally {
      _handlingSessionExpiry = false;
    }
  }

  /// Swaps the saved login for a fresh 30-day one. Called when the app
  /// opens or comes back to the foreground, so active users stay logged in.
  /// Never throws.
  static Future<void> refreshSession() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final token = prefs.getString('token')?.trim() ?? '';
      if (token.isEmpty || prefs.getBool('isLoggedIn') != true) return;
      final response = await _post(
        Uri.parse('$baseUrl/api/auth/refresh'),
        headers: await _getAuthHeaders(),
      );
      if (response.statusCode != 200) return;
      final data = jsonDecode(response.body);
      final fresh = data is Map ? data['token']?.toString().trim() ?? '' : '';
      if (fresh.isNotEmpty) await prefs.setString('token', fresh);
    } catch (_) {
      // Offline or server asleep: keep the current login and try next time.
    }
  }

  // Public lists (doctors, labs, lab tests, pharmacies) are the same for
  // every user. Medicines are left out because stock changes with every
  // order. Keep them for 2 minutes so tabs and back-navigation
  // open instantly. Any successful change made from the app clears them.
  static const Duration _publicListTtl = Duration(minutes: 2);
  static const Set<String> _publicListPaths = {
    '/api/doctors/all',
    '/api/labs/all',
    '/api/labs/tests/all',
    '/api/pharmacies/all',
  };
  static final Map<String, _CacheEntry<http.Response>> _publicListCache = {};
  // Identical GETs made at the same moment (e.g. two widgets loading the same
  // data) share one network request.
  static final Map<String, Future<http.Response>> _inFlightGets = {};

  static Future<http.Response> _get(
    Uri url, {
    Map<String, String>? headers,
  }) {
    final isPublicList = _publicListPaths.contains(url.path);
    final listKey = url.toString();
    if (isPublicList) {
      final cached = _publicListCache[listKey];
      if (cached != null && cached.isFresh(_publicListTtl)) {
        return Future.value(cached.value);
      }
    }
    final key = '$listKey|${headers?['Authorization'] ?? ''}';
    final pending = _inFlightGets[key];
    if (pending != null) return pending;

    final request = _checked(
      _apiClient.get(url, headers: headers).timeout(_requestTimeout),
      headers,
    ).then((response) {
      if (isPublicList && response.statusCode == 200) {
        _publicListCache[listKey] = _CacheEntry(response, DateTime.now());
      }
      return response;
    }).whenComplete(() => _inFlightGets.remove(key));
    _inFlightGets[key] = request;
    return request;
  }

  static Future<http.Response> _afterWrite(Future<http.Response> request) =>
      request.then((response) {
        if (response.statusCode < 400) _publicListCache.clear();
        return response;
      });

  /// Loads the patient's main lists in the background right after the home
  /// screen opens, so Doctors, Pharmacy and Lab tabs open without waiting.
  static Future<void> prefetchPatientLists() async {
    for (final path in const [
      '/api/doctors/all',
      '/api/pharmacies/all',
      '/api/labs/all',
      '/api/labs/tests/all',
    ]) {
      unawaited(
        _get(Uri.parse('$baseUrl$path')).then<void>((_) {}, onError: (_) {}),
      );
    }
  }

  static Future<http.Response> _post(
    Uri url, {
    Map<String, String>? headers,
    Object? body,
    Encoding? encoding,
  }) =>
      _afterWrite(_checked(
        _apiClient.post(
          url,
          headers: headers,
          body: body,
          encoding: encoding,
        ).timeout(_requestTimeout),
        headers,
      ));

  static Future<http.Response> _put(
    Uri url, {
    Map<String, String>? headers,
    Object? body,
    Encoding? encoding,
  }) =>
      _afterWrite(_checked(
        _apiClient.put(
          url,
          headers: headers,
          body: body,
          encoding: encoding,
        ).timeout(_requestTimeout),
        headers,
      ));

  static Future<http.Response> _delete(
    Uri url, {
    Map<String, String>? headers,
    Object? body,
    Encoding? encoding,
  }) =>
      _afterWrite(_checked(
        _apiClient.delete(
          url,
          headers: headers,
          body: body,
          encoding: encoding,
        ).timeout(_requestTimeout),
        headers,
      ));

  static const Duration _termsCacheTtl = Duration(minutes: 5);
  static const Duration _doctorsCacheTtl = Duration(seconds: 30);
  static final Map<String, _CacheEntry<Map<String, dynamic>>> _termsCache = {};
  static final Map<String, _CacheEntry<Map<String, dynamic>>>
      _termsValidationCache = {};
  static final Map<String, _CacheEntry<List<dynamic>>> _doctorsCache = {};
  static final Map<String, Future<Map<String, dynamic>>> _termsInFlight = {};

  static const List<String> _termsRoles = [
    "patient",
    "doctor",
    "laboratory",
    "pharmacy",
  ];

  // Starts loading every role's terms in the background. The hosted backend
  // can take a long time to answer its first request after being idle, so
  // doing this while onboarding is visible wakes it up and fills the cache
  // before the user opens the Terms screen. Failures are ignored here; the
  // Terms screen retries and shows its own error.
  static void prefetchTerms() {
    for (final role in _termsRoles) {
      getCurrentTerms(role).ignore();
    }
  }

  // ============================================================
  // BASE URL
  // ============================================================

  static final String baseUrl = _normalizeBaseUrl(
    const String.fromEnvironment(
      "HEALTHHOME_API_BASE_URL",
      defaultValue: "https://healthhome-in-g4xh.onrender.com",
    ),
  );

  static String _normalizeBaseUrl(String value) {
    var normalized = value.trim();

    // A duplicated scheme in --dart-define (for example,
    // https:https://host) otherwise makes every API request fail to parse.
    normalized = normalized.replaceFirst(
      RegExp(r'^(?:https?:)+(?=https?://)', caseSensitive: false),
      "",
    );

    normalized = normalized.replaceFirst(RegExp(r'/+$'), "");

    // Call sites append `/api/...`, so accept either a host or a host ending
    // in `/api` from --dart-define without producing `/api/api/...`.
    final parsed = Uri.tryParse(normalized);
    if (parsed != null &&
        parsed.hasScheme &&
        parsed.hasAuthority &&
        parsed.path.toLowerCase() == "/api") {
      normalized = parsed.replace(path: "").toString();
    }

    return normalized.replaceFirst(RegExp(r'/+$'), "");
  }

  // ============================================================
  // INTERNAL AUTH HELPER
  // Returns headers with JWT Bearer token for authenticated calls.
  // ============================================================

  static Future<Map<String, String>> _getAuthHeaders() async {
    final prefs = await SharedPreferences.getInstance();
    final token = prefs.getString("token");
    if (token == null || token.trim().isEmpty) {
      throw Exception("Session expired. Please login again.");
    }
    return {
      "Content-Type": "application/json",
      "Authorization": "Bearer ${token.trim()}",
    };
  }

  // Public wrapper for screens that download protected files directly.
  static Future<Map<String, String>> authHeaders() => _getAuthHeaders();

  // The signed-in JWT contains the MongoDB User ObjectId. Do not use a phone
  // number where backend APIs expect a user ID.
  static Future<String> getAuthenticatedUserId() async {
    final prefs = await SharedPreferences.getInstance();
    final token = (prefs.getString("token") ?? "").trim();
    final parts = token.split(".");
    if (parts.length != 3) {
      throw Exception("Session is invalid. Please sign in again.");
    }

    try {
      final payloadJson = utf8.decode(
        base64Url.decode(base64Url.normalize(parts[1])),
      );
      final payload = jsonDecode(payloadJson);
      final userId =
          (payload is Map ? payload["id"] : null)?.toString().trim() ?? "";
      if (!RegExp(r"^[a-fA-F0-9]{24}$").hasMatch(userId)) {
        throw Exception("Signed-in account has no valid user ID.");
      }
      await prefs.setString("userId", userId);
      return userId;
    } on FormatException {
      throw Exception("Session token is invalid. Please sign in again.");
    }
  }

  // ============================================================
  // AUTH
  // ============================================================

  static Future<Map<String, dynamic>> deleteAccount({
    required String idToken,
  }) async {
    final response = await _delete(
      Uri.parse("$baseUrl/api/account"),
      headers: await _getAuthHeaders(),
      body: jsonEncode({"idToken": idToken}),
    );

    Map<String, dynamic> data = {};
    if (response.body.isNotEmpty) {
      try {
        final decoded = jsonDecode(response.body);
        if (decoded is Map) data = Map<String, dynamic>.from(decoded);
      } catch (_) {}
    }

    if (response.statusCode >= 200 && response.statusCode < 300) {
      return data;
    }

    throw Exception(
      data["message"] ?? "Could not delete the account. Please try again later.",
    );
  }

  static Future<Map<String, dynamic>> getCurrentTerms(
    String role, {
    bool forceRefresh = false,
  }) async {
    final cacheKey = role.toLowerCase();
    final cached = _termsCache[cacheKey];
    if (!forceRefresh &&
        cached != null &&
        cached.isFresh(_termsCacheTtl)) {
      return cached.value;
    }

    // Reuse a request that is already running (for example the onboarding
    // prefetch) instead of waiting for a second one.
    final inFlight = _termsInFlight[cacheKey];
    if (!forceRefresh && inFlight != null) {
      return inFlight;
    }

    final request = _fetchCurrentTerms(cacheKey);
    _termsInFlight[cacheKey] = request;
    request.whenComplete(() {
      if (identical(_termsInFlight[cacheKey], request)) {
        _termsInFlight.remove(cacheKey);
      }
    }).ignore();
    return request;
  }

  static Future<Map<String, dynamic>> _fetchCurrentTerms(
    String cacheKey,
  ) async {
    final response = await termsClient.get(Uri.parse(
      "$baseUrl/api/terms/${Uri.encodeComponent(cacheKey)}/current",
    )).timeout(_requestTimeout);

    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw Exception("Unable to load the current terms.");
    }

    final decoded = jsonDecode(response.body);
    if (decoded is! Map) {
      throw Exception("The terms response was invalid.");
    }

    final data = Map<String, dynamic>.from(decoded);
    _termsCache[cacheKey] = _CacheEntry(data, DateTime.now());
    return data;
  }

  static Future<Map<String, dynamic>> acceptTerms({
    required String selectedRole,
    required String termsDocumentType,
    required String termsVersion,
    required String termsContentHash,
    required String onboardingSessionToken,
  }) async {
    final response = await termsClient.post(
      Uri.parse("$baseUrl/api/terms/accept"),
      headers: {"Content-Type": "application/json"},
      body: jsonEncode({
        "selectedRole": selectedRole,
        "termsDocumentType": termsDocumentType,
        "termsVersion": termsVersion,
        "termsContentHash": termsContentHash,
        "onboardingSessionToken": onboardingSessionToken,
        "accepted": true,
        "readToEnd": true,
      }),
    );
    return Map<String, dynamic>.from(jsonDecode(response.body));
  }

  static Future<Map<String, dynamic>> validateTermsAcceptance({
    required String selectedRole,
    required String acceptanceToken,
  }) async {
    final cacheKey = "$selectedRole|$acceptanceToken";
    final cached = _termsValidationCache[cacheKey];
    if (cached != null && cached.value["accepted"] == true) {
      return cached.value;
    }

    final response = await termsClient.post(
      Uri.parse("$baseUrl/api/terms/acceptance/validate"),
      headers: {"Content-Type": "application/json"},
      body: jsonEncode({
        "selectedRole": selectedRole,
        "acceptanceToken": acceptanceToken,
      }),
    ).timeout(_requestTimeout);

    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw Exception("Unable to validate the saved terms acceptance.");
    }

    final decoded = jsonDecode(response.body);
    if (decoded is! Map) {
      throw Exception("The terms validation response was invalid.");
    }

    final data = Map<String, dynamic>.from(decoded);
    if (data["accepted"] == true) {
      _termsValidationCache[cacheKey] = _CacheEntry(data, DateTime.now());
    }
    return data;
  }

  static Future<Map<String, dynamic>> registerUser({
    required String idToken,
    required String name,
    required String role,
    required String label,
    required String fullAddress,
    String landmark = "",
    required String city,
    required String state,
    required String pincode,
    double? latitude,
    double? longitude,
    String? termsAcceptanceToken,
  }) async {
    try {
      final response = await _post(
        Uri.parse("$baseUrl/api/auth/register"),
        headers: {
          "Content-Type": "application/json",
        },
        body: jsonEncode({
          "idToken": idToken,
          "name": name,
          "role": role,
          "label": label,
          "fullAddress": fullAddress,
          "landmark": landmark,
          "city": city,
          "state": state,
          "pincode": pincode,
          "latitude": latitude,
          "longitude": longitude,
          if (termsAcceptanceToken != null)
            "termsAcceptanceToken": termsAcceptanceToken,
        }),
      );

      return Map<String, dynamic>.from(
        jsonDecode(response.body),
      );
    } catch (e) {
      debugPrint("REGISTER USER ERROR = $e");

      return {
        "success": false,
        "message": e.toString(),
      };
    }
  }

  static Future<Map<String, dynamic>> loginUser({
    required String idToken,
    required String role,
    String? termsAcceptanceToken,
  }) async {
    final response = await _post(
      Uri.parse("$baseUrl/api/auth/login"),
      headers: {
        "Content-Type": "application/json",
      },
      body: jsonEncode({
        "idToken": idToken,
        "role": role.trim().toLowerCase() == "lab"
            ? "laboratory"
            : role.trim().toLowerCase(),
        if (termsAcceptanceToken != null)
          "termsAcceptanceToken": termsAcceptanceToken,
      }),
    );

    return Map<String, dynamic>.from(jsonDecode(response.body));
  }

  // Admin accounts sign in with email/phone + password (no OTP).
  static Future<Map<String, dynamic>> adminLogin({
    required String identifier,
    required String password,
  }) async {
    final response = await _post(
      Uri.parse("$baseUrl/api/auth/admin/login"),
      headers: {
        "Content-Type": "application/json",
      },
      body: jsonEncode({
        "identifier": identifier.trim(),
        "password": password,
      }),
    );

    Object? decoded;
    try {
      decoded = jsonDecode(response.body);
    } on FormatException {
      decoded = null;
    }
    if (decoded is Map) {
      return Map<String, dynamic>.from(decoded);
    }
    // A non-JSON reply (e.g. 404 HTML) means the server has no admin login.
    return {
      "success": false,
      "message": response.statusCode == 404
          ? "Admin login is not available on the server yet. Deploy the latest backend."
          : "Unable to sign in right now. Please try again.",
    };
  }

  // ============================================================
  // PROFESSIONAL VERIFICATION
  // ============================================================

  static Future<Map<String, dynamic>> submitVerification({
    required String token,
    required String role,
    required String licenseNumber,
    required String licenseType,
    required String documentUrl,
    String businessName = "",
    String registrationNumber = "",
    List<Map<String, dynamic>> documents = const [],
  }) async {
    try {
      final response = await _post(
        Uri.parse("$baseUrl/api/verification/submit"),
        headers: {
          "Content-Type": "application/json",
          "Authorization": "Bearer $token",
        },
        body: jsonEncode({
          "role": role,
          "licenseNumber": licenseNumber,
          "licenseType": licenseType,
          "documentUrl": documentUrl,
          "businessName": businessName,
          "registrationNumber": registrationNumber,
          "documents": documents,
        }),
      );

      return Map<String, dynamic>.from(
        jsonDecode(response.body),
      );
    } catch (e) {
      return {
        "success": false,
        "message": e.toString(),
      };
    }
  }

  static Future<Map<String, dynamic>> uploadVerificationDocument({
    required String token,
    required List<int> bytes,
    required String filename,
    required String documentType,
    String licenseNumber = "",
    String organizationName = "",
    String registrationNumber = "",
  }) async {
    try {
      final extension = filename.split('.').last.toLowerCase();
      if (!["pdf", "jpg", "jpeg", "png"].contains(extension)) {
        return {
          "success": false,
          "message": "Upload a PDF, JPG, JPEG, or PNG document",
        };
      }
      if (bytes.length > 10 * 1024 * 1024) {
        return {
          "success": false,
          "message": "Document must be 10 MB or smaller",
        };
      }

      final request = http.MultipartRequest(
        "POST",
        Uri.parse("$baseUrl/api/verification/documents"),
      )
        ..headers["Authorization"] = "Bearer $token"
        ..fields["type"] = documentType
        ..fields["licenseNumber"] = licenseNumber
        ..fields["organizationName"] = organizationName
        ..fields["registrationNumber"] = registrationNumber
        ..files.add(
          http.MultipartFile.fromBytes(
            "document",
            bytes,
            filename: filename,
          ),
        );
      final streamed = await request.send();
      final response = await http.Response.fromStream(streamed);
      final contentType = response.headers["content-type"] ?? "";
      if (!contentType.toLowerCase().contains("application/json")) {
        throw Exception(
          "The verification upload server returned HTTP ${response.statusCode}. Check the backend deployment and try again.",
        );
      }
      final data = Map<String, dynamic>.from(jsonDecode(response.body));
      if (response.statusCode >= 200 && response.statusCode < 300) {
        return data;
      }
      throw Exception(data["message"] ?? "Document upload failed");
    } catch (e) {
      debugPrint("UPLOAD VERIFICATION DOCUMENT ERROR: $e");
      return {"success": false, "message": e.toString()};
    }
  }

  static Future<Map<String, dynamic>> getMyVerification({
    required String token,
  }) async {
    try {
      final response = await _get(
        Uri.parse("$baseUrl/api/verification/my"),
        headers: {
          "Content-Type": "application/json",
          "Authorization": "Bearer $token",
        },
      );

      return Map<String, dynamic>.from(
        jsonDecode(response.body),
      );
    } catch (e) {
      return {
        "success": false,
        "message": e.toString(),
      };
    }
  }

  static Future<Map<String, dynamic>> getVerificationStatus({
    required String token,
  }) async {
    try {
      final response = await _get(
        Uri.parse("$baseUrl/api/verification/my"),
        headers: {
          "Content-Type": "application/json",
          "Authorization": "Bearer $token",
        },
      );

      return Map<String, dynamic>.from(
        jsonDecode(response.body),
      );
    } catch (e) {
      return {
        "success": false,
        "message": e.toString(),
      };
    }
  }

  // ============================================================
  // ADMIN - BUSINESS ANALYTICS
  // ============================================================

  static Future<Map<String, dynamic>> getAdminAnalytics({
    required String token,
    String period = "today",
  }) async {
    final uri = Uri.parse("$baseUrl/api/admin/analytics")
        .replace(queryParameters: {"period": period});
    final response = await _get(
      uri,
      headers: {
        "Content-Type": "application/json",
        "Authorization": "Bearer $token",
      },
    );
    dynamic decoded;
    try {
      decoded = jsonDecode(response.body);
    } on FormatException {
      final body = response.body.trimLeft();
      if (body.startsWith("<")) {
        throw Exception(
          "The analytics server returned an HTML page (HTTP ${response.statusCode}) instead of JSON. "
          "Deploy the backend containing /api/admin/analytics and rebuild this app with that backend URL.",
        );
      }
      throw Exception(
        "The analytics server returned an unreadable response (HTTP ${response.statusCode}).",
      );
    }

    if (decoded is! Map) {
      throw Exception("The analytics server returned an invalid response.");
    }
    final data = Map<String, dynamic>.from(decoded);
    if (response.statusCode >= 200 && response.statusCode < 300) {
      return data;
    }
    throw Exception(data["message"] ?? "Failed to load admin analytics.");
  }

  // ADMIN - GET ALL VERIFICATION APPLICATIONS

  static Future<Map<String, dynamic>> getAllVerifications({
    required String token,
  }) async {
    try {
      final response = await _get(
        Uri.parse("$baseUrl/api/verification/admin/all"),
        headers: {
          "Content-Type": "application/json",
          "Authorization": "Bearer $token",
        },
      );

      final data = jsonDecode(response.body);

      if (response.statusCode >= 200 && response.statusCode < 300) {
        return Map<String, dynamic>.from(data);
      }

      throw Exception(
        data["message"] ?? "Failed to load verifications",
      );
    } catch (e) {
      debugPrint("GET ALL VERIFICATIONS ERROR: $e");
      rethrow;
    }
  }

  // ============================================================
  // ADMIN - APPROVE VERIFICATION
  // ============================================================

  static Future<Map<String, dynamic>> approveVerification({
    required String id,
    required String token,
  }) async {
    try {
      final response = await _put(
        Uri.parse("$baseUrl/api/verification/admin/$id/approve"),
        headers: {
          "Content-Type": "application/json",
          "Authorization": "Bearer $token",
        },
      );

      final data = jsonDecode(response.body);

      if (response.statusCode >= 200 && response.statusCode < 300) {
        return Map<String, dynamic>.from(data);
      }

      throw Exception(
        data["message"] ?? "Failed to approve verification",
      );
    } catch (e) {
      debugPrint("APPROVE VERIFICATION ERROR: $e");
      rethrow;
    }
  }

  // ============================================================
  // ADMIN - REJECT VERIFICATION
  // ============================================================

  static Future<Map<String, dynamic>> rejectVerification({
    required String id,
    required String reason,
    required String token,
  }) async {
    try {
      final response = await _put(
        Uri.parse("$baseUrl/api/verification/admin/$id/reject"),
        headers: {
          "Content-Type": "application/json",
          "Authorization": "Bearer $token",
        },
        body: jsonEncode({
          "reason": reason,
        }),
      );

      final data = jsonDecode(response.body);

      if (response.statusCode >= 200 && response.statusCode < 300) {
        return Map<String, dynamic>.from(data);
      }

      throw Exception(
        data["message"] ?? "Failed to reject verification",
      );
    } catch (e) {
      debugPrint("REJECT VERIFICATION ERROR: $e");
      rethrow;
    }
  }

  // ============================================================
  // DOCTORS
  // ============================================================

  static Future<List<dynamic>> getDoctors({bool forceRefresh = false}) async {
    if (forceRefresh) _publicListCache.remove('$baseUrl/api/doctors/all');
    final cached = _doctorsCache["all"];
    if (!forceRefresh &&
        cached != null &&
        cached.isFresh(_doctorsCacheTtl)) {
      return cached.value;
    }

    final response = await _get(
      Uri.parse("$baseUrl/api/doctors/all"),
    );

    final decoded = jsonDecode(response.body);
    if (decoded is! Map<String, dynamic>) {
      throw Exception("The server returned an invalid doctors response.");
    }

    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw Exception(
        decoded["message"]?.toString() ?? "Unable to load doctors.",
      );
    }

    if (decoded["success"] != true || decoded["doctors"] is! List) {
      throw Exception(
        decoded["message"]?.toString() ?? "Unable to load doctors.",
      );
    }

    final doctors = List<dynamic>.from(decoded["doctors"] as List);
    _doctorsCache["all"] = _CacheEntry(doctors, DateTime.now());
    return doctors;
  }

  static Future<Map<String, dynamic>> getDoctorProfile(
    String phone,
  ) async {
    final response = await _get(
      Uri.parse(
        "$baseUrl/api/doctors/profile/${Uri.encodeComponent(phone)}",
      ),
    );

    return jsonDecode(response.body);
  }

  static Future<Map<String, dynamic>> updateDoctorAvailability({
    required String doctorId,
    required bool isAvailable,
  }) async {
    final response = await _put(
      Uri.parse('$baseUrl/api/doctors/availability/$doctorId'),
      headers: await _getAuthHeaders(),
      body: jsonEncode({'isAvailable': isAvailable}),
    );

    final data = jsonDecode(response.body);

    if (response.statusCode >= 200 && response.statusCode < 300) {
      return Map<String, dynamic>.from(data);
    }

    throw Exception(
      data['message'] ?? 'Failed to update doctor availability',
    );
  }

  static Future<Map<String, dynamic>> updateDoctorSchedule({
    required String doctorId,
    required Map<String, dynamic> consultationSchedules,
  }) async {
    final response = await _put(
      Uri.parse('$baseUrl/api/doctors/schedule/$doctorId'),
      headers: await _getAuthHeaders(),
      body: jsonEncode({
        'consultationSchedules': consultationSchedules,
      }),
    );

    final data = jsonDecode(response.body);

    if (response.statusCode >= 200 && response.statusCode < 300) {
      return Map<String, dynamic>.from(data);
    }

    throw Exception(
      data['message'] ?? 'Failed to update doctor schedule',
    );
  }

  static Future<Map<String, dynamic>> addDoctor({
    required String name,
    required String phone,
    required String specialization,
    required String experience,
    required String fees,
    required String videoConsultationFee,
    required String hospitalVisitFee,
    required String hospital,
    required String about,
    String? address,
    String? token, // accepted for compatibility; auth sent via header
  }) async {
    final Map<String, String> headers = {
      "Content-Type": "application/json",
    };
    if (token != null && token.trim().isNotEmpty) {
      headers["Authorization"] = "Bearer ${token.trim()}";
    }
    final response = await _post(
      Uri.parse("$baseUrl/api/doctors/add"),
      headers: headers,
      body: jsonEncode({
        "name": name,
        "phone": phone,
        "specialization": specialization,
        "experience": experience,
        "fees": fees,
        "videoConsultationFee": videoConsultationFee,
        "hospitalVisitFee": hospitalVisitFee,
        "hospital": hospital,
        if (address != null && address.trim().isNotEmpty)
          "address": address.trim(),
        "about": about,
      }),
    );

    return jsonDecode(response.body);
  }

  // ============================================================
  // LABS
  // ============================================================

  static Future<List<dynamic>> getLabs() async {
    final response = await _get(
      Uri.parse("$baseUrl/api/labs/all"),
    );

    final data = jsonDecode(response.body);
    if (data is! Map) {
      throw Exception("The server returned an invalid laboratories response.");
    }
    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw Exception(
        data["message"]?.toString() ?? "Unable to load laboratories.",
      );
    }
    if (data["success"] != true || data["labs"] is! List) {
      throw Exception(
        data["message"]?.toString() ?? "Unable to load laboratories.",
      );
    }

    return List<dynamic>.from(data["labs"] as List);
  }

  static Future<Map<String, dynamic>> getLabProfile(
    String phone,
  ) async {
    final response = await _get(
      Uri.parse(
        "$baseUrl/api/labs/profile/${Uri.encodeComponent(phone)}",
      ),
    );

    return jsonDecode(response.body);
  }

  static Future<Map<String, dynamic>> addLab({
    required String name,
    required String labType,
    required String experience,
    required String address,
    required String phone,
    String? token, // accepted for compatibility; auth sent via header
  }) async {
    final Map<String, String> headers = {
      "Content-Type": "application/json",
    };
    if (token != null && token.trim().isNotEmpty) {
      headers["Authorization"] = "Bearer ${token.trim()}";
    }
    final response = await _post(
      Uri.parse("$baseUrl/api/labs/add"),
      headers: headers,
      body: jsonEncode({
        "name": name,
        "labType": labType,
        "experience": experience,
        "address": address,
        "phone": phone,
      }),
    );

    return jsonDecode(response.body);
  }

  // ============================================================
  // PHARMACIES
  // ============================================================

  static Future<List<dynamic>> getPharmacies() async {
    final response = await _get(
      Uri.parse("$baseUrl/api/pharmacies/all"),
    );

    final data = jsonDecode(response.body);
    if (data is! Map) {
      throw Exception("The server returned an invalid pharmacies response.");
    }
    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw Exception(
        data["message"]?.toString() ?? "Unable to load pharmacies.",
      );
    }
    if (data["success"] != true || data["pharmacies"] is! List) {
      throw Exception(
        data["message"]?.toString() ?? "Unable to load pharmacies.",
      );
    }

    return List<dynamic>.from(data["pharmacies"] as List);
  }

  static Future<Map<String, dynamic>> getPharmacyProfile(
    String phone,
  ) async {
    final url = Uri.parse(
      "$baseUrl/api/pharmacies/profile/${Uri.encodeComponent(phone)}",
    );

    final response = await _get(url);

    if (response.body.isEmpty) {
      throw Exception(
        "Empty response from pharmacy profile API",
      );
    }

    return Map<String, dynamic>.from(
      jsonDecode(response.body),
    );
  }

  static Future<Map<String, dynamic>> addPharmacy({
    required String name,
    required String shopType,
    required String experience,
    required String address,
    required String phone,
  }) async {
    final response = await _post(
      Uri.parse("$baseUrl/api/pharmacies/add"),
      headers: await _getAuthHeaders(),
      body: jsonEncode({
        "name": name,
        "shopType": shopType,
        "experience": experience,
        "address": address,
        "phone": phone,
      }),
    );

    return jsonDecode(response.body);
  }

  // ============================================================
  // RATINGS AND REVIEWS
  // ============================================================

  static dynamic _decodeRatingsResponse(http.Response response) {
    try {
      return jsonDecode(response.body);
    } on FormatException {
      final requestUrl = response.request?.url;
      debugPrint(
        "Ratings API returned non-JSON: HTTP ${response.statusCode}; "
        "URL=${requestUrl?.host}${requestUrl?.path}; "
        "Content-Type=${response.headers['content-type'] ?? 'unknown'}",
      );
      throw Exception(
        "Reviews are unavailable because the server returned an invalid response. "
        "Please try again later.",
      );
    }
  }

  static Future<List<Map<String, dynamic>>> getEligibleReviews() async {
    final response = await _get(
      Uri.parse("$baseUrl/api/ratings/eligible"),
      headers: await _getAuthHeaders(),
    );
    final data = _decodeRatingsResponse(response);
    if (response.statusCode < 200 || response.statusCode >= 300 ||
        data is! Map || data["success"] != true || data["reviews"] is! List) {
      throw Exception(
        data is Map
            ? data["message"]?.toString() ?? "Unable to load reviews."
            : "Unable to load reviews.",
      );
    }
    return (data["reviews"] as List)
        .whereType<Map>()
        .map((item) => Map<String, dynamic>.from(item))
        .toList();
  }

  static Future<Map<String, dynamic>> submitRating({
    required String entityType,
    required String targetId,
    required String transactionId,
    required int rating,
    String review = "",
  }) async {
    final response = await _post(
      Uri.parse("$baseUrl/api/ratings"),
      headers: await _getAuthHeaders(),
      body: jsonEncode({
        "entityType": entityType,
        "targetId": targetId,
        "transactionId": transactionId,
        "rating": rating,
        "review": review,
      }),
    );
    final data = _decodeRatingsResponse(response);
    if (response.statusCode < 200 || response.statusCode >= 300 || data is! Map) {
      throw Exception(
        data is Map
            ? data["message"]?.toString() ?? "Unable to submit your review."
            : "Unable to submit your review.",
      );
    }
    return Map<String, dynamic>.from(data);
  }

  static Future<Map<String, dynamic>> getProviderReviews() async {
    final response = await _get(
      Uri.parse("$baseUrl/api/ratings/mine"),
      headers: await _getAuthHeaders(),
    );
    final data = _decodeRatingsResponse(response);
    if (response.statusCode < 200 || response.statusCode >= 300 || data is! Map) {
      throw Exception(
        data is Map
            ? data["message"]?.toString() ?? "Unable to load provider reviews."
            : "Unable to load provider reviews.",
      );
    }
    return Map<String, dynamic>.from(data);
  }

  static Future<Map<String, dynamic>> getPublicReviews({
    required String entityType,
    required String targetId,
  }) async {
    final normalizedEntityType = entityType.trim().toLowerCase();
    final normalizedTargetId = targetId.trim();
    const supportedTypes = {"doctor", "laboratory", "pharmacy"};
    if (!supportedTypes.contains(normalizedEntityType) ||
        !RegExp(r'^[a-fA-F0-9]{24}$').hasMatch(normalizedTargetId)) {
      throw Exception(
        "The provider profile ID is missing or invalid. Reload the provider list and try again.",
      );
    }

    final response = await _get(
      Uri.parse(
        "$baseUrl/api/ratings/public/${Uri.encodeComponent(normalizedEntityType)}/${Uri.encodeComponent(normalizedTargetId)}",
      ),
    );
    final data = _decodeRatingsResponse(response);
    if (response.statusCode < 200 || response.statusCode >= 300 || data is! Map) {
      throw Exception(
        data is Map
            ? data["message"]?.toString() ?? "Unable to load provider reviews."
            : "Unable to load provider reviews.",
      );
    }
    return Map<String, dynamic>.from(data);
  }

  // ============================================================
  // MEDICINES
  // ============================================================

  static Future<dynamic> addMedicine({
    required String pharmacyPhone,
    required String medicineName,
    String brandName = "",
    String genericName = "",
    bool prescriptionRequired = false,
    required String category,
    required String description,
    required String price,
    required String stock,
    required String image,
    Uint8List? imageBytes,
    String? imageFileName,
    String submissionKey = "",
  }) async {
    final uri = Uri.parse("$baseUrl/api/medicines/add");
    final fields = <String, String>{
      // The backend ignores this client value and derives the owner from JWT.
      "pharmacyPhone": pharmacyPhone,
      "medicineName": medicineName,
      "brandName": brandName,
      "genericName": genericName,
      "prescriptionRequired": prescriptionRequired.toString(),
      "category": category,
      "description": description,
      "price": int.parse(price).toString(),
      "stock": int.parse(stock).toString(),
      "image": image,
      "submissionKey": submissionKey,
    };

    if (imageBytes != null) {
      final headers = await _getAuthHeaders();
      headers.remove("Content-Type");
      final request = http.MultipartRequest("POST", uri)
        ..headers.addAll(headers)
        ..fields.addAll(fields)
        ..files.add(http.MultipartFile.fromBytes(
          "image",
          imageBytes,
          filename: imageFileName ?? "medicine.jpg",
        ));
      final streamed = await request.send();
      final response = await http.Response.fromStream(streamed);
      return jsonDecode(response.body);
    }

    final response = await _post(
      uri,
      headers: await _getAuthHeaders(),
      body: jsonEncode(fields),
    );
    return jsonDecode(response.body);
  }

  static Future<List<dynamic>> getMedicines() async {
    final response = await _get(
      Uri.parse("$baseUrl/api/medicines/all"),
    );

    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw Exception("Unable to load pharmacy inventory.");
    }

    final data = jsonDecode(response.body);

    if (data is! Map || data["medicines"] is! List) {
      throw Exception("The pharmacy inventory response was invalid.");
    }

    return data["medicines"] ?? [];
  }

  static List<dynamic> findMedicinesInCatalog(
    List<dynamic> allMedicines,
    String medicineName,
  ) {
    final searchName =
        medicineName.trim().replaceAll(RegExp(r"\s+"), " ").toLowerCase();

    if (searchName.isEmpty) {
      return [];
    }

    return allMedicines.where((item) {
      if (item is! Map) {
        return false;
      }

      final inventoryName =
          item["medicineName"]
                  ?.toString()
                  .trim()
                  .replaceAll(RegExp(r"\s+"), " ")
                  .toLowerCase() ??
              "";

      final stock = double.tryParse(
            item["stock"]?.toString() ?? "0",
          ) ??
          0;

      final status = item["status"]?.toString().trim().toLowerCase() ?? "";

      return inventoryName == searchName &&
          stock > 0 &&
          (status.isEmpty || status == "available");
    }).toList();
  }

  static Future<List<dynamic>> findMedicinesByName(
    String medicineName,
  ) async {
    return findMedicinesInCatalog(await getMedicines(), medicineName);
  }

  static Future<Map<String, dynamic>> getInventoryStats() async {
    final response = await _get(
      Uri.parse("$baseUrl/api/medicines/stats"),
    );

    return jsonDecode(response.body);
  }

  static Future<Map<String, dynamic>> updateMedicine({
    required String id,
    required String medicineName,
    String brandName = "",
    String genericName = "",
    bool? prescriptionRequired,
    required String category,
    required String manufacturer,
    required String description,
    required String price,
    required String stock,
    required String image,
    Uint8List? imageBytes,
    String? imageFileName,
  }) async {
    final uri = Uri.parse("$baseUrl/api/medicines/$id");
    final fields = <String, String>{
      "medicineName": medicineName,
      "brandName": brandName,
      "genericName": genericName,
      "category": category,
      "manufacturer": manufacturer,
      "description": description,
      "price": int.parse(price).toString(),
      "stock": int.parse(stock).toString(),
      "image": image,
    };
    if (prescriptionRequired != null) {
      fields["prescriptionRequired"] = prescriptionRequired.toString();
    }

    if (imageBytes != null) {
      final headers = await _getAuthHeaders();
      headers.remove("Content-Type");
      final request = http.MultipartRequest("PUT", uri)
        ..headers.addAll(headers)
        ..fields.addAll(fields)
        ..files.add(http.MultipartFile.fromBytes(
          "image",
          imageBytes,
          filename: imageFileName ?? "medicine.jpg",
        ));
      final streamed = await request.send();
      final response = await http.Response.fromStream(streamed);
      return Map<String, dynamic>.from(jsonDecode(response.body));
    }

    final response = await _put(
      uri,
      headers: await _getAuthHeaders(),
      body: jsonEncode(fields),
    );
    return Map<String, dynamic>.from(jsonDecode(response.body));
  }

  static Future<Map<String, dynamic>> deleteMedicine(
    String id,
  ) async {
    final response = await _delete(
      Uri.parse("$baseUrl/api/medicines/$id"),
      headers: await _getAuthHeaders(),
    );

    return jsonDecode(response.body);
  }

  // ============================================================
  // APPOINTMENTS
  // ============================================================

  static Future<Map<String, dynamic>> bookAppointment({
    required String patientName,
    required String patientPhone,
    required String doctorId,
    required String doctorName,
    required String specialization,
    required String hospital,
    required String fees,
    required String consultationType,
    required String appointmentDate,
    required String appointmentTime,
    required List<File> reports,
    String paymentStatus = "Pending",
    String razorpayOrderId = "",
    String paymentId = "",
  }) async {
    try {
      final dio = Dio();

      final formData = FormData.fromMap({
        "patientName": patientName,
        "patientPhone": patientPhone,
        "doctorId": doctorId,
        "doctorName": doctorName,
        "specialization": specialization,
        "hospital": hospital,
        "fees": fees,
        "consultationType": consultationType,
        "appointmentDate": appointmentDate,
        "appointmentTime": appointmentTime,
        "paymentStatus": paymentStatus,
        "razorpayOrderId": razorpayOrderId,
        "paymentId": paymentId,
      });

      for (final file in reports) {
        formData.files.add(
          MapEntry(
            "reports",
            await MultipartFile.fromFile(
              file.path,
              filename: file.path.split('/').last,
            ),
          ),
        );
      }

      final response = await dio.post(
        "$baseUrl/api/appointments/book",
        data: formData,
      );

      if (response.statusCode != null &&
          response.statusCode! >= 200 &&
          response.statusCode! < 300) {
        return Map<String, dynamic>.from(
          response.data,
        );
      }

      throw Exception(
        "Failed to book appointment: ${response.data}",
      );
    } catch (e) {
      rethrow;
    }
  }

  static Future<List<Map<String, dynamic>>> getAvailableSlots({
    required String doctorId,
    required String date,
    String consultationType = 'Hospital Visit',
  }) async {
    try {
      if (doctorId.isEmpty) {
        throw Exception("Doctor ID is required");
      }

      if (date.isEmpty) {
        throw Exception("Appointment date is required");
      }

      final response = await _get(
        Uri.parse(
          "$baseUrl/api/appointments/available-slots/"
          "${Uri.encodeComponent(doctorId)}/"
          "${Uri.encodeComponent(date)}?consultationType="
          "${Uri.encodeComponent(consultationType)}",
        ),
      );

      if (response.statusCode != 200) {
        throw Exception(
          "Failed to load available slots: "
          "${response.statusCode}",
        );
      }

      final data = jsonDecode(response.body);

      if (data is Map && data["slots"] is List) {
        return List<Map<String, dynamic>>.from(
          (data["slots"] as List).map(
            (slot) => Map<String, dynamic>.from(slot),
          ),
        );
      }

      return [];
    } catch (e) {
      rethrow;
    }
  }

  static Future<List<dynamic>> getPatientAppointments(
    String patientPhone,
  ) async {
    try {
      final response = await _get(
        Uri.parse(
          "$baseUrl/api/appointments/patient/"
          "${Uri.encodeComponent(patientPhone)}",
        ),
        headers: await _getAuthHeaders(),
      );

      if (response.statusCode != 200) {
        return [];
      }

      final data = jsonDecode(response.body);

      if (data is Map && data["appointments"] is List) {
        return List<dynamic>.from(
          data["appointments"],
        );
      }

      return [];
    } catch (e) {
      return [];
    }
  }

  static Future<List<dynamic>> getDoctorAppointments(
    String doctorId,
  ) async {
    try {
      if (doctorId.isEmpty) {
        return [];
      }

      final response = await _get(
        Uri.parse(
          "$baseUrl/api/appointments/doctor/"
          "${Uri.encodeComponent(doctorId)}",
        ),
        headers: await _getAuthHeaders(),
      );

      if (response.statusCode != 200) {
        return [];
      }

      final data = jsonDecode(response.body);

      if (data is Map && data["appointments"] is List) {
        return List<dynamic>.from(
          data["appointments"],
        );
      }

      return [];
    } catch (e) {
      return [];
    }
  }

  // Reports opened in this app session, so reopening one is instant.
  // Kept small and in memory only (never written to disk).
  static final Map<String, Uint8List> _doctorReportCache = {};
  static final Map<String, Future<Uint8List>> _doctorReportInFlight = {};
  static const int _doctorReportCacheMaxItems = 8;

  static Future<Uint8List> getDoctorAppointmentReportBytes({
    required String appointmentId,
    required String reportId,
  }) {
    final key = "$appointmentId::$reportId";
    final cached = _doctorReportCache[key];
    if (cached != null) return Future.value(cached);

    final inFlight = _doctorReportInFlight[key];
    if (inFlight != null) return inFlight;

    final request = _fetchDoctorAppointmentReportBytes(
      appointmentId: appointmentId,
      reportId: reportId,
    ).then((bytes) {
      _doctorReportCache.remove(key);
      _doctorReportCache[key] = bytes;
      while (_doctorReportCache.length > _doctorReportCacheMaxItems) {
        _doctorReportCache.remove(_doctorReportCache.keys.first);
      }
      return bytes;
    }).whenComplete(() => _doctorReportInFlight.remove(key));

    _doctorReportInFlight[key] = request;
    return request;
  }

  static Future<Uint8List> _fetchDoctorAppointmentReportBytes({
    required String appointmentId,
    required String reportId,
  }) async {
    if (appointmentId.trim().isEmpty || reportId.trim().isEmpty) {
      throw Exception("Report reference is missing.");
    }

    final response = await _get(
      Uri.parse(
        "$baseUrl/api/appointments/"
        "${Uri.encodeComponent(appointmentId)}/reports/"
        "${Uri.encodeComponent(reportId)}/file",
      ),
      headers: await _getAuthHeaders(),
    );

    if (response.statusCode != 200) {
      var message = "Unable to load this report.";
      try {
        final data = jsonDecode(utf8.decode(response.bodyBytes));
        if (data is Map && data["message"] is String) {
          message = data["message"] as String;
        }
      } catch (_) {
        // Keep a safe generic error if the backend returned a non-JSON body.
      }
      throw Exception(message);
    }

    if (response.bodyBytes.isEmpty) {
      throw Exception("The stored report file is empty.");
    }
    return Uint8List.fromList(response.bodyBytes);
  }

  static Future<Map<String, dynamic>> getAppointmentById(
    String id,
  ) async {
    try {
      final response = await _get(
        Uri.parse("$baseUrl/api/appointments/$id"),
        headers: await _getAuthHeaders(),
      );

      final data = jsonDecode(response.body);

      if (response.statusCode >= 200 && response.statusCode < 300) {
        return Map<String, dynamic>.from(
          data["appointment"] ?? {},
        );
      }

      throw Exception(
        data["message"] ?? "Failed to get appointment",
      );
    } catch (e) {
      rethrow;
    }
  }

  static Future<Map<String, dynamic>> updateAppointmentStatus({
    required String id,
    required String status,
  }) async {
    final response = await _put(
      Uri.parse(
        "$baseUrl/api/appointments/status/$id",
      ),
      headers: await _getAuthHeaders(),
      body: jsonEncode({
        "status": status,
      }),
    );

    return Map<String, dynamic>.from(
      jsonDecode(response.body),
    );
  }

  static Future<Map<String, dynamic>> updateAppointmentPaymentStatus({
    required String id,
    required String paymentStatus,
  }) async {
    final response = await _put(
      Uri.parse(
        "$baseUrl/api/appointments/payment/$id",
      ),
      headers: await _getAuthHeaders(),
      body: jsonEncode({
        "paymentStatus": paymentStatus,
      }),
    );

    return Map<String, dynamic>.from(
      jsonDecode(response.body),
    );
  }

  static Future<Map<String, dynamic>> collectHospitalVisitPayment({
    required String appointmentId,
  }) async {
    final response = await _post(
      Uri.parse(
        "$baseUrl/api/appointments/payment/collect-at-hospital/"
        "${Uri.encodeComponent(appointmentId)}",
      ),
      headers: await _getAuthHeaders(),
    );
    final data = jsonDecode(response.body);
    if (response.statusCode >= 200 && response.statusCode < 300) {
      return Map<String, dynamic>.from(data);
    }
    throw Exception(
      data is Map
          ? (data["message"] ?? "Unable to record hospital visit payment")
          : "Unable to record hospital visit payment",
    );
  }

  // ============================================================
  // APPOINTMENT RESCHEDULING
  // ============================================================

  static Future<Map<String, dynamic>> createOrUpdateReconsultationOffer({
    required String appointmentId,
    required List<Map<String, String>> slots,
  }) async {
    final response = await _put(
      Uri.parse(
        "$baseUrl/api/reconsultations/appointments/"
        "${Uri.encodeComponent(appointmentId)}/offer",
      ),
      headers: await _getAuthHeaders(),
      body: jsonEncode({"slots": slots}),
    );
    final data = jsonDecode(response.body);
    if (response.statusCode < 200 ||
        response.statusCode >= 300 ||
        data is! Map ||
        data["success"] != true) {
      throw Exception(
        data is Map
            ? data["message"] ?? "Unable to offer a reconsultation"
            : "Unable to offer a reconsultation",
      );
    }
    return Map<String, dynamic>.from(data);
  }

  static Future<List<dynamic>> getPatientReconsultationOffers() async {
    final response = await _get(
      Uri.parse("$baseUrl/api/reconsultations/offers/patient"),
      headers: await _getAuthHeaders(),
    );
    final data = jsonDecode(response.body);
    if (response.statusCode < 200 ||
        response.statusCode >= 300 ||
        data is! Map ||
        data["success"] != true) {
      throw Exception(
        data is Map
            ? data["message"] ?? "Unable to load reconsultation offers"
            : "Unable to load reconsultation offers",
      );
    }
    return data["offers"] is List
        ? List<dynamic>.from(data["offers"] as List)
        : <dynamic>[];
  }

  static Future<Map<String, dynamic>> requestReconsultation({
    required String offerId,
    required String date,
    required String time,
  }) async {
    final response = await _post(
      Uri.parse(
        "$baseUrl/api/reconsultations/offers/"
        "${Uri.encodeComponent(offerId)}/request",
      ),
      headers: await _getAuthHeaders(),
      body: jsonEncode({"date": date, "time": time}),
    );
    final data = jsonDecode(response.body);
    if (response.statusCode < 200 ||
        response.statusCode >= 300 ||
        data is! Map ||
        data["success"] != true) {
      throw Exception(
        data is Map
            ? data["message"] ?? "Unable to request a reconsultation"
            : "Unable to request a reconsultation",
      );
    }
    return Map<String, dynamic>.from(data);
  }

  /// Doctor proposes a new date/time for an existing appointment.
  static Future<Map<String, dynamic>> proposeAppointmentReschedule({
    required String appointmentId,
    required String proposedAppointmentDate,
    required String proposedAppointmentTime,
    required String rescheduleReason,
  }) async {
    final response = await _put(
      Uri.parse(
        "$baseUrl/api/appointments/"
        "${Uri.encodeComponent(appointmentId)}/propose-reschedule",
      ),
      headers: await _getAuthHeaders(),
      body: jsonEncode({
        "proposedAppointmentDate": proposedAppointmentDate,
        "proposedAppointmentTime": proposedAppointmentTime,
        "rescheduleReason": rescheduleReason,
      }),
    );

    final decoded = jsonDecode(response.body);
    if (response.statusCode >= 200 && response.statusCode < 300) {
      return Map<String, dynamic>.from(decoded);
    }

    throw Exception(
      decoded is Map
          ? (decoded["message"] ?? "Failed to propose rescheduling")
          : "Failed to propose rescheduling (${response.statusCode})",
    );
  }

  /// Patient responds to a doctor's reschedule proposal.
  /// Supported values depend on the backend schema: "Accepted"
  /// or "Requested Another Time".
  static Future<Map<String, dynamic>> respondToAppointmentReschedule({
    required String appointmentId,
    required String response,
  }) async {
    final result = await _put(
      Uri.parse(
        "$baseUrl/api/appointments/"
        "${Uri.encodeComponent(appointmentId)}/respond-reschedule",
      ),
      headers: await _getAuthHeaders(),
      body: jsonEncode({"response": response}),
    );

    final decoded = jsonDecode(result.body);
    if (result.statusCode >= 200 && result.statusCode < 300) {
      return Map<String, dynamic>.from(decoded);
    }

    throw Exception(
      decoded is Map
          ? (decoded["message"] ?? "Failed to respond to reschedule")
          : "Failed to respond to reschedule (${result.statusCode})",
    );
  }

  // ============================================================
  // AGORA VIDEO CONSULTATION
  // ============================================================

  static Future<Map<String, dynamic>> startConsultation(
    String appointmentId,
  ) async {
    final response = await _post(
      Uri.parse("$baseUrl/api/video-calls/start"),
      headers: await _getAuthHeaders(),
      body: jsonEncode({"appointmentId": appointmentId}),
    );
    final data = Map<String, dynamic>.from(jsonDecode(response.body));
    if (response.statusCode < 200 ||
        response.statusCode >= 300 ||
        data["success"] != true) {
      throw Exception(data["message"] ?? "Unable to start consultation");
    }
    return data;
  }

  static Future<void> registerCallDevice(
      {required String token, required String platform}) async {
    final response = await _post(
      Uri.parse("$baseUrl/api/video-calls/devices"),
      headers: await _getAuthHeaders(),
      body: jsonEncode({"deviceToken": token, "platform": platform}),
    );
    final data = jsonDecode(response.body);
    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw Exception(
        data is Map
            ? data["message"] ??
                "Device registration failed (${response.statusCode})"
            : "Device registration failed (${response.statusCode})",
      );
    }
    if (data is! Map || data["success"] != true) {
      throw Exception(
        data is Map
            ? data["message"] ?? "Device registration was rejected"
            : "Device registration was rejected",
      );
    }
  }

  static Future<void> removeCallDevice({required String token}) async {
    final response = await _delete(
      Uri.parse("$baseUrl/api/video-calls/devices"),
      headers: await _getAuthHeaders(),
      body: jsonEncode({"deviceToken": token}),
    );
    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw Exception("Unable to unregister this device.");
    }
  }

  static Future<List<Map<String, dynamic>>> getActiveVideoCalls() async {
    final response = await _get(
      Uri.parse("$baseUrl/api/video-calls/active"),
      headers: await _getAuthHeaders(),
    );
    final decoded = jsonDecode(response.body);
    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw Exception(decoded is Map
          ? decoded["message"] ?? "Unable to check incoming calls"
          : "Unable to check incoming calls");
    }
    final calls = decoded is Map ? decoded["calls"] : null;
    if (calls is! List) return const [];
    return calls
        .whereType<Map>()
        .map((call) => Map<String, dynamic>.from(call))
        .toList();
  }

  static Future<Map<String, dynamic>> acceptVideoCall(String callId) async {
    final response = await _post(
        Uri.parse("$baseUrl/api/video-calls/$callId/accept"),
        headers: await _getAuthHeaders());
    final data = Map<String, dynamic>.from(jsonDecode(response.body));
    if (response.statusCode < 200 ||
        response.statusCode >= 300 ||
        data["success"] != true)
      throw Exception(data["message"] ?? "Unable to accept call");
    return data;
  }

  static Future<Map<String, dynamic>> declineVideoCall(String callId) async {
    final response = await _post(
        Uri.parse("$baseUrl/api/video-calls/$callId/decline"),
        headers: await _getAuthHeaders());
    final data = Map<String, dynamic>.from(jsonDecode(response.body));
    if (response.statusCode < 200 ||
        response.statusCode >= 300 ||
        data["success"] != true)
      throw Exception(data["message"] ?? "Unable to decline call");
    return data;
  }

  static Future<void> endVideoCall(String callId) async {
    final response = await _post(
        Uri.parse("$baseUrl/api/video-calls/$callId/end"),
        headers: await _getAuthHeaders());
    final data = Map<String, dynamic>.from(jsonDecode(response.body));
    if (response.statusCode < 200 ||
        response.statusCode >= 300 ||
        data["success"] != true)
      throw Exception(data["message"] ?? "Unable to end call");
  }

  static Future<Map<String, dynamic>> joinVideoCall(String callId) async {
    final response = await _post(
        Uri.parse("$baseUrl/api/video-calls/$callId/join"),
        headers: await _getAuthHeaders());
    final data = Map<String, dynamic>.from(jsonDecode(response.body));
    if (response.statusCode < 200 ||
        response.statusCode >= 300 ||
        data["success"] != true)
      throw Exception(data["message"] ?? "Unable to join call");
    return data;
  }

  static Future<Map<String, dynamic>> joinConsultation(
    String appointmentId,
  ) async {
    final response = await _put(
      Uri.parse(
        "$baseUrl/api/appointments/"
        "join/$appointmentId",
      ),
      headers: await _getAuthHeaders(),
    );

    return Map<String, dynamic>.from(
      jsonDecode(response.body),
    );
  }

  static Future<Map<String, dynamic>> generateAgoraToken({
    required String appointmentId,
    required int uid,
  }) async {
    try {
      final response = await _post(
        Uri.parse(
          "$baseUrl/api/appointments/agora-token",
        ),
        headers: await _getAuthHeaders(),
        body: jsonEncode({
          "appointmentId": appointmentId,
          "uid": uid,
        }),
      );

      final data = jsonDecode(response.body);

      if (response.statusCode >= 200 && response.statusCode < 300) {
        return Map<String, dynamic>.from(data);
      }

      throw Exception(
        data["message"] ?? "Failed to generate Agora token",
      );
    } catch (e) {
      rethrow;
    }
  }

  static Future<Map<String, dynamic>> completeConsultation(
    String appointmentId,
  ) async {
    final response = await _put(
      Uri.parse(
        "$baseUrl/api/appointments/"
        "complete/$appointmentId",
      ),
      headers: await _getAuthHeaders(),
    );

    final data = Map<String, dynamic>.from(jsonDecode(response.body));
    if (response.statusCode < 200 ||
        response.statusCode >= 300 ||
        data["success"] != true) {
      throw Exception(data["message"] ?? "Unable to complete consultation");
    }
    return data;
  }

  static Future<Map<String, dynamic>?> checkReadyConsultation(
    String patientPhone,
  ) async {
    try {
      final response = await _get(
        Uri.parse(
          "$baseUrl/api/appointments/ready/"
          "${Uri.encodeComponent(patientPhone)}",
        ),
        headers: await _getAuthHeaders(),
      );

      if (response.statusCode != 200) {
        return null;
      }

      final data = jsonDecode(response.body);

      if (data["appointment"] == null) {
        return null;
      }

      return Map<String, dynamic>.from(
        data["appointment"],
      );
    } catch (e) {
      return null;
    }
  }

  // ============================================================
  // PROFILE
  // ============================================================

  static Future<Map<String, dynamic>> getMyProfile({
    required String token,
  }) async {
    final response = await _get(
      Uri.parse("$baseUrl/api/profile/me"),
      headers: {
        "Authorization": "Bearer ${token.trim()}",
        "Accept": "application/json",
      },
    );

    final decoded = jsonDecode(response.body);
    if (decoded is! Map) {
      throw Exception("The server returned an invalid profile response.");
    }

    final data = Map<String, dynamic>.from(decoded);
    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw Exception(data["message"] ?? "Unable to load your profile.");
    }
    return data;
  }

  static Future<Map<String, dynamic>> updateMyProfile({
    required Map<String, dynamic> profile,
  }) async {
    final response = await _put(
      Uri.parse("$baseUrl/api/profile/me"),
      headers: await _getAuthHeaders(),
      body: jsonEncode(profile),
    );

    final decoded = jsonDecode(response.body);
    if (decoded is! Map) {
      throw Exception("The server returned an invalid profile response.");
    }

    final data = Map<String, dynamic>.from(decoded);
    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw Exception(data["message"] ?? "Unable to update your profile.");
    }
    return data;
  }

  static Future<Map<String, dynamic>> uploadMyProfileImage({
    required String token,
    required Uint8List bytes,
    required String filename,
  }) async {
    final extension = filename.contains(".")
        ? filename.split(".").last.toLowerCase()
        : "";
    final subtype = switch (extension) {
      "jpg" || "jpeg" => "jpeg",
      "png" => "png",
      "webp" => "webp",
      _ => throw Exception("Choose a JPG, JPEG, PNG, or WEBP image."),
    };
    final request = http.MultipartRequest(
      "POST",
      Uri.parse("$baseUrl/api/profile/me/image"),
    )
      ..headers["Authorization"] = "Bearer ${token.trim()}"
      ..files.add(
        http.MultipartFile.fromBytes(
          "image",
          bytes,
          filename: filename,
          contentType: MediaType("image", subtype),
        ),
      );

    final streamed = await request.send();
    final response = await http.Response.fromStream(streamed);
    final decoded = jsonDecode(response.body);
    if (decoded is! Map) {
      throw Exception(
        "The image server returned an invalid response (${response.statusCode}).",
      );
    }

    final data = Map<String, dynamic>.from(decoded);
    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw Exception(data["message"] ?? "Unable to upload your photo.");
    }
    return data;
  }

  static Future<Map<String, dynamic>> saveProfile({
    required String userId,
    required String name,
    required String age,
    required String gender,
    required String bloodGroup,
    required String height,
    required String weight,
  }) async {
    final response = await _post(
      Uri.parse("$baseUrl/api/profile/save"),
      headers: {
        "Content-Type": "application/json",
      },
      body: jsonEncode({
        "userId": userId,
        "name": name,
        "age": age,
        "gender": gender,
        "bloodGroup": bloodGroup,
        "height": height,
        "weight": weight,
      }),
    );

    return jsonDecode(response.body);
  }

  static Future<Map<String, dynamic>> getProfile(
    String userId,
  ) async {
    final response = await _get(
      Uri.parse("$baseUrl/api/profile/$userId"),
    );

    return jsonDecode(response.body);
  }

  // ============================================================
  // PHARMACY ORDERS
  // ============================================================

  static Future<Map<String, dynamic>> getPharmacyOrders(
    String pharmacyId,
  ) async {
    final response = await _get(
      Uri.parse(
        "$baseUrl/api/orders/pharmacy/$pharmacyId",
      ),
      headers: await _getAuthHeaders(),
    );

    return jsonDecode(response.body);
  }

  static Future<Map<String, dynamic>> updateOrderStatus({
    required String orderId,
    required String status,
  }) async {
    try {
      final response = await _put(
        Uri.parse(
          "$baseUrl/api/orders/status/$orderId",
        ),
        headers: await _getAuthHeaders(),
        body: jsonEncode({
          "status": status,
        }),
      );

      return Map<String, dynamic>.from(
        jsonDecode(response.body),
      );
    } catch (e) {
      return {
        "success": false,
        "message": e.toString(),
      };
    }
  }

  static Future<Map<String, dynamic>> requestMedicineReturn({
    required String orderId,
    required String reason,
  }) async {
    final response = await _post(
      Uri.parse("$baseUrl/api/orders/return-request/$orderId"),
      headers: await _getAuthHeaders(),
      body: jsonEncode({"reason": reason}),
    );
    final decoded = jsonDecode(response.body);
    if (decoded is! Map) {
      throw Exception("The server returned an invalid return response.");
    }
    final data = Map<String, dynamic>.from(decoded);
    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw Exception(data["message"] ?? "Unable to request a return.");
    }
    return data;
  }

  static Future<Map<String, dynamic>> decideMedicineReturn({
    required String orderId,
    required String decision,
    String note = "",
  }) async {
    final response = await _put(
      Uri.parse("$baseUrl/api/orders/return-request/$orderId/decision"),
      headers: await _getAuthHeaders(),
      body: jsonEncode({"decision": decision, "note": note}),
    );
    final decoded = jsonDecode(response.body);
    if (decoded is! Map) {
      throw Exception("The server returned an invalid return response.");
    }
    final data = Map<String, dynamic>.from(decoded);
    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw Exception(data["message"] ?? "Unable to update the return request.");
    }
    return data;
  }

  static Future<Map<String, dynamic>> markMedicineReturnReceived({
    required String orderId,
    String note = "",
  }) async {
    final response = await _put(
      Uri.parse("$baseUrl/api/orders/return-request/$orderId/received"),
      headers: await _getAuthHeaders(),
      body: jsonEncode({"note": note}),
    );
    final decoded = jsonDecode(response.body);
    if (decoded is! Map) {
      throw Exception("The server returned an invalid return response.");
    }
    final data = Map<String, dynamic>.from(decoded);
    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw Exception(data["message"] ?? "Unable to mark the return received.");
    }
    return data;
  }

  // ============================================================
  // ASSIGN DELIVERY PARTNER
  // ============================================================

  static Future<Map<String, dynamic>> assignDeliveryAgent({
    required String orderId,
    required String deliveryAgentName,
    required String deliveryAgentPhone,
  }) async {
    try {
      final response = await http
          .put(
            Uri.parse(
              "$baseUrl/api/orders/delivery-agent/$orderId",
            ),
            headers: {
              ...await _getAuthHeaders(),
            },
            body: jsonEncode({
              "deliveryAgentName": deliveryAgentName,
              "deliveryAgentPhone": deliveryAgentPhone,
            }),
          )
          .timeout(const Duration(seconds: 20));

      final data = jsonDecode(response.body);

      if (response.statusCode >= 200 && response.statusCode < 300) {
        return Map<String, dynamic>.from(data);
      }

      return {
        "success": false,
        "message": data["message"] ?? "Failed to assign delivery partner.",
      };
    } catch (e) {
      return {
        "success": false,
        "message": e.toString(),
      };
    }
  }

  // ============================================================
  // REMOVE DELIVERY PARTNER
  // ============================================================

  static Future<Map<String, dynamic>> removeDeliveryAgent({
    required String orderId,
  }) async {
    try {
      final response = await _put(
        Uri.parse(
          "$baseUrl/api/orders/delivery-agent/"
          "remove/$orderId",
        ),
        headers: await _getAuthHeaders(),
      );

      final data = jsonDecode(response.body);

      if (response.statusCode >= 200 && response.statusCode < 300) {
        return Map<String, dynamic>.from(data);
      }

      return {
        "success": false,
        "message": data["message"] ?? "Failed to remove delivery partner.",
      };
    } catch (e) {
      return {
        "success": false,
        "message": e.toString(),
      };
    }
  }

  // ============================================================
  // CART
  // ============================================================

  static Future<Map<String, dynamic>> addMedicineToCart({
    required String patientId,
    required String patientName,
    required String medicineId,
    required String medicine,
    required String dose,
    required String duration,
    required String food,
    required String instruction,
    required int quantity,
    String prescriptionId = "",
    String prescriptionMedicineId = "",
  }) async {
    final response = await _post(
      Uri.parse("$baseUrl/api/cart/add"),
      headers: {
        "Content-Type": "application/json",
      },
      body: jsonEncode({
        "patientPhone": patientId,
        "patientName": patientName,
        "medicineId": medicineId,
        "medicine": medicine,
        "dose": dose,
        "duration": duration,
        "food": food,
        "instruction": instruction,
        "quantity": quantity,
        "prescriptionId": prescriptionId,
        "prescriptionMedicineId": prescriptionMedicineId,
      }),
    );

    return jsonDecode(response.body);
  }

  static Future<List<dynamic>> getCartItems(
    String phone,
  ) async {
    final response = await _get(
      Uri.parse("$baseUrl/api/cart/$phone"),
    );

    final data = jsonDecode(response.body);

    return data["items"] ?? [];
  }

  static Future<Map<String, dynamic>> deleteCartItem(
    String id,
  ) async {
    final response = await _delete(
      Uri.parse("$baseUrl/api/cart/$id"),
    );

    return jsonDecode(response.body);
  }

  static Future<Map<String, dynamic>> increaseCartQuantity(
    String id,
  ) async {
    final response = await _put(
      Uri.parse("$baseUrl/api/cart/increase/$id"),
    );

    return jsonDecode(response.body);
  }

  static Future<Map<String, dynamic>> decreaseCartQuantity(
    String id,
  ) async {
    final response = await _put(
      Uri.parse("$baseUrl/api/cart/decrease/$id"),
    );

    return jsonDecode(response.body);
  }

  static Future<Map<String, dynamic>> clearCart(
    String patientPhone,
  ) async {
    final response = await _delete(
      Uri.parse(
        "$baseUrl/api/cart/clear/$patientPhone",
      ),
    );

    return jsonDecode(response.body);
  }

  static Future<List<dynamic>> getMyLabTestCart() async {
    final response = await _get(
      Uri.parse("$baseUrl/api/lab-test-cart"),
      headers: await _getAuthHeaders(),
    );
    final decoded = jsonDecode(response.body);
    if (decoded is! Map || response.statusCode < 200 || response.statusCode >= 300) {
      throw Exception(
        decoded is Map
            ? decoded["message"] ?? "Unable to load your lab test cart."
            : "The server returned an invalid lab cart response.",
      );
    }
    final items = decoded["items"];
    return items is List ? List<dynamic>.from(items) : <dynamic>[];
  }

  static Future<Map<String, dynamic>> addLabTestToCart({
    required String labId,
    required String testId,
  }) async {
    final response = await _post(
      Uri.parse("$baseUrl/api/lab-test-cart"),
      headers: await _getAuthHeaders(),
      body: jsonEncode({"labId": labId, "testId": testId}),
    );
    final decoded = jsonDecode(response.body);
    if (decoded is! Map) {
      throw Exception("The server returned an invalid lab cart response.");
    }
    final data = Map<String, dynamic>.from(decoded);
    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw Exception(data["message"] ?? "Unable to add this test to your cart.");
    }
    return data;
  }

  static Future<Map<String, dynamic>> removeLabTestFromCart(
    String itemId,
  ) async {
    final response = await _delete(
      Uri.parse("$baseUrl/api/lab-test-cart/${Uri.encodeComponent(itemId)}"),
      headers: await _getAuthHeaders(),
    );
    final decoded = jsonDecode(response.body);
    if (decoded is! Map) {
      throw Exception("The server returned an invalid lab cart response.");
    }
    final data = Map<String, dynamic>.from(decoded);
    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw Exception(data["message"] ?? "Unable to remove this test from your cart.");
    }
    return data;
  }

  // ============================================================
  // MEDICINE ORDERS
  // ============================================================

  static Future<Map<String, dynamic>> placeMedicineOrder({
    required String patientId,
    required String patientName,
    required String patientPhone,
    required String pharmacyId,
    required String pharmacyName,
    required String address,
    required String notes,
    required String prescriptionImage,
    required List<dynamic> medicines,
    required double totalAmount,
    required String paymentMethod,
    required String paymentStatus,
  }) async {
    final response = await _post(
      Uri.parse("$baseUrl/api/orders/place"),
      headers: {
        "Content-Type": "application/json",
      },
      body: jsonEncode({
        "patientId": patientId,
        "patientName": patientName,
        "patientPhone": patientPhone,
        "pharmacyId": pharmacyId,
        "pharmacyName": pharmacyName,
        "address": address,
        "notes": notes,
        "prescriptionImage": prescriptionImage,
        "medicines": medicines,
        "totalAmount": totalAmount,
        "paymentMethod": paymentMethod,
        "paymentStatus": paymentStatus,
        "status": "Pending",
      }),
    );

    return jsonDecode(response.body);
  }

  // ============================================================
  // PRESCRIPTION ORDER
  // ============================================================

  static Future<Map<String, dynamic>> placePrescriptionOrder({
    required String patientName,
    required String patientPhone,
    required String pharmacyId,
    required String pharmacyName,
    required String address,
    required String notes,
    required String prescriptionImage,
  }) async {
    try {
      final response = await _post(
        Uri.parse("$baseUrl/api/orders/prescription"),
        headers: {
          "Content-Type": "application/json",
        },
        body: jsonEncode({
          "patientId": patientPhone,
          "patientName": patientName,
          "patientPhone": patientPhone,
          "pharmacyId": pharmacyId,
          "pharmacyName": pharmacyName,
          "address": address,
          "notes": notes,
          "prescriptionImage": prescriptionImage,
        }),
      );

      return Map<String, dynamic>.from(
        jsonDecode(response.body),
      );
    } catch (e) {
      return {
        "success": false,
        "message": e.toString(),
      };
    }
  }

  static Future<Map<String, dynamic>> confirmPrescriptionOrder({
    required String orderId,
    required List<dynamic> medicines,
    double deliveryFee = 0,
    double discount = 0,
  }) async {
    try {
      final response = await _put(
        Uri.parse(
          "$baseUrl/api/orders/prescription/"
          "confirm/$orderId",
        ),
        headers: {
          ...await _getAuthHeaders(),
          "Content-Type": "application/json",
        },
        body: jsonEncode({
          "medicines": medicines,
          "deliveryFee": deliveryFee,
          "discount": discount,
        }),
      );

      final data = jsonDecode(response.body);

      if (response.statusCode >= 200 && response.statusCode < 300) {
        return Map<String, dynamic>.from(data);
      }

      return {
        "success": false,
        "message": data["message"] ?? "Failed to confirm prescription order.",
      };
    } catch (e) {
      return {
        "success": false,
        "message": e.toString(),
      };
    }
  }

  static Future<List<dynamic>> getPatientMedicineOrders(
    String phone,
  ) async {
    final response = await _get(
      Uri.parse(
        "$baseUrl/api/orders/patient/$phone",
      ),
      headers: await _getAuthHeaders(),
    );

    final data = jsonDecode(response.body);

    return data["orders"] ?? [];
  }

  static Future<List<dynamic>> getAllMedicineOrders() async {
    final response = await _get(
      Uri.parse("$baseUrl/api/orders/all"),
    );

    final data = jsonDecode(response.body);

    return data["orders"] ?? [];
  }

  // ============================================================
  // LAB ORDERS
  // ============================================================

  static Future<List<Map<String, dynamic>>> getLabOrders() async {
    try {
      final response = await _get(
        Uri.parse(
          "$baseUrl/api/lab-orders/all",
        ),
        headers: await _getAuthHeaders(),
      );

      if (response.statusCode >= 200 && response.statusCode < 300) {
        final data = jsonDecode(response.body);

        if (data is Map && data["orders"] is List) {
          return List<Map<String, dynamic>>.from(
            (data["orders"] as List).map(
              (order) => Map<String, dynamic>.from(order),
            ),
          );
        }

        if (data is List) {
          return List<Map<String, dynamic>>.from(
            data.map(
              (order) => Map<String, dynamic>.from(order),
            ),
          );
        }
      }

      return [];
    } catch (e) {
      rethrow;
    }
  }

  static Future<Map<String, dynamic>> addSampleCollector({
    required String name,
    required String phone,
    required String address,
    required String labId,
    required String labName,
  }) async {
    final response = await _post(
      Uri.parse(
        "$baseUrl/api/sample-collectors/add",
      ),
      headers: await _getAuthHeaders(),
      body: jsonEncode({
        "name": name,
        "phone": phone,
        "address": address,
        "labId": labId,
        "labName": labName,
      }),
    );

    return _decodeCollectorResponse(
      response,
      "Could not add the collector. Please try again.",
    );
  }

  static Future<void> deleteSampleCollector(String collectorId) async {
    final response = await _delete(
      Uri.parse(
        "$baseUrl/api/sample-collectors/$collectorId",
      ),
      headers: await _getAuthHeaders(),
    );

    _decodeCollectorResponse(
      response,
      "Could not delete the collector. Please try again.",
    );
  }

  // Returns the JSON body on success; throws an Exception carrying the
  // server's message (or [fallback]) on any non-2xx response.
  static Map<String, dynamic> _decodeCollectorResponse(
    http.Response response,
    String fallback,
  ) {
    dynamic data;
    try {
      data = jsonDecode(response.body);
    } catch (_) {
      data = null;
    }

    if (response.statusCode >= 200 && response.statusCode < 300) {
      return data is Map ? Map<String, dynamic>.from(data) : <String, dynamic>{};
    }

    final message = data is Map && data["message"] != null
        ? data["message"].toString()
        : fallback;
    throw Exception(message);
  }

  static Future<List<Map<String, dynamic>>> getSampleCollectors(
    String labId,
  ) async {
    try {
      final response = await _get(
        Uri.parse(
          "$baseUrl/api/sample-collectors/lab/$labId",
        ),
        headers: {
          "Content-Type": "application/json",
        },
      );

      if (response.statusCode >= 200 && response.statusCode < 300) {
        final data = jsonDecode(response.body);

        if (data is Map && data["collectors"] is List) {
          return List<Map<String, dynamic>>.from(
            (data["collectors"] as List).map(
              (collector) => Map<String, dynamic>.from(collector),
            ),
          );
        }

        if (data is List) {
          return List<Map<String, dynamic>>.from(
            data.map(
              (collector) => Map<String, dynamic>.from(collector),
            ),
          );
        }
      }

      return [];
    } catch (e) {
      rethrow;
    }
  }

  static Future<Map<String, dynamic>> getLabOrderById(
    String orderId,
  ) async {
    final response = await _get(
      Uri.parse(
        "$baseUrl/api/lab-orders/$orderId",
      ),
      headers: await _getAuthHeaders(),
    );

    return Map<String, dynamic>.from(
      jsonDecode(response.body),
    );
  }

  static Future<Map<String, dynamic>> placeLabOrder({
    required String labId,
    required String labName,
    required String address,
    required String notes,
    required String prescriptionImage,
    required List<String> tests,
    required String collectionMode,
    String bookingType = "TEST",
    String paymentMethod = "ONLINE",
  }) async {
    final prefs = await SharedPreferences.getInstance();
    final patientId = await getAuthenticatedUserId();
    final patientName =
        (prefs.getString("patientName") ?? prefs.getString("userName") ?? "")
            .trim();
    final patientPhone =
        (prefs.getString("patientPhone") ?? prefs.getString("userPhone") ?? "")
            .trim();
    if (patientName.isEmpty || patientPhone.isEmpty) {
      throw Exception(
        "Patient name and phone are required. Please update your profile.",
      );
    }

    final response = await _post(
      Uri.parse(
        "$baseUrl/api/lab-orders/add",
      ),
      headers: await _getAuthHeaders(),
      body: jsonEncode({
        // Retain these fields for deployed API compatibility. The backend
        // uses the authenticated account as the canonical patient identity.
        "patientId": patientId,
        "patientName": patientName,
        "patientPhone": patientPhone,
        "labId": labId,
        "labName": labName,
        "address": address,
        "notes": notes,
        "prescriptionImage": prescriptionImage,
        "tests": tests,
        "collectionMode": collectionMode,
        "bookingType": bookingType,
        "paymentMethod": paymentMethod,
        "status": "Pending",
      }),
    );

    return Map<String, dynamic>.from(
      jsonDecode(response.body),
    );
  }

  static Future<Map<String, dynamic>> collectLabCODPayment({
    required String orderId,
  }) async {
    final response = await _post(
      Uri.parse("$baseUrl/api/lab-orders/cod/collect/$orderId"),
      headers: await _getAuthHeaders(),
    );
    final decoded = jsonDecode(response.body);
    if (decoded is! Map<String, dynamic>) {
      throw Exception(
          "The server returned an invalid COD collection response.");
    }
    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw Exception(
        decoded["message"]?.toString() ?? "Unable to confirm cash collection.",
      );
    }
    return Map<String, dynamic>.from(decoded);
  }

  static Future<Map<String, dynamic>> acceptLabOrder(
    String orderId,
  ) async {
    final response = await _put(
      Uri.parse(
        "$baseUrl/api/lab-orders/accept/$orderId",
      ),
      headers: await _getAuthHeaders(),
    );

    return Map<String, dynamic>.from(
      jsonDecode(response.body),
    );
  }

  static Future<Map<String, dynamic>> rejectLabOrder(
    String orderId,
  ) async {
    final response = await _put(
      Uri.parse(
        "$baseUrl/api/lab-orders/reject/$orderId",
      ),
      headers: await _getAuthHeaders(),
    );

    return Map<String, dynamic>.from(
      jsonDecode(response.body),
    );
  }

  // ============================================================
  // CANCEL LAB BOOKING
  // ============================================================

  static Future<Map<String, dynamic>> cancelLabOrder({
    required String orderId,
    required String patientId,
    String reason = "",
  }) async {
    final response = await _put(
      Uri.parse("$baseUrl/api/lab-orders/cancel/$orderId"),
      headers: await _getAuthHeaders(),
      body: jsonEncode({
        "patientId": patientId,
        "cancelledBy": "Patient",
        "reason": reason,
      }),
    );

    final data = jsonDecode(response.body);

    if (response.statusCode >= 200 && response.statusCode < 300) {
      return Map<String, dynamic>.from(data);
    }

    throw Exception(
      data["message"] ?? "Failed to cancel lab booking",
    );
  }

  // ============================================================
  // REQUEST LAB BOOKING RESCHEDULE
  // ============================================================

  static Future<Map<String, dynamic>> requestLabReschedule({
    required String orderId,
    required String patientId,
    required DateTime scheduledAt,
    String reason = "",
  }) async {
    final response = await _put(
      Uri.parse("$baseUrl/api/lab-orders/reschedule/$orderId"),
      headers: {"Content-Type": "application/json"},
      body: jsonEncode({
        "patientId": patientId,
        // Send an explicit UTC instant; the server stores dates in UTC and
        // a local timestamp without an offset is otherwise interpreted as UTC.
        "scheduledAt": scheduledAt.toUtc().toIso8601String(),
        "reason": reason,
      }),
    );

    final data = jsonDecode(response.body);

    if (response.statusCode >= 200 && response.statusCode < 300) {
      return Map<String, dynamic>.from(data);
    }

    throw Exception(
      data["message"] ?? "Failed to request rescheduling",
    );
  }

  // ============================================================
  // LAB APPROVES OR REJECTS RESCHEDULE REQUEST
  // ============================================================

  static Future<Map<String, dynamic>> decideLabReschedule({
    required String orderId,
    required String labId,
    required String decision,
  }) async {
    // The lab can confirm the patient's requested date or cancel
    // that reschedule request without cancelling the whole booking.
    if (!["Approved", "Cancelled", "Rejected"].contains(decision)) {
      throw ArgumentError(
        'Decision must be "Approved", "Cancelled", or "Rejected".',
      );
    }

    final response = await _put(
      Uri.parse(
        "$baseUrl/api/lab-orders/reschedule/$orderId/decision",
      ),
      headers: await _getAuthHeaders(),
      body: jsonEncode({
        "labId": labId,
        "decision": decision,
      }),
    );

    final data = jsonDecode(response.body);

    if (response.statusCode >= 200 && response.statusCode < 300) {
      return Map<String, dynamic>.from(data);
    }

    throw Exception(
      data["message"] ?? "Failed to process reschedule request",
    );
  }

  static Future<Map<String, dynamic>> assignSampleCollector({
    required String orderId,
    required String collectorId,
    required String collectorName,
    required String collectorPhone,
  }) async {
    final response = await _put(
      Uri.parse(
        "$baseUrl/api/lab-orders/assign-collector/$orderId",
      ),
      headers: await _getAuthHeaders(),
      body: jsonEncode({
        "collectorId": collectorId,
        "collectorName": collectorName,
        "collectorPhone": collectorPhone,
      }),
    );

    return Map<String, dynamic>.from(
      jsonDecode(response.body),
    );
  }

  static Future<Map<String, dynamic>> collectorOnTheWay(
    String orderId,
  ) async {
    final response = await _put(
      Uri.parse(
        "$baseUrl/api/lab-orders/"
        "collector-on-the-way/$orderId",
      ),
      headers: await _getAuthHeaders(),
    );

    return Map<String, dynamic>.from(
      jsonDecode(response.body),
    );
  }

  // ============================================================
  // LAB COLLECTION OTP
  // ============================================================

  static Future<Map<String, dynamic>> generateCollectionOtp(
    String orderId,
  ) async {
    try {
      final response = await _post(
        Uri.parse(
          "$baseUrl/api/lab-orders/"
          "generate-collection-otp/$orderId",
        ),
        headers: await _getAuthHeaders(),
      );

      return Map<String, dynamic>.from(
        jsonDecode(response.body),
      );
    } catch (e) {
      return {
        "success": false,
        "message": e.toString(),
      };
    }
  }

  static Future<Map<String, dynamic>> getCollectionOtp(
    String orderId,
  ) async {
    try {
      final response = await _get(
        Uri.parse(
          "$baseUrl/api/lab-orders/"
          "collection-otp/$orderId",
        ),
        headers: await _getAuthHeaders(),
      );

      return Map<String, dynamic>.from(
        jsonDecode(response.body),
      );
    } catch (e) {
      return {
        "success": false,
        "message": e.toString(),
      };
    }
  }

  static Future<Map<String, dynamic>> verifyCollectionOtp({
    required String orderId,
    required String otp,
  }) async {
    try {
      final response = await _post(
        Uri.parse(
          "$baseUrl/api/lab-orders/"
          "verify-collection-otp/$orderId",
        ),
        headers: await _getAuthHeaders(),
        body: jsonEncode({
          "otp": otp,
        }),
      );

      return Map<String, dynamic>.from(
        jsonDecode(response.body),
      );
    } catch (e) {
      return {
        "success": false,
        "message": e.toString(),
      };
    }
  }

  static Future<Map<String, dynamic>> markSampleCollected(
    String orderId,
  ) async {
    final response = await _put(
      Uri.parse(
        "$baseUrl/api/lab-orders/"
        "sample-collected/$orderId",
      ),
      headers: await _getAuthHeaders(),
    );

    return Map<String, dynamic>.from(
      jsonDecode(response.body),
    );
  }

  static Future<Map<String, dynamic>> markSampleReceived(
    String orderId,
  ) async {
    final response = await _put(
      Uri.parse(
        "$baseUrl/api/lab-orders/"
        "sample-received/$orderId",
      ),
      headers: await _getAuthHeaders(),
    );

    return Map<String, dynamic>.from(
      jsonDecode(response.body),
    );
  }

  static Future<Map<String, dynamic>> startLabTesting(
    String orderId,
  ) async {
    final response = await _put(
      Uri.parse(
        "$baseUrl/api/lab-orders/"
        "start-testing/$orderId",
      ),
      headers: await _getAuthHeaders(),
    );

    return Map<String, dynamic>.from(
      jsonDecode(response.body),
    );
  }

  static Future<Map<String, dynamic>> updateLabOrderStatus({
    required String orderId,
    required String status,
  }) async {
    final response = await _put(
      Uri.parse(
        "$baseUrl/api/lab-orders/status/$orderId",
      ),
      headers: await _getAuthHeaders(),
      body: jsonEncode({
        "status": status,
      }),
    );

    return Map<String, dynamic>.from(
      jsonDecode(response.body),
    );
  }

  static Future<Map<String, dynamic>> uploadLabReport({
    required String orderId,
    required List<Map<String, dynamic>> reports,
  }) async {
    try {
      if (orderId.isEmpty) {
        throw Exception(
          "Lab order ID is required",
        );
      }

      if (reports.isEmpty) {
        throw Exception(
          "At least one report is required",
        );
      }

      final response = await _put(
        Uri.parse(
          "$baseUrl/api/lab-orders/report/$orderId",
        ),
        headers: await _getAuthHeaders(),
        body: jsonEncode({
          "reports": reports,
        }),
      );

      if (response.statusCode >= 200 && response.statusCode < 300) {
        return Map<String, dynamic>.from(
          jsonDecode(response.body),
        );
      }

      final data = jsonDecode(response.body);

      throw Exception(
        data["message"] ?? "Failed to upload lab report",
      );
    } catch (e) {
      rethrow;
    }
  }

  // ============================================================
  // ONESIGNAL
  // ============================================================


  // ============================================================
  // PRESCRIPTIONS
  // ============================================================

  static Future<Map<String, dynamic>> savePrescription({
    required Map<String, dynamic> prescription,
  }) async {
    final response = await _post(
      Uri.parse(
        "$baseUrl/api/prescriptions/save",
      ),
      headers: await _getAuthHeaders(),
      body: jsonEncode(prescription),
    );

    return jsonDecode(response.body);
  }

  static Future<List<Map<String, dynamic>>> getDoctorPrescriptionTemplates() async {
    final response = await _get(
      Uri.parse("$baseUrl/api/prescriptions/templates"),
      headers: await _getAuthHeaders(),
    );
    final data = Map<String, dynamic>.from(jsonDecode(response.body));
    if (response.statusCode < 200 ||
        response.statusCode >= 300 ||
        data["success"] != true) {
      throw Exception(data["message"] ?? "Unable to load prescription templates.");
    }
    final rawTemplates = data["templates"];
    return rawTemplates is List
        ? rawTemplates
            .whereType<Map>()
            .map((item) => Map<String, dynamic>.from(item))
            .toList()
        : <Map<String, dynamic>>[];
  }

  static Future<Map<String, dynamic>> createDoctorPrescriptionTemplate({
    required Map<String, dynamic> template,
  }) async {
    final response = await _post(
      Uri.parse("$baseUrl/api/prescriptions/templates"),
      headers: await _getAuthHeaders(),
      body: jsonEncode(template),
    );
    final data = Map<String, dynamic>.from(jsonDecode(response.body));
    if (response.statusCode < 200 ||
        response.statusCode >= 300 ||
        data["success"] != true) {
      throw Exception(data["message"] ?? "Unable to save prescription template.");
    }
    return data;
  }

  static Future<Map<String, dynamic>> updateDoctorPrescriptionTemplate({
    required String templateId,
    required Map<String, dynamic> template,
  }) async {
    final response = await _put(
      Uri.parse(
        "$baseUrl/api/prescriptions/templates/${Uri.encodeComponent(templateId)}",
      ),
      headers: await _getAuthHeaders(),
      body: jsonEncode(template),
    );
    final data = Map<String, dynamic>.from(jsonDecode(response.body));
    if (response.statusCode < 200 ||
        response.statusCode >= 300 ||
        data["success"] != true) {
      throw Exception(data["message"] ?? "Unable to update prescription template.");
    }
    return data;
  }

  static Future<void> deleteDoctorPrescriptionTemplate(String templateId) async {
    final response = await _delete(
      Uri.parse("$baseUrl/api/prescriptions/templates/${Uri.encodeComponent(templateId)}"),
      headers: await _getAuthHeaders(),
    );
    final data = Map<String, dynamic>.from(jsonDecode(response.body));
    if (response.statusCode < 200 ||
        response.statusCode >= 300 ||
        data["success"] != true) {
      throw Exception(data["message"] ?? "Unable to delete prescription template.");
    }
  }

  static Future<List<dynamic>> getPatientPrescriptions(
    String patientId,
  ) async {
    final response = await _get(
      Uri.parse(
        "$baseUrl/api/prescriptions/patient/$patientId",
      ),
      headers: await _getAuthHeaders(),
    );

    final data = jsonDecode(response.body);
    if (response.statusCode >= 200 &&
        response.statusCode < 300 &&
        data is List) {
      return data;
    }
    throw Exception(
      data is Map
          ? (data["message"] ?? "Unable to load prescriptions")
          : "Unable to load prescriptions",
    );
  }

  static Future<Map<String, dynamic>> sendPrescription(
    String prescriptionId,
  ) async {
    final response = await _put(
      Uri.parse(
        "$baseUrl/api/prescriptions/send/$prescriptionId",
      ),
      headers: await _getAuthHeaders(),
    );

    return jsonDecode(response.body);
  }

  static Future<void> downloadPrescription(
    String prescriptionId,
  ) async {
    try {
      final dir = await getApplicationDocumentsDirectory();

      final filePath = "${dir.path}/Prescription_$prescriptionId.pdf";

      await Dio().download(
        "$baseUrl/api/prescriptions/pdf/$prescriptionId",
        filePath,
        options: Options(headers: await _getAuthHeaders()),
      );

      await OpenFilex.open(filePath);
    } catch (e) {
      throw Exception(
        "Failed to download PDF: $e",
      );
    }
  }

// ============================================================
// PAYMENTS
// NORMAL RAZORPAY CHECKOUT
// ============================================================

  static Future<Map<String, dynamic>> createPaymentOrder({
    required String userId,
    required String userName,
    required String userPhone,
    required String serviceType,
    required String serviceId,
  }) async {
    try {
      debugPrint("================================");
      debugPrint("CREATE RAZORPAY ORDER");
      debugPrint("SERVICE TYPE = $serviceType");
      debugPrint("SERVICE ID = $serviceId");
      debugPrint("================================");

      final response = await _post(
        Uri.parse(
          "$baseUrl/api/payment/create-order",
        ),
        headers: await _getAuthHeaders(),
        body: jsonEncode({
          "userId": userId,
          "userName": userName,
          "userPhone": userPhone,
          "serviceType": serviceType,
          "serviceId": serviceId,
        }),
      );

      debugPrint(
        "CREATE RAZORPAY ORDER STATUS = ${response.statusCode}",
      );

      debugPrint(
        "CREATE RAZORPAY ORDER BODY = ${response.body}",
      );

      final data = jsonDecode(response.body);

      if (response.statusCode >= 200 && response.statusCode < 300) {
        return Map<String, dynamic>.from(data);
      }

      throw Exception(
        data["message"] ?? "Failed to create Razorpay order.",
      );
    } catch (e) {
      debugPrint(
        "CREATE RAZORPAY ORDER ERROR = $e",
      );

      rethrow;
    }
  }

// ============================================================
// VERIFY NORMAL RAZORPAY CHECKOUT PAYMENT
// ============================================================

  static Future<Map<String, dynamic>> verifyPayment({
    required String razorpayOrderId,
    required String razorpayPaymentId,
    required String razorpaySignature,
    required String serviceType,
    required String serviceId,
  }) async {
    try {
      debugPrint("================================");
      debugPrint("VERIFY RAZORPAY PAYMENT");
      debugPrint(
        "ORDER ID = $razorpayOrderId",
      );
      debugPrint(
        "PAYMENT ID = $razorpayPaymentId",
      );
      debugPrint(
        "SERVICE TYPE = $serviceType",
      );
      debugPrint(
        "SERVICE ID = $serviceId",
      );
      debugPrint("================================");

      final response = await _post(
        Uri.parse(
          "$baseUrl/api/payment/verify-payment",
        ),
        headers: await _getAuthHeaders(),
        body: jsonEncode({
          "razorpayOrderId": razorpayOrderId,
          "razorpayPaymentId": razorpayPaymentId,
          "razorpaySignature": razorpaySignature,
          "razorpay_order_id": razorpayOrderId,
          "razorpay_payment_id": razorpayPaymentId,
          "razorpay_signature": razorpaySignature,
          "serviceType": serviceType,
          "serviceId": serviceId,
        }),
      );

      debugPrint(
        "VERIFY PAYMENT STATUS = ${response.statusCode}",
      );

      debugPrint(
        "VERIFY PAYMENT BODY = ${response.body}",
      );

      final data = jsonDecode(response.body);

      if (response.statusCode >= 200 && response.statusCode < 300) {
        return Map<String, dynamic>.from(data);
      }

      throw Exception(
        data["message"] ?? "Payment verification failed.",
      );
    } catch (e) {
      debugPrint(
        "VERIFY RAZORPAY PAYMENT ERROR = $e",
      );

      rethrow;
    }
  }

  // ============================================================
  // GET UPI QR PAYMENT STATUS
  //
  // GET /api/payment/qr-status/:paymentRecordId
  //
  // Flutter can call this after the patient scans the QR.
  // Backend checks Razorpay and returns paid=true only after
  // a captured UPI payment for the exact expected amount exists.
  // ============================================================

  static Future<Map<String, dynamic>> getQrPaymentStatus({
    required String paymentRecordId,
  }) async {
    try {
      if (paymentRecordId.trim().isEmpty) {
        throw Exception(
          "Payment record ID is required.",
        );
      }

      final response = await _get(
        Uri.parse(
          "$baseUrl/api/payment/qr-status/"
          "${Uri.encodeComponent(paymentRecordId)}",
        ),
        headers: await _getAuthHeaders(),
      );

      debugPrint("================================");
      debugPrint("GET QR PAYMENT STATUS");
      debugPrint(
        "PAYMENT RECORD ID = $paymentRecordId",
      );
      debugPrint(
        "STATUS = ${response.statusCode}",
      );
      debugPrint(
        "BODY = ${response.body}",
      );
      debugPrint("================================");

      final data = jsonDecode(response.body);

      if (response.statusCode >= 200 && response.statusCode < 300) {
        return Map<String, dynamic>.from(data);
      }

      throw Exception(
        data["message"] ?? "Failed to get QR payment status.",
      );
    } catch (e) {
      debugPrint(
        "GET QR PAYMENT STATUS ERROR = $e",
      );
      rethrow;
    }
  }

  // ============================================================
  // CLOSE UPI QR
  //
  // POST /api/payment/close-qr
  //
  // Used when the patient cancels/leaves the payment screen.
  // A successful payment is protected by the backend and cannot
  // be closed as an unpaid QR.
  // ============================================================

  static Future<Map<String, dynamic>> closeQrPayment({
    required String paymentRecordId,
  }) async {
    try {
      if (paymentRecordId.trim().isEmpty) {
        throw Exception(
          "Payment record ID is required.",
        );
      }

      final response = await _post(
        Uri.parse(
          "$baseUrl/api/payment/close-qr",
        ),
        headers: await _getAuthHeaders(),
        body: jsonEncode({
          "paymentRecordId": paymentRecordId,
        }),
      );

      debugPrint("================================");
      debugPrint("CLOSE QR PAYMENT");
      debugPrint(
        "PAYMENT RECORD ID = $paymentRecordId",
      );
      debugPrint(
        "STATUS = ${response.statusCode}",
      );
      debugPrint(
        "BODY = ${response.body}",
      );
      debugPrint("================================");

      final data = jsonDecode(response.body);

      if (response.statusCode >= 200 && response.statusCode < 300) {
        return Map<String, dynamic>.from(data);
      }

      throw Exception(
        data["message"] ?? "Failed to close QR payment.",
      );
    } catch (e) {
      debugPrint("CLOSE QR PAYMENT ERROR = $e");
      rethrow;
    }
  }

  // Short alias if the payment screen wants to call closeQr().
  static Future<Map<String, dynamic>> closeQr({
    required String paymentRecordId,
  }) async {
    return closeQrPayment(
      paymentRecordId: paymentRecordId,
    );
  }

  // ============================================================
  // GET PAYMENT HISTORY (Patient Module)
  // ============================================================

  static Future<Map<String, dynamic>> getPaymentHistory() async {
    try {
      final response = await _get(
        Uri.parse("$baseUrl/api/payment/history"),
        headers: await _getAuthHeaders(),
      );

      final data = jsonDecode(response.body);

      if (response.statusCode >= 200 && response.statusCode < 300) {
        return Map<String, dynamic>.from(data);
      }

      throw Exception(
        data["message"] ?? "Failed to fetch payment history.",
      );
    } catch (e) {
      debugPrint("GET PAYMENT HISTORY ERROR = $e");
      rethrow;
    }
  }

  // ============================================================
  // GET PAYMENT DETAILS BY ID
  // ============================================================

  static Future<Map<String, dynamic>> getPaymentDetails(
      String paymentId) async {
    try {
      final response = await _get(
        Uri.parse("$baseUrl/api/payment/detail/$paymentId"),
        headers: await _getAuthHeaders(),
      );

      final data = jsonDecode(response.body);

      if (response.statusCode >= 200 && response.statusCode < 300) {
        return Map<String, dynamic>.from(data);
      }

      throw Exception(
        data["message"] ?? "Failed to fetch payment details.",
      );
    } catch (e) {
      debugPrint("GET PAYMENT DETAILS ERROR = $e");
      rethrow;
    }
  }

  // ============================================================
  // COLLECT COD PAYMENT
  //
  // PUT /api/orders/cod/collect/:id
  //
  // Used when delivery partner actually
  // receives cash from patient.
  // ============================================================

  static Future<Map<String, dynamic>> collectCODPayment({
    required String orderId,
  }) async {
    try {
      final response = await _put(
        Uri.parse(
          "$baseUrl/api/orders/cod/collect/$orderId",
        ),
        headers: await _getAuthHeaders(),
      );

      final data = jsonDecode(response.body);

      if (response.statusCode >= 200 && response.statusCode < 300) {
        return Map<String, dynamic>.from(data);
      }

      throw Exception(
        data["message"] ?? "Failed to collect COD payment.",
      );
    } catch (e) {
      rethrow;
    }
  }

  // ============================================================
  // ADDRESS APIs
  // ============================================================

  static Future<Map<String, dynamic>> addAddress({
    required String userId,
    required String label,
    required String fullAddress,
    String landmark = "",
    required String city,
    required String state,
    required String pincode,
    double? latitude,
    double? longitude,
    bool isDefault = false,
  }) async {
    try {
      final response = await _post(
        Uri.parse("$baseUrl/api/addresses/add"),
        headers: await _getAuthHeaders(),
        body: jsonEncode({
          "userId": userId,
          "label": label,
          "fullAddress": fullAddress,
          "landmark": landmark,
          "city": city,
          "state": state,
          "pincode": pincode,
          "latitude": latitude,
          "longitude": longitude,
          "isDefault": isDefault,
        }),
      );

      return Map<String, dynamic>.from(
        jsonDecode(response.body),
      );
    } catch (e) {
      return {
        "success": false,
        "message": e.toString(),
      };
    }
  }

  static Future<Map<String, dynamic>> getAddresses(
    String userId,
  ) async {
    try {
      final response = await _get(
        Uri.parse(
          "$baseUrl/api/addresses/"
          "${Uri.encodeComponent(userId)}",
        ),
        headers: await _getAuthHeaders(),
      );

      return Map<String, dynamic>.from(
        jsonDecode(response.body),
      );
    } catch (e) {
      return {
        "success": false,
        "message": e.toString(),
        "addresses": [],
      };
    }
  }

  static Future<Map<String, dynamic>> updateAddress({
    required String userId,
    required String addressId,
    String? label,
    String? fullAddress,
    String? landmark,
    String? city,
    String? state,
    String? pincode,
    double? latitude,
    double? longitude,
    bool? isDefault,
  }) async {
    try {
      final Map<String, dynamic> body = {};

      if (label != null) {
        body["label"] = label;
      }

      if (fullAddress != null) {
        body["fullAddress"] = fullAddress;
      }

      if (landmark != null) {
        body["landmark"] = landmark;
      }

      if (city != null) {
        body["city"] = city;
      }

      if (state != null) {
        body["state"] = state;
      }

      if (pincode != null) {
        body["pincode"] = pincode;
      }

      if (latitude != null) {
        body["latitude"] = latitude;
      }

      if (longitude != null) {
        body["longitude"] = longitude;
      }

      if (isDefault != null) {
        body["isDefault"] = isDefault;
      }

      final response = await _put(
        Uri.parse(
          "$baseUrl/api/addresses/"
          "${Uri.encodeComponent(userId)}/"
          "${Uri.encodeComponent(addressId)}",
        ),
        headers: await _getAuthHeaders(),
        body: jsonEncode(body),
      );

      return Map<String, dynamic>.from(
        jsonDecode(response.body),
      );
    } catch (e) {
      return {
        "success": false,
        "message": e.toString(),
      };
    }
  }

  static Future<Map<String, dynamic>> deleteAddress({
    required String userId,
    required String addressId,
  }) async {
    try {
      final response = await _delete(
        Uri.parse(
          "$baseUrl/api/addresses/"
          "${Uri.encodeComponent(userId)}/"
          "${Uri.encodeComponent(addressId)}",
        ),
        headers: await _getAuthHeaders(),
      );

      return Map<String, dynamic>.from(
        jsonDecode(response.body),
      );
    } catch (e) {
      return {
        "success": false,
        "message": e.toString(),
      };
    }
  }

  static Future<Map<String, dynamic>> setDefaultAddress({
    required String userId,
    required String addressId,
  }) async {
    try {
      final response = await _put(
        Uri.parse(
          "$baseUrl/api/addresses/"
          "${Uri.encodeComponent(userId)}/"
          "default/"
          "${Uri.encodeComponent(addressId)}",
        ),
        headers: await _getAuthHeaders(),
        body: jsonEncode({
          "userId": userId,
        }),
      );

      return Map<String, dynamic>.from(
        jsonDecode(response.body),
      );
    } catch (e) {
      return {
        "success": false,
        "message": e.toString(),
      };
    }
  }

  // ============================================================
  // LAB TEST MANAGEMENT
  // ============================================================

  static Future<Map<String, dynamic>> addLabTest({
    required String labId,
    required String labName,
    required String labPhone,
    required String testName,
    required String category,
    required double price,
    required String sampleType,
    required String reportTime,
    required String description,
  }) async {
    try {
      final response = await _post(
        Uri.parse("$baseUrl/api/labs/tests/add"),
        headers: await _getAuthHeaders(),
        body: jsonEncode({
          "labId": labId,
          "labName": labName,
          "labPhone": labPhone,
          "testName": testName,
          "category": category,
          "price": price,
          "sampleType": sampleType,
          "reportTime": reportTime,
          "description": description,
          "isActive": true,
        }),
      );

      return Map<String, dynamic>.from(
        jsonDecode(response.body),
      );
    } catch (e) {
      return {
        "success": false,
        "message": e.toString(),
      };
    }
  }

  static Future<List<Map<String, dynamic>>> getLabTests() async {
    try {
      final response = await _get(
        Uri.parse("$baseUrl/api/labs/tests/all"),
      );

      if (response.statusCode >= 200 && response.statusCode < 300) {
        final data = jsonDecode(response.body);

        if (data is Map && data["tests"] is List) {
          return List<Map<String, dynamic>>.from(
            (data["tests"] as List).map(
              (test) => Map<String, dynamic>.from(test),
            ),
          );
        }

        if (data is List) {
          return List<Map<String, dynamic>>.from(
            data.map(
              (test) => Map<String, dynamic>.from(test),
            ),
          );
        }
      }

      return [];
    } catch (e) {
      return [];
    }
  }

  static Future<List<Map<String, dynamic>>> getLabTestsByLab(
    String labId,
  ) async {
    try {
      final response = await _get(
        Uri.parse(
          "$baseUrl/api/labs/tests/lab/"
          "${Uri.encodeComponent(labId)}",
        ),
      );

      if (response.statusCode >= 200 && response.statusCode < 300) {
        final data = jsonDecode(response.body);

        if (data is Map && data["tests"] is List) {
          return List<Map<String, dynamic>>.from(
            (data["tests"] as List).map(
              (test) => Map<String, dynamic>.from(test),
            ),
          );
        }

        if (data is List) {
          return List<Map<String, dynamic>>.from(
            data.map(
              (test) => Map<String, dynamic>.from(test),
            ),
          );
        }
      }

      return [];
    } catch (e) {
      return [];
    }
  }

  static Future<Map<String, dynamic>> updateLabTest({
    required String id,
    required String testName,
    required String category,
    required double price,
    required String sampleType,
    required String reportTime,
    required String description,
  }) async {
    try {
      final response = await _put(
        Uri.parse("$baseUrl/api/labs/tests/$id"),
        headers: await _getAuthHeaders(),
        body: jsonEncode({
          "testName": testName,
          "category": category,
          "price": price,
          "sampleType": sampleType,
          "reportTime": reportTime,
          "description": description,
        }),
      );

      return Map<String, dynamic>.from(
        jsonDecode(response.body),
      );
    } catch (e) {
      return {
        "success": false,
        "message": e.toString(),
      };
    }
  }

  static Future<Map<String, dynamic>> deleteLabTest(
    String id,
  ) async {
    try {
      final response = await _delete(
        Uri.parse("$baseUrl/api/labs/tests/$id"),
        headers: await _getAuthHeaders(),
      );

      return Map<String, dynamic>.from(
        jsonDecode(response.body),
      );
    } catch (e) {
      return {
        "success": false,
        "message": e.toString(),
      };
    }
  }

  static Future<Map<String, dynamic>> toggleLabTest(
    String id,
  ) async {
    try {
      final response = await _put(
        Uri.parse(
          "$baseUrl/api/labs/tests/toggle/$id",
        ),
        headers: await _getAuthHeaders(),
      );

      return Map<String, dynamic>.from(
        jsonDecode(response.body),
      );
    } catch (e) {
      return {
        "success": false,
        "message": e.toString(),
      };
    }
  }

  // ============================================================
  // PHARMACY DELIVERY OTP
  //
  // GET /api/orders/delivery-otp/:id
  //
  // Patient side:
  // Gets the OTP generated for the medicine order.
  // ============================================================

  static Future<Map<String, dynamic>> getDeliveryOtp({
    required String orderId,
  }) async {
    try {
      final response = await _get(
        Uri.parse(
          "$baseUrl/api/orders/delivery-otp/$orderId",
        ),
        headers: await _getAuthHeaders(),
      );

      debugPrint("================================");
      debugPrint("GET DELIVERY OTP");
      debugPrint("ORDER ID = $orderId");
      debugPrint(
        "STATUS = ${response.statusCode}",
      );
      debugPrint("================================");

      return Map<String, dynamic>.from(
        jsonDecode(response.body),
      );
    } catch (e) {
      return {
        "success": false,
        "message": e.toString(),
      };
    }
  }

  // ============================================================
  // VERIFY PHARMACY DELIVERY OTP
  //
  // PUT /api/orders/delivery-otp/:id
  //
  // Delivery partner enters patient's OTP.
  // ============================================================

  static Future<Map<String, dynamic>> verifyDeliveryOtp({
    required String orderId,
    required String otp,
  }) async {
    final response = await _put(
      Uri.parse(
        "$baseUrl/api/orders/delivery-otp/$orderId",
      ),
      headers: await _getAuthHeaders(),
      body: jsonEncode({
        "otp": otp,
      }),
    );

    final data = jsonDecode(response.body);

    if (response.statusCode >= 200 && response.statusCode < 300) {
      return data;
    }

    throw Exception(
      data["message"] ?? "Failed to verify delivery OTP",
    );
  }

  // ============================================================
  // PHARMACY DELIVERY PARTNERS
  // ============================================================

  static Future<Map<String, dynamic>> getDeliveryPartners(
    String pharmacyPhone,
  ) async {
    try {
      final encodedPhone = Uri.encodeComponent(pharmacyPhone);

      final response = await _get(
        Uri.parse(
          "$baseUrl/api/pharmacies/"
          "$encodedPhone/delivery-partners",
        ),
        headers: await _getAuthHeaders(),
      );

      final data = jsonDecode(response.body);

      if (response.statusCode >= 200 && response.statusCode < 300) {
        return Map<String, dynamic>.from(data);
      }

      return {
        "success": false,
        "message": data["message"] ?? "Failed to load delivery partners.",
        "deliveryPartners": [],
      };
    } catch (e) {
      return {
        "success": false,
        "message": e.toString(),
        "deliveryPartners": [],
      };
    }
  }

  static Future<Map<String, dynamic>> addDeliveryPartner({
    required String pharmacyPhone,
    required String name,
    required String phone,
  }) async {
    try {
      final encodedPhone = Uri.encodeComponent(pharmacyPhone);

      final response = await _post(
        Uri.parse(
          "$baseUrl/api/pharmacies/"
          "$encodedPhone/delivery-partners",
        ),
        headers: await _getAuthHeaders(),
        body: jsonEncode({
          "name": name,
          "phone": phone,
        }),
      );

      final data = jsonDecode(response.body);

      if (response.statusCode >= 200 && response.statusCode < 300) {
        return Map<String, dynamic>.from(data);
      }

      return {
        "success": false,
        "message": data["message"] ?? "Failed to add delivery partner.",
      };
    } catch (e) {
      return {
        "success": false,
        "message": e.toString(),
      };
    }
  }

  static Future<Map<String, dynamic>> deleteDeliveryPartner({
    required String pharmacyPhone,
    required String partnerId,
  }) async {
    try {
      final encodedPhone = Uri.encodeComponent(pharmacyPhone);

      final encodedPartnerId = Uri.encodeComponent(partnerId);

      final response = await _delete(
        Uri.parse(
          "$baseUrl/api/pharmacies/"
          "$encodedPhone/delivery-partners/"
          "$encodedPartnerId",
        ),
        headers: await _getAuthHeaders(),
      );

      final data = jsonDecode(response.body);

      if (response.statusCode >= 200 && response.statusCode < 300) {
        return Map<String, dynamic>.from(data);
      }

      return {
        "success": false,
        "message": data["message"] ?? "Failed to delete delivery partner.",
      };
    } catch (e) {
      return {
        "success": false,
        "message": e.toString(),
      };
    }
  }

  static Future<Map<String, dynamic>> createDoctorPaymentOrder({
    required String patientName,
    required String patientPhone,
    required String doctorId,
    required String doctorName,
    required String specialization,
    required String hospital,
    required String consultationType,
    required String appointmentDate,
    required String appointmentTime,
    required List<PatientReportUpload> reports,
  }) async {
    try {
      // Create Dio instance
      final dio = Dio();

      final formData = FormData.fromMap({
        "patientName": patientName,
        "patientPhone": patientPhone,
        "doctorId": doctorId,
        "doctorName": doctorName,
        "specialization": specialization,
        "hospital": hospital,
        "consultationType": consultationType,
        "appointmentDate": appointmentDate,
        "appointmentTime": appointmentTime,
      });

      // Attach reports
      for (final file in reports) {
        formData.files.add(
          MapEntry(
            "reports",
            MultipartFile.fromBytes(
              file.bytes,
              filename: file.fileName,
              contentType: MultipartFile.lookupMediaType(file.fileName),
            ),
          ),
        );
      }

      debugPrint("Uploading ${reports.length} patient report(s)");

      final response = await dio.post(
        "$baseUrl/api/payment/create-doctor-order",
        data: formData,
        options: Options(
          headers: {
            "Authorization": (await _getAuthHeaders())["Authorization"],
          },
        ),
      );

      debugPrint("Doctor payment order response: ${response.statusCode}");

      return Map<String, dynamic>.from(response.data);
    } on DioException catch (e) {
      debugPrint("Doctor payment order failed: ${e.response?.statusCode}");

      final data = e.response?.data;

      if (data is Map) {
        throw Exception(
          data["message"] ??
              data["error"] ??
              "Server returned ${e.response?.statusCode}",
        );
      }

      throw Exception(
        "Server returned ${e.response?.statusCode}: "
        "${e.message ?? "Unknown error"}",
      );
    } catch (e) {
      debugPrint("CREATE DOCTOR PAYMENT ERROR: $e");
      rethrow;
    }
  }

  /// Verifies Razorpay payment on the BACKEND.
  ///
  /// The backend checks:
  /// 1. Razorpay signature
  /// 2. Razorpay order
  /// 3. Payment ID
  /// 4. Amount
  /// 5. Currency
  /// 6. Payment status = captured
  /// 7. UPI method
  /// 8. Exact appointment/order mapping
  ///
  /// Only after successful verification is the appointment marked Paid.
  static Future<Map<String, dynamic>> verifyDoctorPayment({
    required String appointmentId,
    required String razorpayOrderId,
    required String razorpayPaymentId,
    required String razorpaySignature,
    required String patientPhone,
  }) async {
    try {
      final response = await _post(
        Uri.parse("$baseUrl/api/payment/verify-doctor-payment"),
        headers: await _getAuthHeaders(),
        body: jsonEncode({
          "appointmentId": appointmentId,
          "razorpayOrderId": razorpayOrderId,
          "razorpayPaymentId": razorpayPaymentId,
          "razorpaySignature": razorpaySignature,
          "userPhone": patientPhone,
        }),
      );

      print("VERIFY DOCTOR PAYMENT STATUS: ${response.statusCode}");
      print("VERIFY DOCTOR PAYMENT BODY: ${response.body}");

      final decoded = jsonDecode(response.body);

      if (response.statusCode >= 200 && response.statusCode < 300) {
        return Map<String, dynamic>.from(decoded);
      }

      throw Exception(
        decoded["message"] ??
            decoded["error"] ??
            "Doctor payment verification failed",
      );
    } catch (e) {
      print("VERIFY DOCTOR PAYMENT ERROR: $e");
      rethrow;
    }
  }

  /// Cancels the pending doctor appointment/payment reservation
  /// when the user closes Razorpay or payment fails.
  ///
  /// This prevents an unpaid appointment from unnecessarily blocking
  /// the doctor's time slot.
  static Future<Map<String, dynamic>> cancelDoctorPayment({
    required String appointmentId,
    required String razorpayOrderId,
    required String patientPhone,
  }) async {
    try {
      final response = await _post(
        Uri.parse("$baseUrl/api/payment/cancel-doctor-order"),
        headers: await _getAuthHeaders(),
        body: jsonEncode({
          "appointmentId": appointmentId,
          "razorpayOrderId": razorpayOrderId,
          "userPhone": patientPhone,
        }),
      );

      print("CANCEL DOCTOR PAYMENT STATUS: ${response.statusCode}");
      print("CANCEL DOCTOR PAYMENT BODY: ${response.body}");

      final decoded = jsonDecode(response.body);

      if (response.statusCode >= 200 && response.statusCode < 300) {
        return Map<String, dynamic>.from(decoded);
      }

      throw Exception(
        decoded["message"] ??
            decoded["error"] ??
            "Failed to cancel doctor payment",
      );
    } catch (e) {
      print("CANCEL DOCTOR PAYMENT ERROR: $e");
      rethrow;
    }
  }

// Add this method inside ApiService in api_service.dart.
// It uses the existing baseUrl, http, and jsonEncode members.

  static Future<Map<String, dynamic>> proposeLabReschedule({
    required String orderId,
    required String labId,
    required DateTime scheduledAt,
    required String reason,
  }) async {
    final response = await _put(
      Uri.parse(
        "$baseUrl/api/lab-orders/reschedule/$orderId/propose",
      ),
      headers: await _getAuthHeaders(),
      body: jsonEncode({
        "labId": labId,
        "scheduledAt": scheduledAt.toUtc().toIso8601String(),
        "reason": reason,
      }),
    );

    final dynamic decoded = jsonDecode(response.body);
    final data = decoded is Map
        ? Map<String, dynamic>.from(decoded)
        : <String, dynamic>{};

    if (response.statusCode >= 200 &&
        response.statusCode < 300 &&
        data["success"] != false) {
      return data;
    }

    throw Exception(
      data["message"]?.toString() ?? "Failed to propose a new date/time",
    );
  }

  /// Patient responds to a date/time proposed by the laboratory.
  ///
  /// Endpoint: PUT /api/lab-orders/reschedule/:id/respond
  /// decision: "Accepted", "Declined", or "Requested Another Time".
  /// Requesting another time keeps the original booking unchanged and asks
  /// the laboratory to send a different proposal.
  static Future<Map<String, dynamic>> respondToLabReschedule({
    required String orderId,
    required String patientId,
    required String decision,
    String reason = "",
  }) async {
    if (orderId.trim().isEmpty) {
      throw ArgumentError("Lab order ID is required.");
    }
    if (patientId.trim().isEmpty) {
      throw ArgumentError("Patient ID is required.");
    }
    const allowedDecisions = [
      "Accepted",
      "Declined",
      "Requested Another Time",
    ];
    if (!allowedDecisions.contains(decision)) {
      throw ArgumentError(
        'Decision must be "Accepted", "Declined", or "Requested Another Time".',
      );
    }

    final response = await _put(
      Uri.parse(
        "$baseUrl/api/lab-orders/reschedule/"
        "${Uri.encodeComponent(orderId)}/respond",
      ),
      headers: {"Content-Type": "application/json"},
      body: jsonEncode({
        "patientId": patientId,
        "decision": decision,
        "reason": reason,
      }),
    );

    final dynamic decoded = jsonDecode(response.body);
    final data = decoded is Map
        ? Map<String, dynamic>.from(decoded)
        : <String, dynamic>{};

    if (response.statusCode >= 200 &&
        response.statusCode < 300 &&
        data["success"] != false) {
      return data;
    }

    throw Exception(
      data["message"]?.toString() ??
          "Failed to respond to lab reschedule proposal "
              "(${response.statusCode})",
    );
  }

  /// Fetches the latest lab booking details after a reschedule action.
  static Future<Map<String, dynamic>> refreshLabOrder(
    String orderId,
  ) async {
    if (orderId.trim().isEmpty) {
      throw ArgumentError("Lab order ID is required.");
    }

    final response = await _get(
      Uri.parse(
        "$baseUrl/api/lab-orders/"
        "${Uri.encodeComponent(orderId)}",
      ),
    );

    final dynamic decoded = jsonDecode(response.body);
    final data = decoded is Map
        ? Map<String, dynamic>.from(decoded)
        : <String, dynamic>{};

    if (response.statusCode >= 200 && response.statusCode < 300) {
      return data;
    }

    throw Exception(
      data["message"]?.toString() ??
          "Failed to refresh lab booking (${response.statusCode})",
    );
  }
}
