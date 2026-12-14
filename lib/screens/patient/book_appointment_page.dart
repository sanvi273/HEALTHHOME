import 'dart:async';

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';

import 'package:easy_localization/easy_localization.dart';

import 'package:shared_preferences/shared_preferences.dart';

import 'package:image_picker/image_picker.dart';

import 'package:file_picker/file_picker.dart';

import 'package:razorpay_flutter/razorpay_flutter.dart';



import '../../services/api_service.dart';
import '../../services/razorpay_checkout_stub.dart'
    if (dart.library.js_interop) '../../services/razorpay_checkout_web.dart'
    as web_razorpay;
import '../../widgets/profile_image.dart';
import '../../models/patient_report_upload.dart';



class BookAppointmentPage extends StatefulWidget {

 final Map doctor;



 const BookAppointmentPage({

  super.key,

  required this.doctor,

 });



 @override

 State<BookAppointmentPage> createState() =>

   _BookAppointmentPageState();

}



class _BookAppointmentPageState

  extends State<BookAppointmentPage> {

 // ============================================================

 // CONTROLLERS

 // ============================================================



 final TextEditingController dateController =

   TextEditingController();



 final TextEditingController timeController =

   TextEditingController();



 // ============================================================

 // RAZORPAY

 // ============================================================



 late Razorpay _razorpay;



 String _pendingAppointmentId = "";

 String _pendingRazorpayOrderId = "";



 // ============================================================

 // STATE

 // ============================================================



 bool loading = false;

 bool loadingSlots = false;
 int _slotRequestId = 0;
 Timer? _slotClockTimer;

 String _doctorPaymentMethod = "upi";



 String consultationType = "Video Consultation";



 final ImagePicker picker = ImagePicker();



 List<PatientReportUpload> reports = [];



 List<Map<String, dynamic>> availableSlots = [];



 // ============================================================

 // INIT STATE

 // ============================================================



 @override

 void initState() {

  super.initState();

  _startSlotClock();



  _razorpay = Razorpay();



  if (!kIsWeb) _razorpay.on(

   Razorpay.EVENT_PAYMENT_SUCCESS,

   _handlePaymentSuccess,

  );



  if (!kIsWeb) _razorpay.on(

   Razorpay.EVENT_PAYMENT_ERROR,

   _handlePaymentError,

  );



  if (!kIsWeb) _razorpay.on(

   Razorpay.EVENT_EXTERNAL_WALLET,

   _handleExternalWallet,

  );

 }



 // ============================================================

 void _startSlotClock() {
  _slotClockTimer = Timer.periodic(const Duration(seconds: 30), (_) {
  if (!mounted || selectedDateApi.isEmpty) return;
  final selectedTime = timeController.text.trim();
  if (selectedTime.isNotEmpty && !_slotStartsInFuture(selectedTime)) {
   setState(timeController.clear);
  } else if (selectedDateApi == _todayApiDate) {
   setState(() {});
  }
  });
 }

 String get _todayApiDate {
  final now = _indiaNow;
  return '${now.year.toString().padLeft(4, '0')}-'
    '${now.month.toString().padLeft(2, '0')}-'
    '${now.day.toString().padLeft(2, '0')}';
 }

 DateTime get _indiaNow =>
  DateTime.now().toUtc().add(const Duration(hours: 5, minutes: 30));

 bool _slotStartsInFuture(String slotTime) {
  final now = _indiaNow;
  final dateParts = selectedDateApi.split('-');
  if (dateParts.length != 3) return false;
  final selectedDate = DateTime(
   int.tryParse(dateParts[0]) ?? 0,
   int.tryParse(dateParts[1]) ?? 0,
   int.tryParse(dateParts[2]) ?? 0,
  );
  final today = DateTime(now.year, now.month, now.day);
  if (selectedDate.isAfter(today)) return true;
  if (selectedDate.isBefore(today)) return false;

  final match = RegExp(r'^(\d{1,2}):(\d{2})\s*(AM|PM)$', caseSensitive: false)
    .firstMatch(slotTime.trim());
  if (match == null) return false;
  final hour12 = int.tryParse(match.group(1)!);
  final minute = int.tryParse(match.group(2)!);
  if (hour12 == null || minute == null || hour12 < 1 || hour12 > 12 || minute > 59) {
   return false;
  }
  final hour24 = (hour12 % 12) + (match.group(3)!.toUpperCase() == 'PM' ? 12 : 0);
  return hour24 * 60 + minute > now.hour * 60 + now.minute;
 }

 List<Map<String, dynamic>> get _visibleSlots => availableSlots
  .where((slot) => _slotStartsInFuture(slot['time']?.toString() ?? ''))
  .toList();

 double _consultationFeeFor(String type) {
  final feeKey = type == "Video Consultation"
      ? "videoConsultationFee"
      : "hospitalVisitFee";
  final rawFee = widget.doctor[feeKey] ?? widget.doctor["fees"];
  final amount = double.tryParse(rawFee?.toString() ?? "");
  return amount != null && amount.isFinite ? amount : 0;
 }

 double get _selectedConsultationFee =>
  _consultationFeeFor(consultationType);

 String get _selectedConsultationFeeText {
  final amount = _selectedConsultationFee;
  return amount == amount.roundToDouble()
      ? amount.toStringAsFixed(0)
      : amount.toStringAsFixed(2);
 }

 // PICK REPORT

 // ============================================================



 Future<void> pickReport() async {

  showModalBottomSheet(

   context: context,

   builder: (_) {

    return SafeArea(

     child: Wrap(

      children: [

       // --------------------------------------------------

       // GALLERY

       // --------------------------------------------------



       ListTile(

        leading: const Icon(Icons.photo),

        title: Text("gallery".tr()),

        onTap: () async {

         Navigator.pop(context);



         final XFile? image =

           await picker.pickImage(

          source: ImageSource.gallery,
        // Lever 6: phone photos are 3-5 MB; this keeps reports readable at
        // about 200-400 KB, which keeps Cloudinary storage on a cheaper plan.
          maxWidth: 1600,
          maxHeight: 1600,
          imageQuality: 70,
         );



         if (image != null) {
          final bytes = await image.readAsBytes();
          if (bytes.isEmpty) {
           if (!mounted) return;
           ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text('Could not read the selected image.')),
           );
           return;
          }
          if (!mounted) return;
          setState(() {
           reports.add(PatientReportUpload(fileName: image.name, bytes: bytes));
          });
         }

        },

       ),



       // --------------------------------------------------

       // PDF

       // --------------------------------------------------



       ListTile(

        leading: const Icon(

         Icons.picture_as_pdf,

        ),

        title: Text("pdf".tr()),

        onTap: () async {

         Navigator.pop(context);



         final result = await FilePicker.platform.pickFiles(
          type: FileType.custom,
          allowedExtensions: ["pdf"],
          withData: true,
         );

         if (result != null) {
          final file = result.files.single;
          final bytes = file.bytes;
          if (bytes == null || bytes.isEmpty) {
           if (!mounted) return;
           ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text('Could not read the selected PDF.')),
           );
           return;
          }
          if (!mounted) return;
          setState(() {
           reports.add(PatientReportUpload(fileName: file.name, bytes: bytes));
          });
         }

        },

       ),

      ],

     ),

    );

   },

  );

 }



 // ============================================================

 // GET AVAILABLE SLOTS

 // ============================================================



 Future<void> loadAvailableSlots(

  String date,

 ) async {

  if (date.isEmpty) return;
  final requestId = ++_slotRequestId;
  final requestedConsultationType = consultationType;



  setState(() {

   loadingSlots = true;

   availableSlots = [];

   timeController.clear();

  });



  try {

   final doctorId =

     widget.doctor["_id"]?.toString() ?? "";



   if (doctorId.isEmpty) {

    throw Exception(

     "Doctor ID is missing",

    );

   }



   debugPrint(

    "========================================",

   );

   debugPrint(

    "LOADING AVAILABLE SLOTS",

   );

   debugPrint(

    "DOCTOR ID = $doctorId",

   );

   debugPrint(

    "DATE = $date",

   );

   debugPrint(

    "========================================",

   );



   final slots =

     await ApiService.getAvailableSlots(

    doctorId: doctorId,

    date: date,
    consultationType: requestedConsultationType,

   );



   if (!mounted || requestId != _slotRequestId ||
       consultationType != requestedConsultationType) return;



   setState(() {

    // Keep unavailable future slots visible so patients can identify bookings.
    availableSlots = slots;

   });



   debugPrint(

    "AVAILABLE SLOT COUNT = "

    "${availableSlots.length}",

   );

  } catch (e) {

   debugPrint(

    "LOAD AVAILABLE SLOTS ERROR = $e",

   );



   if (!mounted || requestId != _slotRequestId ||
       consultationType != requestedConsultationType) return;



   setState(() {

    availableSlots = [];

   });



   ScaffoldMessenger.of(context).showSnackBar(

    SnackBar(

     backgroundColor: Colors.red,

     content: Text(

      "failedToLoadAvailableSlots".tr(

       args: [e.toString()],

      ),

     ),

    ),

   );

  } finally {

   if (mounted && requestId == _slotRequestId) {

    setState(() {

     loadingSlots = false;

    });

   }

  }

 }


