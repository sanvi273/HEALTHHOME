import 'package:flutter/material.dart';
import 'package:easy_localization/easy_localization.dart';

import '../../services/api_service.dart';
import '../../widgets/profile_image.dart';
import 'doctor_profile_page.dart';
import '../ratings_pages.dart';
import '../../widgets/rating_display.dart';

class DoctorsListPage extends StatefulWidget {
  const DoctorsListPage({super.key});

  @override
  State<DoctorsListPage> createState() => _DoctorsListPageState();
}

class _DoctorsListPageState extends State<DoctorsListPage> {
  List doctors = [];
  List _filteredDoctors = [];
  bool loading = true;
  String? _loadError;

  String searchText = "";
  String selectedCategory = "All";

  final List<String> categories = [
    "All",
    "General Physician",
    "Cardiology",
    "Dermatology",
    "Orthopedics",
    "Pediatrics",
    "Gynecology",
    "ENT",
    "Ophthalmology",
    "Dentistry",
    "Neurology",
    "Gastroenterology",
    "Urology",
    "Psychiatry",
    "Pulmonology",
  ];

  @override
  void initState() {
    super.initState();
    loadDoctors();
  }

  void _applyFilter() {
    final query = searchText.trim().toLowerCase();
    _filteredDoctors = doctors.where((doctor) {
      final name = (doctor["name"] ?? "").toString().toLowerCase();
      final specialization =
          (doctor["specialization"] ?? "").toString().toLowerCase();

      final matchesSearch = name.contains(query);
      final matchesCategory = selectedCategory == "All" ||
          specialization.contains(selectedCategory.toLowerCase());

      return matchesSearch && matchesCategory;
    }).toList();
  }

  Future<void> loadDoctors({bool forceRefresh = false}) async {
    if (mounted) {
      setState(() {
        loading = true;
        _loadError = null;
      });
    }

    try {
      final loadedDoctors =
          await ApiService.getDoctors(forceRefresh: forceRefresh);
      if (!mounted) return;
      setState(() {
        doctors = loadedDoctors;
        _applyFilter();
      });
    } catch (e) {
      debugPrint("LOAD DOCTORS ERROR: $e");
      if (!mounted) return;
      setState(() {
        _loadError = "Unable to load doctors. Check your connection and retry.";
      });
    } finally {
      if (mounted) {
        setState(() {
          loading = false;
        });
      }
    }
  }

  // Translation key for doctor category
  String _categoryKey(String category) {
    switch (category) {
      case "All":
        return "all";
      case "General Physician":
        return "generalPhysician";
      case "Cardiology":
        return "cardiology";
      case "Dermatology":
        return "dermatology";
      case "Orthopedics":
        return "orthopedics";
      case "Pediatrics":
        return "pediatrics";
      case "Gynecology":
        return "gynecology";
      case "ENT":
        return "ent";
      case "Ophthalmology":
        return "ophthalmology";
      case "Dentistry":
        return "dentistry";
      case "Neurology":
        return "neurology";
      case "Gastroenterology":
        return "gastroenterology";
      case "Urology":
        return "urology";
      case "Psychiatry":
        return "psychiatry";
      case "Pulmonology":
        return "pulmonology";
      default:
        return category;
    }
  }

