import "dart:async";

import "package:flutter/material.dart";
import "package:flutter_riverpod/flutter_riverpod.dart";
import "package:lucide_flutter/lucide_flutter.dart";
import "package:shared_preferences/shared_preferences.dart";
import "package:supabase_flutter/supabase_flutter.dart";
import "../../../core/notifications/push_prompt.dart";
import "../../../core/chat/chat_formatting.dart";
import "../../../core/chat/live_messages.dart";
import "../../../core/chat/message_sync.dart";
import "../../../core/chat/unread_chat.dart";
import "../../../core/navigation/local_back_stack.dart";
import "../../../core/supabase/supabase_service.dart";
import "../../../core/theme/app_colors.dart";
import "../../../core/chat/chat_entry.dart";
import "../../../core/chat/coach_thread_scope.dart";
import "../../../core/chat/owner_inbox.dart";
import "../../../core/widgets/owner_chat_list.dart";
import "../../../core/utils/chat_channels.dart";
import "../../../core/utils/sms_delivery.dart";
import "../../../data/providers/coach_permissions_provider.dart";
import "../../../core/widgets/chat_gate.dart";
import "coach_message_bubble.dart";
import "../../../core/utils/coach_names.dart";
import "../../../core/utils/date_utils.dart";
import "../../../core/utils/notification_triggers.dart";
import "../../../core/widgets/send_via_chips.dart";
import "../../../core/widgets/widgets.dart";
import "../../../data/models/client_info.dart";
import "../../../data/models/client_record.dart";
import "../../../data/models/comm_message.dart";
import "../../../data/models/roster_client.dart";
import "../../../data/models/squad.dart";
import "../../../data/providers/platform_settings_provider.dart";
import "../../../data/providers/client_providers.dart";
import "../../../data/providers/trainer_providers.dart";
import "../shell/trainer_shell_state.dart";
import "../../client/squad/squad_chat_tab.dart";
import "broadcast_screen.dart";
import "team_chat_screen.dart";
import "../../../core/privacy/client_email_privacy.dart";

/// Set from a client's quick action so Chat opens that thread.
class CoachChatOpenRequest extends Notifier<String?> {
  @override
  String? build() => null;

  void open(String clientId) => state = clientId;

  void clear() {
    if (state != null) state = null;
  }
}

final coachChatOpenRequestProvider =
    NotifierProvider<CoachChatOpenRequest, String?>(CoachChatOpenRequest.new);

/// Opens a staff-to-staff thread on top of Chat. Null means the chat list.
class PendingTeamChat extends Notifier<String?> {
  @override
  String? build() => null;

  void open(String? key) => state = key ?? "";

  void clear() {
    if (state != null) state = null;
  }
}

final pendingTeamChatProvider = NotifierProvider<PendingTeamChat, String?>(PendingTeamChat.new);

/// The three things the Chat tab can be showing.
enum _ChatView { list, thread, picker, broadcast, squad }

const _prefRecipientKey = "coach_chat_client_id";
const _prefChannelKey = "coach_chat_channel";
const _prefChannelMarkerKey = "coach_chat_channel_default";

/// Mirrors the client-side chat_screen.dart's redesign, reversed: the coach
/// picks a client (searchable, from their scoped roster) instead of a
/// coach/business, then gets the same message-bubble conversation UI. Same
/// two-state shape: a one-time "who are you messaging" setup (remembered
/// per-device), then a normal chat thread with a slim context bar, a
/// pinned composer, and a "Change" flow to switch clients. Still a
/// timestamped log, not a live socket — every send is a real, persisted
/// client_records write.
class CoachChatScreen extends ConsumerStatefulWidget {
  const CoachChatScreen({super.key});

  @override
  ConsumerState<CoachChatScreen> createState() => _CoachChatScreenState();
}

class _CoachChatScreenState extends ConsumerState<CoachChatScreen> {
  final _msgController = TextEditingController();
  final _msgFocus = FocusNode();
  final _scrollController = ScrollController();
  bool _prefsLoaded = false;
  String? _recipientId;

  /// Which ways this coach's messages go out. Never empty — the picker
  /// won't allow it, so a thread always has somewhere to send.
  Set<ChatChannel> _channels = defaultChatChannels;

  /// Whether a client has been picked. The channels always have a value, so
  /// the recipient is the only thing that gates the picker.
  bool get _isSetUp => _recipientId != null;

  /// Which of the three views is showing. Chat opens on the recents list
  /// (like every messaging app), a thread is pushed on top of it, and the
  /// picker is only reached deliberately via "New message".
  _ChatView _view = _ChatView.list;
  MorphOrigin? _chatOrigin;
  String? _chatMorphSig;
  final Set<String> _pendingIds = {};
  String? _messageSyncKey;
  void Function()? _surfaceReload;

  /// True while this thread is sitting on the newest message. A reply that
  /// arrives then — from the app or by text — is scrolled into view.
  bool _pinnedToLatest = true;
  bool _movingToLatest = false;

  /// Text outcomes for messages staff chose to also text, so the sender
  /// sees when a text was skipped and, on the latest outgoing text, whether
  /// the carrier delivered it.
  final Map<String, ChatSmsRow> _smsRows = {};
  final Set<String> _smsAsked = {};
  List<String> _openSmsIds = const [];
  String? _smsTail;
  bool _smsRefreshQueued = false;
  Timer? _smsPoll;

  /// Owner list: which coach's threads are showing, and the open thread.
  String _ownerFilter = kOwnerFilterAll;

  /// Squad open from the Squad chats filter. Staff view it read-only.
  String? _openSquadId;

  /// Coach (non-owner) list filter: 0 = everything, 1 = Staff Chat only
  /// (staff-to-staff threads). U3: Staff Chat is a filter, not a tab.
  int _coachFilter = 0;
  String _ownerQuery = "";
  String? _ownerCoachKey;

  /// Coaches / owner / ONE Fitness Marketplace, and the staff messages
  /// involving this person, so teammates sit in the same list as clients.
  List<Map<String, dynamic>> _staff = [];
  List<Map<String, dynamic>> _staffMessages = [];
  RealtimeChannel? _staffChannel;

  /// Empty before sign-in, and in a widget test that never starts Supabase.
  /// The shell keeps this page mounted behind the one on screen, so a
  /// missing client must not take the other pages down with it.
  String get _me {
    try {
      return SupabaseService.currentUser?.id ?? "";
    } catch (_) {
      return "";
    }
  }

  @override
  void initState() {
    super.initState();
    _scrollController.addListener(_noteScrollAnchor);
    _loadPrefs();
    _loadStaff();
    _surfaceReload = () {
      if (mounted) unawaited(_loadStaff());
    };
    registerMessageSurface(_surfaceReload!);
    // The trainer shell builds this page even when another tab is showing.
    // A test, or a moment before sign-in finishes, has no live client yet.
    // The thread still opens; the live staff list starts once the client is up.
    try {
      _staffChannel = SupabaseService.client
          .channel("coach_chat_staff_live")
          .onPostgresChanges(
            event: PostgresChangeEvent.all,
            schema: "public",
            table: "staff_messages",
            callback: (_) => _loadStaff(),
          )
          .subscribe();
    } catch (_) {
      _staffChannel = null;
    }
  }

