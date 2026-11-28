import 'package:flutter/material.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_database/firebase_database.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:qr_flutter/qr_flutter.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'notification_scheduler.dart';
import 'main.dart';


class CustomizeGoalPage extends StatefulWidget {
  final double currentIntake;
  final double currentGoal;
  final double dohGoal;
  final int age;
  final String gender;
  final String? uid;
  final bool notificationsEnabled;
  final ValueChanged<double>? onGoalChanged;
  final ValueChanged<double>? onIntakeLogged;
  final ValueChanged<bool>? onNotificationToggled;

  const CustomizeGoalPage({
    super.key,
    required this.currentIntake,
    required this.currentGoal,
    required this.dohGoal,
    required this.age,
    required this.gender,
    this.uid,
    required this.notificationsEnabled,
    this.onGoalChanged,
    this.onIntakeLogged,
    this.onNotificationToggled,
  });

  @override
  State<CustomizeGoalPage> createState() => _CustomizeGoalPageState();
}

class _CustomizeGoalPageState extends State<CustomizeGoalPage> {
  final TextEditingController _goalController = TextEditingController();
  final DatabaseReference _dbRef = FirebaseDatabase.instanceFor(
    app: Firebase.app(),
    databaseURL: 'https://h2o-project-e83d9-default-rtdb.firebaseio.com',
  ).ref();

  late double _intake;
  late double _selectedGoal;
  late bool _remindersEnabled;
  int _intervalMinutes = 60;
  bool _isSaving = false;

  final List<int> _goalPresets = [2000, 2200, 2500, 3000];
  final List<int> _intervalPresets = [30, 60, 90, 120];

  @override
  void initState() {
    super.initState();
    _intake = widget.currentIntake;
    _selectedGoal = widget.currentGoal > 0 ? widget.currentGoal : widget.dohGoal;
    _remindersEnabled = widget.notificationsEnabled;
    _goalController.text = _selectedGoal.toInt().toString();
    _loadReminderSettings();
  }

  @override
  void dispose() {
    _goalController.dispose();
    super.dispose();
  }

  String? get _activeUid =>
      FirebaseAuth.instance.currentUser?.uid ?? widget.uid;

  Future<void> _loadReminderSettings() async {
    final prefs = await SharedPreferences.getInstance();
    final savedInterval = prefs.getInt('reminder_interval_mins') ?? 60;
    final savedEnabled = prefs.getBool('notifications_enabled') ?? _remindersEnabled;
    if (mounted) {
      setState(() {
        _intervalMinutes = savedInterval;
        _remindersEnabled = savedEnabled;
      });
    }
  }

  void _applyPresetGoal(int ml) {
    setState(() {
      _selectedGoal = ml.toDouble();
      _goalController.text = ml.toString();
    });
  }

