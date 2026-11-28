import 'dart:async';
import 'package:flutter/material.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_database/firebase_database.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:percent_indicator/percent_indicator.dart';
import 'package:intl/intl.dart';
import 'package:qr_flutter/qr_flutter.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'profile_page.dart';
import 'notification_scheduler.dart';
import 'main.dart';
import 'weekly_progress_page.dart';
import 'customize_goal_page.dart';

class Dashboard extends StatefulWidget {
  const Dashboard({super.key});

  @override
  State<Dashboard> createState() => _DashboardState();
}

class _DashboardState extends State<Dashboard> with TickerProviderStateMixin {
  double intakeDisplay = 0;
  double dailyGoal = 2000;
  String gender = "Male";
  int age = 19;
  bool _isMachineReady = false;
  bool start = false; //+============================
  String? localUid;
  bool _notificationsEnabled = true;
  StreamSubscription? _userListener;
  bool _isFirstLoad = true;
  double pendingMl = 0.0; // 👈 Idagdag ito para mamonitor ang pending water
  bool _isPaused = false;
  // bool _isDispensing = false;
  // Animation controller para sa water wave effect
  late AnimationController _waveController;
  late Animation<double> _waveAnimation;

  final DatabaseReference _dbRef = FirebaseDatabase.instanceFor(
    app: Firebase.app(),
    databaseURL: 'https://h2o-project-e83d9-default-rtdb.firebaseio.com',
  ).ref();

  @override
  void initState() {
    super.initState();

    // Wave animation
    _waveController = AnimationController(
      vsync: this,
      duration: const Duration(seconds: 2),
    )..repeat(reverse: true);

    _waveAnimation = Tween<double>(begin: -5, end: 5).animate(
      CurvedAnimation(parent: _waveController, curve: Curves.easeInOut),
    );

    _loadOfflineData();
    _activateListeners();
  }

  @override
  void dispose() {
    _userListener?.cancel();
    _waveController.dispose();
    super.dispose();
  }

  void _showWeeklyStats() {
    Navigator.push(
      context,
      MaterialPageRoute(builder: (context) => const WeeklyProgressPage()),
    );
  }
  void _openCustomizeGoalPage() {
    final dohGoal = calculateDOHGoal(age, gender);
    final activeUid = FirebaseAuth.instance.currentUser?.uid ?? localUid;

    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (context) => CustomizeGoalPage(
          currentIntake: intakeDisplay,
          currentGoal: dailyGoal,
          dohGoal: dohGoal,
          age: age,
          gender: gender,
          uid: activeUid,
          notificationsEnabled: _notificationsEnabled,
          onGoalChanged: (newGoal) async {
            final prefs = await SharedPreferences.getInstance();
            await prefs.setDouble('custom_daily_goal', newGoal);
            if (mounted) {
              setState(() => dailyGoal = newGoal);
            }
          },
          onIntakeLogged: (newIntake) {
            if (mounted) {
              setState(() => intakeDisplay = newIntake);
            }
          },
          onNotificationToggled: (enabled) {
            if (mounted) {
              setState(() => _notificationsEnabled = enabled);
            }
          },
        ),
      ),
    );
  }

  Future<void> _sendNotification(String title, String body) async {
    if (!_notificationsEnabled) return;
    await NotificationScheduler.showInstantNotification(
      title: title,
      body: body,
    );
  }

  Future<void> _loadOfflineData() async {
  final SharedPreferences prefs = await SharedPreferences.getInstance();
  final user = FirebaseAuth.instance.currentUser;

  if (user != null && user.uid.isNotEmpty) {
    await prefs.setString('user_uid', user.uid);
  }

  final savedUid = prefs.getString('user_uid');
  final resolvedUid = (savedUid != null && savedUid.isNotEmpty)
      ? savedUid
      : ((user?.uid.isNotEmpty ?? false) ? user!.uid : null);

final savedCustomGoal = prefs.getDouble('custom_daily_goal');
setState(() {
  intakeDisplay = prefs.getDouble('last_intake') ?? 0.0;
  if (savedCustomGoal != null && savedCustomGoal > 0) {
    dailyGoal = savedCustomGoal;
  }
  localUid = resolvedUid;
  _notificationsEnabled = prefs.getBool('notifications_enabled') ?? true;
});

  setState(() {
    intakeDisplay = prefs.getDouble('last_intake') ?? 0.0;
    localUid = resolvedUid;
    _notificationsEnabled = prefs.getBool('notifications_enabled') ?? true;
  });

  if (_notificationsEnabled) {
    await ensureHydrationRemindersRunning();
  } else {
    await stopHydrationReminders();
  }
}

  Future<void> _toggleNotifications(bool value) async {
    final SharedPreferences prefs = await SharedPreferences.getInstance();
    setState(() => _notificationsEnabled = value);
    await prefs.setBool('notifications_enabled', value);

    if (value) {
      await startHydrationReminders();
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text("H2O Reminders: ON 💧"),
            backgroundColor: Colors.green,
          ),
        );
      }
    } else {
      await stopHydrationReminders();
      await NotificationScheduler.cancelAllReminders();
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text("H2O Reminders: OFF 🔕 (Notifications paused)"),
            backgroundColor: Colors.orange,
          ),
        );
      }
    }
    _activateListeners();
  }