  Future<void> _loadStaff() async {
    try {
      final loaded = await Future.wait([
        SupabaseService.loadStaffDirectory(),
        SupabaseService.loadStaffMessages(),
      ]);
      final people = loaded[0];
      final msgs = loaded[1];
      if (mounted) {
        setState(() {
          _staff = people;
          _staffMessages = msgs;
        });
      }
    } catch (_) {}
  }

  bool get _iAmOwner => _staff.any((p) => p["id"] == _me && p["role"] == "owner");

  Set<String> _ownerIds() => {
        if (_me.isNotEmpty) _me,
        for (final person in _staff)
          if (person["role"] == "owner" && person["id"] is String) person["id"] as String,
      };

  String _coachLabel(String coachKey) {
    if (coachKey == kOwnerBusinessKey) return kOneFitnessLabel;
    final matches = ref.read(trainersProvider).where((t) => t.id == coachKey);
    if (matches.isEmpty) return coachPublicName();
    return matches.first.displayTitle;
  }

  /// Teammates other than me, plus the business contact.
  /// Chat history walks this full list, so a past direct thread with the
  /// owner still appears when it has messages.
  List<Map<String, dynamic>> get _teammates => [
        {"id": "market", "name": kMarketplaceName, "role": "market"},
        ...(_staff.where((p) => p["id"] != _me).toList()
          ..sort((a, b) => ((a["name"] as String?) ?? "").compareTo((b["name"] as String?) ?? ""))),
      ];

  /// "Who are you messaging?" — same people, minus the owner tile for a coach.
  List<Map<String, dynamic>> get _newChatTeammates =>
      staffNewChatChoices(_teammates, viewerIsOwner: _iAmOwner);

  List<ChatConversation> _staffConversations(Set<String> unreadKeys) {
    final out = <ChatConversation>[];
    for (final t in _teammates) {
      final key = t["id"] as String;
      final thread = staffThreadMessages(
        key: key,
        me: _me,
        viewerIsOwner: _iAmOwner,
        messages: _staffMessages,
      );
      if (thread.isEmpty) continue;
      final last = thread.last;
      out.add(ChatConversation(
        id: "staff:$key",
        name: staffLabel(t),
        preview: stripChatFormatting(last["body"] as String? ?? ""),
        at: DateTime.tryParse(last["created_at"]?.toString() ?? "")?.toLocal() ?? DateTime.fromMillisecondsSinceEpoch(0),
        outgoing: last["sender_id"] == _me,
        unread: unreadKeys.contains("staff:$key"),
      ));
    }
    return out;
  }

  String _staffName(String? id) {
    for (final p in _staff) {
      if (p["id"] == id) return staffLabel(p);
    }
    return "Teammate";
  }

  /// Owner only: every coach <-> coach conversation, read-only. (RLS already
  /// hides these from coaches; this just lists them for the owner.)
  List<ChatConversation> _pairConversations() {
    if (!_iAmOwner) return const [];
    final groups = <String, List<Map<String, dynamic>>>{};
    for (final m in _staffMessages) {
      final a = m["sender_id"] as String?;
      final b = m["recipient_id"] as String?;
      if (a == null || b == null || a == _me || b == _me) continue;
      final ids = [a, b]..sort();
      groups.putIfAbsent("${ids[0]}:${ids[1]}", () => []).add(m);
    }
    return [
      for (final e in groups.entries)
        ChatConversation(
          id: "pair:${e.key}",
          name: e.key.split(":").map(_staffName).join(" ↔ "),
          preview: stripChatFormatting(e.value.last["body"] as String? ?? ""),
          at: DateTime.tryParse(e.value.last["created_at"]?.toString() ?? "")?.toLocal() ?? DateTime.fromMillisecondsSinceEpoch(0),
        ),
    ];
  }

