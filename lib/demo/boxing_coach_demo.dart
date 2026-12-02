import "package:flutter/material.dart";
import "package:flutter_riverpod/flutter_riverpod.dart";

import "../core/boxing/boxing_session.dart";
import "../core/theme/app_colors.dart";
import "../core/theme/app_theme.dart";
import "../data/models/boxing_program.dart";
import "../data/models/client_record.dart";
import "../data/models/exercise_prescription.dart";
import "../data/models/program_day.dart";
import "../data/models/saved_program.dart";
import "../features/shared/session_logger_view.dart";

/// Local practice screen for the boxing timer. It is not in the coach menu
/// and it does not talk to the database.
///
/// Run: flutter run -d chrome -t lib/demo/boxing_coach_demo.dart
Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  AppColors.apply(AppPalette.dark);
  runApp(const ProviderScope(child: BoxingCoachDemoApp()));
}

class BoxingCoachDemoApp extends StatelessWidget {
  const BoxingCoachDemoApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      debugShowCheckedModeBanner: false,
      theme: AppTheme.current,
      builder: (context, child) {
        return ColoredBox(
          color: const Color(0xFF000000),
          child: Center(
            child: SizedBox(
              width: 400,
              height: 860,
              child: MediaQuery(
                data: MediaQuery.of(context).copyWith(size: const Size(400, 860)),
                child: child ?? const SizedBox.shrink(),
              ),
            ),
          ),
        );
      },
      home: const _DemoHome(),
    );
  }
}

class _DemoHome extends StatelessWidget {
  const _DemoHome();

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.bg,
      body: ListView(
        padding: const EdgeInsets.fromLTRB(18, 28, 18, 18),
        children: [
          Text("Hi, Chris", style: TextStyle(fontSize: 20, fontWeight: FontWeight.w800, color: AppColors.txt)),
          const SizedBox(height: 4),
          Text("Your sessions", style: TextStyle(fontSize: 13, color: AppColors.mute, fontWeight: FontWeight.w700)),
          const SizedBox(height: 18),
          _SessionCard(
            time: "6:00 AM",
            people: const ["Alex Rivera"],
            onStart: () => _open(context, seats: [_soloSeat], active: _soloSeat),
          ),
          const SizedBox(height: 16),
          _SessionCard(
            time: "7:00 AM",
            people: const ["Alex Rivera", "Jordan Lee"],
            onStart: () => _open(context, seats: [_alexSeat, _jordanSeat], active: _alexSeat),
          ),
        ],
      ),
    );
  }

  void _open(BuildContext context, {required List<SessionBoxingSeat> seats, required SessionBoxingSeat active}) {
    Navigator.of(context).push(MaterialPageRoute(
      builder: (_) => _DemoSession(seats: seats, active: active),
    ));
  }
}

class _DemoSession extends StatelessWidget {
  const _DemoSession({required this.seats, required this.active});

  final List<SessionBoxingSeat> seats;
  final SessionBoxingSeat active;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.bg,
      body: Column(
        children: [
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton(
              onPressed: () => Navigator.of(context).pop(),
              child: Text("Your sessions", style: TextStyle(color: AppColors.mute, fontWeight: FontWeight.w700)),
            ),
          ),
          Expanded(
            child: SessionLoggerView(
              client: active.record,
              loggedBy: "coach",
              loggedByName: "Coach Chris",
              clientFirstName: active.firstName,
              sessionSeats: seats,
              offerBoxingTimer: true,
              liveSync: false,
              emptyProgramText: "This client doesn't have an active workout program yet.",
              onSave: (_) async {},
              onSaveClientLog: (_, _) async {},
            ),
          ),
        ],
      ),
    );
  }
}

class _SessionCard extends StatelessWidget {
  const _SessionCard({required this.time, required this.people, required this.onStart});

  final String time;
  final List<String> people;
  final VoidCallback onStart;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Expanded(
              child: Text(time, style: TextStyle(fontSize: 12, fontWeight: FontWeight.w800, color: AppColors.gold, letterSpacing: 1)),
            ),
            ElevatedButton(
              onPressed: onStart,
              style: ElevatedButton.styleFrom(
                backgroundColor: AppColors.gold,
                foregroundColor: AppColors.onGold,
                elevation: 0,
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 5),
              ),
              child: const Text("▶ Start Session", style: TextStyle(fontSize: 12, fontWeight: FontWeight.w800)),
            ),
          ],
        ),
        const SizedBox(height: 8),
        for (final person in people)
          Container(
            width: double.infinity,
            margin: const EdgeInsets.only(bottom: 8),
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: AppColors.card,
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: AppColors.line),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(person, style: TextStyle(fontSize: 14, fontWeight: FontWeight.w600, color: AppColors.txt)),
                Text("Boxing", style: TextStyle(fontSize: 12, color: AppColors.mute)),
              ],
            ),
          ),
      ],
    );
  }
}

SessionBoxingSeat get _soloSeat => SessionBoxingSeat(clientId: "alex", firstName: "Alex", record: _soloRecord);

SessionBoxingSeat get _alexSeat => SessionBoxingSeat(clientId: "alex", firstName: "Alex", record: _alexRecord);

ClientRecord get _soloRecord {
  final day = ProgramDay(
    id: "alex-solo",
    title: "Boxing",
    boxing: const BoxingProgram(totalRounds: 2, roundSeconds: 8, breakSeconds: 4),
    exercises: const [
      ExercisePrescription(id: "solo", name: "Power Punches", rounds: 2, boxingDrill: true),
    ],
  );
  return ClientRecord(
    id: "alex",
    savedPrograms: [
      SavedProgram(id: "alex-solo-prog", name: "Alex's boxing", status: "active", programDays: [day]),
    ],
  );
}

SessionBoxingSeat get _jordanSeat => SessionBoxingSeat(clientId: "jordan", firstName: "Jordan", record: _jordanRecord);

ClientRecord get _alexRecord {
  final day = ProgramDay(
    id: "alex-box",
    title: "Boxing",
    boxing: const BoxingProgram(totalRounds: 3, roundSeconds: 8, breakSeconds: 4),
    exercises: const [
      ExercisePrescription(id: "a1", name: "Power Punches", rounds: 1, boxingDrill: true),
      ExercisePrescription(id: "a2", name: "Jab-Cross", rounds: 1, boxingDrill: true),
      ExercisePrescription(id: "a3", name: "Footwork", rounds: 1, boxingDrill: true),
    ],
  );
  return ClientRecord(
    id: "alex",
    savedPrograms: [
      SavedProgram(id: "alex-prog", name: "Alex's boxing", status: "active", programDays: [day]),
    ],
  );
}

ClientRecord get _jordanRecord {
  final day = ProgramDay(
    id: "jordan-box",
    title: "Boxing",
    boxing: const BoxingProgram(totalRounds: 2, roundSeconds: 120, breakSeconds: 30),
    exercises: const [
      ExercisePrescription(id: "j1", name: "Speed & Endurance", rounds: 1, boxingDrill: true),
      ExercisePrescription(id: "j2", name: "Heavy Bag", rounds: 1, boxingDrill: true),
    ],
  );
  return ClientRecord(
    id: "jordan",
    savedPrograms: [
      SavedProgram(id: "jordan-prog", name: "Jordan's boxing", status: "active", programDays: [day]),
    ],
  );
}
