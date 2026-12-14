import "dart:async";

import "package:flutter_riverpod/flutter_riverpod.dart";
import "package:flutter_test/flutter_test.dart";
import "package:onefitness/data/providers/program_build.dart";
import "package:onefitness/data/providers/trainer_providers.dart";

final _banned = RegExp(r"\bAI\b|\bA\.I\.|generat|automatic", caseSensitive: false);

class _RoleAuth extends TrainerAuthNotifier {
  _RoleAuth(this.role);
  final String? role;
  @override
  String? build() => role;
}

void main() {
  group("program build copy", () {
    test("in-progress and result lines stay plain", () {
      for (final line in [
        programBuildInProgressText,
        programBuildButtonLabel,
        programBuildReadyText,
        programBuildTargetsReadyText,
        programBuildSavedLaterText,
        programBuildTargetsSavedLaterText,
        programBuildFailureMessage(null, kind: "training"),
        programBuildFailureMessage("already-building", kind: "training"),
        programBuildFailureMessage("intakes-incomplete", kind: "training"),
        programBuildFailureMessage("program-exists", kind: "nutrition"),
        programBuildFailureMessage("not-an-upgrade", kind: "training"),
      ]) {
        expect(_banned.hasMatch(line), isFalse, reason: line);
      }
      expect(programBuildInProgressText, "Building program… this can take up to 2 minutes");
    });
  });

  group("one build per client", () {
    late List<({String kind, bool force, String mode})> calls;
    late Completer<Map<String, dynamic>> pending;
    late List<String> refreshes;
    late List<String> clears;

    ProviderContainer container({String? role = "owner"}) {
      return ProviderContainer(overrides: [
        trainerAuthProvider.overrideWith(() => _RoleAuth(role)),
        programBuildInvokeProvider.overrideWith((ref) {
          return ({
            required String clientId,
            required String kind,
            required bool forceRegenerate,
            required String mode,
          }) {
            calls.add((kind: kind, force: forceRegenerate, mode: mode));
            return pending.future;
          };
        }),
        programBuildRefreshProvider.overrideWith((ref) => (id) async => refreshes.add(id)),
        programBuildClearRefreshProvider.overrideWith((ref) => (id, kind) async => clears.add(kind)),
      ]);
    }

    setUp(() {
      calls = [];
      refreshes = [];
      clears = [];
      pending = Completer<Map<String, dynamic>>();
    });

    test("a second tap while a build is running is ignored", () async {
      final box = container();
      addTearDown(box.dispose);
      final builds = box.read(programBuildProvider.notifier);

      expect(builds.start(clientId: "c1", kind: "training", forceRegenerate: true, clearRefresh: true), isTrue);
      expect(builds.start(clientId: "c1", kind: "training", forceRegenerate: true), isFalse);
      expect(builds.start(clientId: "c1", kind: "nutrition"), isFalse);
      expect(calls, [(kind: "training", force: true, mode: "full")]);
      expect(box.read(programBuildProvider)["c1"]!.running, isTrue);
      expect(box.read(programBuildProvider)["c1"]!.notice, isNull);

      // Another client is not blocked.
      final other = Completer<Map<String, dynamic>>();
      pending = other;
      // The invoke closure captured the first pending. Swap by using the
      // same completer: the second client still waits on the original
      // future because the override closed over `pending` by reference.
      expect(builds.start(clientId: "c2", kind: "nutrition"), isTrue);
      expect(calls.length, 2);
      expect(box.read(programBuildProvider)["c2"]!.running, isTrue);
    });

    test("a coach cannot start a build", () {
      final box = container(role: "coach-1");
      addTearDown(box.dispose);
      expect(
        box.read(programBuildProvider.notifier).start(clientId: "c1", kind: "training"),
        isFalse,
      );
      expect(calls, isEmpty);
      expect(box.read(programBuildProvider), isEmpty);
    });

    test("success is shown only after the run finishes, and the flag clears", () async {
      final box = container();
      addTearDown(box.dispose);
      box.read(programBuildProvider.notifier).start(
            clientId: "c1",
            kind: "training",
            forceRegenerate: true,
            clearRefresh: true,
          );
      expect(box.read(programBuildProvider)["c1"]!.running, isTrue);

      pending.complete({"ok": true, "programId": "p1"});
      await pumpEventQueue();

      final status = box.read(programBuildProvider)["c1"]!;
      expect(status.running, isFalse);
      expect(status.ok, isTrue);
      expect(status.notice, programBuildReadyText);
      expect(clears, ["training"]);
      expect(refreshes, ["c1"]);
    });

    test("a refused second build on the server is a clear error, not success", () async {
      final box = container();
      addTearDown(box.dispose);
      box.read(programBuildProvider.notifier).start(clientId: "c1", kind: "training");
      pending.complete({"ok": false, "reason": "already-building"});
      await pumpEventQueue();

      final status = box.read(programBuildProvider)["c1"]!;
      expect(status.running, isFalse);
      expect(status.ok, isFalse);
      expect(status.notice, contains("already being built"));
      expect(refreshes, isEmpty);
    });

    test("a thrown failure stays on the client after the caller returns", () async {
      final box = container();
      addTearDown(box.dispose);
      box.read(programBuildProvider.notifier).start(clientId: "c1", kind: "nutrition");
      pending.completeError(Exception("The program didn't save. Please try again."));
      await pumpEventQueue();

      final status = box.read(programBuildProvider)["c1"]!;
      expect(status.running, isFalse);
      expect(status.ok, isFalse);
      expect(status.notice, "The program didn't save. Please try again.");
      expect(_banned.hasMatch(status.notice!), isFalse);
    });
  });
}