  void _openPair(String pairKey) {
    final ids = pairKey.split(":");
    final msgs = _staffMessages
        .where((m) => ids.contains(m["sender_id"]) && ids.contains(m["recipient_id"]) && m["sender_id"] != m["recipient_id"])
        .toList();
    Navigator.of(context).push(MaterialPageRoute<void>(
      builder: (_) => Scaffold(
        backgroundColor: AppColors.bg,
        appBar: AppBar(
          backgroundColor: AppColors.bg,
          title: Text(ids.map(_staffName).join(" ↔ "), style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w800)),
        ),
        body: msgs.isEmpty
            ? const SizedBox.shrink()
            : ListView(
                keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
                padding: const EdgeInsets.all(16),
                children: [
                  Padding(
                    padding: const EdgeInsets.only(bottom: 10),
                    child: Text("Read-only — you're viewing this as the owner.", style: TextStyle(fontSize: 11, color: AppColors.mute)),
                  ),
                  for (final m in msgs)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 8),
                      child: ChatMessageHoldTarget(
                        copyText: m["body"] as String? ?? "",
                        child: AppCard(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(_staffName(m["sender_id"] as String?), style: TextStyle(fontSize: 11, fontWeight: FontWeight.w800, color: AppColors.gold)),
                              const SizedBox(height: 3),
                              FormattedChatText(m["body"] as String? ?? "", style: const TextStyle(fontSize: 14)),
                            ],
                          ),
                        ),
                      ),
                    ),
                ],
              ),
      ),
    ));
  }

  void _openStaffChat(String key, Set<ChatChannel> channels) {
    Navigator.of(context)
        .push(MaterialPageRoute<void>(
          builder: (_) => Scaffold(
            backgroundColor: AppColors.bg,
            body: SafeArea(child: TeamChatScreen(initialKey: key, initialChannels: channels)),
          ),
        ))
        .then((_) {
          _loadStaff();
          ref.read(unreadChatKeysProvider.notifier).refresh();
        });
  }

  /// Asks again while a 1:1 thread is on screen. The list, squad chat, and
  /// staff chat do not poll. A repeating timer is not started until a
  /// thread is open, so the rest of the shell can settle.
  void _syncSmsPoll() {
    if (_view != _ChatView.thread) {
      _smsPoll?.cancel();
      _smsPoll = null;
      return;
    }
    _smsPoll ??= Timer.periodic(const Duration(seconds: 15), (_) {
      if (!mounted || _view != _ChatView.thread || _openSmsIds.isEmpty) return;
      unawaited(_refreshSmsOutcomes(List<String>.from(_openSmsIds), force: true));
    });
  }

  @override
  void dispose() {
    _smsPoll?.cancel();
    final reload = _surfaceReload;
    if (reload != null) unregisterMessageSurface(reload);
    OpenChatThread.shellKey = null;
    final sc = _staffChannel;
    if (sc != null) {
      try {
        SupabaseService.client.removeChannel(sc);
      } catch (_) {}
    }
    _msgController.dispose();
    _msgFocus.dispose();
    _scrollController.dispose();
    super.dispose();
  }

  Future<void> _loadPrefs() async {
    SharedPreferences prefs;
    try {
      prefs = await SharedPreferences.getInstance();
    } catch (_) {
      if (mounted) setState(() => _prefsLoaded = true);
      return;
    }
    final savedRecipient = prefs.getString(_prefRecipientKey);
    // Values written by an older build come through the legacy spellings,
    // so a coach's remembered choice survives the update.
    final resolved = resolveSavedChatChannels(
      prefs.getString(_prefChannelKey),
      prefs.getString(_prefChannelMarkerKey),
    );
    if (resolved.writeBack) {
      await Future.wait([
        prefs.setString(_prefChannelKey, encodeChannels(resolved.channels)),
        prefs.setString(_prefChannelMarkerKey, chatChannelDefaultMarker),
      ]);
    }
    if (!mounted) return;
    setState(() {
      _recipientId = savedRecipient;
      _channels = resolved.channels;
      _prefsLoaded = true;
    });
    if (_isSetUp) {
      _markThreadRead(_recipientId!);
      _pinnedToLatest = true;
      _revealLatest();
    }
  }

  /// The channels this person may actually use. A coach without "Text
  /// clients" can still message in the app, so SMS is dropped and the chat
  /// stays on In app (and Email, if picked). The server drops it too.
  Set<ChatChannel> _allowedChannels(Set<ChatChannel> channels) {
    if (ref.read(coachCanProvider(CoachPermission.sendTexts))) return channels;
    final next = {...channels}..remove(ChatChannel.sms);
    return next.isEmpty ? {ChatChannel.inapp} : next;
  }

  Future<void> _confirmSetup(String recipientId, Set<ChatChannel> channels) async {
    channels = _allowedChannels(channels);
    // A teammate (coach / owner / business) rather than a client.
    if (recipientId.startsWith("staff:")) {
      setState(() => _view = _ChatView.list);
      _openStaffChat(recipientId.substring(6), channels);
      return;
    }
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_prefRecipientKey, recipientId);
    await prefs.setString(_prefChannelKey, encodeChannels(channels));
    await prefs.setString(_prefChannelMarkerKey, chatChannelDefaultMarker);
    if (!mounted) return;
    setState(() {
      _recipientId = recipientId;
      _channels = channels;
      // Without this the picker just re-rendered itself: confirming set the
      // recipient but left the view on `picker`, so "Start chat" looked
      // like it did nothing.
      _view = _ChatView.thread;
    });
    _markThreadRead(recipientId);
    _pinnedToLatest = true;
    _revealLatest();
  }

  void _noteScrollAnchor() {
    if (_movingToLatest || !_scrollController.hasClients) return;
    final position = _scrollController.position;
    _pinnedToLatest = threadIsPinnedToLatest(
      hasScroll: true,
      pixels: position.pixels,
      maxScrollExtent: position.maxScrollExtent,
    );
  }

  void _revealLatest() {
    if (!_pinnedToLatest) return;
    WidgetsBinding.instance.addPostFrameCallback((_) => _jumpToLatest());
  }

  void _jumpToLatest([int attempt = 0]) {
    if (!mounted || !_pinnedToLatest) return;
    if (!_scrollController.hasClients) {
      if (attempt >= 3) return;
      WidgetsBinding.instance.addPostFrameCallback((_) => _jumpToLatest(attempt + 1));
      return;
    }
    _movingToLatest = true;
    _scrollToBottom(animate: false);
    _movingToLatest = false;
    _pinnedToLatest = true;
    // The new row can finish laying out on the next frame. Jump again so it
    // is not left just below the fold.
    if (attempt == 0) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _jumpToLatest(1));
    }
  }

  Future<void> _reloadMessages() => requestMessageRefresh();

  void _revealIfClientThreadGrew(
    Map<String, ClientRecord>? previous,
    Map<String, ClientRecord> next, {
    required String? trainerAuth,
    required bool isOwner,
  }) {
    if (_view != _ChatView.thread || _recipientId == null) return;
    final id = _recipientId!;
    final oldId = newestMessageId(_visibleThread(previous?[id]?.comms ?? const [], trainerAuth: trainerAuth, isOwner: isOwner));
    final newId = newestMessageId(_visibleThread(next[id]?.comms ?? const [], trainerAuth: trainerAuth, isOwner: isOwner));
    if (newId != null && newId != oldId) _revealLatest();
  }

  List<CommMessage> _visibleThread(
    List<CommMessage> comms, {
    required String? trainerAuth,
    required bool isOwner,
  }) {
    if (isOwner) {
      return messagesForOwnerThread(comms, coachKey: _ownerCoachKey ?? kOwnerBusinessKey, ownerIds: _ownerIds());
    }
    return comms.where((m) => staffSeesMessage(m, isOwner: false, trainerAuth: trainerAuth)).toList();
  }

  /// Marks a client's unread messages read the moment the coach actually
  /// views that thread — on first opening it and on every "Change" back
  /// into it (including a remembered thread reopened via SharedPreferences)
  /// — mirrors the old _CoachCompose.initState's read-receipt behavior.
  void _markThreadRead(String clientId) {
    // Per-person read marks (thread_reads): opening a thread clears it for
    // this staff member only, never for the owner or another coach.
    SupabaseService.markChatRead(clientId);
    ref.read(unreadChatKeysProvider.notifier).clear(clientId);
  }

  /// The owner opened one thread. Other threads with that client stay unread.
  void _markOwnerThreadRead(String clientId, String coachKey) {
    final key = ownerUnreadKey(clientId, coachKey);
    SupabaseService.markChatRead(key);
    ref.read(unreadChatKeysProvider.notifier).clear(key);
  }

  void _scrollToBottom({bool animate = true}) {
    if (!_scrollController.hasClients) return;
    final target = _scrollController.position.maxScrollExtent;
    if (animate) {
      _scrollController.animateTo(target, duration: const Duration(milliseconds: 260), curve: Curves.easeOut);
    } else {
      _scrollController.jumpTo(target);
    }
  }

  Future<void> _openChangeSheet(List<ClientInfo> roster, BuildContext source) {
    return showMorphSheet(
      context: source,
      background: AppColors.card,
      builder: (ctx) => _RecipientSetup(
          roster: roster,
          viewerIsOwner: ref.read(trainerAuthProvider) == "owner",
          staff: _newChatTeammates,
          initialRecipientId: _recipientId,
          initialChannels: _allowedChannels(_channels),
          allowTexts: ref.read(coachCanProvider(CoachPermission.sendTexts)),
          confirmLabel: "Save",
          onCancel: () => Navigator.of(ctx).pop(),
          onConfirm: (recipientId, channels) {
            Navigator.of(ctx).pop();
            _confirmSetup(recipientId, channels);
          },
        ),
    );
  }

  Future<void> _send({
    required ClientInfo client,
    required PlatformSettings settings,
    required Set<ChatChannel> channels,
    required String? trainerAuth,
  }) async {
    var deliver = channelsSavedOnTheMessage(channels);
    if (deliver.contains(ChatChannel.sms)) {
      final agreed = await ensureSmsConsent(context);
      if (!agreed) deliver = {...deliver}..remove(ChatChannel.sms);
    }
    if (deliver.isEmpty) deliver = {ChatChannel.inapp};
    final typed = _msgController.text.trim();
    if (typed.isEmpty) return;
    // Clients only ever see the coach name ("Coach Chris"), never the legal
    // name. An owner writing from the owner account goes out as the business.
    final isOwnerSend = trainerAuth == "owner";
    final sender = ref.read(trainersProvider).where((t) => t.id == trainerAuth);
    final from = isOwnerSend
        ? kMarketplaceName
        : (sender.isNotEmpty ? sender.first.displayTitle : kMarketplaceName);
    final replyCoach = _ownerCoachKey;
    final intoCoachThread = isOwnerSend && replyCoach != null && replyCoach != kOwnerBusinessKey;
    final text = prefixMessage(from, typed);
    // Optimistic bubble under a temporary id; the server returns the real
    // row, and is where the content filter and block rules are applied.
    final tempId = DateTime.now().microsecondsSinceEpoch.toString();
    final pending = CommMessage(
      id: tempId,
      who: "trainer",
      text: text,
      at: stamp(),
      trainerId: intoCoachThread ? replyCoach : (isOwnerSend ? null : trainerAuth),
      routedTo: isOwnerSend && !intoCoachThread ? kOwnerBusinessKey : null,
      readByCoach: true,
      channel: encodeChannels(deliver),
      createdAt: DateTime.now(),
    );
    _msgController.clear();
    setState(() => _pendingIds.add(tempId));
    _pinnedToLatest = true;
    ref.read(trainerClientRecordsProvider.notifier).update(client.id, (r) => r.copyWith(comms: [pending, ...r.comms]));
    _revealLatest();
    try {
      final saved = await SupabaseService.sendMessage(
        clientId: client.id,
        trainerId: trainerAuth,
        who: "trainer",
        text: text,
        channel: encodeChannels(deliver),
        threadTrainerId: intoCoachThread ? replyCoach : null,
      );
      ref.read(trainerClientRecordsProvider.notifier).update(
            client.id,
            (r) => r.copyWith(comms: r.comms.map((c) => c.id == tempId ? saved : c).toList()),
          );
      if (deliver.contains(ChatChannel.sms)) {
        // The text is decided a moment later on the server; look again then.
        Future<void>.delayed(const Duration(seconds: 4), () => _refreshSmsOutcomes([saved.id], force: true));
      }
      // The push is what In app means in practice — the message is in the
      // thread either way. `sms: false` because SMS is a channel of its
      // own here; letting the push text them too would double-send to a
      // coach who picked both.
      if (deliver.contains(ChatChannel.inapp)) {
        notifyPush(
          profileId: client.id,
          title: "New message from $from",
          body: chatOutboundPlainText(text),
          data: notificationFields("chat", {
            "thread_id": isOwnerSend ? (replyCoach ?? "business") : trainerAuth,
            "message_id": saved.id,
          }),
        );
      }
    } catch (e) {
      ref.read(trainerClientRecordsProvider.notifier).update(
            client.id,
            (r) => r.copyWith(comms: r.comms.where((c) => c.id != tempId).toList()),
          );
      if (mounted) {
        // Keep the text so it only needs rewording, and say why it bounced.
        _msgController.value = TextEditingValue(
          text: text,
          selection: TextSelection.collapsed(offset: text.length),
        );
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text("That message didn't send. Check your connection and try again."),
            duration: Duration(seconds: 5),
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _pendingIds.remove(tempId));
    }
    if (channels.contains(ChatChannel.email)) {
      SupabaseService.sendEmail(
        profileId: client.id,
        subject: "New message from $from — ${settings.businessName}",
        text: chatOutboundPlainText(text),
      ).catchError((Object e) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text("The email didn't send. The message in the app is still there.")),
          );
        }
      });
    }
  }

  /// Clients this coach has actually exchanged messages with, newest first.
  /// Built from the same trainer-scoped filter the thread itself uses, so a
  /// coach never sees a conversation in the list they can't then open.
  List<ChatConversation> _recentConversations(
    List<ClientInfo> roster,
    Map<String, ClientRecord> records,
    String? trainerAuth,
    bool isOwner,
    Set<String> unreadKeys,
  ) {
    final out = <ChatConversation>[];
    for (final c in roster) {
      final comms = records[c.id]?.comms ?? const <CommMessage>[];
      final mine = comms.where((m) => staffSeesMessage(m, isOwner: isOwner, trainerAuth: trainerAuth)).toList();
      if (mine.isEmpty) continue;
      mine.sort((a, b) => b.sentAt.compareTo(a.sentAt));
      final last = mine.first;
      out.add(ChatConversation(
        id: c.id,
        name: c.name,
        photo: c.photo,
        preview: stripChatFormatting(last.text),
        at: last.sentAt,
        outgoing: last.who == "trainer",
        // Unread comes from this coach's own read marks (thread_reads).
        unread: unreadKeys.contains(c.id),
      ));
    }
    out.sort((a, b) => b.at.compareTo(a.at));
    return out;
  }

  List<OwnerInboxRow> _teamRows(Set<String> unreadKeys) {
    final rows = <OwnerInboxRow>[];
    for (final conversation in [..._staffConversations(unreadKeys), ..._pairConversations()]) {
      rows.add(OwnerInboxRow(
        id: conversation.id,
        clientId: null,
        coachKey: _teamCoachKey(conversation.id),
        title: conversation.name,
        coachLabel: kTeamChatLabel,
        preview: conversation.preview,
        at: conversation.at,
        unread: conversation.unread,
        outgoing: conversation.outgoing,
        team: true,
        participantIds: _teamParticipants(conversation.id),
      ));
    }
    return rows;
  }

  String _teamCoachKey(String id) {
    if (id == "staff:market") return kOwnerBusinessKey;
    if (id.startsWith("staff:")) return id.substring("staff:".length);
    return id;
  }

  List<RosterClient> _squadMembers(Squad squad, List<ClientInfo> roster) {
    return [
      for (final id in squad.memberIds) _rosterClient(id, roster),
    ];
  }

  RosterClient _rosterClient(String id, List<ClientInfo> roster) {
    for (final client in roster) {
      if (client.id != id) continue;
      return RosterClient(
        id: client.id,
        name: client.name,
        email: client.email,
        phone: client.phone,
        photo: client.photo,
      );
    }
    return RosterClient(id: id, name: "Member");
  }

  Set<String> _teamParticipants(String id) {
    if (id == "staff:market") return const {};
    if (id.startsWith("staff:")) return {id.substring("staff:".length)};
    if (id.startsWith("pair:")) {
      final parts = id.substring("pair:".length).split(":");
      return parts.where((part) => part.isNotEmpty).toSet();
    }
    return const {};
  }

  @override
  Widget build(BuildContext context) {
    _syncSmsPoll();
    ref.listen<String?>(pendingTeamChatProvider, (previous, next) {
      if (next == null) return;
      final key = next;
      ref.read(pendingTeamChatProvider.notifier).clear();
      if (key.isEmpty) return;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        _openStaffChat(key, defaultChatChannels);
      });
    });
    ref.listen<String?>(coachChatOpenRequestProvider, (previous, next) {
      if (next == null) return;
      final owner = ref.read(trainerAuthProvider) == "owner";
      var coachKey = kOwnerBusinessKey;
      if (owner) {
        final comms = ref.read(trainerClientRecordsProvider)[next]?.comms ?? const <CommMessage>[];
        final ownerIds = _ownerIds();
        DateTime? latest;
        for (final message in comms) {
          if (latest != null && !message.sentAt.isAfter(latest)) continue;
          latest = message.sentAt;
          coachKey = ownerThreadCoachKey(message, ownerIds);
        }
      }
      setState(() {
        _recipientId = next;
        _ownerCoachKey = owner ? coachKey : null;
        _view = _ChatView.thread;
        _prefsLoaded = true;
      });
      _pinnedToLatest = true;
      _revealLatest();
      if (owner) {
        _markOwnerThreadRead(next, coachKey);
      } else {
        _markThreadRead(next);
      }
      ref.read(coachChatOpenRequestProvider.notifier).clear();
    });
    // Rebuild when the owner changes "Text clients" for this coach.
    ref.watch(coachCanProvider(CoachPermission.sendTexts));
    return ChatEntryGate(child: _buildChat(context));
  }

  void _syncLiveChat({required bool showingChat, required bool isOwner}) {
    final open = showingChat && _view == _ChatView.thread && _recipientId != null;
    OpenChatThread.shellKey = open
        ? (isOwner ? ownerUnreadKey(_recipientId!, _ownerCoachKey ?? kOwnerBusinessKey) : _recipientId)
        : null;
    final wantsReload = showingChat && (_view == _ChatView.list || _view == _ChatView.thread);
    final syncKey = wantsReload ? "${_view.name}|${_recipientId ?? ""}|${_ownerCoachKey ?? ""}" : "";
    if (!wantsReload) {
      _messageSyncKey = null;
      return;
    }
    if (_messageSyncKey == syncKey) return;
    _messageSyncKey = syncKey;
    unawaited(requestMessageRefresh());
  }

  Widget _buildChat(BuildContext context) {
    final trainerAuth = ref.watch(trainerAuthProvider);
    final isOwner = trainerAuth == "owner";
    ref.listen<Map<String, ClientRecord>>(trainerClientRecordsProvider, (previous, next) {
      _revealIfClientThreadGrew(previous, next, trainerAuth: trainerAuth, isOwner: isOwner);
    });
    _syncLiveChat(showingChat: ref.watch(trainerModeProvider) == "chat", isOwner: isOwner);
    if (!_prefsLoaded) {
      return const ChatLoading();
    }

    final roster = ref.watch(trainerRosterProvider);
    final records = ref.watch(trainerClientRecordsProvider);
    final unreadKeys = ref.watch(unreadChatKeysProvider);
    final settings = ref.watch(platformSettingsProvider);

    final selectedMatches = roster.where((c) => c.id == _recipientId);
    final morphSig = "${_view.name}|${_recipientId ?? ""}|${_openSquadId ?? ""}";
    if (morphSig != _chatMorphSig) {
      _chatMorphSig = morphSig;
      final armed = MorphFlights.takeArmed();
      if (armed != null) _chatOrigin = armed;
    }
    Widget? opened;

    if (_view == _ChatView.picker || (_view == _ChatView.thread && (!_isSetUp || selectedMatches.isEmpty))) {
      opened = LocalBackScope(
        isOpen: true,
        onBack: () => setState(() => _view = _ChatView.list),
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: _RecipientSetup(
            roster: roster,
            viewerIsOwner: ref.read(trainerAuthProvider) == "owner",
            staff: _newChatTeammates,
            initialRecipientId: _recipientId,
            initialChannels: _allowedChannels(_channels),
            allowTexts: ref.read(coachCanProvider(CoachPermission.sendTexts)),
            confirmLabel: "Start chat",
            onConfirm: _confirmSetup,
          ),
        ),
      );
    }

    if (opened == null && _view == _ChatView.broadcast) {
      opened = LocalBackScope(
        isOpen: true,
        onBack: () => setState(() => _view = _ChatView.list),
        child: const BroadcastScreen(),
      );
    }

    if (opened == null && _view == _ChatView.squad && isOwner) {
      final squads = ref.watch(squadsProvider);
      final matches = squads.where((s) => s.id == _openSquadId);
      opened = LocalBackScope(
        isOpen: true,
        onBack: () => setState(() {
          _view = _ChatView.list;
          _openSquadId = null;
        }),
        child: matches.isEmpty
            ? Center(
                child: Padding(
                  padding: const EdgeInsets.all(24),
                  child: Text(
                    "That squad chat is no longer available.",
                    textAlign: TextAlign.center,
                    style: TextStyle(fontSize: 13, color: AppColors.mute, height: 1.5),
                  ),
                ),
              )
            : Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
                    child: Text(
                      matches.first.displayName,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontSize: 16, fontWeight: FontWeight.w800, color: AppColors.txt),
                    ),
                  ),
                  Expanded(
                    child: SquadChatTab(
                      squad: matches.first,
                      members: _squadMembers(matches.first, roster),
                      readOnly: true,
                    ),
                  ),
                ],
              ),
      );
    }

    Widget ownerInbox() {
      final trainers = ref.watch(trainersProvider);
      final squads = ref.watch(squadsProvider);
      final threads = ownerClientThreads(
        roster: roster,
        commsByClient: {for (final entry in records.entries) entry.key: entry.value.comms},
        coaches: trainers,
        ownerIds: _ownerIds(),
        unreadKeys: unreadKeys,
      );
      final team = _teamRows(unreadKeys);
      final visible = filterOwnerInbox(
        [...threads, ...team, ...ownerSquadThreads(squads)]..sort((a, b) => b.at.compareTo(a.at)),
        coachKey: _ownerFilter,
        query: _ownerQuery,
      );
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (settings.supportPhone.trim().isNotEmpty)
            const Padding(
              padding: EdgeInsets.fromLTRB(16, 12, 16, 0),
              child: Align(alignment: Alignment.centerLeft, child: CallGymButton()),
            ),
          Expanded(
            child: OwnerChatList(
              rows: visible,
              filters: ownerCoachFilters(trainers),
              selectedKey: _ownerFilter,
              query: _ownerQuery,
              onFilter: (key) => setState(() => _ownerFilter = key),
              onQuery: (value) => setState(() => _ownerQuery = value),
              emptyText: _ownerQuery.trim().isEmpty && _ownerFilter == kOwnerFilterAll
                  ? "No conversations yet. Start one with a client below — everything you send is timestamped and logged."
                  : "No conversations match.",
              onRefresh: _reloadMessages,
              onOpen: (id) {
                if (id.startsWith("squad:")) {
                  setState(() {
                    _openSquadId = id.substring("squad:".length);
                    _view = _ChatView.squad;
                  });
                  return;
                }
                if (id.startsWith("pair:")) {
                  _openPair(id.substring(5));
                  return;
                }
                if (id.startsWith("staff:")) {
                  SupabaseService.markChatRead(id);
                  ref.read(unreadChatKeysProvider.notifier).clear(id);
                  _openStaffChat(id.substring(6), _channels);
                  return;
                }
                final parsed = parseOwnerThreadId(id);
                if (parsed == null) return;
                setState(() {
                  _recipientId = parsed.clientId;
                  _ownerCoachKey = parsed.coachKey;
                  _view = _ChatView.thread;
                });
                _markOwnerThreadRead(parsed.clientId, parsed.coachKey);
                _pinnedToLatest = true;
                _revealLatest();
              },
              onNewChat: () => setState(() => _view = _ChatView.picker),
              onNewBroadcast: () => setState(() => _view = _ChatView.broadcast),
            ),
          ),
        ],
      );
    }

    Widget coachInbox() {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (settings.supportPhone.trim().isNotEmpty)
            const Padding(
              padding: EdgeInsets.fromLTRB(16, 12, 16, 0),
              child: Align(alignment: Alignment.centerLeft, child: CallGymButton()),
            ),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
            child: SegmentedToggle(
              key: const Key("coach-chat-filter"),
              labels: const ["All chats", kTeamChatLabel],
              index: _coachFilter,
              onChanged: (i) => setState(() => _coachFilter = i),
            ),
          ),
          Expanded(
            child: ConversationList(
              onRefresh: _reloadMessages,
              conversations: [
                if (_coachFilter == 0) ..._recentConversations(roster, records, trainerAuth, isOwner, unreadKeys),
                ..._staffConversations(unreadKeys),
                ..._pairConversations(),
              ]..sort((a, b) => b.at.compareTo(a.at)),
              emptyText: _coachFilter == 1
                  ? "No staff chats yet. Start one with New message below."
                  : "No conversations yet. Start one with a client below — everything you send is timestamped and logged.",
              onOpen: (clientId) {
                if (clientId.startsWith("pair:")) {
                  _openPair(clientId.substring(5));
                  return;
                }
                if (clientId.startsWith("staff:")) {
                  SupabaseService.markChatRead(clientId);
                  ref.read(unreadChatKeysProvider.notifier).clear(clientId);
                  _openStaffChat(clientId.substring(6), _channels);
                  return;
                }
                setState(() {
                  _recipientId = clientId;
                  // Whatever channels they last used carry over; only the
                  // picker changes them, so reopening a thread doesn't
                  // silently switch how a message goes out.
                  _view = _ChatView.thread;
                });
                _markThreadRead(clientId);
                _pinnedToLatest = true;
                _revealLatest();
              },
              onNewChat: () => setState(() => _view = _ChatView.picker),
              onNewBroadcast: () => setState(() => _view = _ChatView.broadcast),
            ),
          ),
        ],
      );
    }

    final inbox = isOwner ? ownerInbox() : coachInbox();
    if (opened != null || _view == _ChatView.list) {
      return MorphDetailSwitch(
        origin: _chatOrigin,
        token: morphSig,
        detail: opened,
        child: inbox,
      );
    }

    final client = selectedMatches.first;
    final comms = records[client.id]?.comms ?? const <CommMessage>[];
    final ownerKey = _ownerCoachKey ?? kOwnerBusinessKey;
    final thread = isOwner
        ? messagesForOwnerThread(comms, coachKey: ownerKey, ownerIds: _ownerIds())
        : (comms.where((m) => staffSeesMessage(m, isOwner: false, trainerAuth: trainerAuth)).toList()
          ..sort((a, b) => a.sentAt.compareTo(b.sentAt)));

    return MorphDetailSwitch(
      origin: _chatOrigin,
      token: morphSig,
      detail: LocalBackScope(
      isOpen: true,
      onBack: () => setState(() => _view = _ChatView.list),
      child: Column(
      children: [
        _ContextBar(
          client: client,
          channelLabel: chatChannelsLabel(_allowedChannels(_channels)),
          withLabel: isOwner ? "with ${_coachLabel(ownerKey)}" : null,
          onChange: (button) => _openChangeSheet(roster, button),
        ),
        Expanded(
          child: RefreshIndicator(
            color: AppColors.gold,
            onRefresh: _reloadMessages,
            child: thread.isEmpty
                ? LayoutBuilder(
                    builder: (context, constraints) => ListView(
                      keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
                      physics: const AlwaysScrollableScrollPhysics(),
                      children: [
                        SizedBox(
                          height: constraints.maxHeight,
                          child: Center(
                            child: Padding(
                              padding: const EdgeInsets.all(24),
                              child: Text(
                                "No messages yet — everything you send here is timestamped and logged.",
                                textAlign: TextAlign.center,
                                style: TextStyle(fontSize: 13, color: AppColors.mute, height: 1.5),
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                  )
                : ListView(
                    keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
                    controller: _scrollController,
                    physics: const AlwaysScrollableScrollPhysics(),
                    padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
                    children: _buildBubbleList(thread, client.id),
                  ),
          ),
        ),
        _Composer(
          controller: _msgController,
          focusNode: _msgFocus,
          recipientName: client.name,
          replyAs: isOwner ? kOwnerReplyLabel : null,
          onSend: () => _send(client: client, settings: settings, channels: _allowedChannels(_channels), trainerAuth: trainerAuth),
        ),
      ],
      ),
      ),
      child: inbox,
    );
  }

  Future<void> _react({
    required String clientId,
    required CommMessage message,
    required String reaction,
  }) async {
    final me = SupabaseService.currentUser?.id;
    if (me == null) return;
    final reactions = [
      ...message.reactions.where((r) => r.userId != me),
      MessageReaction(userId: me, reaction: reaction),
    ];
    ref.read(trainerClientRecordsProvider.notifier).update(
          clientId,
          (r) => r.copyWith(
            comms: r.comms.map((c) => c.id == message.id ? c.copyWith(reactions: reactions) : c).toList(),
          ),
        );
    try {
      await SupabaseService.setMessageReaction(
        messageId: message.id,
        clientId: clientId,
        reaction: reaction,
        routedTo: message.trainerId == null ? "business" : "conversation",
      );
    } catch (_) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text("That like didn't save. The message is still there.")),
      );
    }
  }

  Future<void> _refreshSmsOutcomes(List<String> ids, {bool force = false}) async {
    final ask = force ? ids : ids.where((id) => !_smsAsked.contains(id)).toList();
    if (ask.isEmpty) return;
    if (!force) _smsAsked.addAll(ask);
    final found = await SupabaseService.loadSmsOutcomes(ask);
    if (!mounted || found.isEmpty) return;
    var changed = false;
    for (final entry in found.entries) {
      final prev = _smsRows[entry.key];
      if (prev == null || prev.outcome != entry.value.outcome || prev.smsStatus != entry.value.smsStatus) {
        changed = true;
        break;
      }
    }
    if (!changed) return;
    setState(() => _smsRows.addAll(found));
  }

  List<Widget> _buildBubbleList(List<CommMessage> thread, String clientId) {
    final latestId = latestOneToOneOutgoingId(thread, pendingIds: _pendingIds);
    final texted = <String>[
      for (final c in thread)
        if (c.who == "trainer" &&
            !_pendingIds.contains(c.id) &&
            c.channel != null &&
            decodeChannels(c.channel!).contains(ChatChannel.sms))
          c.id,
    ];
    _openSmsIds = texted;
    final tail = thread.isEmpty ? null : thread.last.id;
    final tailChanged = tail != _smsTail;
    if (texted.isNotEmpty && (tailChanged || texted.any((id) => !_smsAsked.contains(id)))) {
      final ids = List<String>.from(texted);
      final force = tailChanged && _smsTail != null;
      _smsTail = tail;
      if (!_smsRefreshQueued) {
        _smsRefreshQueued = true;
        WidgetsBinding.instance.addPostFrameCallback((_) {
          _smsRefreshQueued = false;
          if (!mounted) return;
          unawaited(_refreshSmsOutcomes(ids, force: force));
        });
      }
    } else if (tailChanged) {
      _smsTail = tail;
    }
    final items = <Widget>[];
    DateTime? lastDay;
    for (final c in thread) {
      final day = DateTime(c.sentAt.year, c.sentAt.month, c.sentAt.day);
      if (lastDay == null || day != lastDay) {
        items.add(_DaySeparator(label: _dayLabel(day)));
        lastDay = day;
      }
      final row = _smsRows[c.id];
      items.add(CoachMessageBubble(
        message: c,
        isPending: _pendingIds.contains(c.id),
        smsNotice: coachSmsFootnote(
          message: c,
          latestOutgoingId: latestId,
          outcome: row?.outcome,
          smsStatus: row?.smsStatus,
        ),
        onReact: _pendingIds.contains(c.id)
            ? null
            : (reaction) => _react(clientId: clientId, message: c, reaction: reaction),
      ));
    }
    return items;
  }
}

String _dayLabel(DateTime day) {
  final now = DateTime.now();
  final today = DateTime(now.year, now.month, now.day);
  final yesterday = today.subtract(const Duration(days: 1));
  if (day == today) return "Today";
  if (day == yesterday) return "Yesterday";
  return niceDate(isoDate(day));
}

/// Roster size at or below which every client is listed up front. Above it,
/// the picker waits for a search query rather than rendering the whole gym.
const _browseAllMax = 8;

/// State 1 — "Who are you messaging?": search the coach's (scoped) roster
/// and pick a client, used both as the initial full-screen setup and
/// (pre-filled, with Cancel/Save) as the "Change" bottom sheet.
class _RecipientSetup extends StatefulWidget {
  const _RecipientSetup({
    required this.roster,
    this.staff = const [],
    required this.initialRecipientId,
    required this.initialChannels,
    required this.confirmLabel,
    required this.onConfirm,
    this.onCancel,
    this.viewerIsOwner = false,
    this.allowTexts = true,
  });

  /// False for a coach the owner has not allowed to text clients: the SMS
  /// chip is not offered.
  final bool allowTexts;

  final List<ClientInfo> roster;

  /// Only the owner sees client emails or can search by them.
  final bool viewerIsOwner;

  /// Coaches / owner / the business, listed after the clients. Their ids come
  /// back prefixed "staff:".
  final List<Map<String, dynamic>> staff;
  final String? initialRecipientId;
  final Set<ChatChannel> initialChannels;
  final String confirmLabel;
  final void Function(String recipientId, Set<ChatChannel> channels) onConfirm;
  final VoidCallback? onCancel;

  @override
  State<_RecipientSetup> createState() => _RecipientSetupState();
}

class _RecipientSetupState extends State<_RecipientSetup> {
  late String? _recipientId = widget.initialRecipientId;
  late Set<ChatChannel> _channels =
      widget.initialChannels.isEmpty ? defaultChatChannels : widget.initialChannels;
  final _searchController = TextEditingController();
  String _query = "";

  ClientInfo? get _selected =>
      widget.roster.where((c) => c.id == _recipientId).firstOrNull;

  String? get _selectedName => _selected?.name;

  /// Only true once a client is actually picked — an unpicked recipient
  /// isn't a client without a number.
  bool get _selectedHasNoPhone {
    final client = _selected;
    final phone = client?.phone;
    // A missing value means this viewer is not allowed to see the number.
    // It does not mean the client has no phone.
    return client != null && phone != null && phone.trim().isEmpty;
  }

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    // The channels can't be emptied, so only the client gates Confirm.
    final canConfirm = _recipientId != null && canSendOn(_channels);
    final q = _query.trim().toLowerCase();
    final searching = q.isNotEmpty;
    // A short roster is quicker to scan than to type into, so it stays
    // listed. Past that, listing everyone buries the search box under a
    // scroll of cards and makes the picker slower the more clients the gym
    // signs up — so the search does the work instead.
    final browseable = widget.roster.length <= _browseAllMax;
    final matches = searching
        ? widget.roster
            .where((c) => clientMatchesSearch(name: c.name, email: c.email, query: q, viewerIsOwner: widget.viewerIsOwner))
            .toList()
        : widget.roster;
    // Whoever's already picked stays on screen even with the search empty —
    // this same widget is the "Change" sheet, and hiding the current
    // recipient there would lose the context of who you're switching from.
    final results = (searching || browseable)
        ? matches
        : widget.roster.where((c) => c.id == _recipientId).toList();
    final promptToSearch = !searching && !browseable;
    // Teammates are always listed (only a handful); search narrows them too.
    final teamMatches = widget.staff
        .where((t) => !searching || ((t["name"] as String?) ?? "").toLowerCase().contains(q))
        .toList();

    return ListView(
      keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
      shrinkWrap: true,
      padding: const EdgeInsets.symmetric(vertical: 4),
      children: [
        Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            "Who are you messaging?",
            style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800, color: AppColors.txt),
          ),
          const SizedBox(height: 14),
          AppField(kind: FieldKind.search,
            controller: _searchController,
            placeholder: "Search clients and coaches…",
            onChanged: (v) => setState(() => _query = v),
          ),
          const SizedBox(height: 10),
          if (results.isEmpty && searching)
            const Padding(
              padding: EdgeInsets.symmetric(vertical: 10),
              child: HintBox(text: "No clients match your search.", bordered: false),
            )
          else
            ...results.map((c) {
              final selected = c.id == _recipientId;
              return Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: TapHighlight(
                  onTap: () => setState(() => _recipientId = c.id),
                  borderRadius: BorderRadius.circular(12),
                  child: Container(
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: selected ? AppColors.gold.withValues(alpha: 0.1) : AppColors.card,
                      border: Border.all(color: selected ? AppColors.gold : AppColors.line),
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: Row(
                      children: [
                        Avatar(src: c.photo, name: c.name, size: 36),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(c.name, style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 14)),
                              if (widget.viewerIsOwner)
                                Text(
                                  clientEmailForViewer(c.email, viewerIsOwner: true) ?? "No email on file",
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(fontSize: 11, color: AppColors.mute),
                                ),
                            ],
                          ),
                        ),
                        if (selected) Icon(LucideIcons.checkCircle2, size: 18, color: AppColors.gold),
                      ],
                    ),
                  ),
                ),
              );
            }),
          if (promptToSearch)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 10),
              child: HintBox(
                text: "Start typing a name or email to find one of your ${widget.roster.length} clients.",
                bordered: false,
              ),
            ),
          if (teamMatches.isNotEmpty) ...[
            const SizedBox(height: 6),
            Text("Coaches & team", style: TextStyle(fontSize: 11, color: AppColors.mute, fontWeight: FontWeight.w600, letterSpacing: 0.5)),
            const SizedBox(height: 8),
            for (final t in teamMatches)
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: TapHighlight(
                  onTap: () => setState(() => _recipientId = "staff:${t["id"]}"),
                  borderRadius: BorderRadius.circular(12),
                  child: Container(
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: _recipientId == "staff:${t["id"]}" ? AppColors.gold.withValues(alpha: 0.1) : AppColors.card,
                      border: Border.all(color: _recipientId == "staff:${t["id"]}" ? AppColors.gold : AppColors.line),
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: Row(
                      children: [
                        Icon(
                          t["role"] == "market" ? LucideIcons.building2 : (t["role"] == "owner" ? LucideIcons.crown : LucideIcons.user),
                          size: 22,
                          color: AppColors.gold,
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(staffLabel(t), style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 14)),
                              Text(
                                t["role"] == "market" ? "Business contact" : (t["role"] == "owner" ? "Owner" : "Coach"),
                                style: TextStyle(fontSize: 11, color: AppColors.mute),
                              ),
                            ],
                          ),
                        ),
                        if (_recipientId == "staff:${t["id"]}") Icon(LucideIcons.checkCircle2, size: 18, color: AppColors.gold),
                      ],
                    ),
                  ),
                ),
              ),
          ],
          const SizedBox(height: 12),
          SendViaChips(
            channels: _channels,
            hidden: widget.allowTexts ? const {} : const {ChatChannel.sms},
            onChanged: (next) => setState(() => _channels = next),
          ),
          // Clients aren't asked for a number any more, so a coach picking
          // SMS needs to know up front when there's nothing to text —
          // rather than finding out from a snackbar after sending.
          if (_channels.contains(ChatChannel.sms) && _selectedHasNoPhone) ...[
            const SizedBox(height: 8),
            Text(
              "${_selectedName ?? "This client"} has no phone number on file — SMS will be skipped.",
              style: TextStyle(fontSize: 11, color: AppColors.mute, height: 1.4),
            ),
          ],
          const SizedBox(height: 20),
          Row(
            children: [
              Expanded(
                child: BtnGold(
                  onPressed: canConfirm ? () => widget.onConfirm(_recipientId!, _channels) : null,
                  child: Text(widget.confirmLabel),
                ),
              ),
              if (widget.onCancel != null) ...[
                const SizedBox(width: 8),
                BtnGhost(onPressed: widget.onCancel, child: const Text("Cancel")),
              ],
            ],
          ),
        ],
        ),
      ],
    );
  }
}

