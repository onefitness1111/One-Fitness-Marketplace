import "dart:async";

import "../../data/models/comm_message.dart";
import "../utils/coach_names.dart";
import "chat_formatting.dart";
import "coach_thread_scope.dart";
import "owner_inbox.dart";

/// Who is looking at chat. The app's accounts are client, coach, and owner.
/// The owner is the admin account. Coaches are the studio staff. There is
/// no separate admin or studio-staff role.
enum ChatViewerKind { client, coach, owner }

/// Newest-first merge. The same message id is kept once; the later copy
/// wins, so a reload can add reactions without showing the row twice.
List<CommMessage> mergeMessagesById(Iterable<CommMessage> prior, Iterable<CommMessage> incoming) {
  final byId = <String, CommMessage>{
    for (final message in prior) message.id: message,
    for (final message in incoming) message.id: message,
  };
  final merged = byId.values.toList()..sort((a, b) => b.sentAt.compareTo(a.sentAt));
  return merged;
}

/// A saved client record can still carry an older `comms` blob. The copy
/// already on screen came from the messages table, so it wins on the same
/// id, and a row that only exists in the blob is kept.
List<CommMessage> commsKeepingLive(Iterable<CommMessage> stored, Iterable<CommMessage> live) =>
    mergeMessagesById(stored, live);

/// Newest message id. [messages] do not have to be sorted.
String? newestMessageId(Iterable<CommMessage> messages) {
  CommMessage? latest;
  for (final message in messages) {
    if (latest == null || message.sentAt.isAfter(latest.sentAt)) latest = message;
  }
  return latest?.id;
}

/// The open thread is already on the newest message, so the next one should
/// be brought into view. Someone who scrolled up to read earlier messages
/// stays where they are. A thread that has not laid out yet counts as pinned:
/// opening it lands on the newest message, not the oldest.
bool threadIsPinnedToLatest({
  required bool hasScroll,
  required double pixels,
  required double maxScrollExtent,
  double slack = 72,
}) {
  if (!hasScroll) return true;
  return maxScrollExtent - pixels <= slack;
}

/// The newest real `created_at` in [messages], for an incremental fetch.
/// Messages with no stored time are ignored so a legacy id is not treated
/// as "everything since the epoch".
DateTime? latestMessageAt(Iterable<CommMessage> messages) {
  DateTime? latest;
  for (final message in messages) {
    final at = message.createdAt;
    if (at == null) continue;
    if (latest == null || at.isAfter(latest)) latest = at;
  }
  return latest;
}

/// A client reply the signed-in staff member should see, or a staff reply
/// the signed-in client should see. The viewer's own sends are not incoming.
bool isIncomingForViewer(
  CommMessage message, {
  required ChatViewerKind kind,
  required String? trainerAuth,
}) {
  if (message.who == "auto") return false;
  switch (kind) {
    case ChatViewerKind.client:
      return message.who == "trainer";
    case ChatViewerKind.coach:
      return message.who == "client" && staffSeesMessage(message, isOwner: false, trainerAuth: trainerAuth);
    case ChatViewerKind.owner:
      return message.who == "client";
  }
}

/// The chat-list key for this message, matching the key the open thread
/// publishes and the key [mark_chat_read] expects.
String incomingThreadKey(
  CommMessage message, {
  required ChatViewerKind kind,
  required String clientId,
}) {
  switch (kind) {
    case ChatViewerKind.client:
      final trainer = message.trainerId;
      if (trainer == null || trainer.isEmpty) return kOwnerBusinessKey;
      return trainer;
    case ChatViewerKind.coach:
      return clientId;
    case ChatViewerKind.owner:
      final trainer = message.trainerId;
      if (message.routedTo == kOwnerBusinessKey || trainer == null || trainer.isEmpty) {
        return ownerUnreadKey(clientId, kOwnerBusinessKey);
      }
      return ownerUnreadKey(clientId, trainer);
  }
}

/// First word of the client's name. Coach-facing copy never uses the rest.
String staffFacingSenderLabel(String? fullName) {
  final parts = (fullName ?? "").trim().split(RegExp(r"\s+")).where((part) => part.isNotEmpty).toList();
  if (parts.isEmpty) return "a client";
  return parts.first;
}

/// Clients see the coach name, or the business name. Never a legal name.
String clientFacingSenderLabel({required bool businessThread, String? coachName}) {
  if (businessThread) return kOneFitnessLabel;
  return coachPublicName(coachName: coachName);
}