// 📦 CLAIM PENDING WATER FUNCTION
  Future<void> _claimPendingWater() async {
    final currentUid = FirebaseAuth.instance.currentUser?.uid ?? localUid;
    if (currentUid == null || pendingMl <= 0) return;

    try {
      await _dbRef.child('users/$currentUid').update({
        'is_claiming': true, //ito binago
      });

      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text("📦 Claiming ${pendingMl.toInt()}ml pending water! Scan at kiosk."),
            backgroundColor: Colors.blue.shade700,
            behavior: SnackBarBehavior.floating,
          ),
        );
      }
    } catch (e) {
      print("Error claiming pending water: $e");
    }
  }

  void _showQRDialog() {
  final rawUid = FirebaseAuth.instance.currentUser?.uid ?? localUid;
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

  void _showLogWaterDialog() {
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
            Text(
              preset['icon'] as String,
              style: const TextStyle(fontSize: 16),
            ),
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
                await _saveManualIntake(mlToAdd);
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

  Future<void> _saveManualIntake(int mlToAdd) async {
    final currentUid =
        FirebaseAuth.instance.currentUser?.uid ?? localUid;
    if (currentUid == null) return;

    try {
      final snapshot =
          await _dbRef.child('users/$currentUid/intake').get();
      double currentIntake =
          double.tryParse(snapshot.value?.toString() ?? "0") ?? 0.0;

      double newIntake = currentIntake + mlToAdd;
      String now =
          DateFormat('yyyy-MM-dd HH:mm:ss').format(DateTime.now());

      await _dbRef.child('users/$currentUid').update({
        'intake': newIntake,
        'last_drink_time': now,
      });

      await _dbRef
          .child('users/$currentUid/manual_logs')
          .push()
          .set({'amount_ml': mlToAdd, 'logged_at': now, 'type': 'manual'});

      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Row(
              children: [
                const Icon(Icons.check_circle, color: Colors.white),
                const SizedBox(width: 8),
                Text("+${mlToAdd}ml logged successfully! 💧"),
              ],
            ),
            backgroundColor: Colors.blue.shade700,
            behavior: SnackBarBehavior.floating,
            shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(10)),
          ),
        );
        _sendNotification(
          "Water Intake Logged! 💧",
          "+${mlToAdd}ml added. Keep it up! Total: ${(currentIntake + mlToAdd).toInt()}ml",
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
              content: Text("Error saving intake: $e"),
              backgroundColor: Colors.red),
        );
      }
    }
  }

  void _triggerWaterDispense() async {
    final currentUid =
        FirebaseAuth.instance.currentUser?.uid ?? localUid;
    if (currentUid != null) {
      await _dbRef.child('users/$currentUid').update({
        'coin_trigger': true,//+============================
        'is_dispensing': true,//+============================
      });
      _sendNotification(
        "Dispensing Initiated 💧",
        "System active. Please ensure your container is properly positioned.",
      );
    }
  }