/// State 2's slim sticky header — who this thread is with, how, and a way
/// to change either without leaving the conversation.
class _ContextBar extends StatelessWidget {
  const _ContextBar({
    required this.client,
    required this.channelLabel,
    required this.onChange,
    this.withLabel,
  });
  final ClientInfo client;
  final String channelLabel;
  final void Function(BuildContext button) onChange;
  final String? withLabel;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
      decoration: BoxDecoration(
        color: AppColors.card,
        border: Border(bottom: BorderSide(color: AppColors.line)),
      ),
      child: Row(
        children: [
          Avatar(src: client.photo, name: client.name, size: 34),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  client.name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 14, fontWeight: FontWeight.w700, color: AppColors.txt),
                ),
                Text(
                  withLabel == null ? "via $channelLabel" : "$withLabel · via $channelLabel",
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 11, color: AppColors.mute),
                ),
              ],
            ),
          ),
          Builder(
            builder: (button) => TextButton(
              onPressed: () => onChange(button),
              style: TextButton.styleFrom(foregroundColor: AppColors.gold, padding: EdgeInsets.zero, minimumSize: Size.zero),
              child: const Text("Change", style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700)),
            ),
          ),
        ],
      ),
    );
  }
}

class _DaySeparator extends StatelessWidget {
  const _DaySeparator({required this.label});
  final String label;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 12),
      child: Center(
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
          decoration: BoxDecoration(color: AppColors.card, borderRadius: BorderRadius.circular(12)),
          child: Text(label, style: TextStyle(fontSize: 11, color: AppColors.mute, fontWeight: FontWeight.w600)),
        ),
      ),
    );
  }
}