// ============================================================
// SELECT DATE
// ============================================================
// Date format used by the backend: YYYY-MM-DD
String selectedDateApi = '';

Future<void> selectDate() async {
  final now = DateTime.now();

  final date = await showDatePicker(
    context: context,
    firstDate: DateTime(now.year, now.month, now.day),
    lastDate: DateTime(2030),
    initialDate: DateTime(now.year, now.month, now.day),
    helpText: "selectAppointmentDate".tr(),
    cancelText: "cancel".tr(),
    confirmText: "ok".tr(),
    fieldLabelText: "appointmentDate".tr(),
    fieldHintText: "dateFormatHint".tr(),
  );

  if (date == null || !mounted) return;

  // Display format for the patient.
  final displayDate =
      '${date.day.toString().padLeft(2, '0')}-'
      '${date.month.toString().padLeft(2, '0')}-'
      '${date.year}';

  // API format for the backend.
  final apiDate =
      '${date.year}-'
      '${date.month.toString().padLeft(2, '0')}-'
      '${date.day.toString().padLeft(2, '0')}';

  setState(() {
    dateController.text = displayDate;
    selectedDateApi = apiDate;
    timeController.clear();
    availableSlots = [];
  });

  await loadAvailableSlots(selectedDateApi);
}


 // ============================================================

 // SELECT SLOT

 // ============================================================



 void selectSlot(String slot) {

  setState(() {

   timeController.text = slot;

  });

 }



 // ============================================================

 // BOOK APPOINTMENT

 //

 // NEW FLOW:

 //

 // 1. Backend creates Pending appointment

 // 2. Backend creates Razorpay order

 // 3. Razorpay Checkout opens

 // 4. User pays using UPI

 // 5. Flutter receives payment callback

 // 6. Backend verifies payment

 // 7. Backend marks appointment Paid

 //

 // IMPORTANT:

 // We DO NOT call old bookAppointment() after payment.

 // ============================================================



 Future<void> bookAppointment() async {

  // ==========================================================

  // VALIDATION

  // ==========================================================



  
if (selectedDateApi.isEmpty ||
    dateController.text.trim().isEmpty ||
    timeController.text.trim().isEmpty) {
  ScaffoldMessenger.of(context).showSnackBar(
    SnackBar(
      content: Text("pleaseSelectDateAndTime".tr()),
    ),
  );
  return;
}

  final selectedTime = timeController.text.trim();
  final selectedSlotIsAvailable = availableSlots.any((slot) =>
    slot['time']?.toString() == selectedTime && slot['available'] == true);
  if (!selectedSlotIsAvailable || !_slotStartsInFuture(selectedTime)) {
   setState(timeController.clear);
   ScaffoldMessenger.of(context).showSnackBar(
    SnackBar(content: Text('appointmentSlotUnavailable'.tr())),
   );
   await loadAvailableSlots(selectedDateApi);
   return;
  }




  if (loading) {

   return;

  }



  // ==========================================================

  // PATIENT DATA

  // ==========================================================



  final prefs =

    await SharedPreferences.getInstance();



  final String patientName =

    prefs.getString("patientName") ??

      "Patient";



  final String patientPhone =

    prefs.getString("patientPhone") ??

      "";



  if (patientPhone.trim().isEmpty) {

   ScaffoldMessenger.of(context).showSnackBar(

    SnackBar(

     content: Text(

      "patientPhoneNotFound".tr(),

     ),

    ),

   );



   return;

  }



  // ==========================================================

  // DOCTOR DATA

  // ==========================================================



  final String doctorId =

    widget.doctor["_id"]?.toString() ?? "";



  final String doctorName =

    widget.doctor["name"]?.toString() ?? "";



  final String specialization =

    widget.doctor["specialization"]

        ?.toString() ??

      "";



  final String hospital =

    widget.doctor["hospital"]?.toString() ??

      "";



  final String fees = _selectedConsultationFeeText;



  // ==========================================================

  // VALIDATE DOCTOR

  // ==========================================================



  if (doctorId.isEmpty ||

    doctorName.isEmpty) {

   ScaffoldMessenger.of(context).showSnackBar(

    SnackBar(

     content: Text(

      "doctorInformationIncomplete".tr(),

     ),

    ),

   );



   return;

  }



  // ==========================================================

  // CONSULTATION FEE

  //

  // This is ONLY used for UI validation.

  //

  // Backend MUST calculate the real amount.

  // ==========================================================



  final double consultationFee = _selectedConsultationFee;



  if (consultationFee <= 0) {

   ScaffoldMessenger.of(context).showSnackBar(

    SnackBar(

     content: Text(

      "invalidConsultationFee".tr(),

     ),

    ),

   );



   return;

  }



  // ==========================================================

  // RESET PREVIOUS PAYMENT STATE

  // ==========================================================



  _pendingAppointmentId = "";

  _pendingRazorpayOrderId = "";



  // ==========================================================

  // START LOADING

  // ==========================================================



  setState(() {

   loading = true;

  });



  try {

   debugPrint(

    "========================================",

   );

   debugPrint(

    "CREATE DOCTOR PAYMENT",

   );

   debugPrint(

    "========================================",

   );



   debugPrint(

    "PATIENT = $patientName",

   );



   debugPrint(

    "PHONE = $patientPhone",

   );



   debugPrint(

    "DOCTOR ID = $doctorId",

   );



   debugPrint(

    "DOCTOR NAME = $doctorName",

   );



   debugPrint(

    "SPECIALIZATION = $specialization",

   );



   debugPrint(

    "HOSPITAL = $hospital",

   );



   debugPrint(

    "CONSULTATION TYPE = "

    "$consultationType",

   );



   debugPrint(

    "DATE = ${dateController.text}",

   );



   debugPrint(

    "TIME = ${timeController.text}",

   );



   debugPrint(

    "DISPLAY FEE = ₹$consultationFee",

   );



   // ========================================================

   // STEP 1

   // CREATE PENDING APPOINTMENT +

   // RAZORPAY ORDER

   // ========================================================



   final Map<String, dynamic>

     orderResponse =

     await ApiService

       .createDoctorPaymentOrder(

    patientName: patientName,

    patientPhone: patientPhone,

    doctorId: doctorId,

    doctorName: doctorName,

    specialization: specialization,

    hospital: hospital,

    consultationType:

      consultationType,

    appointmentDate: selectedDateApi,

    appointmentTime:

      timeController.text.trim(),

   
        reports: reports,
      );



   debugPrint(

    "========================================",

   );



   debugPrint(

    "CREATE DOCTOR PAYMENT RESPONSE",

   );



   debugPrint(

    "$orderResponse",

   );



   debugPrint(

    "========================================",

   );



   // ========================================================

   // CHECK SUCCESS

   // ========================================================



   if (orderResponse["success"] != true) {

    throw Exception(

     orderResponse["message"] ??

       "Unable to create payment order.",

    );

   }



   // ========================================================

   if (consultationType == "Hospital Visit") {
    final legacyOrder = orderResponse["order"] is Map ||
        (orderResponse["razorpayOrderId"]?.toString().trim().isNotEmpty ?? false);
    if (orderResponse["paymentRequired"] == true || legacyOrder) {
      final appointmentId = orderResponse["appointmentId"]?.toString() ??
          orderResponse["appointment"]?["_id"]?.toString() ?? "";
      final razorpayOrderId = orderResponse["razorpayOrderId"]?.toString() ??
          orderResponse["order"]?["id"]?.toString() ?? "";
      if (appointmentId.isNotEmpty && razorpayOrderId.isNotEmpty) {
        try {
          await ApiService.cancelDoctorPayment(
            appointmentId: appointmentId,
            razorpayOrderId: razorpayOrderId,
            patientPhone: patientPhone,
          );
        } catch (cancelError) {
          debugPrint("Unable to release hospital visit reservation: $cancelError");
        }
      }
      throw Exception(
        "Hospital visit booking is not configured for pay-at-hospital yet. Please try again shortly.",
      );
    }
    if (mounted) setState(() => loading = false);
    await showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (_) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        title: const Row(
          children: [
            Icon(Icons.check_circle, color: Colors.green, size: 30),
            SizedBox(width: 10),
            Expanded(child: Text("Appointment request sent")),
          ],
        ),
        content: Text(
          "Your hospital visit with $doctorName is requested for "
          "${dateController.text} at ${timeController.text}. "
          "Please pay ₹${consultationFee.toStringAsFixed(2)} at the hospital during your visit. "
          "No online payment is needed.",
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: Text("ok".tr()),
          ),
        ],
      ),
    );
    if (mounted) Navigator.pop(context, true);
    return;
   }

   if (orderResponse["paymentRequired"] != true) {
    throw Exception("Online payment is required to book a video consultation.");
   }

   // GET APPOINTMENT ID

   // ========================================================



    _pendingAppointmentId =
  
      orderResponse[
  
            "appointmentId"]
  
          ?.toString() ??
  
        orderResponse["appointment"]
  
          ?["_id"]
  
          ?.toString() ??
  
        ""; 



   // ========================================================

   // GET RAZORPAY ORDER ID

   // ========================================================



   _pendingRazorpayOrderId =

     orderResponse[

           "razorpayOrderId"]

         ?.toString() ??

       orderResponse["order"]

         ?["id"]

         ?.toString() ??

       "";



   // ========================================================

   // GET RAZORPAY PUBLIC KEY

   // ========================================================



   final String razorpayKey =

     orderResponse["key"]

         ?.toString() ??

       orderResponse["keyId"]

         ?.toString() ??

       "";



   // ========================================================

   // GET AMOUNT

   // ========================================================



   final dynamic serverAmount =
     orderResponse["amount"] ??
     orderResponse["order"]?["amount"];

   final int amountInPaise = serverAmount is num
       ? serverAmount.toInt()
       : int.tryParse(serverAmount?.toString() ?? "") ?? 0;



   // ========================================================

   // GET CURRENCY

   // ========================================================



   final String currency =

     orderResponse["currency"]

         ?.toString() ??

       "INR";



   // ========================================================

   // VALIDATE SERVER RESPONSE

   // ========================================================



   if (_pendingAppointmentId

     .isEmpty) {

    throw Exception(

     "Appointment ID was not returned by server.",

    );

   }



   if (_pendingRazorpayOrderId

     .isEmpty) {

    throw Exception(

     "Razorpay Order ID was not returned by server.",

    );

   }



   if (razorpayKey.isEmpty) {

    throw Exception(

     "Razorpay Key ID was not returned by server.",

    );

   }

   if (amountInPaise <= 0) {
    throw Exception("The backend returned an invalid payment amount.");
   }



   // ========================================================

   // STOP PAGE LOADING

   // ========================================================



   if (mounted) {

    setState(() {

     loading = false;

    });

   }



   // ========================================================

   // STEP 2

   // RAZORPAY CHECKOUT

   // ========================================================


