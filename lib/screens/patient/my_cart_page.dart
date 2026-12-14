import 'package:flutter/material.dart';
import 'package:easy_localization/easy_localization.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../services/api_service.dart';
import '../payment/payment_page.dart';
import 'upload_prescription_page.dart';
import '../../widgets/medicine_image.dart';
import '../../widgets/profile_image.dart';

class MyCartPage extends StatefulWidget {
  const MyCartPage({super.key});

  @override
  State<MyCartPage> createState() => _MyCartPageState();
}

class _MyCartPageState extends State<MyCartPage> {
  // ============================================================
  // THEME
  // ============================================================

  final Color primaryColor = const Color(0xff14B8A6);

  // ============================================================
  // DATA
  // ============================================================

  bool isLoading = true;
  bool isPlacingOrder = false;

  String patientId = "";
  String patientName = "";
  String patientPhone = "";

  List<dynamic> cartItems = [];
  List<dynamic> pharmacies = [];
  List<dynamic> medicineRecords = [];

  // Use the MongoDB ID as the dropdown value. Pharmacy display names are
  // not unique, so using a name here can create duplicate DropdownMenuItems.
  String? selectedPharmacyId;

  // Persist/send a stable code. UI text is localized separately below.
  String selectedPaymentMethod = "ONLINE";

  final TextEditingController addressController =
      TextEditingController();

  final TextEditingController notesController =
      TextEditingController();

  // ============================================================
  // TOTAL
  // ============================================================

  double get totalAmount {
    double total = 0;

    for (final item in cartItems) {
      final storedSubtotal =
          double.tryParse(
                item["subtotal"]?.toString() ?? "",
              ) ??
              0;

      final price =
          double.tryParse(
                item["price"]?.toString() ?? "0",
              ) ??
              0;

      final quantity =
          int.tryParse(
                item["quantity"]?.toString() ?? "1",
              ) ??
              1;

      // Prefer a valid stored subtotal, otherwise
      // always calculate price × quantity.
      final subtotal =
          storedSubtotal > 0
              ? storedSubtotal
              : price * quantity;

      total += subtotal;
    }

    return total;
  }

  // ============================================================
  // INIT
  // ============================================================

  @override
  void initState() {
    super.initState();
    loadCart();
  }

  // ============================================================
  // DISPOSE
  // ============================================================

  @override
  void dispose() {
    addressController.dispose();
    notesController.dispose();
    super.dispose();
  }

  // ============================================================
  // LOAD CART
  // ============================================================

  Future<void> loadCart() async {
    try {
      final prefs =
          await SharedPreferences.getInstance();

      patientPhone =
          prefs.getString("patientPhone") ??
              prefs.getString("phone") ??
              "";

      patientId =
          prefs.getString("patientId") ??
              patientPhone;

      patientName =
          prefs.getString("patientName") ??
              prefs.getString("name") ??
              "patient".tr();

      debugPrint(
        "================================",
      );

      debugPrint("loadingCart".tr());

      debugPrint(
        "PATIENT ID = $patientId",
      );

      debugPrint(
        "PATIENT PHONE = $patientPhone",
      );

      debugPrint(
        "================================",
      );

      final results = await Future.wait([
        ApiService.getCartItems(patientPhone),
        ApiService.getPharmacies(),
      ]);

      cartItems = results[0];
      pharmacies = results[1];
      try {
        medicineRecords = await ApiService.getMedicines();
      } catch (error) {
        // Image lookup is optional; keep cart and checkout available on failure.
        debugPrint("Unable to load medicine images for cart: $error");
        medicineRecords = [];
      }

      debugPrint(
        "CART ITEMS = $cartItems",
      );

      debugPrint(
        "PHARMACIES = $pharmacies",
      );
    } catch (e) {
      debugPrint(
        "❌ LOAD CART ERROR = $e",
      );

      if (mounted) {
        showMessage(
          e.toString(),
          Colors.red,
        );
      }
    }

    if (!mounted) return;

    setState(() {
      isLoading = false;
    });
  }

  // ============================================================
  // INVENTORY RESOLUTION BY SELECTED PHARMACY
  // ============================================================
  String _normalizePhone(Object? value) {
    final digits = (value?.toString() ?? "").replaceAll(RegExp(r"\D"), "");
    return digits.length > 10 ? digits.substring(digits.length - 10) : digits;
  }

  Map<String, dynamic>? _inventoryMedicineForPharmacy(
    String pharmacyPhone,
    String medicineName,
  ) {
    final normalizedPhone = _normalizePhone(pharmacyPhone);
    final normalizedName =
        medicineName.trim().replaceAll(RegExp(r"\s+"), " ").toLowerCase();
    if (normalizedPhone.isEmpty || normalizedName.isEmpty) return null;

    for (final rawMedicine in medicineRecords.whereType<Map>()) {
      final medicine = Map<String, dynamic>.from(rawMedicine);
      final sameName = medicine["medicineName"]
              ?.toString()
              .trim()
              .replaceAll(RegExp(r"\s+"), " ")
              .toLowerCase() ==
          normalizedName;
      final samePharmacy =
          _normalizePhone(medicine["pharmacyPhone"]) == normalizedPhone;
      final stock = int.tryParse(medicine["stock"]?.toString() ?? "0") ?? 0;
      final status = medicine["status"]?.toString().trim().toLowerCase() ?? "";

      if (sameName &&
          samePharmacy &&
          stock > 0 &&
          (status.isEmpty || status == "available")) {
        return medicine;
      }
    }
    return null;
  }

