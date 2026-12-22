import "package:shared_preferences/shared_preferences.dart";

import "../../data/models/challenge.dart";
import "challenge_utils.dart";

/// In-memory skip list. Cleared when the process starts, so a skipped
/// invite comes back the next time the client opens the app.
class ChallengeInviteSession {
  ChallengeInviteSession._();

  static final Set<String> skippedIds = <String>{};
  static final Set<String> handledIds = <String>{};

  static void skip(String challengeId) => skippedIds.add(challengeId);

  static void skipAll(Iterable<String> ids) => skippedIds.addAll(ids);

  static void markHandled(String challengeId) => handledIds.add(challengeId);

  static void reset() {
    skippedIds.clear();
    handledIds.clear();
  }
}

/// Permanent deny + accept-handled flags, keyed by user id + challenge id.
class ChallengeInviteStore {
  ChallengeInviteStore({Future<SharedPreferences> Function()? preferences})
      : _preferences = preferences ?? SharedPreferences.getInstance;

  final Future<SharedPreferences> Function() _preferences;

  static String deniedKey(String userId) => "challenge_invite_denied_$userId";
  static String handledKey(String userId) => "challenge_invite_handled_$userId";

  Future<Set<String>> deniedIds(String userId) async {
    final prefs = await _preferences();
    return {...(prefs.getStringList(deniedKey(userId)) ?? const <String>[])};
  }

  Future<Set<String>> handledIds(String userId) async {
    final prefs = await _preferences();
    return {...(prefs.getStringList(handledKey(userId)) ?? const <String>[])};
  }

  Future<void> deny(String userId, String challengeId) async {
    final prefs = await _preferences();
    final next = await deniedIds(userId)..add(challengeId);
    await prefs.setStringList(deniedKey(userId), next.toList());
  }

  Future<void> denyAll(String userId, Iterable<String> challengeIds) async {
    final prefs = await _preferences();
    final next = await deniedIds(userId)..addAll(challengeIds);
    await prefs.setStringList(deniedKey(userId), next.toList());
  }

  Future<void> markHandled(String userId, String challengeId) async {
    ChallengeInviteSession.markHandled(challengeId);
    final prefs = await _preferences();
    final next = await handledIds(userId)..add(challengeId);
    await prefs.setStringList(handledKey(userId), next.toList());
  }
}

/// Challenges this signed-in client should be invited to on this launch.
Future<List<Challenge>> loadChallengeInviteQueue({
  required List<Challenge> challenges,
  required String clientId,
  required String today,
  ChallengeInviteStore? store,
}) async {
  final prefs = store ?? ChallengeInviteStore();
  final denied = await prefs.deniedIds(clientId);
  final handled = {
    ...await prefs.handledIds(clientId),
    ...ChallengeInviteSession.handledIds,
  };
  return challengeInviteQueue(
    challenges: challenges,
    clientId: clientId,
    today: today,
    deniedIds: denied,
    skippedIds: ChallengeInviteSession.skippedIds,
    handledIds: handled,
  );
}