  Future<void> _saveSettings() async {
    final parsedGoal = double.tryParse(_goalController.text.trim()) ?? 0;
    if (parsedGoal < 500 || parsedGoal > 8000) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text("Maglagay ng daily goal sa pagitan ng 500ml at 8000ml."),
          backgroundColor: Colors.orange,
        ),
      );
      return;
    }

    setState(() => _isSaving = true);

    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setDouble('custom_daily_goal', parsedGoal);
      await prefs.setBool('notifications_enabled', _remindersEnabled);
      await prefs.setInt('reminder_interval_mins', _intervalMinutes);

      final uid = _activeUid;
      if (uid != null && uid.isNotEmpty) {
        await _dbRef.child('users/$uid').update({
          'custom_daily_goal': parsedGoal,
          'reminder_interval_mins': _intervalMinutes,
        });
      }

      if (_remindersEnabled) {
        await startHydrationReminders();
      } else {
        await stopHydrationReminders();
        await NotificationScheduler.cancelAllReminders();
      }

      setState(() {
        _selectedGoal = parsedGoal;
      });

      widget.onGoalChanged?.call(parsedGoal);
      widget.onNotificationToggled?.call(_remindersEnabled);

      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              "Saved: ${parsedGoal.toInt()}ml/day • Reminders ${_remindersEnabled ? 'ON ($_intervalMinutes mins)' : 'OFF'}",
            ),
            backgroundColor: Colors.blue.shade700,
            behavior: SnackBarBehavior.floating,
          ),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text("Error saving settings: $e"),
            backgroundColor: Colors.red,
          ),
        );
      }
    } finally {
      if (mounted) {
        setState(() => _isSaving = false);
      }
    }
  }

  Future<void> _resetToDohGoal() async {
    final doh = widget.dohGoal;
    setState(() {
      _selectedGoal = doh;
      _goalController.text = doh.toInt().toString();
    });

    final prefs = await SharedPreferences.getInstance();
    await prefs.remove('custom_daily_goal');

    final uid = _activeUid;
    if (uid != null && uid.isNotEmpty) {
      await _dbRef.child('users/$uid/custom_daily_goal').remove();
    }

    widget.onGoalChanged?.call(doh);

    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text("Reset to DOH Goal: ${doh.toInt()}ml/day"),
          backgroundColor: Colors.teal,
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final remaining = (_selectedGoal - _intake).clamp(0, _selectedGoal).toInt();

    return Scaffold(
      backgroundColor: const Color(0xFFF0F7FF),
      appBar: AppBar(
        title: const Text(
          "CUSTOMIZE HYDRATION",
          style: TextStyle(
            fontWeight: FontWeight.bold,
            letterSpacing: 1.0,
            fontSize: 16,
          ),
        ),
        centerTitle: true,
        backgroundColor: const Color(0xFF1565C0),
        foregroundColor: Colors.white,
        elevation: 0,
      ),
      body: SingleChildScrollView(
        padding: const EdgeInsets.all(20),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            // Summary banner
            Container(
              padding: const EdgeInsets.all(16),
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(20),
                boxShadow: [
                  BoxShadow(
                    color: Colors.blue.withOpacity(0.08),
                    blurRadius: 16,
                    offset: const Offset(0, 6),
                  ),
                ],
              ),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.spaceAround,
                children: [
                  _buildSummaryItem("Consumed", "${_intake.toInt()}ml", Colors.blue.shade700),
                  _buildSummaryItem("Remaining", "${remaining}ml", Colors.orange.shade700),
                  _buildSummaryItem("Target", "${_selectedGoal.toInt()}ml", Colors.purple.shade700),
                ],
              ),
            ),

            const SizedBox(height: 18),

            // Custom Daily Goal Card
            Container(
              padding: const EdgeInsets.all(18),
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(20),
                boxShadow: [
                  BoxShadow(
                    color: Colors.blue.withOpacity(0.08),
                    blurRadius: 16,
                    offset: const Offset(0, 6),
                  ),
                ],
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Text(
                        "Daily Water Goal (mL)",
                        style: TextStyle(
                          fontSize: 15,
                          fontWeight: FontWeight.bold,
                          color: Colors.blue.shade900,
                        ),
                      ),
                      TextButton(
                        onPressed: _resetToDohGoal,
                        child: Text(
                          "Use DOH (${widget.dohGoal.toInt()}ml)",
                          style: const TextStyle(fontSize: 12),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: _goalPresets.map((preset) {
                      final selected = _goalController.text.trim() == preset.toString();
                      return ChoiceChip(
                        label: Text("${preset}ml"),
                        selected: selected,
                        onSelected: (_) => _applyPresetGoal(preset),
                      );
                    }).toList(),
                  ),
                  const SizedBox(height: 14),
                  TextField(
                    controller: _goalController,
                    keyboardType: TextInputType.number,
                    decoration: InputDecoration(
                      labelText: "Custom Daily Goal",
                      hintText: "e.g. 2500",
                      suffixText: "ml",
                      filled: true,
                      fillColor: Colors.blue.shade50,
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(12),
                      ),
                    ),
                  ),
                ],
              ),
            ),

            const SizedBox(height: 18),

            // Reminder Settings Card
            Container(
              padding: const EdgeInsets.all(18),
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(20),
                boxShadow: [
                  BoxShadow(
                    color: Colors.blue.withOpacity(0.08),
                    blurRadius: 16,
                    offset: const Offset(0, 6),
                  ),
                ],
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    title: const Text(
                      "Hydration Reminders",
                      style: TextStyle(fontWeight: FontWeight.bold, fontSize: 15),
                    ),
                    subtitle: const Text(
                      "Receive notifications to stay hydrated throughout the day.",
                      style: TextStyle(fontSize: 12),
                    ),
                    value: _remindersEnabled,
                    onChanged: (val) => setState(() => _remindersEnabled = val),
                  ),
                  if (_remindersEnabled) ...[
                    const SizedBox(height: 8),
                    const Text(
                      "Reminder Interval:",
                      style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
                    ),
                    const SizedBox(height: 8),
                    Wrap(
                      spacing: 8,
                      children: _intervalPresets.map((mins) {
                        final isSel = _intervalMinutes == mins;
                        return ChoiceChip(
                          label: Text("Every ${mins}m"),
                          selected: isSel,
                          onSelected: (_) => setState(() => _intervalMinutes = mins),
                        );
                      }).toList(),
                    ),
                  ],
                ],
              ),
            ),

            const SizedBox(height: 18),
