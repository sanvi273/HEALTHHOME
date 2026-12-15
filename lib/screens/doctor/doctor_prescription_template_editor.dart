import 'package:flutter/material.dart';

import '../../services/api_service.dart';

/// Create or edit a quick prescription template: medicines and/or lab tests
/// the doctor commonly prescribes. Choosing the template while writing a
/// prescription adds both to the draft.
class DoctorPrescriptionTemplateEditor extends StatefulWidget {
  const DoctorPrescriptionTemplateEditor({
    super.key,
    this.initialTemplate,
  });

  final Map<String, dynamic>? initialTemplate;

  @override
  State<DoctorPrescriptionTemplateEditor> createState() =>
      _DoctorPrescriptionTemplateEditorState();
}

class _DoctorPrescriptionTemplateEditorState
    extends State<DoctorPrescriptionTemplateEditor> {
  static const _accent = Color(0xff14B8A6);
  static const _labAccent = Color(0xff7C3AED);
  static const _priorities = ['Normal', 'High', 'Urgent'];

  final _formKey = GlobalKey<FormState>();
  final _nameController = TextEditingController();
  late final List<_TemplateMedicineDraft> _medicines;
  late final List<_TemplateLabTestDraft> _labTests;
  bool _isSaving = false;

  bool get _isEditing => widget.initialTemplate != null;

  @override
  void initState() {
    super.initState();
    final template = widget.initialTemplate;
    _nameController.text = template?['name']?.toString() ?? '';

    final savedMedicines = template?['medicines'];
    _medicines = savedMedicines is List
        ? savedMedicines
            .whereType<Map>()
            .map(_TemplateMedicineDraft.fromMap)
            .toList()
        : <_TemplateMedicineDraft>[];

    final savedLabTests = template?['labTests'];
    _labTests = savedLabTests is List
        ? savedLabTests
            .whereType<Map>()
            .map(_TemplateLabTestDraft.fromMap)
            .toList()
        : <_TemplateLabTestDraft>[];

    // A new template starts with one empty medicine; lab tests are added
    // with the button below.
    if (_medicines.isEmpty && _labTests.isEmpty) {
      _medicines.add(_TemplateMedicineDraft());
    }
  }

  @override
  void dispose() {
    _nameController.dispose();
    for (final medicine in _medicines) {
      medicine.dispose();
    }
    for (final test in _labTests) {
      test.dispose();
    }
    super.dispose();
  }

  void _addMedicine() {
    setState(() => _medicines.add(_TemplateMedicineDraft()));
  }

  void _removeMedicine(int index) {
    setState(() => _medicines.removeAt(index).dispose());
  }

  void _addLabTest() {
    setState(() => _labTests.add(_TemplateLabTestDraft()));
  }

  void _removeLabTest(int index) {
    setState(() => _labTests.removeAt(index).dispose());
  }

  Future<void> _saveTemplate() async {
    if (_medicines.isEmpty && _labTests.isEmpty) {
      _showMessage('Add at least one medicine or lab test to this template.');
      return;
    }
    if (!_formKey.currentState!.validate()) return;
    if (_medicines.any((medicine) =>
        !medicine.morning && !medicine.afternoon && !medicine.night)) {
      _showMessage('Choose at least one time of day for each medicine.');
      return;
    }

    setState(() => _isSaving = true);
    try {
      final templateData = <String, dynamic>{
        'name': _nameController.text.trim(),
        'medicines': _medicines
            .map((medicine) => {
                  'medicine': medicine.name.text.trim(),
                  'dose': medicine.dose.text.trim(),
                  'duration': medicine.duration.text.trim(),
                  'food': medicine.food,
                  'instruction': medicine.instruction.text.trim(),
                  'morning': medicine.morning,
                  'afternoon': medicine.afternoon,
                  'night': medicine.night,
                })
            .toList(),
        'labTests': _labTests
            .map((test) => {
                  'testName': test.name.text.trim(),
                  'priority': test.priority,
                  'note': test.note.text.trim(),
                })
            .toList(),
      };
      // Keep diagnosis/symptoms/advice saved from the prescription screen.
      for (final field in const ['symptoms', 'diagnosis', 'advice']) {
        if (widget.initialTemplate?.containsKey(field) == true) {
          templateData[field] = widget.initialTemplate![field];
        }
      }

      final templateId = widget.initialTemplate?['_id']?.toString();
      final response = _isEditing && templateId != null
          ? await ApiService.updateDoctorPrescriptionTemplate(
              templateId: templateId,
              template: templateData,
            )
          : await ApiService.createDoctorPrescriptionTemplate(
              template: templateData,
            );
      if (response['success'] != true) {
        throw Exception(response['message'] ?? 'Unable to save template.');
      }
      if (!mounted) return;
      Navigator.pop(context, true);
    } catch (error) {
      if (mounted) {
        _showMessage(error.toString().replaceFirst('Exception: ', ''));
      }
    } finally {
      if (mounted) setState(() => _isSaving = false);
    }
  }

  void _showMessage(String message) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(message)),
    );
  }

  InputDecoration _decoration(String label, {IconData? icon, Color color = _accent}) {
    return InputDecoration(
      labelText: label,
      prefixIcon: icon == null ? null : Icon(icon, color: color),
      filled: true,
      fillColor: Colors.white,
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(14),
        borderSide: const BorderSide(color: Color(0xffE5E7EB)),
      ),
      enabledBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(14),
        borderSide: const BorderSide(color: Color(0xffE5E7EB)),
      ),
      focusedBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(14),
        borderSide: BorderSide(color: color, width: 1.5),
      ),
    );
  }

  Widget _sectionHeader(String title, IconData icon, Color color, int count) {
    return Padding(
      padding: const EdgeInsets.only(top: 8, bottom: 10),
      child: Row(
        children: [
          Icon(icon, color: color),
          const SizedBox(width: 8),
          Text(
            title,
            style: const TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
          ),
          const SizedBox(width: 8),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 2),
            decoration: BoxDecoration(
              color: color.withValues(alpha: 0.12),
              borderRadius: BorderRadius.circular(20),
            ),
            child: Text(
              '$count',
              style: TextStyle(color: color, fontWeight: FontWeight.bold),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildMedicineCard(int index) {
    final medicine = _medicines[index];
    return Card(
      color: Colors.white,
      margin: const EdgeInsets.only(bottom: 14),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                const Icon(Icons.medication_outlined, color: _accent),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    'Medicine ${index + 1}',
                    style: const TextStyle(fontSize: 17, fontWeight: FontWeight.bold),
                  ),
                ),
                IconButton(
                  tooltip: 'Remove medicine',
                  onPressed: () => _removeMedicine(index),
                  icon: const Icon(Icons.delete_outline),
                ),
              ],
            ),
            const SizedBox(height: 12),
            TextFormField(
              controller: medicine.name,
              textCapitalization: TextCapitalization.words,
              decoration: _decoration('Medicine name', icon: Icons.medication),
              validator: (value) => (value ?? '').trim().isEmpty
                  ? 'Enter the medicine name.'
                  : null,
            ),
            const SizedBox(height: 12),
            TextFormField(
              controller: medicine.dose,
              textCapitalization: TextCapitalization.sentences,
              decoration: _decoration('Dosage', icon: Icons.medical_information_outlined),
              validator: (value) => (value ?? '').trim().isEmpty
                  ? 'Enter the dosage.'
                  : null,
            ),
            const SizedBox(height: 14),
            const Text('When to take', style: TextStyle(fontWeight: FontWeight.w600)),
            const SizedBox(height: 4),
            Wrap(
              spacing: 8,
              children: [
                FilterChip(
                  label: const Text('Morning'),
                  selected: medicine.morning,
                  onSelected: (value) => setState(() => medicine.morning = value),
                ),
                FilterChip(
                  label: const Text('Afternoon'),
                  selected: medicine.afternoon,
                  onSelected: (value) => setState(() => medicine.afternoon = value),
                ),
                FilterChip(
                  label: const Text('Night'),
                  selected: medicine.night,
                  onSelected: (value) => setState(() => medicine.night = value),
                ),
              ],
            ),
            const SizedBox(height: 8),
            DropdownButtonFormField<String>(
              initialValue: medicine.food,
              decoration: _decoration('Food timing', icon: Icons.restaurant_outlined),
              items: const [
                DropdownMenuItem(value: 'Before Food', child: Text('Before Food')),
                DropdownMenuItem(value: 'After Food', child: Text('After Food')),
              ],
              onChanged: (value) {
                if (value != null) setState(() => medicine.food = value);
              },
            ),
            const SizedBox(height: 12),
            TextFormField(
              controller: medicine.duration,
              textCapitalization: TextCapitalization.sentences,
              decoration: _decoration('Duration', icon: Icons.calendar_month_outlined),
              validator: (value) => (value ?? '').trim().isEmpty
                  ? 'Enter the duration.'
                  : null,
            ),
            const SizedBox(height: 12),
            TextFormField(
              controller: medicine.instruction,
              maxLines: 2,
              textCapitalization: TextCapitalization.sentences,
              decoration: _decoration('Instructions (optional)', icon: Icons.notes_outlined),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildLabTestCard(int index) {
    final test = _labTests[index];
    return Card(
      color: Colors.white,
      margin: const EdgeInsets.only(bottom: 14),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                const Icon(Icons.biotech_outlined, color: _labAccent),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    'Lab test ${index + 1}',
                    style: const TextStyle(fontSize: 17, fontWeight: FontWeight.bold),
                  ),
                ),
                IconButton(
                  tooltip: 'Remove lab test',
                  onPressed: () => _removeLabTest(index),
                  icon: const Icon(Icons.delete_outline),
                ),
              ],
            ),
            const SizedBox(height: 12),
            TextFormField(
              controller: test.name,
              maxLength: 180,
              textCapitalization: TextCapitalization.words,
              decoration: _decoration(
                'Test name (e.g. CBC, Thyroid profile)',
                icon: Icons.science_outlined,
                color: _labAccent,
              ),
              validator: (value) => (value ?? '').trim().isEmpty
                  ? 'Enter the lab test name.'
                  : null,
            ),
            const SizedBox(height: 4),
            const Text('Priority', style: TextStyle(fontWeight: FontWeight.w600)),
            const SizedBox(height: 4),
            Wrap(
              spacing: 8,
              children: [
                for (final priority in _priorities)
                  ChoiceChip(
                    label: Text(priority),
                    selected: test.priority == priority,
                    selectedColor: priority == 'Urgent'
                        ? const Color(0xffFEE2E2)
                        : priority == 'High'
                            ? const Color(0xffFEF3C7)
                            : const Color(0xffEDE9FE),
                    onSelected: (_) => setState(() => test.priority = priority),
                  ),
              ],
            ),
            const SizedBox(height: 12),
            TextFormField(
              controller: test.note,
              maxLines: 2,
              maxLength: 500,
              textCapitalization: TextCapitalization.sentences,
              decoration: _decoration(
                'Note for the lab or patient (optional, e.g. fasting 10 hours)',
                icon: Icons.notes_outlined,
                color: _labAccent,
              ),
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xffF4F7FB),
      appBar: AppBar(
        title: Text(_isEditing ? 'Edit Prescription Template' : 'Add Prescription Template'),
        backgroundColor: _accent,
        foregroundColor: Colors.white,
      ),
      body: Form(
        key: _formKey,
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            const Text(
              'Save the medicines and lab tests you commonly prescribe. Choose this template while writing a prescription to add them in one tap.',
              style: TextStyle(color: Colors.black54),
            ),
            const SizedBox(height: 16),
            TextFormField(
              controller: _nameController,
              maxLength: 80,
              textCapitalization: TextCapitalization.sentences,
              decoration: _decoration('Template name (e.g. Fever, Diabetes check-up)', icon: Icons.bookmark_outline),
              validator: (value) => (value ?? '').trim().isEmpty
                  ? 'Enter a template name.'
                  : null,
            ),

            // ---------------- MEDICINES ----------------
            _sectionHeader('Medicines', Icons.medication_outlined, _accent, _medicines.length),
            for (var index = 0; index < _medicines.length; index++)
              _buildMedicineCard(index),
            OutlinedButton.icon(
              onPressed: _addMedicine,
              icon: const Icon(Icons.add),
              label: Text(_medicines.isEmpty ? 'Add medicine' : 'Add another medicine'),
              style: OutlinedButton.styleFrom(foregroundColor: _accent),
            ),

            const SizedBox(height: 20),

            // ---------------- LAB TESTS ----------------
            _sectionHeader('Lab tests', Icons.biotech_outlined, _labAccent, _labTests.length),
            if (_labTests.isEmpty)
              const Padding(
                padding: EdgeInsets.only(bottom: 10),
                child: Text(
                  'No lab tests yet. Add tests such as CBC, Lipid profile or HbA1c that you usually advise with this template.',
                  style: TextStyle(color: Colors.black54),
                ),
              ),
            for (var index = 0; index < _labTests.length; index++)
              _buildLabTestCard(index),
            OutlinedButton.icon(
              onPressed: _addLabTest,
              icon: const Icon(Icons.add),
              label: Text(_labTests.isEmpty ? 'Add lab test' : 'Add another lab test'),
              style: OutlinedButton.styleFrom(foregroundColor: _labAccent),
            ),

            const SizedBox(height: 24),
            SizedBox(
              height: 52,
              child: ElevatedButton.icon(
                onPressed: _isSaving ? null : _saveTemplate,
                style: ElevatedButton.styleFrom(
                  backgroundColor: _accent,
                  foregroundColor: Colors.white,
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
                ),
                icon: _isSaving
                    ? const SizedBox(
                        width: 18,
                        height: 18,
                        child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white),
                      )
                    : const Icon(Icons.save_outlined),
                label: Text(
                  _isSaving
                      ? 'Saving template…'
                      : _isEditing
                          ? 'Save changes'
                          : 'Save template',
                ),
              ),
            ),
            const SizedBox(height: 20),
          ],
        ),
      ),
    );
  }
}