  void selectPharmacy(String? pharmacyId) {
    if (pharmacyId == null) return;
    final pharmacy = pharmacies.whereType<Map>().firstWhere(
          (item) => item["_id"]?.toString() == pharmacyId,
          orElse: () => <String, dynamic>{},
        );
    final pharmacyPhone = pharmacy["phone"]?.toString() ?? "";

    setState(() {
      selectedPharmacyId = pharmacyId;
      if (pharmacyPhone.trim().isEmpty) return;

      cartItems = cartItems.map((rawItem) {
        if (rawItem is! Map) return rawItem;
        final item = Map<String, dynamic>.from(rawItem);
        final medicineName = item["medicine"]?.toString() ??
            item["medicineName"]?.toString() ??
            "";
        final inventory = _inventoryMedicineForPharmacy(
          pharmacyPhone,
          medicineName,
        );
        if (inventory == null) return item;

        final quantity = int.tryParse(item["quantity"]?.toString() ?? "1") ?? 1;
        final price = double.tryParse(inventory["price"]?.toString() ?? "0") ?? 0;
        item["medicineId"] = inventory["_id"]?.toString() ?? item["medicineId"];
        item["price"] = price;
        item["subtotal"] = price * quantity;
        return item;
      }).toList();
    });
  }

  // ============================================================
  // BUILD
  // ============================================================
  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor:
          const Color(0xffF5F7FA),

      appBar: AppBar(
        elevation: 0,
        centerTitle: true,
        backgroundColor: Colors.white,
        foregroundColor: Colors.black,

        title: Text(
          "myCart".tr(),
          style: TextStyle(
            fontWeight: FontWeight.bold,
            fontSize: 22,
          ),
        ),
      ),