String messageBannerTitle(String senderLabel) {
  final name = senderLabel.trim();
  return "New message from ${name.isEmpty ? "someone" : name}";
}

/// The thread currently on screen. [routeKey] is a chat pushed on top
/// (Staff Chat). [shellKey] is the thread inside the Chat tab. A list,
/// another tab, or a signed-out app leaves both empty.
class OpenChatThread {
  static String? shellKey;
  static String? routeKey;

  static String? get key {
    final route = routeKey;
    if (route != null && route.isNotEmpty) return route;
    final shell = shellKey;
    if (shell == null || shell.isEmpty) return null;
    return shell;
  }

  static void clear() {
    shellKey = null;
    routeKey = null;
  }
}

class IncomingNotice {
  const IncomingNotice({
    required this.message,
    required this.clientId,
    required this.threadKey,
    required this.title,
    required this.body,
  });

  final CommMessage message;
  final String clientId;
  final String threadKey;
  final String title;
  final String body;
}

class IncomingPlan {
  const IncomingPlan({
    required this.banner,
    required this.markReadKeys,
    required this.claimIds,
  });

  const IncomingPlan.empty()
      : banner = null,
        markReadKeys = const [],
        claimIds = const {};

  /// The one banner to show. Null when nothing new is waiting, or the only
  /// new messages are on the thread already open.
  final IncomingNotice? banner;

  /// Threads that were open, so the new row is marked read instead of dotted.
  final List<String> markReadKeys;

  /// Message ids handled by this plan, including the viewer's own sends.
  final Set<String> claimIds;
}

/// Diff [loaded] against what the phone already had. One banner, for the
/// newest incoming message whose thread is not open.
IncomingPlan planIncomingMessages({
  required Set<String> alreadyHeld,
  required Set<String> alreadyClaimed,
  required Map<String, List<CommMessage>> loaded,
  required ChatViewerKind? viewer,
  required String? trainerAuth,
  required String? openThreadKey,
  required String Function(String clientId, CommMessage message) titleFor,
}) {
  if (viewer == null) return const IncomingPlan.empty();
  final fresh = <({CommMessage message, String clientId, String threadKey})>[];
  final claim = <String>{};
  for (final entry in loaded.entries) {
    for (final message in entry.value) {
      if (message.id.isEmpty || alreadyHeld.contains(message.id) || alreadyClaimed.contains(message.id)) {
        continue;
      }
      claim.add(message.id);
      if (!isIncomingForViewer(message, kind: viewer, trainerAuth: trainerAuth)) continue;
      fresh.add((
        message: message,
        clientId: entry.key,
        threadKey: incomingThreadKey(message, kind: viewer, clientId: entry.key),
      ));
    }
  }
  if (fresh.isEmpty) {
    return IncomingPlan(banner: null, markReadKeys: const [], claimIds: claim);
  }
  fresh.sort((a, b) => b.message.sentAt.compareTo(a.message.sentAt));
  final markRead = <String>[];
  IncomingNotice? banner;
  for (final item in fresh) {
    if (openThreadKey != null && openThreadKey == item.threadKey) {
      if (!markRead.contains(item.threadKey)) markRead.add(item.threadKey);
      continue;
    }
    banner ??= IncomingNotice(
      message: item.message,
      clientId: item.clientId,
      threadKey: item.threadKey,
      title: titleFor(item.clientId, item.message),
      body: stripChatFormatting(item.message.text),
    );
  }
  return IncomingPlan(banner: banner, markReadKeys: markRead, claimIds: claim);
}

/// A realtime status that means this phone is no longer receiving events.
enum LiveChannelSignal { subscribed, error, closed, timedOut }

bool shouldResubscribeLiveChannel(LiveChannelSignal signal) =>
    signal == LiveChannelSignal.error || signal == LiveChannelSignal.closed || signal == LiveChannelSignal.timedOut;

/// Backs off from 1s to 16s so a dead socket does not reconnect in a loop.
Duration resubscribeDelay(int attempt) {
  final shift = attempt < 0 ? 0 : (attempt > 4 ? 4 : attempt);
  return Duration(seconds: 1 << shift);
}

/// True when a push payload is a chat message (client thread or Staff Chat).
bool isLiveChatPush(Map<String, dynamic> data) {
  final type = (data["type"] ?? data["kind"] ?? "").toString().trim().toLowerCase();
  if (_liveChatTypes.contains(type)) return true;
  final title = (data["title"] ?? "").toString().trim().toLowerCase();
  return title.startsWith("new message from") || title.startsWith("you were tagged");
}