/// Bottom composer, pinned above the tab bar — a single rounded input that
/// grows to 4 lines then scrolls, and a circular send button.
class _Composer extends StatefulWidget {
  const _Composer({
    required this.controller,
    required this.focusNode,
    required this.recipientName,
    required this.onSend,
    this.replyAs,
  });
  final TextEditingController controller;
  final FocusNode focusNode;
  final String recipientName;
  final VoidCallback onSend;

  /// When set, the box says the reply is sent as this name.
  final String? replyAs;

  @override
  State<_Composer> createState() => _ComposerState();
}

class _ComposerState extends State<_Composer> {
  @override
  void initState() {
    super.initState();
    widget.controller.addListener(_onChanged);
  }

  @override
  void dispose() {
    widget.controller.removeListener(_onChanged);
    super.dispose();
  }

  void _onChanged() => setState(() {});

  @override
  Widget build(BuildContext context) {
    final hasText = widget.controller.text.trim().isNotEmpty;
    return Container(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
      decoration: BoxDecoration(
        color: AppColors.bg,
        border: Border(top: BorderSide(color: AppColors.line)),
      ),
      child: SafeArea(
        top: false,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (widget.replyAs != null)
              Padding(
                padding: const EdgeInsets.only(bottom: 6),
                child: Align(
                  alignment: Alignment.centerLeft,
                  child: Text(
                    "Replying as ${widget.replyAs}",
                    style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: AppColors.gold),
                  ),
                ),
              ),
            const ChatSavedNotice(),
            const PushOffHint(),
            ChatFormatToolbar(controller: widget.controller, focusNode: widget.focusNode),
            Row(
          crossAxisAlignment: CrossAxisAlignment.end,
          children: [
            Expanded(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxHeight: 110),
                child: TextField(
                  onTapOutside: (_) => FocusManager.instance.primaryFocus?.unfocus(),
                  controller: widget.controller,
                  focusNode: widget.focusNode,
      keyboardType: TextInputType.multiline,
      textCapitalization: TextCapitalization.sentences,
                  minLines: 1,
                  maxLines: 4,
                  style: TextStyle(color: AppColors.txt, fontSize: 14),
                  decoration: InputDecoration(
                    hintText: "Message ${widget.recipientName}…",
                    hintStyle: TextStyle(color: AppColors.mute, fontSize: 14),
                    filled: true,
                    fillColor: AppColors.card,
                    contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(20),
                      borderSide: BorderSide(color: AppColors.line),
                    ),
                    enabledBorder: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(20),
                      borderSide: BorderSide(color: AppColors.line),
                    ),
                    focusedBorder: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(20),
                      borderSide: BorderSide(color: AppColors.gold),
                    ),
                  ),
                ),
              ),
            ),
            const SizedBox(width: 8),
            TapHighlight(
              onTap: hasText ? widget.onSend : null,
              borderRadius: BorderRadius.circular(22),
              child: Container(
                width: 40,
                height: 40,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: hasText ? AppColors.gold : AppColors.card,
                  border: hasText ? null : Border.all(color: AppColors.line),
                ),
                child: Icon(LucideIcons.send, size: 17, color: hasText ? AppColors.onGold : AppColors.mute),
              ),
            ),
          ],
        ),
          ],
        ),
      ),
    );
  }
}