final Map<String, dynamic> options = {
  "key": razorpayKey,
  "amount": amountInPaise,
  "currency": currency,
  "name": "HealthHome",
  "description": "Doctor Consultation",
  "order_id": _pendingRazorpayOrderId,
  "method": _doctorPaymentMethod,

  "prefill": {
    "name": patientName,
    "contact": patientPhone,
    if ((prefs.getString("email") ?? prefs.getString("userEmail") ?? "")
        .trim()
        .isNotEmpty)
      "email": (prefs.getString("email") ?? prefs.getString("userEmail"))!
          .trim(),
  },

  "notes": {
    "appointmentId": _pendingAppointmentId,
    "doctorId": doctorId,
    "doctorName": doctorName,
  },

  "theme": {
    "color": "#10BEC4",
  },


    // ------------------------------------------------------



   };



   debugPrint(

    "========================================",

   );



   debugPrint(

    "OPENING RAZORPAY",

   );



   debugPrint(

    "APPOINTMENT ID = "

    "$_pendingAppointmentId",

   );



   debugPrint(

    "RAZORPAY ORDER ID = "

    "$_pendingRazorpayOrderId",

   );



   debugPrint(

    "AMOUNT = $amountInPaise",

   );



   debugPrint(

    "CURRENCY = $currency",

   );



   debugPrint(

    "========================================",

   );



   try {
        if (kIsWeb) {
          web_razorpay.openWebRazorpayCheckout(
            options: options,
            onSuccess: _handlePaymentSuccess,
            onFailure: _handlePaymentError,
            onExternalWallet: _handleExternalWallet,
          );
        } else {
          _razorpay.open(options);
        }
      } catch (openError) {
        debugPrint("RAZORPAY OPEN ERROR: $openError");

        if (_pendingAppointmentId.isNotEmpty &&
            _pendingRazorpayOrderId.isNotEmpty) {
          try {
            await ApiService.cancelDoctorPayment(
              appointmentId: _pendingAppointmentId,
              razorpayOrderId: _pendingRazorpayOrderId,
              patientPhone: patientPhone,
            );
          } catch (cancelError) {
            debugPrint("CANCEL AFTER OPEN ERROR: $cancelError");
          }
        }

        if (mounted) {
          setState(() {
            loading = false;
          });
        }

        rethrow;
      }
    } catch (e) {

   debugPrint(

    "========================================",

   );



   debugPrint(

    "CREATE DOCTOR PAYMENT ERROR",

   );



   debugPrint("$e");



   debugPrint(

    "========================================",

   );



   if (!mounted) return;



   setState(() {

    loading = false;

   });



   ScaffoldMessenger.of(context).showSnackBar(

    SnackBar(

     backgroundColor: Colors.red,

     content: Text(

      "Unable to start payment: $e",

     ),

    ),

   );

  }

 }



 // ============================================================

 // RAZORPAY SUCCESS

 // ============================================================



 Future<void> _handlePaymentSuccess(

  PaymentSuccessResponse response,

 ) async {

  final String razorpayPaymentId =

    response.paymentId?.toString() ?? "";



  final String razorpayOrderId =

    response.orderId?.toString() ?? "";



  final String razorpaySignature =

    response.signature?.toString() ?? "";



  debugPrint(

   "========================================",

  );



  debugPrint(

   "RAZORPAY SUCCESS CALLBACK",

  );



  debugPrint(

   "PAYMENT ID = $razorpayPaymentId",

  );



  debugPrint(

   "ORDER ID = $razorpayOrderId",

  );



  debugPrint(

   "SIGNATURE RECEIVED = "

   "${razorpaySignature.isNotEmpty}",

  );



  debugPrint(

   "APPOINTMENT ID = "

   "$_pendingAppointmentId",

  );



  debugPrint(

   "========================================",

  );



  // ==========================================================

  // NEVER TRUST SUCCESS CALLBACK ALONE

  // ==========================================================



  if (razorpayPaymentId.isEmpty ||

    razorpayOrderId.isEmpty ||

    razorpaySignature.isEmpty) {

   if (!mounted) return;



   ScaffoldMessenger.of(context)

     .showSnackBar(

    const SnackBar(

     backgroundColor: Colors.red,

     content: Text(

      "Payment information is incomplete.",

     ),

    ),

   );



   return;

  }



  if (_pendingAppointmentId.isEmpty) {

   if (!mounted) return;



   ScaffoldMessenger.of(context)

     .showSnackBar(

    const SnackBar(

     backgroundColor: Colors.red,

     content: Text(

      "Appointment information is missing.",

     ),

    ),

   );



   return;

  }



  // ==========================================================

  // VERIFYING

  // ==========================================================



  if (mounted) {

   setState(() {

    loading = true;

   });

  }



  try {

   debugPrint(

    "========================================",

   );



   debugPrint(

    "VERIFYING PAYMENT ON BACKEND",

   );



   debugPrint(

    "========================================",

   );



   
final prefs = await SharedPreferences.getInstance();

final String patientPhone =
    prefs.getString("patientPhone") ?? "";

if (patientPhone.trim().isEmpty) {
  if (!mounted) return;

  ScaffoldMessenger.of(context).showSnackBar(
    const SnackBar(
      backgroundColor: Colors.red,
      content: Text(
        "Patient phone number is missing.",
      ),
    ),
  );

  return;
}
// ========================================================
// STEP 3
// BACKEND VERIFICATION
// ========================================================

final Map<String, dynamic> result =
    await ApiService.verifyDoctorPayment(
  appointmentId: _pendingAppointmentId,
  razorpayOrderId: razorpayOrderId,
  razorpayPaymentId: razorpayPaymentId,
  razorpaySignature: razorpaySignature,
  patientPhone: patientPhone,
);

debugPrint(
  "========================================",
);

debugPrint(
  "VERIFY PAYMENT RESPONSE",
);

debugPrint(
  "$result",
);

debugPrint(
  "========================================",
);
   // ========================================================

   // CHECK SERVER RESULT

   // ========================================================



   final bool verified =

     result["success"] == true ||

       result["verified"] == true ||

       result["paymentVerified"] ==

         true;



   if (!verified) {

    throw Exception(

     result["message"] ??

       "Payment verification failed.",

    );

   }



   // ========================================================

   // PAYMENT VERIFIED

   // ========================================================



   if (!mounted) return;



   setState(() {

    loading = false;

   });



   // ========================================================

   // SUCCESS MESSAGE

   // ========================================================



   ScaffoldMessenger.of(context)

     .showSnackBar(

    const SnackBar(

     backgroundColor: Colors.green,

     content: Text(

      "Appointment booked successfully. "

      "Payment verified.",

     ),

    ),

   );



   // ========================================================

   // SUCCESS DIALOG

   // ========================================================



   await showDialog(

    context: context,

    barrierDismissible: false,

    builder: (_) {

     return AlertDialog(

      shape: RoundedRectangleBorder(

       borderRadius:

         BorderRadius.circular(16),

      ),

      title: Row(

       children: [

        const Icon(

         Icons.check_circle,

         color: Colors.green,

         size: 30,

        ),

        const SizedBox(width: 10),

        Expanded(

         child: Text(

          "appointmentBooked"

            .tr(),

         ),

        ),

       ],

      ),

      content: Text(

       "appointmentBookedMessage"

         .tr(

        args: [

         widget.doctor["name"]

             ?.toString() ??

           "",

        ],

       ),

      ),

      actions: [

       TextButton(

        onPressed: () {

         Navigator.pop(context);

        },

        child: Text(

         "ok".tr(),

        ),

       ),

      ],

     );

    },

   );



   // ========================================================

   // RETURN TO PREVIOUS PAGE

   // ========================================================



   if (mounted) {

    Navigator.pop(

     context,

     true,

    );

   }

  } catch (e) {

   debugPrint(

    "========================================",

   );



   debugPrint(

    "PAYMENT VERIFICATION ERROR",

   );



   debugPrint("$e");



   debugPrint(

    "========================================",

   );



   if (!mounted) return;



   setState(() {

    loading = false;

   });



   ScaffoldMessenger.of(context)

     .showSnackBar(

    SnackBar(

     backgroundColor: Colors.red,

     content: Text(

      "Payment verification failed: $e",

     ),

    ),

   );

  }

 }



 // ============================================================

 // RAZORPAY PAYMENT ERROR

 // ============================================================