const _liveChatTypes = {
  "chat",
  "message",
  "new-message",
  "broadcast",
  "staff-message",
  "team-chat",
  "team-message",
  "staff-chat",
};

String? _pushField(Map<String, dynamic> data, List<String> keys) {
  for (final key in keys) {
    final value = data[key]?.toString().trim() ?? "";
    if (value.isNotEmpty) return value;
  }
  return null;
}

/// Whether this push is for the thread already on screen.
bool pushTargetsOpenThread(Map<String, dynamic> data, String? openKey) {
  if (openKey == null || openKey.isEmpty) return false;
  final openField = _pushField(data, const ["open_key", "openKey"]);
  if (openField != null && openField == openKey) return true;
  final clientId = _pushField(data, const ["client_id", "clientId"]);
  final threadId = _pushField(data, const ["thread_id", "threadId", "trainer_id", "trainerId", "coach_id", "coachId"]);
  if (clientId != null && openKey == clientId) return true;
  if (threadId != null && (openKey == threadId || openKey == "staff:$threadId")) return true;
  final coachKey = _pushField(data, const ["coach_key", "coachKey"]);
  if (clientId != null && coachKey != null && openKey == ownerUnreadKey(clientId, coachKey)) return true;
  return false;
}

/// What happens when a realtime message event arrives.
///
/// A missing client record used to throw on `state[clientId]!` inside the
/// callback, and that error was only printed. [recordLoaded] false reloads
/// instead. A throw from [patch] is logged and reloads too.
Future<void> deliverRealtimeMessage({
  required String clientId,
  required bool recordLoaded,
  required Future<void> Function() patch,
  required Future<void> Function() reload,
  required void Function(Object error) log,
}) async {
  try {
    if (!recordLoaded) {
      log(StateError("no client record for $clientId"));
      await reload();
      return;
    }
    await patch();
  } catch (error) {
    log(error);
    await reload();
  }
}

/// Loads messages on resume and, while the app is in front, on a timer.
///
/// Resume always reads the whole table. The timer asks only for rows newer
/// than the latest one already held, and does nothing while paused.
class LiveMessageController {
  LiveMessageController({
    required this.loadAll,
    required this.loadSince,
    required this.onLoaded,
    required this.isResumed,
    required this.hasSession,
    required this.announcementsArmed,
    required this.markArmed,
    this.latestHeldAt,
    this.interval = const Duration(seconds: 30),
    this.log = _logNothing,
  });

  final Future<Map<String, List<CommMessage>>> Function() loadAll;
  final Future<Map<String, List<CommMessage>>> Function(DateTime since) loadSince;
  final void Function(Map<String, List<CommMessage>> loaded, {required bool announce}) onLoaded;
  final bool Function() isResumed;
  final bool Function() hasSession;
  final bool Function() announcementsArmed;
  final void Function() markArmed;
  final DateTime? Function()? latestHeldAt;
  final Duration interval;
  final void Function(Object error) log;

  Timer? _timer;
  Future<void>? _inflight;
  bool _again = false;

  void start() {
    _timer?.cancel();
    _timer = Timer.periodic(interval, (_) => tick());
  }

  void pause() {
    _timer?.cancel();
    _timer = null;
  }

  /// Foreground again: read everything now, then keep the timer going.
  void onResume() {
    unawaited(reload());
    start();
  }

  void tick() {
    if (!isResumed()) return;
    unawaited(reload(incremental: true));
  }

  void dispose() => pause();

  Future<void> reload({bool incremental = false}) {
    final running = _inflight;
    if (running != null) {
      _again = true;
      return running;
    }
    final run = _reload(incremental: incremental);
    _inflight = run.whenComplete(() {
      _inflight = null;
      if (_again) {
        _again = false;
        unawaited(reload(incremental: incremental));
      }
    });
    return _inflight!;
  }

  Future<void> _reload({required bool incremental}) async {
    if (!hasSession()) return;
    try {
      final since = incremental ? latestHeldAt?.call() : null;
      final loaded = since == null ? await loadAll() : await loadSince(since);
      final announce = announcementsArmed();
      onLoaded(loaded, announce: announce);
      markArmed();
    } catch (error) {
      log(error);
    }
  }
}

void _logNothing(Object _) {}
