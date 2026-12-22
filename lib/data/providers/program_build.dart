import "package:flutter_riverpod/flutter_riverpod.dart";

import "../../core/supabase/supabase_service.dart";
import "../../core/utils/ai_visibility.dart";
import "trainer_providers.dart";

/// Shown while a program build is in flight. A build takes about two minutes.
const programBuildInProgressText = "Building program… this can take up to 2 minutes";

/// Short label for a trigger button while that build is in flight.
const programBuildButtonLabel = "Building program…";

const programBuildReadyText = "The new program is ready to review.";

const programBuildTargetsReadyText = "The new targets are ready to review.";

const programBuildSavedLaterText =
    "The new program is saved. Leave this client and open them again to see it.";

const programBuildTargetsSavedLaterText =
    "The new targets are saved. Leave this client and open them again to see them.";

/// Why a build did not finish. Never names how the program is put together.
String programBuildFailureMessage(String? reason, {required String kind}) {
  switch (reason) {
    case "intakes-incomplete":
      return "The Personalized Training Intake isn't marked complete yet.";
    case "nutrition-intake-incomplete":
      return "The Nutrition Intake isn't marked complete yet.";
    case "program-exists":
      return kind == "nutrition"
          ? "A draft already exists for this client."
          : "A workout program already exists for this client.";
    case "already-building":
      return "A program is already being built for this client. It can take up to 2 minutes.";
    case "not-an-upgrade":
      return "This program already has as many days as the plan supports.";
    case "program-missing":
      return "There's no current program to update.";
    default:
      return "Couldn't build the program. Please try again.";
  }
}

/// A thrown build error, with the same owner-only wording as other draft errors.
String programBuildErrorText(Object error, {required bool isOwner}) {
  final raw = error.toString().replaceFirst("Exception: ", "");
  if (isOwner) return raw;
  final safe = ownerOnlyAiText(raw, isOwner: false);
  if (safe.isEmpty) return "Couldn't build the program. Please try again.";
  return safe;
}

typedef ProgramBuildInvoke = Future<Map<String, dynamic>> Function({
  required String clientId,
  required String kind,
  required bool forceRegenerate,
  required String mode,
});

final programBuildInvokeProvider = Provider<ProgramBuildInvoke>((ref) {
  return ({
    required String clientId,
    required String kind,
    required bool forceRegenerate,
    required String mode,
  }) {
    if (kind == "nutrition") {
      return SupabaseService.generateAiNutritionProgram(clientId, forceRegenerate: forceRegenerate);
    }
    return SupabaseService.generateAiWorkoutProgram(
      clientId,
      forceRegenerate: forceRegenerate,
      mode: mode,
    );
  };
});

final programBuildRefreshProvider = Provider<Future<void> Function(String clientId)>((ref) {
  return (clientId) async {
    final fresh = await SupabaseService.loadClientRecord(clientId);
    if (!ref.mounted) return;
    if (!ref.read(trainerClientRecordsProvider).containsKey(clientId)) return;
    ref.read(trainerClientRecordsProvider.notifier).update(clientId, (_) => fresh);
  };
});

final programBuildClearRefreshProvider =
    Provider<Future<void> Function(String clientId, String kind)>((ref) {
  return (clientId, kind) => SupabaseService.clearProgramRefresh(clientId, kind);
});

class ProgramBuildStatus {
  const ProgramBuildStatus({
    required this.clientId,
    required this.kind,
    required this.running,
    required this.token,
    this.ok = false,
    this.notice,
    this.startedAt,
  });

  final String clientId;
  final String kind;
  final bool running;
  final Object token;
  final bool ok;
  final String? notice;
  final DateTime? startedAt;

  ProgramBuildStatus copyWith({bool? running, bool? ok, String? notice}) => ProgramBuildStatus(
        clientId: clientId,
        kind: kind,
        running: running ?? this.running,
        token: token,
        ok: ok ?? this.ok,
        notice: notice ?? this.notice,
        startedAt: startedAt,
      );
}

/// One in-flight program build per client. The state lives here, not on a
/// screen, so leaving the client and coming back still shows it.
class ProgramBuildController extends Notifier<Map<String, ProgramBuildStatus>> {
  @override
  Map<String, ProgramBuildStatus> build() => {};

  bool isRunning(String clientId) => state[clientId]?.running == true;

  /// Starts a build. A repeat call while one is already running for this
  /// client does nothing and returns false.
  bool start({
    required String clientId,
    required String kind,
    bool forceRegenerate = false,
    String mode = "full",
    bool clearRefresh = false,
  }) {
    if (clientId.isEmpty) return false;
    if (kind != "training" && kind != "nutrition") return false;
    if (ref.read(trainerAuthProvider) != "owner") return false;
    if (isRunning(clientId)) return false;
    final token = Object();
    state = {
      ...state,
      clientId: ProgramBuildStatus(
        clientId: clientId,
        kind: kind,
        running: true,
        token: token,
        startedAt: DateTime.now(),
      ),
    };
    _run(
      clientId: clientId,
      kind: kind,
      forceRegenerate: forceRegenerate,
      mode: mode,
      clearRefresh: clearRefresh,
      token: token,
    );
    return true;
  }

  void dismiss(String clientId) {
    final current = state[clientId];
    if (current == null || current.running) return;
    state = Map<String, ProgramBuildStatus>.from(state)..remove(clientId);
  }

  bool _same(String clientId, Object token) {
    final current = state[clientId];
    return current != null && identical(current.token, token);
  }

  Future<void> _run({
    required String clientId,
    required String kind,
    required bool forceRegenerate,
    required String mode,
    required bool clearRefresh,
    required Object token,
  }) async {
    final invoke = ref.read(programBuildInvokeProvider);
    try {
      final res = await invoke(
        clientId: clientId,
        kind: kind,
        forceRegenerate: forceRegenerate,
        mode: mode,
      );
      if (!ref.mounted || !_same(clientId, token)) return;
      if (res["ok"] != true) {
        _finish(
          clientId,
          token,
          ok: false,
          message: programBuildFailureMessage(res["reason"]?.toString(), kind: kind),
        );
        return;
      }
      if (clearRefresh) {
        try {
          await ref.read(programBuildClearRefreshProvider)(clientId, kind);
        } catch (_) {}
        if (!ref.mounted || !_same(clientId, token)) return;
      }
      var refreshed = false;
      try {
        await ref.read(programBuildRefreshProvider)(clientId);
        refreshed = true;
      } catch (_) {}
      if (!ref.mounted || !_same(clientId, token)) return;
      _finish(
        clientId,
        token,
        ok: true,
        message: refreshed
            ? (kind == "nutrition" ? programBuildTargetsReadyText : programBuildReadyText)
            : (kind == "nutrition" ? programBuildTargetsSavedLaterText : programBuildSavedLaterText),
      );
    } catch (e) {
      if (!ref.mounted || !_same(clientId, token)) return;
      _finish(
        clientId,
        token,
        ok: false,
        message: programBuildErrorText(e, isOwner: ref.read(trainerAuthProvider) == "owner"),
      );
    }
  }

  void _finish(String clientId, Object token, {required bool ok, required String message}) {
    if (!_same(clientId, token)) return;
    final current = state[clientId]!;
    state = {
      ...state,
      clientId: current.copyWith(running: false, ok: ok, notice: message),
    };
  }
}

final programBuildProvider =
    NotifierProvider<ProgramBuildController, Map<String, ProgramBuildStatus>>(ProgramBuildController.new);