int _calculateAge(String birthdateStr) {
    if (birthdateStr.isEmpty) return 19;
    try {
      DateTime birthdate = DateTime.parse(birthdateStr);
      DateTime today = DateTime.now();
      int age = today.year - birthdate.year;
      if (today.month < birthdate.month || 
          (today.month == birthdate.month && today.day < birthdate.day)) {
        age--;
      }
      return age < 0 ? 0 : age;
    } catch (e) {
      return 19;
    }
  }
  double calculateDOHGoal(int age, String gender) {
    bool isMale = gender == "Male";
    if (age >= 18) return isMale ? 2900.0 : 2200.0;
    if (age >= 16) return isMale ? 2600.0 : 2000.0;
    if (age >= 13) return isMale ? 2400.0 : 2000.0;
    return 1500.0;
  }

  Future<void> _checkAndResetDailyIntake(String uid, Map data) async {
    String today = DateFormat('yyyy-MM-dd').format(DateTime.now());
    String lastUpdate = data['update']?.toString() ?? "";

    if (today != lastUpdate) {
      int lastIntake =
          int.tryParse(data['intake']?.toString() ?? "0") ?? 0;
      if (lastUpdate.isNotEmpty && lastIntake > 0) {
        await _dbRef.child('history/$uid/$lastUpdate').set(lastIntake);
      }
      await _dbRef
          .child('users/$uid')
          .update({'intake': 0, 'update': today});
    }
  }

  void _activateListeners() {
    final currentUid =
        FirebaseAuth.instance.currentUser?.uid ?? localUid;
    if (currentUid != null) {
      _userListener?.cancel();
      _userListener = _dbRef
          .child('users/$currentUid')
          .onValue
          .listen((event) async {
        if (mounted && event.snapshot.value != null) {
          final data =
              Map<dynamic, dynamic>.from(event.snapshot.value as Map);
          await _checkAndResetDailyIntake(currentUid, data);

          final SharedPreferences prefs = await SharedPreferences.getInstance();
          double oldIntake = intakeDisplay;
          bool wasReady = _isMachineReady;

          String birthdateStr = data['birthdate']?.toString() ?? "";
          int calculatedAge = _calculateAge(birthdateStr);

       final resolvedAge = calculatedAge > 0
            ? calculatedAge
            : (int.tryParse(data['age']?.toString() ?? "19") ?? 19);
            final resolvedGender = data['gender']?.toString() ?? "Male";
            final firebaseCustomGoal =
                double.tryParse(data['custom_daily_goal']?.toString() ?? "");
            
            if (firebaseCustomGoal != null && firebaseCustomGoal > 0) {
              await prefs.setDouble('custom_daily_goal', firebaseCustomGoal);
            }
            
            final localCustomGoal = prefs.getDouble('custom_daily_goal');
            final activeCustomGoal = (firebaseCustomGoal != null && firebaseCustomGoal > 0)
                ? firebaseCustomGoal
                : ((localCustomGoal != null && localCustomGoal > 0) ? localCustomGoal : null);

            setState(() {
              intakeDisplay = double.tryParse(data['intake']?.toString() ?? "0") ?? 0;
              pendingMl = double.tryParse(data['pending_ml']?.toString() ?? "0") ?? 0.0;
              age = resolvedAge;
              gender = resolvedGender;
              dailyGoal = activeCustomGoal ?? calculateDOHGoal(resolvedAge, resolvedGender);
              _isPaused = data['is_paused'] == true;
              _isMachineReady = data['is_dispensing'] == true;
              start = data['coin_trigger'] == true;
            });

          if (!_isFirstLoad && intakeDisplay > oldIntake) {
            if (mounted) {
              ScaffoldMessenger.of(context).showSnackBar(
                SnackBar(
                  content: const Text(
                      "Thank you for using PSU H2O. Stay Hydrated! 💧"),
                  backgroundColor: Colors.blue[900],
                ),
              );
            }
          }

          if (_isFirstLoad) _isFirstLoad = false;

          bool isScanning = data['is_scanning'] == true;//+============================ May mali dito
          bool coinTrigger = data['coin_trigger'] == true;
          
        if (isScanning && mounted && Navigator.canPop(context)) {
            Navigator.of(context, rootNavigator: true).pop();
          }
          if (wasReady && !isScanning && !coinTrigger) {
            if (mounted) {
              ScaffoldMessenger.of(context).showSnackBar(
                const SnackBar(
                  content: Text(
                      "Session ended. Device is ready for the next user. 📇"),
                  backgroundColor: Colors.green,
                ),
              );
            }
          }

          await prefs.setDouble('last_intake', intakeDisplay);
        }
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    double percent =
        (dailyGoal > 0) ? (intakeDisplay / dailyGoal).clamp(0.0, 1.0) : 0.0;
    bool goalReached = percent >= 1.0;

    // Dynamic colors base sa progress
    Color primaryColor = goalReached
        ? const Color(0xFF00C853)
        : percent > 0.6
            ? const Color(0xFF0288D1)
            : const Color(0xFF1565C0);

    Color secondaryColor = goalReached
        ? const Color(0xFF00E676)
        : percent > 0.6
            ? const Color(0xFF29B6F6)
            : const Color(0xFF1E88E5);

    return Scaffold(
      backgroundColor: const Color(0xFFF0F7FF),
      extendBodyBehindAppBar: true,
      appBar: AppBar(
        title: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            AnimatedBuilder(
              animation: _waveAnimation,
              builder: (context, child) {
                return Transform.translate(
                  offset: Offset(0, _waveAnimation.value * 0.3),
                  
                );
              },
            ),
            const SizedBox(width: 8),
            const Text(
              "H2O HUB",
              style: TextStyle(
                fontWeight: FontWeight.bold,
                letterSpacing: 1.5,
                fontSize: 18,
              ),
            ),
          ],
        ),
        centerTitle: true,
        elevation: 0,
        backgroundColor: Colors.transparent,
        foregroundColor: Colors.white,
        flexibleSpace: Container(
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
              colors: [primaryColor, secondaryColor],
            ),
          ),
        ),
        actions: [
          Padding(
            padding: const EdgeInsets.only(right: 8.0),
            child: IconButton(
              icon: Container(
                padding: const EdgeInsets.all(6),
                decoration: BoxDecoration(
                  color: Colors.white.withOpacity(0.2),
                  shape: BoxShape.circle,
                  border: Border.all(
                      color: Colors.white.withOpacity(0.3), width: 1),
                ),
                child: const Icon(Icons.person_outline, size: 20),
              ),
              onPressed: () => Navigator.push(
                context,
                MaterialPageRoute(
                    builder: (context) => const ProfilePage()),
              ),
            ),
          )
        ],
      ),
      body: Stack(
        children: [
          // Gradient background
          Container(
            height: 280,
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
                colors: [primaryColor, secondaryColor],
              ),
            ),
          ),

          // Bubbles decoration
          Positioned(
            top: 80,
            right: 20,
            child: AnimatedBuilder(
              animation: _waveAnimation,
              builder: (context, child) {
                return Transform.translate(
                  offset: Offset(0, _waveAnimation.value),
                  child: _buildBubble(40, 0.1),
                );
              },
            ),
          ),
          Positioned(
            top: 120,
            left: 15,
            child: AnimatedBuilder(
              animation: _waveAnimation,
              builder: (context, child) {
                return Transform.translate(
                  offset: Offset(0, -_waveAnimation.value),
                  child: _buildBubble(24, 0.15),
                );
              },
            ),
          ),
          Positioned(
            top: 160,
            right: 60,
            child: AnimatedBuilder(
              animation: _waveAnimation,
              builder: (context, child) {
                return Transform.translate(
                  offset: Offset(_waveAnimation.value * 0.5, 0),
                  child: _buildBubble(16, 0.12),
                );
              },
            ),
          ),

          SafeArea(
            child: RefreshIndicator(
              onRefresh: () async => _activateListeners(),
              color: primaryColor,
              child: SingleChildScrollView(
                physics: const AlwaysScrollableScrollPhysics(),
                child: Column(
                  children: [
                    const SizedBox(height: 12),

                    // Subtitle
                    Text(
                      goalReached
                          ? "🎉 Daily Goal Reached!"
                          : "Stay Hydrated, Stay Healthy!",
                      style: TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w500,
                        color: Colors.white.withOpacity(0.9),
                        letterSpacing: 0.5,
                      ),
                    ),

                    const SizedBox(height: 20),

                    // Main circular progress card
                    Container(
                      margin: const EdgeInsets.symmetric(horizontal: 24),
                      padding: const EdgeInsets.all(28),
                      decoration: BoxDecoration(
                        color: Colors.white,
                        borderRadius: BorderRadius.circular(32),
                        boxShadow: [
                          BoxShadow(
                            color: primaryColor.withOpacity(0.25),
                            blurRadius: 30,
                            offset: const Offset(0, 15),
                            spreadRadius: 2,
                          ),
                        ],
                      ),
                      child: Column(
                        children: [
                          LayoutBuilder(
                            builder: (context, constraints) {
                              double radius = constraints.maxWidth * 0.38;
                              return CircularPercentIndicator(
                                radius: radius,
                                lineWidth: 18.0,
                                percent: percent,
                                animation: true,
                                animationDuration: 1000,
                                circularStrokeCap: CircularStrokeCap.round,
                                linearGradient: goalReached
                                    ? const LinearGradient(colors: [
                                        Color(0xFF00C853),
                                        Color(0xFF69F0AE),
                                      ])
                                    : LinearGradient(colors: [
                                        primaryColor,
                                        secondaryColor,
                                      ]),
                                backgroundColor:
                                    primaryColor.withOpacity(0.08),
                                center: Column(
                                  mainAxisAlignment:
                                      MainAxisAlignment.center,
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    AnimatedBuilder(
                                      animation: _waveAnimation,
                                      builder: (context, child) {
                                        return Transform.translate(
                                          offset: Offset(
                                              0, _waveAnimation.value * 0.2),
                                          child: Text(
                                            goalReached ? "🎉" : "💧",
                                            style: const TextStyle(
                                                fontSize: 28),
                                          ),
                                        );
                                      },
                                    ),
                                    const SizedBox(height: 4),
                                    Text(
                                      "${(percent * 100).toInt()}%",
                                      style: TextStyle(
                                        fontSize: 36,
                                        fontWeight: FontWeight.bold,
                                        color: primaryColor,
                                      ),
                                    ),
                                    const SizedBox(height: 2),
                                    Text(
                                      "${intakeDisplay.toInt()}ml",
                                      style: TextStyle(
                                        fontSize: 15,
                                        color: Colors.grey.shade600,
                                        fontWeight: FontWeight.w600,
                                      ),
                                    ),
                                    Text(
                                      "of ${dailyGoal.toInt()}ml",
                                      style: TextStyle(
                                        fontSize: 11,
                                        color: Colors.grey.shade400,
                                      ),
                                    ),
                                  ],
                                ),
                              );
                            },
                          ),

                          const SizedBox(height: 20),

                          // Progress info bar (Tap to customize goal)
InkWell(
  borderRadius: BorderRadius.circular(12),
  onTap: _openCustomizeGoalPage,
  child: Container(
    padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
    decoration: BoxDecoration(
      color: primaryColor.withOpacity(0.08),
      borderRadius: BorderRadius.circular(12),
    ),
    child: Row(
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        Icon(Icons.tune_rounded, size: 14, color: primaryColor),
        const SizedBox(width: 8),
        Flexible(
          child: Text(
            "Goal: ${dailyGoal.toInt()}ml/day • Tap to customize",
            textAlign: TextAlign.center,
            style: TextStyle(
              fontSize: 12,
              color: primaryColor,
              fontWeight: FontWeight.w600,
            ),
          ),
        ),
      ],
    ),
  ),
),
                        ],
                      ),
                    ),

                    const SizedBox(height: 20),
                    // 📦 PENDING WATER CLAIM BANNER (COMPACT VERSION)
                   
                    // Quick stats row
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 24),
                      child: Row(
                        children: [
                          _buildQuickStat(
                            icon: Icons.local_drink_rounded,
                            label: "Consumed",
                            value: "${intakeDisplay.toInt()}ml",
                            color: primaryColor,
                          ),
                          const SizedBox(width: 12),
                          _buildQuickStat(
                            icon: Icons.flag_rounded,
                            label: "Remaining",
                            value: "${((dailyGoal - intakeDisplay).clamp(0, dailyGoal)).toInt()}ml",
                            color: Colors.orange.shade600,
                          ),
                          const SizedBox(width: 12),
                          _buildQuickStat(
                            icon: Icons.emoji_events_rounded,
                            label: "Goal",
                            value: "${dailyGoal.toInt()}ml",
                            color: Colors.purple.shade600,
                          ),
                        ],
                      ),
                    ),

                    // 👈 Dinagdagan natin ng spacing dito para hindi madikit sa susunod na widget
                    const SizedBox(height: 10),

                    if (pendingMl > 0) ...[
                      Container(
                        margin: const EdgeInsets.symmetric(horizontal: 20),
                        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                        decoration: BoxDecoration(
                          color: Colors.amber.shade50,
                          borderRadius: BorderRadius.circular(12),
                          border: Border.all(color: Colors.amber.shade300, width: 1),
                          boxShadow: [
                            BoxShadow(
                              color: Colors.amber.withOpacity(0.08),
                              blurRadius: 6,
                              offset: const Offset(0, 3),
                            ),
                          ],
                        ),
                        child: Row(
                          children: [
                            Container(
                              padding: const EdgeInsets.all(6),
                              decoration: BoxDecoration(
                                color: Colors.amber.shade100,
                                shape: BoxShape.circle,
                              ),
                              child: Icon(Icons.water_drop, color: Colors.amber.shade800, size: 16),
                            ),
                            const SizedBox(width: 10),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  const Text(
                                    "Pending Water Transaction",
                                    style: TextStyle(
                                      fontWeight: FontWeight.bold,
                                      fontSize: 12,
                                      color: Colors.black87,
                                    ),
                                  ),
                                  const SizedBox(height: 1),
                                  Text(
                                    "${pendingMl.toInt()} mL ready to claim",
                                    style: TextStyle(
                                      fontSize: 11,
                                      color: Colors.grey.shade700,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            const SizedBox(width: 8),
                            ElevatedButton(
                              onPressed: _claimPendingWater,
                              style: ElevatedButton.styleFrom(
                                backgroundColor: Colors.amber.shade700,
                                foregroundColor: Colors.white,
                                elevation: 0,
                                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                                minimumSize: Size.zero,
                                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                                shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(6),
                                ),
                              ),
                              child: const Text(
                                "Claim",
                                style: TextStyle(fontWeight: FontWeight.bold, fontSize: 11),
                              ),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 10),
                    ],

                    //const SizedBox(height: 8),

                    // Action buttons section
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 24),
                      child: Column(
                        children: [
                          // QR or Dispense button
                          // 1. Nakahiwalay na Start Button (Lilitaw lang kapag may barya / machine ready)
                          if (start) ...[
                            _buildStartButton(primaryColor),
                            const SizedBox(height: 12),
                          ],
                          AnimatedSwitcher(
                            duration: const Duration(milliseconds: 500),
                            transitionBuilder: (child, animation) {
                              return FadeTransition(
                                opacity: animation,
                                child: ScaleTransition(
                                    scale: animation, child: child),
                              );
                            },
                            child: (_isMachineReady)
                            ? _buildDispenseButton(primaryColor)
                            : _buildQRButton(),
                          ),

                          const SizedBox(height: 12),

                          // Log Water Intake Button
                          _buildActionButton(
                            icon: Icons.add_circle_rounded,
                            label: "LOG WATER INTAKE",
                            subtitle: "Away from campus? Log manually",
                            color: const Color(0xFF00897B),
                            secondColor: const Color(0xFF26A69A),
                            onTap: _showLogWaterDialog,
                          ),

                          const SizedBox(height: 12),

                          // Track Progress Button
                          _buildActionButton(
                            icon: Icons.bar_chart_rounded,
                            label: "TRACK MY PROGRESS",
                            subtitle: "Weekly • Monthly • Yearly",
                            color: const Color(0xFF5C6BC0),
                            secondColor: const Color(0xFF7986CB),
                            onTap: _showWeeklyStats,
                          ),
                        ],
                      ),
                    ),

                    const SizedBox(height: 16),

                    // Notifications Toggle
                   Padding(
  padding: const EdgeInsets.symmetric(horizontal: 24),
  child: Container(
    decoration: BoxDecoration(
      color: Colors.white,
      borderRadius: BorderRadius.circular(20),
      boxShadow: [
        BoxShadow(
          color: Colors.blue.withOpacity(0.06),
          blurRadius: 20,
          offset: const Offset(0, 8),
        ),
      ],
    ),
    child: SwitchListTile(
      contentPadding: const EdgeInsets.symmetric(horizontal: 18, vertical: 8),
      title: Text(
        _notificationsEnabled
            ? "Hydration Reminders Active"
            : "Reminders Paused",
        style: TextStyle(
          fontWeight: FontWeight.bold,
          fontSize: 15,
          letterSpacing: 0.3,
          color: _notificationsEnabled
              ? const Color(0xFF1565C0)
              : Colors.grey.shade700,
        ),
      ),
      subtitle: Padding(
        padding: const EdgeInsets.only(top: 4),
        child: Text(
          "Pause daily hydration reminders.",
          style: TextStyle(
            fontSize: 12,
            color: Colors.grey.shade500,
            letterSpacing: 0.2,
          ),
        ),
      ),
      value: _notificationsEnabled,
      secondary: Container(
        padding: const EdgeInsets.all(10),
        decoration: BoxDecoration(
          gradient: _notificationsEnabled
              ? LinearGradient(colors: [
                  primaryColor,
                  secondaryColor,
                ])
              : LinearGradient(colors: [
                  Colors.grey.shade400,
                  Colors.grey.shade300,
                ]),
          shape: BoxShape.circle,
        ),
        child: Icon(
          _notificationsEnabled
              ? Icons.notifications_active_rounded
              : Icons.notifications_off_rounded,
          color: Colors.white,
          size: 20,
        ),
      ),
      activeColor: primaryColor,
      onChanged: _toggleNotifications,
    ),
  ),
),

const SizedBox(height: 30),                  ],
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  // Bubble decoration widget
  Widget _buildBubble(double size, double opacity) {
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        color: Colors.white.withOpacity(opacity),
      ),
    );
  }

  // Quick stat card
  Widget _buildQuickStat({
    required IconData icon,
    required String label,
    required String value,
    required Color color,
  }) {
    return Expanded(
      child: Container(
        padding: const EdgeInsets.symmetric(vertical: 14, horizontal: 8),
        decoration: BoxDecoration(
          color: Colors.white,
          borderRadius: BorderRadius.circular(16),
          boxShadow: [
            BoxShadow(
              color: color.withOpacity(0.12),
              blurRadius: 12,
              offset: const Offset(0, 4),
            ),
          ],
        ),
        child: Column(
          children: [
            Container(
              padding: const EdgeInsets.all(8),
              decoration: BoxDecoration(
                color: color.withOpacity(0.1),
                shape: BoxShape.circle,
              ),
              child: Icon(icon, color: color, size: 18),
            ),
            const SizedBox(height: 8),
            Text(
              value,
              style: TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.bold,
                color: color,
              ),
              textAlign: TextAlign.center,
            ),
            Text(
              label,
              style: TextStyle(fontSize: 10, color: Colors.grey.shade500),
              textAlign: TextAlign.center,
            ),
          ],
        ),
      ),
    );
  }

  // Dispense Water button
  Widget _buildStartButton(Color primaryColor) {
  return Container(
    key: const ValueKey("start_button"),
    width: double.infinity,
    height: 52, // 👈 Bahagyang tinaasan para mas komportable sa daliri kapag pinindot
    decoration: BoxDecoration(
      borderRadius: BorderRadius.circular(16),
      gradient: const LinearGradient(
        begin: Alignment.topLeft,
        end: Alignment.bottomRight,
        colors: [
          Color(0xFF00E5FF), // 👈 Maliwanag na Cyan / Neon Blue sa simula
          Color(0xFF2979FF), // 👈 Vibrant Royal Blue sa dulo
        ],
      ),
      boxShadow: [
        BoxShadow(
          color: const Color(0xFF00E5FF).withOpacity(0.5), // 👈 Matingkad na glow para umangat sa background
          blurRadius: 16,
          offset: const Offset(0, 6),
        ),
      ],
    ),
    child: Material(
      color: Colors.transparent,
      child: InkWell(
        borderRadius: BorderRadius.circular(16),
        onTap: () async {
          final currentUid = FirebaseAuth.instance.currentUser?.uid ?? localUid;
          if (currentUid == null) return;

          // 2. Gagawing true ang is_dispensing sa Firebase
          await _dbRef.child('users/$currentUid').update({
            'is_dispensing': true,
          });
        },
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: const [
            Icon(
              Icons.water_drop,
              size: 24, // 👈 Medyo pinalaki para mas kapansin-pansin
              color: Colors.white,
            ),
            SizedBox(width: 10),
            Text(
              "START DISPENSING",
              style: TextStyle(
                fontSize: 16, // 👈 Mas binigyang-diin ang laki para madaling basahin
                fontWeight: FontWeight.bold,
                color: Colors.white,
                letterSpacing: 1.0,
              ),
            ),
          ],
        ),
      ),
    ),
  );
}
 Widget _buildDispenseButton(Color primaryColor) {
  // Alamin natin kung naka-pause ba ngayon ang dispensing
  bool isPausedState = _isPaused;

  return Column(
    key: const ValueKey("persistent_dispense"),
    children: [
      // Status Indicator sa taas ng button
      Container(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
        decoration: BoxDecoration(
          color: isPausedState ? Colors.orange.shade50 : Colors.green.shade50,
          borderRadius: BorderRadius.circular(20),
          border: Border.all(
            color: isPausedState ? Colors.orange.shade200 : Colors.green.shade200,
          ),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 7,
              height: 7,
              decoration: BoxDecoration(
                color: isPausedState ? Colors.orange : Colors.green,
                shape: BoxShape.circle,
              ),
            ),
            const SizedBox(width: 6),
            Text(
              isPausedState ? "Dispensing Paused" : "Dispensing in Progress",
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w600,
                color: isPausedState ? Colors.orange.shade800 : Colors.green.shade800,
              ),
            ),
          ],
        ),
      ),
      const SizedBox(height: 8),
      
      // Main Persistent Button (Pinaliit ang sukat)
      Container(
        width: double.infinity,
        height: 50, // 👈 Pinaliit mula 64 patungong 50
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(16),
          gradient: LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: isPausedState
                ? [Colors.orange.shade400, Colors.orange.shade700] // Kulay Orange kapag Pause
                : [const Color(0xFF00B0FF), const Color(0xFF0091EA)], // Kulay Blue kapag Normal/Dispensing
          ),
          boxShadow: [
            BoxShadow(
              color: (isPausedState ? Colors.orange : const Color(0xFF0091EA)).withOpacity(0.3),
              blurRadius: 12,
              offset: const Offset(0, 6),
            ),
          ],
        ),
        child: Material(
          color: Colors.transparent,
          child: InkWell(
            borderRadius: BorderRadius.circular(16),
            onTap: () async {
              final currentUid = FirebaseAuth.instance.currentUser?.uid ?? localUid;
              if (currentUid == null) return;

              if (!_isMachineReady && !_isPaused) {
                _triggerWaterDispense();
              } else {
                bool nextPauseState = !_isPaused;
                setState(() {
                  _isPaused = nextPauseState;
                });

                await _dbRef.child('users/$currentUid').update({
                  'is_paused': nextPauseState,
                });
              }
            },
            child: Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                AnimatedBuilder(
                  animation: _waveAnimation,
                  builder: (context, child) {
                    return Transform.translate(
                      offset: Offset(0, _waveAnimation.value * 0.5), // 👈 Naayos ang multiplication syntax
                      child: Icon(
                        isPausedState ? Icons.play_arrow_rounded : Icons.water_drop,
                        size: 22, // 👈 Pinaliit ang icon sukat
                        color: Colors.white,
                      ),
                    );
                  },
                ),
                const SizedBox(width: 10),
                Text(
                  isPausedState 
                      ? "RESUME DISPENSING" 
                      : (_isMachineReady ? "PAUSE DISPENSING" : "DISPENSE WATER"),
                  style: const TextStyle(
                    fontSize: 15, // 👈 Pinaliit ang font size mula 17 patungong 15
                    fontWeight: FontWeight.bold,
                    color: Colors.white,
                    letterSpacing: 0.8,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    ],
  );
}
  // QR Code button
  Widget _buildQRButton() {
    return Container(
      key: const ValueKey("qr"),
      width: double.infinity,
      height: 64,
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(20),
        gradient: const LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [
            Color(0xFF1565C0),
            Color(0xFF0D47A1),
          ],
        ),
        boxShadow: [
          BoxShadow(
            color: const Color(0xFF0D47A1).withOpacity(0.4),
            blurRadius: 20,
            offset: const Offset(0, 10),
          ),
        ],
      ),
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          borderRadius: BorderRadius.circular(20),
          onTap: _showQRDialog,
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              const Icon(Icons.qr_code_2_rounded,
                  color: Colors.white, size: 28),
              const SizedBox(width: 12),
              Column(
                mainAxisAlignment: MainAxisAlignment.center,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text(
                    "SHOW MY QR CODE",
                    style: TextStyle(
                      color: Colors.white,
                      fontWeight: FontWeight.bold,
                      fontSize: 15,
                      letterSpacing: 0.5,
                    ),
                  ),
                  Text(
                    "Scan at the nearest H2O Hub",
                    style: TextStyle(
                      color: Colors.white.withOpacity(0.7),
                      fontSize: 11,
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  // Action button (Log Water + Track Progress)
  Widget _buildActionButton({
    required IconData icon,
    required String label,
    required String subtitle,
    required Color color,
    required Color secondColor,
    required VoidCallback onTap,
  }) {
    return Container(
      width: double.infinity,
      height: 60,
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(18),
        boxShadow: [
          BoxShadow(
            color: color.withOpacity(0.12),
            blurRadius: 12,
            offset: const Offset(0, 4),
          ),
        ],
      ),
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          borderRadius: BorderRadius.circular(18),
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 18),
            child: Row(
              children: [
                Container(
                  padding: const EdgeInsets.all(9),
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      colors: [color, secondColor],
                    ),
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Icon(icon, color: Colors.white, size: 20),
                ),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        label,
                        style: TextStyle(
                          fontWeight: FontWeight.bold,
                          fontSize: 13,
                          color: Colors.grey.shade800,
                          letterSpacing: 0.3,
                        ),
                      ),
                      Text(
                        subtitle,
                        style: TextStyle(
                          fontSize: 11,
                          color: Colors.grey.shade500,
                        ),
                      ),
                    ],
                  ),
                ),
                Icon(Icons.arrow_forward_ios_rounded,
                    size: 14, color: Colors.grey.shade400),
              ],
            ),
          ),
        ),
      ),
    );
  }
}