// Save Button
            ElevatedButton(
              onPressed: _isSaving ? null : _saveSettings,
              style: ElevatedButton.styleFrom(
                backgroundColor: const Color(0xFF1565C0),
                foregroundColor: Colors.white,
                padding: const EdgeInsets.symmetric(vertical: 14),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(14),
                ),
              ),
              child: Text(
                _isSaving ? "SAVING..." : "SAVE GOAL & REMINDERS",
                style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 14),
              ),
            ),
            const SizedBox(height: 24),
          ],
        ),
      ),
    );
  }

  Widget _buildSummaryItem(String label, String value, Color color) {
    return Column(
      children: [
        Text(
          value,
          style: TextStyle(
            fontWeight: FontWeight.bold,
            fontSize: 16,
            color: color,
          ),
        ),
        const SizedBox(height: 2),
        Text(
          label,
          style: TextStyle(fontSize: 11, color: Colors.grey.shade600),
        ),
      ],
    );
  }
} 
class H2OSharedDialogs {
  static void showQRDialog(BuildContext context, {String? uid}) {
    final rawUid = uid ?? FirebaseAuth.instance.currentUser?.uid;
    final hasValidUid = rawUid != null && rawUid.trim().isNotEmpty;
    final qrData = hasValidUid ? rawUid.trim() : "No UID Saved";

    showDialog(
      context: context,
      builder: (context) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
        title: const Text(
          "Your Personal QR",
          textAlign: TextAlign.center,
          style: TextStyle(fontWeight: FontWeight.bold),
        ),
        content: SizedBox(
          width: 240,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (hasValidUid)
                Container(
                  padding: const EdgeInsets.all(8),
                  color: Colors.white,
                  child: QrImageView(
                    data: qrData,
                    version: QrVersions.auto,
                    size: 200.0,
                    backgroundColor: Colors.white,
                  ),
                )
              else
                const Padding(
                  padding: EdgeInsets.symmetric(vertical: 24),
                  child: Text(
                    "No UID Saved yet. Please sign in again.",
                    textAlign: TextAlign.center,
                  ),
                ),
              const SizedBox(height: 10),
              const Text(
                "Scan at the PSU H2O Hub",
                textAlign: TextAlign.center,
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text("CLOSE"),
          ),
        ],
      ),
    );
  }

  static void showLogWaterDialog(
    BuildContext context, {
    required double intakeDisplay,
    required double dailyGoal,
    required Future<void> Function(int mlToAdd) onSave,
  }) {
    final TextEditingController customController = TextEditingController();
    int? selectedMl;
    bool isCustom = false;

    final presets = [
      {'label': '250ml', 'value': 250, 'icon': '🥤'},
      {'label': '500ml', 'value': 500, 'icon': '🍶'},
      {'label': '750ml', 'value': 750, 'icon': '🫗'},
      {'label': '1000ml', 'value': 1000, 'icon': '🧴'},
    ];

    Widget buildPresetTile(
      Map<String, dynamic> preset,
      void Function(void Function()) setDialogState,
    ) {
      final bool isSelected = selectedMl == preset['value'] && !isCustom;
      return GestureDetector(
        onTap: () {
          setDialogState(() {
            selectedMl = preset['value'] as int;
            isCustom = false;
            customController.clear();
          });
        },
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 200),
          padding: const EdgeInsets.symmetric(vertical: 12, horizontal: 8),
          decoration: BoxDecoration(
            color: isSelected ? Colors.blue.shade700 : Colors.blue.shade50,
            borderRadius: BorderRadius.circular(12),
            border: Border.all(
              color: isSelected ? Colors.blue.shade700 : Colors.blue.shade100,
              width: 1.5,
            ),
          ),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Text(preset['icon'] as String, style: const TextStyle(fontSize: 16)),
              const SizedBox(width: 6),
              Text(
                preset['label'] as String,
                style: TextStyle(
                  fontWeight: FontWeight.bold,
                  fontSize: 14,
                  color: isSelected ? Colors.white : Colors.blue.shade800,
                ),
              ),
            ],
          ),
        ),
      );
    }

    showDialog(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (context, setDialogState) {
          return AlertDialog(
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(24),
            ),
            title: Column(
              children: [
                Container(
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: Colors.blue.shade50,
                    shape: BoxShape.circle,
                  ),
                  child: Icon(
                    Icons.water_drop_rounded,
                    color: Colors.blue.shade700,
                    size: 32,
                  ),
                ),
                const SizedBox(height: 10),
                Text(
                  "Log Water Intake",
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    fontWeight: FontWeight.bold,
                    fontSize: 18,
                    color: Colors.blue.shade900,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  "Away from campus? Log manually!",
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    fontSize: 12,
                    color: Colors.grey.shade500,
                    fontWeight: FontWeight.normal,
                  ),
                ),
              ],
            ),
            content: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    "Quick Select:",
                    style: TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.bold,
                      color: Colors.grey.shade700,
                    ),
                  ),
                  const SizedBox(height: 10),
                  Row(
                    children: [
                      Expanded(child: buildPresetTile(presets[0], setDialogState)),
                      const SizedBox(width: 10),
                      Expanded(child: buildPresetTile(presets[1], setDialogState)),
                    ],
                  ),
                  const SizedBox(height: 10),
                  Row(
                    children: [
                      Expanded(child: buildPresetTile(presets[2], setDialogState)),
                      const SizedBox(width: 10),
                      Expanded(child: buildPresetTile(presets[3], setDialogState)),
                    ],
                  ),
                  const SizedBox(height: 16),
                  Text(
                    "Or enter custom amount:",
                    style: TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.bold,
                      color: Colors.grey.shade700,
                    ),
                  ),
                  const SizedBox(height: 8),
                  TextField(
                    controller: customController,
                    keyboardType: TextInputType.number,
                    onChanged: (val) {
                      setDialogState(() {
                        isCustom = val.isNotEmpty;
                        if (isCustom) selectedMl = null;
                      });
                    },
                    decoration: InputDecoration(
                      hintText: "e.g. 350",
                      suffixText: "ml",
                      suffixStyle: TextStyle(
                        color: Colors.blue.shade700,
                        fontWeight: FontWeight.bold,
                      ),
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(12),
                        borderSide: BorderSide(color: Colors.blue.shade200),
                      ),
                      focusedBorder: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(12),
                        borderSide: BorderSide(
                          color: Colors.blue.shade700,
                          width: 2,
                        ),
                      ),
                      filled: true,
                      fillColor: Colors.blue.shade50,
                    ),
                  ),
                  const SizedBox(height: 12),
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 8,
                    ),
                    decoration: BoxDecoration(
                      color: Colors.grey.shade50,
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(color: Colors.grey.shade200),
                    ),
                    child: Row(
                      children: [
                        Icon(
                          Icons.info_outline,
                          size: 14,
                          color: Colors.grey.shade500,
                        ),
                        const SizedBox(width: 6),
                        Expanded(
                          child: Text(
                            "Current: ${intakeDisplay.toInt()}ml / ${dailyGoal.toInt()}ml",
                            style: TextStyle(
                              fontSize: 12,
                              color: Colors.grey.shade600,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(dialogContext),
                child: Text(
                  "Cancel",
                  style: TextStyle(color: Colors.grey.shade600),
                ),
              ),
              ElevatedButton(
                style: ElevatedButton.styleFrom(
                  backgroundColor: Colors.blue.shade700,
                  foregroundColor: Colors.white,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(12),
                  ),
                  padding: const EdgeInsets.symmetric(
                    horizontal: 24,
                    vertical: 12,
                  ),
                ),
                onPressed: () async {
                  int mlToAdd = 0;
                  if (isCustom && customController.text.isNotEmpty) {
                    mlToAdd = int.tryParse(customController.text.trim()) ?? 0;
                  } else if (selectedMl != null) {
                    mlToAdd = selectedMl!;
                  }
                  if (mlToAdd <= 0) {
                    ScaffoldMessenger.of(context).showSnackBar(
                      const SnackBar(
                        content: Text("Please select or enter a valid amount!"),
                        backgroundColor: Colors.orange,
                      ),
                    );
                    return;
                  }
                  if (mlToAdd > 2000) {
                    ScaffoldMessenger.of(context).showSnackBar(
                      const SnackBar(
                        content: Text("Maximum single log is 2000ml!"),
                        backgroundColor: Colors.orange,
                      ),
                    );
                    return;
                  }
                  Navigator.pop(dialogContext);
                  await onSave(mlToAdd);
                },
                child: const Text(
                  "SAVE",
                  style: TextStyle(fontWeight: FontWeight.bold),
                ),
              ),
            ],
          );
        },
      ),
    ).then((_) => customController.dispose());
  }
}