Future<void> _handlePaymentError(
  PaymentFailureResponse response,
) async {
  final prefs = await SharedPreferences.getInstance();

  final String patientPhone =
      prefs.getString("patientPhone") ?? "";

  debugPrint(
    "========================================",
  );

  debugPrint(
    "RAZORPAY PAYMENT FAILED",
  );

  // rest of your existing code...


  debugPrint(

   "CODE = ${response.code}",

  );



  debugPrint(

   "MESSAGE = ${response.message}",

  );



  debugPrint(

   "========================================",

  );



  // ==========================================================

  // CANCEL PENDING APPOINTMENT

  // ==========================================================



  if (_pendingAppointmentId.isNotEmpty &&

    _pendingRazorpayOrderId.isNotEmpty) {

   try {

    await ApiService

      .cancelDoctorPayment(

     appointmentId:

       _pendingAppointmentId,

     razorpayOrderId:

       _pendingRazorpayOrderId,
          patientPhone: patientPhone,

    );



    debugPrint(

     "Pending appointment cancelled.",

    );

   } catch (e) {

    debugPrint(

     "Cancel pending appointment error: "

     "$e",

    );

   }

  }



  if (!mounted) return;



  setState(() {

   loading = false;

  });



  ScaffoldMessenger.of(context)

    .showSnackBar(

   SnackBar(

    backgroundColor: Colors.red,

    content: Text(

     response.message?.isNotEmpty ==

         true

       ? "Payment failed: "

         "${response.message}"

       : "Payment failed.",

    ),

   ),

  );

 }



 // ============================================================

 // EXTERNAL WALLET

 // ============================================================



 Future<void> _handleExternalWallet(

  ExternalWalletResponse response,

 ) async {

  debugPrint(

   "EXTERNAL WALLET = "

   "${response.walletName}",

  );



  if (!mounted) return;



  ScaffoldMessenger.of(context)

    .showSnackBar(

   SnackBar(
    backgroundColor: Colors.blueGrey,
    content: Text(
     "Please complete your payment via UPI or Net Banking.",
    ),
   ),

  );

 }



 // ============================================================

 // BUILD

 // ============================================================



 @override

 Widget build(BuildContext context) {

  final String doctorName =

    widget.doctor["name"]?.toString() ??

      "";



  final String specialization =

    widget.doctor["specialization"]

        ?.toString() ??

      "";



  final String fees = _selectedConsultationFeeText;

  final String doctorEmergencyNumber =
      (widget.doctor["emergencyNumber"] ?? widget.doctor["phone"])
          ?.toString().trim() ?? "";

  return Scaffold(

   resizeToAvoidBottomInset: true,



   // ========================================================

   // APP BAR

   // ========================================================



   appBar: AppBar(

    title: Text(

     "bookAppointment".tr(),

    ),

   ),



   // ========================================================

   // BODY

   // ========================================================



   body: SingleChildScrollView(

    padding:

      const EdgeInsets.all(20),



    child: Column(

     children: [

      // ==================================================

      // DOCTOR INFORMATION

      // ==================================================



      Container(

       width: double.infinity,

       padding:

         const EdgeInsets.all(16),



       decoration:

         BoxDecoration(

        borderRadius:

          BorderRadius.circular(14),

        border: Border.all(

         color:

           Colors.grey.shade300,

        ),

       ),



       child: Row(

        children: [

         HealthHomeProfileAvatar(
          imageUrl: widget.doctor["profileImageUrl"]?.toString(),
          radius: 28,
          backgroundColor: const Color(0xff10BEC4).withOpacity(0.12),
          fallbackIcon: Icons.person,
          iconColor: const Color(0xff10BEC4),
         ),



         const SizedBox(width: 14),



         Expanded(

          child: Column(

           crossAxisAlignment:

             CrossAxisAlignment

               .start,



           children: [

            Text(

             "Dr. $doctorName",

             style:

               const TextStyle(

              fontSize: 17,

              fontWeight:

                FontWeight.bold,

             ),

            ),



            const SizedBox(

             height: 4,

            ),



            Text(

             specialization,

             style: TextStyle(

              color: Colors

                .grey

                .shade600,

             ),

            ),



            const SizedBox(

             height: 4,

            ),



            Text(

             "₹$fees",

             style:

               const TextStyle(

              color:

                Color(

               0xff10BEC4,

              ),

              fontWeight:

                FontWeight.bold,

             ),

            ),

            if (doctorEmergencyNumber.isNotEmpty) ...[
             const SizedBox(height: 8),
             Row(
              children: [
               const Icon(Icons.emergency_outlined, size: 17, color: Color(0xffD94841)),
               const SizedBox(width: 6),
               Expanded(
                child: Text(
                 "Emergency contact: $doctorEmergencyNumber",
                 style: const TextStyle(fontSize: 13, color: Color(0xff6B7280)),
                ),
               ),
              ],
             ),
            ],

           ],

          ),

         ),

        ],

       ),

      ),



      const SizedBox(height: 20),



      // ==================================================

      // CONSULTATION TYPE

      // ==================================================



      Align(

       alignment:

         Alignment.centerLeft,



       child: Text(

        "consultationType".tr(),

        style:

          const TextStyle(

         fontSize: 16,

         fontWeight:

           FontWeight.bold,

        ),

       ),

      ),



      const SizedBox(height: 10),



      Container(

       decoration:

         BoxDecoration(

        border: Border.all(

         color:

           Colors.grey.shade300,

        ),

        borderRadius:

          BorderRadius.circular(12),

       ),



       child: Column(

        children: [

         // ------------------------------------------------

         // VIDEO CONSULTATION

         // ------------------------------------------------



         RadioListTile<String>(

          value:

            "Video Consultation",



          groupValue:

            consultationType,



          activeColor:

            const Color(

           0xff10BEC4,

          ),



          title: Text(

           "videoConsultation"

             .tr(),

          ),



          subtitle: Text(

           "consultDoctorVideoCall"

             .tr(),

          ),



          secondary:

            const Icon(

           Icons

             .video_camera_front,

          ),



          onChanged:

            (value) async {

           if (value == null) {

            return;

           }



           setState(() {

            consultationType =

              value;

           });
           if (selectedDateApi.isNotEmpty) {
            await loadAvailableSlots(selectedDateApi);
           }

          },

         ),



         const Divider(

          height: 1,

         ),



         // ------------------------------------------------

         // HOSPITAL VISIT

         // ------------------------------------------------



         RadioListTile<String>(

          value:

            "Hospital Visit",



          groupValue:

            consultationType,



          activeColor:

            const Color(

           0xff10BEC4,

          ),



          title: Text(

           "hospitalVisit".tr(),

          ),



          subtitle: Text(

           "visitDoctorHospital"

             .tr(),

          ),



          secondary:

            const Icon(

           Icons.local_hospital,

          ),



          onChanged:

            (value) async {

           if (value == null) {

            return;

           }



           setState(() {

            consultationType =

              value;

           });
           if (selectedDateApi.isNotEmpty) {
            await loadAvailableSlots(selectedDateApi);
           }

          },

         ),

        ],

       ),

      ),



      const SizedBox(height: 20),



      // ==================================================

      // DATE

      // ==================================================



      Align(

       alignment:

         Alignment.centerLeft,



       child: Text(

        "selectAppointmentDate"

          .tr(),



        style:

          const TextStyle(

         fontSize: 16,

         fontWeight:

           FontWeight.bold,

        ),

       ),

      ),



      const SizedBox(height: 10),



      TextField(

       controller:

         dateController,



       readOnly: true,



       decoration:

         InputDecoration(

        labelText:

          "appointmentDate"

            .tr(),



        border:

          const OutlineInputBorder(),



        prefixIcon:

          const Icon(

         Icons.calendar_month,

         color:

           Color(0xff10BEC4),

        ),



        suffixIcon:

          const Icon(

         Icons.arrow_drop_down,

        ),

       ),



       onTap: selectDate,

      ),



      const SizedBox(height: 20),



      // ==================================================

      // AVAILABLE SLOTS

      // ==================================================



      if (dateController

        .text

        .isNotEmpty) ...[

       Align(

        alignment:

          Alignment.centerLeft,



        child: Text(

         "availableSlots".tr(),



         style:

           const TextStyle(

          fontSize: 16,

          fontWeight:

            FontWeight.bold,

         ),

        ),

       ),



       const SizedBox(height: 10),



       // ------------------------------------------------

       // LOADING SLOTS

       // ------------------------------------------------



       if (loadingSlots)

        Container(

         width:

           double.infinity,



         padding:

           const EdgeInsets.all(

          25,

         ),



         decoration:

           BoxDecoration(

          border: Border.all(

           color: Colors

             .grey

             .shade300,

          ),

          borderRadius:

            BorderRadius.circular(

           12,

          ),

         ),



         child: Column(

          children: [

           const CircularProgressIndicator(

            color:

              Color(

             0xff10BEC4,

            ),

           ),



           const SizedBox(

            height: 12,

           ),



           Text(

            "loadingAvailableSlots"

              .tr(),

           ),

          ],

         ),

        )



       // ------------------------------------------------

       // NO SLOTS

       // ------------------------------------------------



       else if (_visibleSlots

         .isEmpty)

        Container(

         width:

           double.infinity,



         padding:

           const EdgeInsets.all(

          18,

         ),



         decoration:

           BoxDecoration(

          color:

            Colors.red.shade50,



          borderRadius:

            BorderRadius.circular(

           12,

          ),



          border:

            Border.all(

           color:

             Colors.red.shade200,

          ),

         ),



         child: Row(

          children: [

           const Icon(

            Icons.info_outline,

            color:

              Colors.red,

           ),



           const SizedBox(

            width: 10,

           ),



           Expanded(

            child: Text(

             "noAvailableSlots"

               .tr(),



             style:

               const TextStyle(

              color:

                Colors.red,

             ),

            ),

           ),

          ],

         ),

        )



       // ------------------------------------------------

       // AVAILABLE SLOTS

       // ------------------------------------------------



       else

        Wrap(

         spacing: 10,

         runSpacing: 10,



         children:

           _visibleSlots

             .map(

          (slot) {

           final String time =

             slot["time"]

                 ?.toString() ??

               "";



           final bool available = slot["available"] == true;
           final bool selected = available && timeController.text == time;
           final String unavailableLabel =
             slot["unavailableReason"] == "daily_limit"
               ? "unavailable"
               : slot["unavailableReason"] == "payment_pending"
                   ? "paymentPending"
               : "booked";



           return InkWell(

            borderRadius:

              BorderRadius

                .circular(

             10,

            ),



            onTap: available ? () => selectSlot(time) : null,



            child: Container(

             padding:

               const EdgeInsets

                 .symmetric(

              horizontal: 16,

              vertical: 13,

             ),



             decoration:

               BoxDecoration(

              color: selected
                ? const Color(0xff10BEC4)
                : available ? Colors.white : Colors.grey.shade100,



              borderRadius:

                BorderRadius

                  .circular(

               10,

              ),



              border:

                Border.all(

               color: Colors.grey.shade300,

              ),

             ),



             child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
               Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                 Icon(
                  available ? Icons.access_time : Icons.event_busy,
                  size: 18,
                  color: selected
                    ? Colors.white
                    : available ? const Color(0xff10BEC4) : Colors.grey.shade600,
                 ),
                 const SizedBox(width: 6),
                 Text(
                  time,
                  style: TextStyle(
                   fontWeight: FontWeight.w600,
                   color: selected
                     ? Colors.white
                     : available ? Colors.black87 : Colors.grey.shade700,
                  ),
                 ),
                ],
               ),
               if (!available) ...[
                const SizedBox(height: 3),
                Text(
                 unavailableLabel.tr(),
                 style: TextStyle(
                  fontSize: 11,
                  fontWeight: FontWeight.w600,
                  color: Colors.grey.shade700,
                 ),
                ),
               ],
              ],
             ),

            ),

           );

          },

         ).toList(),

        ),



       const SizedBox(height: 20),



       // =================================================

       // SELECTED TIME

       // =================================================



       TextField(

        controller:

          timeController,



        readOnly: true,



        decoration:

          InputDecoration(

         labelText:

           "selectedAppointmentTime"

             .tr(),



         border:

           const OutlineInputBorder(),



         prefixIcon:

           const Icon(

          Icons.access_time,

          color:

            Color(0xff10BEC4),

         ),

        ),

       ),

      ],



      const SizedBox(height: 20),



      // ==================================================

      // UPLOAD REPORTS

      // ==================================================



      Align(

       alignment:

         Alignment.centerLeft,



       child: Text(

        "uploadReportsOptional"

          .tr(),



        style:

          const TextStyle(

         fontSize: 16,

         fontWeight:

           FontWeight.bold,

        ),

       ),

      ),



      const SizedBox(height: 10),



      InkWell(

       onTap: pickReport,



       child: Container(

        width:

          double.infinity,



        padding:

          const EdgeInsets.all(

         16,

        ),



        decoration:

          BoxDecoration(

         border: Border.all(

          color: Colors.grey,

         ),



         borderRadius:

           BorderRadius.circular(

          10,

         ),

        ),



        child: Row(

         children: [

          const Icon(

           Icons.upload_file,

          ),



          const SizedBox(

           width: 10,

          ),



          Text(

           "uploadReport".tr(),

          ),

         ],

        ),

       ),

      ),



      const SizedBox(height: 15),



      // ==================================================

      // SELECTED REPORTS

      // ==================================================



      if (reports.isNotEmpty)

       Column(

        children:

          reports

            .asMap()

            .entries

            .map(

         (entry) {

          return ListTile(

           leading:

             const Icon(

            Icons.insert_drive_file,

           ),



           title: Text(

            entry.value.fileName,

           ),



           trailing:

             IconButton(

            icon:

              const Icon(

             Icons.delete,

             color:

               Colors.red,

            ),



            onPressed: () {

             setState(() {

              reports

                .removeAt(

               entry.key,

              );

             });

            },

           ),

          );

         },

        ).toList(),

       ),



      const SizedBox(height: 20),



      // ==================================================

      // PAYMENT INFORMATION

      // ==================================================



      Container(

       width:

         double.infinity,



       padding:

         const EdgeInsets.all(

        16,

       ),



       decoration:

         BoxDecoration(

        color:

          const Color(

         0xff10BEC4,

        ).withOpacity(0.08),



        borderRadius:

          BorderRadius.circular(

         12,

        ),



        border:

          Border.all(

         color:

           const Color(

          0xff10BEC4,

         ).withOpacity(0.25),

        ),

       ),



       child: Row(

        children: [

         const Icon(

          Icons

            .account_balance_wallet,

          color:

            Color(0xff10BEC4),

         ),



         const SizedBox(

          width: 12,

         ),



         Expanded(

          child: Column(

           crossAxisAlignment:

             CrossAxisAlignment

               .start,



           children: [

            const Text(

             "Payment",

             style:

               TextStyle(

              fontWeight:

                FontWeight.bold,

             ),

            ),



            const SizedBox(

             height: 4,

            ),



            Text(
             consultationType == "Video Consultation"
                 ? "Online payment is required for video consultation."
                 : "Pay at the hospital during your visit. No online payment is needed.",
             style: const TextStyle(fontSize: 13),
            ),



            const SizedBox(

             height: 4,

            ),



            if (consultationType == "Video Consultation") Wrap(
             spacing: 10,
             runSpacing: 8,
             children: [
              ChoiceChip(
               label: const Text("UPI"),
               selected: _doctorPaymentMethod == "upi",
               onSelected: loading
                   ? null
                   : (_) => setState(() => _doctorPaymentMethod = "upi"),
              ),
              ChoiceChip(
               label: const Text("Net Banking"),
               selected: _doctorPaymentMethod == "netbanking",
               onSelected: loading
                   ? null
                   : (_) => setState(() => _doctorPaymentMethod = "netbanking"),
              ),
             ],
            ),

            const SizedBox(height: 4),

            Text(

             consultationType == "Video Consultation"
                 ? "${_doctorPaymentMethod == "upi" ? "UPI" : "Net Banking"} • ₹$fees"
                 : "Pay ₹$fees at the hospital",

             style:

               const TextStyle(

              color:

                Color(

               0xff10BEC4,

              ),

              fontWeight:

                FontWeight.bold,

             ),

            ),

           ],

          ),

         ),

        ],

       ),

      ),



      const SizedBox(height: 20),



      // ==================================================

      // CONFIRM BOOKING / PAY NOW

      // ==================================================



      SizedBox(

       width:

         double.infinity,



       height: 55,



       child:

         ElevatedButton(

        onPressed:

          loading

            ? null

            : bookAppointment,



        style:

          ElevatedButton.styleFrom(

         backgroundColor:

           const Color(

          0xff10BEC4,

         ),



         foregroundColor:

           Colors.white,



         shape:

           RoundedRectangleBorder(

          borderRadius:

            BorderRadius.circular(

           12,

          ),

         ),

        ),



        child: loading

          ? const SizedBox(

            height: 24,

            width: 24,



            child:

              CircularProgressIndicator(

             color:

               Colors.white,

             strokeWidth:

               2,

            ),

           )



          : Text(
            consultationType == "Video Consultation"
                ? "Pay ₹$fees & Confirm"
                : "Request Hospital Visit",



            style:

              const TextStyle(

             fontSize: 16,

             fontWeight:

               FontWeight.bold,

            ),

           ),

       ),

      ),



      const SizedBox(height: 20),

     ],

    ),

   ),

  );

 }



 // ============================================================

 // DISPOSE

 // ============================================================



 @override

 void dispose() {

  _slotClockTimer?.cancel();

  _razorpay.clear();



  dateController.dispose();

  timeController.dispose();



  super.dispose();

 }

}