class _TemplateMedicineDraft {
  _TemplateMedicineDraft([Map? initial])
      : name = TextEditingController(text: initial?['medicine']?.toString() ?? ''),
        dose = TextEditingController(text: initial?['dose']?.toString() ?? ''),
        duration = TextEditingController(text: initial?['duration']?.toString() ?? ''),
        instruction = TextEditingController(text: initial?['instruction']?.toString() ?? ''),
        morning = initial == null ? true : initial['morning'] == true,
        afternoon = initial?['afternoon'] == true,
        night = initial == null ? true : initial['night'] == true,
        food = initial?['food']?.toString() == 'Before Food'
            ? 'Before Food'
            : 'After Food';

  factory _TemplateMedicineDraft.fromMap(Map initial) =>
      _TemplateMedicineDraft(initial);

  final TextEditingController name;
  final TextEditingController dose;
  final TextEditingController duration;
  final TextEditingController instruction;
  bool morning;
  bool afternoon;
  bool night;
  String food;

  void dispose() {
    name.dispose();
    dose.dispose();
    duration.dispose();
    instruction.dispose();
  }
}

class _TemplateLabTestDraft {
  _TemplateLabTestDraft([Map? initial])
      : name = TextEditingController(text: initial?['testName']?.toString() ?? ''),
        note = TextEditingController(text: initial?['note']?.toString() ?? ''),
        priority = const ['Normal', 'High', 'Urgent']
                .contains(initial?['priority']?.toString())
            ? initial!['priority'].toString()
            : 'Normal';

  factory _TemplateLabTestDraft.fromMap(Map initial) =>
      _TemplateLabTestDraft(initial);

  final TextEditingController name;
  final TextEditingController note;
  String priority;

  void dispose() {
    name.dispose();
    note.dispose();
  }
}