  @override
  Widget build(BuildContext context) {
    final filteredDoctors = _filteredDoctors;

    return Scaffold(
      appBar: AppBar(
        leading: IconButton(
          tooltip: "Back",
          icon: const Icon(Icons.arrow_back),
          onPressed: () => Navigator.maybePop(context),
        ),
        title: Text(
          "doctors".tr(),
        ),
      ),

      body: loading
          ? const Center(
              child: CircularProgressIndicator(),
            )
          : _loadError != null
              ? Center(
                  child: Padding(
                    padding: const EdgeInsets.all(24),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const Icon(
                          Icons.cloud_off_outlined,
                          size: 44,
                          color: Colors.grey,
                        ),
                        const SizedBox(height: 12),
                        Text(
                          _loadError!,
                          textAlign: TextAlign.center,
                        ),
                        const SizedBox(height: 16),
                        OutlinedButton.icon(
                          onPressed: () => loadDoctors(forceRefresh: true),
                          icon: const Icon(Icons.refresh),
                          label: const Text("Retry"),
                        ),
                      ],
                    ),
                  ),
                )
          : Column(
              children: [
                Padding(
                  padding: const EdgeInsets.all(15),
                  child: TextField(
                    decoration: InputDecoration(
                      hintText: "searchDoctor".tr(),
                      prefixIcon: const Icon(Icons.search),
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(15),
                      ),
                    ),
                    onChanged: (value) {
                      setState(() {
                        searchText = value.toLowerCase();
                        _applyFilter();
                      });
                    },
                  ),
                ),

                SizedBox(
                  height: 50,
                  child: ListView.builder(
                    scrollDirection: Axis.horizontal,
                    itemCount: categories.length,
                    itemBuilder: (context, index) {
                      final category = categories[index];

                      return Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 5,
                        ),
                        child: ChoiceChip(
                          label: Text(
                            _categoryKey(category).tr(),
                          ),
                          selected: selectedCategory == category,
                          onSelected: (_) {
                            setState(() {
                              selectedCategory = category;
                              _applyFilter();
                            });
                          },
                        ),
                      );
                    },
                  ),
                ),

                const SizedBox(height: 10),

                Expanded(
                  child: filteredDoctors.isEmpty
                      ? Center(
                          child: Text(
                            "noDoctorsFound".tr(),
                          ),
                        )
                      : ListView.builder(
                          itemCount: filteredDoctors.length,
                          itemBuilder: (context, index) {
                            final doctor = filteredDoctors[index];
                            final videoFee =
                                doctor["videoConsultationFee"]?.toString() ??
                                    doctor["fees"]?.toString() ??
                                    "0";
                            final hospitalFee =
                                doctor["hospitalVisitFee"]?.toString() ??
                                    doctor["fees"]?.toString() ??
                                    "0";
                            final rating = doctor["rating"] is num
                                ? doctor["rating"] as num
                                : num.tryParse(doctor["rating"]?.toString() ?? "") ?? 0;
                            final ratingCount = doctor["ratingCount"] is num
                                ? doctor["ratingCount"] as num
                                : num.tryParse(doctor["ratingCount"]?.toString() ?? "") ?? 0;

                            return Card(
                              elevation: 3,
                              margin: const EdgeInsets.symmetric(
                                horizontal: 15,
                                vertical: 8,
                              ),
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(20),
                              ),
                              child: InkWell(
                                borderRadius: BorderRadius.circular(20),
                                onTap: () {
                                  Navigator.push(
                                    context,
                                    MaterialPageRoute(
                                      builder: (_) => DoctorProfilePage(
                                        doctor: doctor,
                                      ),
                                    ),
                                  );
                                },
                                child: Padding(
                                  padding: const EdgeInsets.all(15),
                                  child: Row(
                                    children: [
                                      HealthHomeProfileAvatar(
                                        imageUrl: doctor["profileImageUrl"]
                                            ?.toString(),
                                        radius: 35,
                                        backgroundColor:
                                            Colors.blue.shade100,
                                        fallbackIcon: Icons.person,
                                        iconColor: Colors.blue.shade700,
                                      ),

                                      const SizedBox(width: 15),

                                      Expanded(
                                        child: Column(
                                          crossAxisAlignment:
                                              CrossAxisAlignment.start,
                                          children: [
                                            Text(
                                              doctor["name"] ?? "",
                                              style: const TextStyle(
                                                fontSize: 18,
                                                fontWeight: FontWeight.bold,
                                              ),
                                            ),

                                            const SizedBox(height: 5),

                                            Text(
                                              doctor["specialization"] ?? "",
                                              style: const TextStyle(
                                                color: Colors.grey,
                                              ),
                                            ),

                                            const SizedBox(height: 5),

                                            Text(
                                              "${doctor["experience"] ?? "0"} ${(doctor["experience"]?.toString().trim() == "1" ? "yearExperience" : "yearsExperience").tr()}",
                                            ),

                                            Text(
                                              doctor["hospital"] ?? "",
                                            ),

                                            const SizedBox(height: 8),

                                            Column(
                                              crossAxisAlignment:
                                                  CrossAxisAlignment.start,
                                              children: [
                                                RatingSummaryLink(
                                                  rating: rating,
                                                  count: ratingCount,
                                                  onTap: () => Navigator.push(
                                                    context,
                                                    MaterialPageRoute(
                                                      builder: (_) => PublicProviderReviewsPage(
                                                        entityType: "doctor",
                                                        targetId: doctor["_id"].toString(),
                                                        providerName: doctor["name"]?.toString() ?? "Doctor",
                                                      ),
                                                    ),
                                                  ),
                                                ),
                                                const SizedBox(height: 8),
                                                Wrap(
                                                  spacing: 14,
                                                  runSpacing: 3,
                                                  children: [
                                                    Text(
                                                      "${'videoConsultation'.tr()}: ₹$videoFee",
                                                      softWrap: true,
                                                      style: const TextStyle(
                                                        color: Colors.green,
                                                        fontWeight: FontWeight.bold,
                                                        fontSize: 12,
                                                      ),
                                                    ),
                                                    Text(
                                                      "${'hospitalVisit'.tr()}: ₹$hospitalFee",
                                                      softWrap: true,
                                                      style: const TextStyle(
                                                        color: Colors.green,
                                                        fontWeight: FontWeight.bold,
                                                        fontSize: 12,
                                                      ),
                                                    ),
                                                  ],
                                                ),
                                              ],
                                            ),
                                          ],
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
    );
  }
}