      body: isLoading
          ? const Center(
              child:
                  CircularProgressIndicator(),
            )
          : cartItems.isEmpty
              ? emptyWidget()
              : RefreshIndicator(
                  onRefresh: loadCart,

                  child: ListView(
                    padding:
                        const EdgeInsets.all(16),

                    children: [
                      // ==================================================
                      // CART ITEMS
                      // ==================================================

                      ...cartItems.map(
                        (item) {
                          return buildCartItem(
                            item,
                          );
                        },
                      ),

                      const SizedBox(
                        height: 8,
                      ),

                      // ==================================================
                      // ORDER SUMMARY
                      // ==================================================

                      buildOrderSummary(),

                      const SizedBox(
                        height: 24,
                      ),

                      // ==================================================
                      // PHARMACY
                      // ==================================================

                      buildPharmacyDropdown(),

                      const SizedBox(
                        height: 20,
                      ),

                      // ==================================================
                      // ADDRESS
                      // ==================================================

                      TextField(
                        controller:
                            addressController,

                        maxLines: 3,

                        decoration:
                            InputDecoration(
                          labelText:
                              "deliveryAddress".tr(),

                          hintText:
                              "enterCompleteDeliveryAddress".tr(),

                          prefixIcon:
                              const Padding(
                            padding:
                                EdgeInsets.only(
                              bottom: 45,
                            ),

                            child: Icon(
                              Icons.location_on,
                            ),
                          ),

                          border:
                              OutlineInputBorder(
                            borderRadius:
                                BorderRadius
                                    .circular(
                              15,
                            ),
                          ),
                        ),
                      ),

                      const SizedBox(
                        height: 20,
                      ),

                      // ==================================================
                      // NOTES
                      // ==================================================

                      TextField(
                        controller:
                            notesController,

                        maxLines: 3,

                        decoration:
                            InputDecoration(
                          labelText:
                              "notes".tr(),

                          hintText:
                              "anyDeliveryInstructions".tr(),

                          prefixIcon:
                              const Padding(
                            padding:
                                EdgeInsets.only(
                              bottom: 45,
                            ),

                            child: Icon(
                              Icons
                                  .note_alt_outlined,
                            ),
                          ),

                          border:
                              OutlineInputBorder(
                            borderRadius:
                                BorderRadius
                                    .circular(
                              15,
                            ),
                          ),
                        ),
                      ),

                      const SizedBox(
                        height: 24,
                      ),

                      // ==================================================
                      // PAYMENT METHOD
                      // ==================================================

                      buildPaymentMethod(),

                      const SizedBox(
                        height: 25,
                      ),

                      // ==================================================
                      // PLACE ORDER
                      // ==================================================

                      SizedBox(
                        width:
                            double.infinity,

                        height: 56,

                        child:
                            ElevatedButton.icon(
                          style:
                              ElevatedButton
                                  .styleFrom(
                            backgroundColor:
                                primaryColor,

                            foregroundColor:
                                Colors.white,

                            shape:
                                RoundedRectangleBorder(
                              borderRadius:
                                  BorderRadius
                                      .circular(
                                15,
                              ),
                            ),
                          ),

                          onPressed:
                              isPlacingOrder
                                  ? null
                                  : placeMedicineOrder,

                          icon:
                              isPlacingOrder
                                  ? const SizedBox(
                                      width: 22,
                                      height: 22,

                                      child:
                                          CircularProgressIndicator(
                                        strokeWidth:
                                            2,

                                        color:
                                            Colors
                                                .white,
                                      ),
                                    )
                                  : Icon(
                                      selectedPaymentMethod ==
                                              "ONLINE"
                                          ? Icons
                                              .payment
                                          : Icons
                                              .payments,
                                    ),

                          label: Text(
                            isPlacingOrder
                                ? "processing".tr()
                                : selectedPaymentMethod ==
                                        "ONLINE"
                                    ? "proceedToPayment".tr()
                                    : "placeCodOrder".tr(),

                            style:
                                const TextStyle(
                              fontSize: 17,
                              fontWeight:
                                  FontWeight.bold,
                            ),
                          ),
                        ),
                      ),

                      const SizedBox(
                        height: 30,
                      ),
                    ],
                  ),
                ),
    );
  }

  // ============================================================
  // CART ITEM
  // ============================================================

  Widget buildCartItem(
    dynamic item,
  ) {
    final medicineId = item["medicineId"]?.toString() ?? "";
    final medicineRecord = medicineRecords.firstWhere(
      (medicine) => medicine is Map &&
          medicine["_id"]?.toString() == medicineId,
      orElse: () => null,
    );
    final medicineImageUrl = medicineRecord is Map
        ? medicineRecord["image"]?.toString()
        : null;

    final medicineName =
        item["medicine"]?.toString() ??
            item["medicineName"]?.toString() ??
            "medicine".tr();

    final dose =
        item["dose"]?.toString() ?? "";

    final duration =
        item["duration"]?.toString() ?? "";

    final instruction =
        item["instruction"]?.toString() ??
            "";

    final quantity =
        int.tryParse(
              item["quantity"]?.toString() ??
                  "1",
            ) ??
            1;

    final price =
        double.tryParse(
              item["price"]?.toString() ??
                  "0",
            ) ??
            0;

    final storedSubtotal =
        double.tryParse(
              item["subtotal"]?.toString() ?? "",
            ) ??
            0;

    final subtotal =
        storedSubtotal > 0
            ? storedSubtotal
            : price * quantity;

    return Card(
      margin:
          const EdgeInsets.only(
        bottom: 18,
      ),

      elevation: 2,

      shape:
          RoundedRectangleBorder(
        borderRadius:
            BorderRadius.circular(18),
      ),

      child: Padding(
        padding:
            const EdgeInsets.all(16),

        child: Column(
          crossAxisAlignment:
              CrossAxisAlignment.start,

          children: [
            // ==================================================
            // HEADER
            // ==================================================

            Row(
              crossAxisAlignment:
                  CrossAxisAlignment.start,

              children: [
                MedicineImage(
                  imageUrl: medicineImageUrl,
                  width: 56,
                  height: 56,
                  borderRadius: BorderRadius.circular(28),
                ),

                const SizedBox(
                  width: 15,
                ),

                Expanded(
                  child: Column(
                    crossAxisAlignment:
                        CrossAxisAlignment
                            .start,

                    children: [
                      Text(
                        medicineName,

                        style:
                            const TextStyle(
                          fontSize: 18,
                          fontWeight:
                              FontWeight.bold,
                        ),
                      ),

                      if (dose.isNotEmpty)
                        Padding(
                          padding:
                              const EdgeInsets
                                  .only(
                            top: 4,
                          ),

                          child: Text(
                            "${"doseLabel".tr()}: $dose",
                          ),
                        ),

                      if (duration.isNotEmpty)
                        Text(
                          "${"durationLabel".tr()}: $duration",
                        ),

                      const SizedBox(
                        height: 8,
                      ),

                      Text(
                        "${"priceLabel".tr()}: ₹${price.toStringAsFixed(2)}",

                        style:
                            const TextStyle(
                          fontWeight:
                              FontWeight.bold,
                        ),
                      ),

                      const SizedBox(
                        height: 3,
                      ),

                      Text(
                        "${"subtotal".tr()}: ₹${subtotal.toStringAsFixed(2)}",

                        style:
                            const TextStyle(
                          color:
                              Colors.green,

                          fontWeight:
                              FontWeight.bold,
                        ),
                      ),
                    ],
                  ),
                ),

                Container(
                  padding:
                      const EdgeInsets
                          .symmetric(
                    horizontal: 12,
                    vertical: 6,
                  ),

                  decoration:
                      BoxDecoration(
                    color:
                        Colors.green.shade50,

                    borderRadius:
                        BorderRadius.circular(
                      20,
                    ),
                  ),

                  child: Text(
                    "${"quantityShort".tr()} $quantity",

                    style:
                        const TextStyle(
                      color:
                          Colors.green,

                      fontWeight:
                          FontWeight.bold,
                    ),
                  ),
                ),
              ],
            ),

            // ==================================================
            // INSTRUCTION
            // ==================================================

            if (instruction.isNotEmpty) ...[
              const SizedBox(
                height: 18,
              ),

              Container(
                width:
                    double.infinity,

                padding:
                    const EdgeInsets.all(
                  12,
                ),

                decoration:
                    BoxDecoration(
                  color:
                      Colors.grey.shade100,

                  borderRadius:
                      BorderRadius.circular(
                    12,
                  ),
                ),

                child: Text(
                  instruction,
                ),
              ),
            ],

            const SizedBox(
              height: 18,
            ),

            // ==================================================
            // QUANTITY
            // ==================================================

            Row(
              children: [
                Expanded(
                  child:
                      OutlinedButton.icon(
                    onPressed:
                        isPlacingOrder
                            ? null
                            : () async {
                                try {
                                  await ApiService
                                      .decreaseCartQuantity(
                                    item["_id"],
                                  );

                                  await loadCart();
                                } catch (e) {
                                  showMessage(
                                    e.toString(),
                                    Colors.red,
                                  );
                                }
                              },

                    icon:
                        const Icon(
                      Icons.remove,
                    ),

                    label:
                        Text(
                      "decrease".tr(),
                    ),
                  ),
                ),

                const SizedBox(
                  width: 10,
                ),

                Expanded(
                  child:
                      ElevatedButton.icon(
                    style:
                        ElevatedButton
                            .styleFrom(
                      backgroundColor:
                          primaryColor,

                      foregroundColor:
                          Colors.white,
                    ),

                    onPressed:
                        isPlacingOrder
                            ? null
                            : () async {
                                try {
                                  await ApiService
                                      .increaseCartQuantity(
                                    item["_id"],
                                  );

                                  await loadCart();
                                } catch (e) {
                                  showMessage(
                                    e.toString(),
                                    Colors.red,
                                  );
                                }
                              },

                    icon:
                        const Icon(
                      Icons.add,
                    ),

                    label:
                        Text(
                      "increase".tr(),
                    ),
                  ),
                ),
              ],
            ),

            const SizedBox(
              height: 10,
            ),

            // ==================================================
            // DELETE
            // ==================================================

            SizedBox(
              width:
                  double.infinity,

              child:
                  TextButton.icon(
                onPressed:
                    isPlacingOrder
                        ? null
                        : () async {
                            try {
                              await ApiService
                                  .deleteCartItem(
                                item["_id"],
                              );

                              await loadCart();
                            } catch (e) {
                              showMessage(
                                e.toString(),
                                Colors.red,
                              );
                            }
                          },

                icon:
                    const Icon(
                  Icons.delete,
                  color: Colors.red,
                ),

                label:
                    Text(
                  "removeMedicine".tr(),

                  style:
                      TextStyle(
                    color: Colors.red,
                    fontWeight:
                        FontWeight.bold,
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  // ============================================================
  // ORDER SUMMARY
  // ============================================================

  Widget buildOrderSummary() {
    return Card(
      elevation: 2,

      shape:
          RoundedRectangleBorder(
        borderRadius:
            BorderRadius.circular(18),
      ),

      child: Padding(
        padding:
            const EdgeInsets.all(18),

        child: Column(
          crossAxisAlignment:
              CrossAxisAlignment.start,

          children: [
            Text(
              "orderSummary".tr(),

              style:
                  TextStyle(
                fontSize: 20,
                fontWeight:
                    FontWeight.bold,
              ),
            ),

            const SizedBox(
              height: 20,
            ),

            summaryRow(
              "totalMedicines".tr(),
              "${cartItems.fold<int>(0, (sum, item) {
                final quantity =
                    int.tryParse(
                          item["quantity"]?.toString() ?? "1",
                        ) ??
                        1;
                return sum + quantity;
              })}",
            ),

            const Divider(),

            summaryRow(
              "subtotal".tr(),
              "₹${totalAmount.toStringAsFixed(2)}",
            ),

            const Divider(),

            summaryRow(
              "deliveryCharges".tr(),
              "free".tr(),
            ),

            const Divider(),

            summaryRow(
              "grandTotal".tr(),
              "₹${totalAmount.toStringAsFixed(2)}",
              highlight: true,
            ),
          ],
        ),
      ),
    );
  }

  // ============================================================
  // PHARMACY DROPDOWN
  // ============================================================

  Widget buildPharmacyDropdown() {
    final pharmacyOptions = <Map>[];
    final seenPharmacyIds = <String>{};
    for (final pharmacy in pharmacies.whereType<Map>()) {
      final id = pharmacy["_id"]?.toString().trim() ?? "";
      if (id.isNotEmpty && seenPharmacyIds.add(id)) {
        pharmacyOptions.add(pharmacy);
      }
    }

    return DropdownButtonFormField<String>(
      initialValue:
          selectedPharmacyId != null &&
                  pharmacyOptions.any(
                    (pharmacy) =>
                        pharmacy["_id"]?.toString() == selectedPharmacyId,
                  )
              ? selectedPharmacyId
              : null,

      isExpanded: true,

      decoration:
          InputDecoration(
        labelText:
            "choosePharmacy".tr(),

        prefixIcon:
            const Icon(
          Icons.local_pharmacy,
        ),

        border:
            OutlineInputBorder(
          borderRadius:
              BorderRadius.circular(
            15,
          ),
        ),
      ),

      // The closed field has a strict height. Keep its selected value to
      // one line; the menu below can still show the address and phone.
      selectedItemBuilder: (context) => pharmacyOptions.map((pharmacy) {
        final name = pharmacy["name"]?.toString().trim() ?? "pharmacy".tr();
        return Align(
          alignment: Alignment.centerLeft,
          child: Row(
            children: [
              HealthHomeProfileAvatar(
                imageUrl: pharmacy["profileImageUrl"]?.toString(),
                radius: 13,
                fallbackIcon: Icons.local_pharmacy,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            ],
          ),
        );
      }).toList(),

      items: pharmacyOptions.map(
        (pharmacy) {
          final name =
              pharmacy["name"]
                      ?.toString() ??
                  "pharmacy".tr();
          final pharmacyId = pharmacy["_id"].toString();
          final address = pharmacy["address"]?.toString().trim() ?? "";
          final phone = pharmacy["phone"]?.toString().trim() ?? "";
          final details = [address, phone]
              .where((value) => value.isNotEmpty)
              .join(" • ");

          return DropdownMenuItem<String>(
            value: pharmacyId,

            child: Row(
              children: [
                HealthHomeProfileAvatar(
                  imageUrl: pharmacy["profileImageUrl"]?.toString(),
                  radius: 16,
                  fallbackIcon: Icons.local_pharmacy,
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                      if (details.isNotEmpty)
                        Text(
                          details,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontSize: 12,
                            color: Colors.black54,
                          ),
                        ),
                    ],
                  ),
                ),
              ],
            ),
          );
        },
      ).toList(),

      onChanged: isPlacingOrder ? null : selectPharmacy,
    );
  }

  // ============================================================
  // PAYMENT METHOD
  // ============================================================

  Widget buildPaymentMethod() {
    return Card(
      elevation: 1,

      shape:
          RoundedRectangleBorder(
        borderRadius:
            BorderRadius.circular(18),
      ),

      child: Padding(
        padding:
            const EdgeInsets.all(12),

        child: Column(
          crossAxisAlignment:
              CrossAxisAlignment.start,

          children: [
             Padding(
              padding:
                  EdgeInsets.all(8),

              child: Text(
                "paymentMethod".tr(),

                style:
                    TextStyle(
                  fontSize: 19,
                  fontWeight:
                      FontWeight.bold,
                ),
              ),
            ),

            RadioListTile<String>(
              value: "ONLINE",

              groupValue:
                  selectedPaymentMethod,

              title:
                  Text(
                "onlinePayment".tr(),
              ),

              subtitle:
                  Text(
                "${"upiCardNetBanking".tr()} • ${"recommendedPayment".tr()}",
              ),

              secondary:
                  const Icon(
                Icons.payment,
              ),

              onChanged:
                  isPlacingOrder
                      ? null
                      : (value) {
                          if (value ==
                              null) {
                            return;
                          }

                          setState(() {
                            selectedPaymentMethod =
                                value;
                          });
                        },
            ),

            RadioListTile<String>(
              value: "COD",

              groupValue:
                  selectedPaymentMethod,

              title:
                  Text(
                "cashOnDelivery".tr(),
              ),

              subtitle:
                  Text(
                "payWhenDelivered".tr(),
              ),

              secondary:
                  const Icon(
                Icons
                    .local_atm,
              ),

              onChanged:
                  isPlacingOrder
                      ? null
                      : (value) {
                          if (value ==
                              null) {
                            return;
                          }

                          setState(() {
                            selectedPaymentMethod =
                                value;
                          });
                        },
            ),
          ],
        ),
      ),
    );
  }

  // ============================================================
  // PLACE MEDICINE ORDER
  // ============================================================

  // ============================================================
  // PRESCRIPTION-ONLY MEDICINES
  // ============================================================

  bool _isPrescriptionOnly(dynamic value) {
    if (value is bool) return value;
    final text = value?.toString().trim().toLowerCase() ?? "";
    return text == "true" || text == "yes" || text == "1";
  }

  // Names of cart medicines that need a prescription but were not added from
  // one of the patient's doctor prescriptions.
  List<String> _prescriptionOnlyItemsWithoutPrescription() {
    String pharmacyPhone = "";
    for (final p in pharmacies) {
      if (p is Map && p["_id"]?.toString() == selectedPharmacyId) {
        pharmacyPhone = p["phone"]?.toString() ?? "";
        break;
      }
    }

    final names = <String>[];

    for (final rawItem in cartItems) {
      if (rawItem is! Map) continue;
      final item = Map<String, dynamic>.from(rawItem);

      final fromPrescription =
          (item["prescriptionId"]?.toString().trim() ?? "").isNotEmpty;
      if (fromPrescription) continue;

      final medicineName = item["medicine"]?.toString() ??
          item["medicineName"]?.toString() ??
          "";
      final normalizedName =
          medicineName.trim().replaceAll(RegExp(r"\s+"), " ").toLowerCase();
      if (normalizedName.isEmpty) continue;

      bool needsPrescription =
          _isPrescriptionOnly(item["prescriptionRequired"]);

      final inventory =
          _inventoryMedicineForPharmacy(pharmacyPhone, medicineName);
      if (inventory != null) {
        needsPrescription = needsPrescription ||
            _isPrescriptionOnly(inventory["prescriptionRequired"]);
      } else {
        // Fall back to any record of the same medicine name.
        for (final rawMedicine in medicineRecords.whereType<Map>()) {
          final recordName = rawMedicine["medicineName"]
                  ?.toString()
                  .trim()
                  .replaceAll(RegExp(r"\s+"), " ")
                  .toLowerCase() ??
              "";
          if (recordName == normalizedName &&
              _isPrescriptionOnly(rawMedicine["prescriptionRequired"])) {
            needsPrescription = true;
            break;
          }
        }
      }

      if (needsPrescription) names.add(medicineName.trim());
    }

    return names;
  }

  Future<void> _showPrescriptionRequiredDialog(List<String> names) async {
    final uploadNow = await showDialog<bool>(
      context: context,
      builder: (dialogContext) {
        return AlertDialog(
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(20),
          ),
          title: const Text("Prescription required"),
          content: Text(
            "${names.join(", ")} ${names.length == 1 ? "needs" : "need"} a "
            "doctor's prescription and cannot be ordered directly.\n\n"
            "Remove ${names.length == 1 ? "it" : "them"} from your cart to "
            "order the other medicines, or upload your prescription so the "
            "pharmacy can check it and prepare your order.",
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(dialogContext).pop(false),
              child: const Text("OK"),
            ),
            ElevatedButton(
              onPressed: () => Navigator.of(dialogContext).pop(true),
              child: const Text("Upload prescription"),
            ),
          ],
        );
      },
    );

    if (uploadNow != true || !mounted) return;

    await Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => const UploadPrescriptionPage(),
      ),
    );
  }

  Future<void>
      placeMedicineOrder() async {
    // ----------------------------------------------------------
    // VALIDATION
    // ----------------------------------------------------------

    if (cartItems.isEmpty) {
      showMessage(
        "yourCartIsEmpty".tr(),
        Colors.red,
      );

      return;
    }

    if (selectedPharmacyId ==
            null ||
        selectedPharmacyId!
            .trim()
            .isEmpty) {
      showMessage(
        "pleaseSelectPharmacy".tr(),
        Colors.orange,
      );

      return;
    }

    if (addressController.text
        .trim()
        .isEmpty) {
      showMessage(
        "pleaseEnterDeliveryAddress".tr(),
        Colors.orange,
      );

      return;
    }

    if (patientPhone
        .trim()
        .isEmpty) {
      showMessage(
        "patientPhoneNotFound".tr(),
        Colors.red,
      );

      return;
    }

    if (isPlacingOrder) {
      return;
    }

    // Prescription-only medicines can be bought only through a doctor's
    // prescription in HealthHome (My Prescriptions) or by uploading one.
    // The server enforces the same rule; this explains it before ordering.
    final rxOnlyMedicines = _prescriptionOnlyItemsWithoutPrescription();
    if (rxOnlyMedicines.isNotEmpty) {
      await _showPrescriptionRequiredDialog(rxOnlyMedicines);
      return;
    }

    setState(() {
      isPlacingOrder = true;
    });

    try {
      // ========================================================
      // FIND PHARMACY
      // ========================================================

      dynamic pharmacy;

      for (final p in pharmacies) {
        if (p is Map &&
            p["_id"]?.toString() == selectedPharmacyId) {
          pharmacy = p;
          break;
        }
      }

      if (pharmacy == null) {
        throw Exception(
          "pharmacyInformationNotFound".tr(),
        );
      }

      final pharmacyId =
          pharmacy["_id"]?.toString() ??
              "";

      final pharmacyName =
          pharmacy["name"]?.toString() ??
              "";

      if (pharmacyId.isEmpty) {
        throw Exception(
          "pharmacyIdNotFound".tr(),
        );
      }

      // ========================================================
      // PREPARE MEDICINES
      // ========================================================

      final medicines =
          cartItems.map<
              Map<String, dynamic>>(
        (item) {
          final medicineName = item["medicine"]?.toString() ??
              item["medicineName"]?.toString() ??
              "";
          final inventoryMedicine = _inventoryMedicineForPharmacy(
            pharmacy["phone"]?.toString() ?? "",
            medicineName,
          );
          final medicineId =
              inventoryMedicine?["_id"]?.toString() ??
              item["medicineId"]?.toString() ??
              "";

          if (medicineId.isEmpty && medicineName.trim().isEmpty) {
            throw Exception(
              "Medicine information is missing for this cart item.",
            );
          }

          final quantity =
              int.tryParse(
                    item["quantity"]
                            ?.toString() ??
                        "1",
                  ) ??
                  1;

          final price = double.tryParse(
                inventoryMedicine?["price"]?.toString() ??
                    item["price"]?.toString() ??
                    "0",
              ) ??
              0;

          final itemSubtotal = price * quantity;

          return {
            "medicineId": medicineId,

            "medicineName": inventoryMedicine?["medicineName"]?.toString() ??
                medicineName,

            "quantity": quantity,

            // This is the current cart price.
            // Backend will still verify the real price
            // from MongoDB before saving the order.
            "price": price,

            // IMPORTANT:
            // Never send a hardcoded zero subtotal.
            "subtotal": itemSubtotal,
            "prescriptionId":
                item["prescriptionId"]?.toString().trim() ?? "",
            "prescriptionMedicineId":
                item["prescriptionMedicineId"]?.toString().trim() ?? "",
          };
        },
      ).toList();

      // ========================================================
      // CREATE HEALTHHOME ORDER FIRST
      //
      // IMPORTANT:
      // Backend calculates the actual amount.
      // Flutter does NOT send a trusted total.
      // ========================================================

      debugPrint(
        "================================",
      );

      debugPrint(
        "creatingHealthHomeMedicineOrder".tr(),
      );

      debugPrint(
        "PHARMACY ID = $pharmacyId",
      );

      debugPrint(
        "PAYMENT METHOD = $selectedPaymentMethod",
      );

      debugPrint(
        "================================",
      );

      final orderResponse =
          await ApiService
              .placeMedicineOrder(
        patientId:
            patientId,

        patientName:
            patientName,

        patientPhone:
            patientPhone,

        pharmacyId:
            pharmacyId,

        pharmacyName:
            pharmacyName,

        address:
            addressController.text
                .trim(),

        notes:
            notesController.text
                .trim(),

        prescriptionImage:
            "",

        medicines:
            medicines,

        // Send the calculated cart total.
        // Backend remains authoritative and recalculates
        // the final total from MongoDB medicine prices.
        totalAmount:
            medicines.fold<double>(
          0,
          (sum, medicine) =>
              sum +
              ((medicine["subtotal"] as num?)?.toDouble() ?? 0),
        ),

        paymentMethod:
            selectedPaymentMethod,

        // Backend determines the real payment state.
        paymentStatus:
            "Pending",

      );

      debugPrint(
        "ORDER RESPONSE = $orderResponse",
      );

      if (orderResponse["success"] !=
          true) {
        throw Exception(
          orderResponse["message"] ??
              "medicineOrderCouldNotBeCreated".tr(),
        );
      }

      final createdOrder =
          orderResponse["order"];

      if (createdOrder == null) {
        throw Exception(
          "orderCreatedNoInformation".tr(),
        );
      }

      final orderId =
          createdOrder["id"]?.toString() ??
              createdOrder["_id"]?.toString() ??
              "";

      if (orderId.isEmpty) {
        throw Exception(
          "healthHomeOrderIdMissing".tr(),
        );
      }

      final backendTotal =
          double.tryParse(
                createdOrder[
                        "totalAmount"]
                    ?.toString() ??
                    "0",
              ) ??
              0;

      debugPrint(
        "HEALTHHOME ORDER ID = $orderId",
      );

      debugPrint(
        "BACKEND TOTAL = $backendTotal",
      );

      // ========================================================
      // IMPORTANT: THE CART IS NOW CONVERTED INTO A HEALTHHOME
      // ORDER. REMOVE THE ACTIVE CART ITEMS IMMEDIATELY.
      //
      // This prevents old medicines from appearing again when
      // the patient reopens My Cart or starts another order.
      // The HealthHome Order remains saved in MongoDB even if
      // online payment is cancelled/failed.
      // ========================================================

      await clearCart();

      debugPrint(
        "cartClearedAfterOrder".tr(),
      );

      // ========================================================
      // COD
      // ========================================================

      if (selectedPaymentMethod == "COD") {

        if (!mounted) {
          return;
        }

        setState(() {
          isPlacingOrder = false;
        });

        await showOrderSuccessDialog(
          title:
              "codOrderPlaced".tr(),

          message:
              "medicineOrderPlacedSuccess".tr() + "\n\n"
              "paymentCollectedOnDelivery".tr(),
        );

        if (!mounted) return;

        Navigator.of(
          context,
        ).pop(true);

        return;
      }

      // ========================================================
      // ONLINE PAYMENT
      //
      // serviceId MUST be HealthHome Order ID
      // ========================================================

      debugPrint(
        "================================",
      );

      debugPrint(
        "openingOnlinePayment".tr(),
      );

      debugPrint(
        "HEALTHHOME ORDER ID = $orderId",
      );

      debugPrint(
        "AMOUNT = $backendTotal",
      );

      debugPrint(
        "================================",
      );

      if (backendTotal <= 0) {
        throw Exception(
          "invalidOrderAmount".tr(),
        );
      }

      final paymentSuccess =
          await Navigator.of(context)
              .push<bool>(
        MaterialPageRoute(
          builder: (_) =>
              PaymentPage(
            amount:
                backendTotal,

            userId:
                patientId,

            userName:
                patientName,

            userPhone:
                patientPhone,

            serviceType:
                "Medicine",

            // IMPORTANT:
            // This is the HealthHome
            // Order ID, NOT pharmacyId.
            serviceId:
                orderId,
          ),
        ),
      );

      debugPrint(
        "PAYMENT RESULT = $paymentSuccess",
      );

      // ========================================================
      // PAYMENT CANCELLED / FAILED
      // ========================================================

      if (paymentSuccess !=
          true) {
        if (!mounted) {
          return;
        }

        setState(() {
          isPlacingOrder = false;
        });

        showMessage(
          "paymentNotCompletedPending".tr(),
          Colors.orange,
        );

        return;
      }

      // ========================================================
      // ONLINE PAYMENT SUCCESS
      // ========================================================

      // Cart was already cleared immediately after the
      // HealthHome order was created. Do not clear it again.

      if (!mounted) {
        return;
      }

      setState(() {
        isPlacingOrder = false;
      });

      await showOrderSuccessDialog(
        title:
            "paymentSuccessful".tr(),

        message:
            "medicineOrderPaymentVerified".tr() + "\n\n"
            "pharmacyWillProcess".tr(),
      );

      if (!mounted) {
        return;
      }

      Navigator.of(
        context,
      ).pop(true);
    } catch (e) {
      debugPrint(
        "================================",
      );

      debugPrint(
        "medicineOrderError".tr(),
      );

      debugPrint(
        "$e",
      );

      debugPrint(
        "================================",
      );

      if (!mounted) {
        return;
      }

      setState(() {
        isPlacingOrder = false;
      });

      showMessage(
        e.toString(),
        Colors.red,
      );
    }
  }

  // ============================================================
  // CLEAR CART
  // ============================================================

  Future<void> clearCart() async {
    final items =
        List<dynamic>.from(
      cartItems,
    );

    for (final item in items) {
      try {
        await ApiService
            .deleteCartItem(
          item["_id"],
        );
      } catch (e) {
        debugPrint(
          "${"unableToRemoveItem".tr()}: $e",
        );
      }
    }

    cartItems = [];
  }

  // ============================================================
  // SUCCESS DIALOG
  // ============================================================

  Future<void>
      showOrderSuccessDialog({
    required String title,
    required String message,
  }) async {
    if (!mounted) return;

    await showDialog(
      context: context,

      barrierDismissible:
          false,

      builder:
          (dialogContext) {
        return AlertDialog(
          shape:
              RoundedRectangleBorder(
            borderRadius:
                BorderRadius.circular(
              20,
            ),
          ),

          title: Row(
            children: [
              const Icon(
                Icons.check_circle,
                color:
                    Colors.green,
              ),

              const SizedBox(
                width: 10,
              ),

              Expanded(
                child: Text(
                  title,
                ),
              ),
            ],
          ),

          content: Text(
            message,
          ),

          actions: [
            ElevatedButton(
              style:
                  ElevatedButton
                      .styleFrom(
                backgroundColor:
                    primaryColor,

                foregroundColor:
                    Colors.white,
              ),

              onPressed: () {
                Navigator.of(
                  dialogContext,
                ).pop();
              },

              child:
                  Text(
                "done".tr(),
              ),
            ),
          ],
        );
      },
    );
  }

  // ============================================================
  // EMPTY CART
  // ============================================================

  Widget emptyWidget() {
    return Center(
      child: Padding(
        padding:
            const EdgeInsets.all(30),

        child: Column(
          mainAxisAlignment:
              MainAxisAlignment.center,

          children: [
            Icon(
              Icons
                  .shopping_cart_outlined,

              size: 100,

              color:
                  Colors.grey.shade400,
            ),

            const SizedBox(
              height: 20,
            ),

            Text(
              "yourCartIsEmpty".tr(),

              style:
                  TextStyle(
                fontSize: 24,
                fontWeight:
                    FontWeight.bold,
              ),
            ),

            const SizedBox(
              height: 10,
            ),

            Text(
              "medicinesAddedFromPrescription".tr() + "\n"
              "willAppearHere".tr(),

              textAlign:
                  TextAlign.center,

              style:
                  TextStyle(
                color:
                    Colors.grey.shade600,

                fontSize: 16,
              ),
            ),
          ],
        ),
      ),
    );
  }

  // ============================================================
  // SUMMARY ROW
  // ============================================================

  Widget summaryRow(
    String title,
    String value, {
    bool highlight = false,
  }) {
    return Padding(
      padding:
          const EdgeInsets.symmetric(
        vertical: 4,
      ),

      child: Row(
        mainAxisAlignment:
            MainAxisAlignment
                .spaceBetween,

        children: [
          Text(
            title,

            style:
                TextStyle(
              fontSize: 16,

              fontWeight:
                  highlight
                      ? FontWeight.bold
                      : FontWeight.normal,
            ),
          ),

          Text(
            value,

            style:
                TextStyle(
              fontSize:
                  highlight ? 18 : 16,

              fontWeight:
                  FontWeight.bold,

              color: highlight
                  ? primaryColor
                  : Colors.black,
            ),
          ),
        ],
      ),
    );
  }

  // ============================================================
  // MESSAGE
  // ============================================================

  void showMessage(
    String message,
    Color color,
  ) {
    if (!mounted) return;

    ScaffoldMessenger.of(
      context,
    ).showSnackBar(
      SnackBar(
        backgroundColor:
            color,

        content:
            Text(message),
      ),
    );
  }
}
