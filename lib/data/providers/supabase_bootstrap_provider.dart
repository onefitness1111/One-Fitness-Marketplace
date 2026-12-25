import "dart:async";
import "package:flutter/widgets.dart";
import "package:flutter_riverpod/flutter_riverpod.dart";
import "package:supabase_flutter/supabase_flutter.dart";
import "../../core/chat/chat_formatting.dart";
import "../../core/chat/live_messages.dart";
import "../../core/chat/message_sync.dart";
import "../../core/chat/unread_chat.dart";
import "../../core/notifications/local_push.dart";
import "../../core/auth/web_launch.dart";
import "../../core/images/prefetch_images.dart";
import "../../core/live_log/live_log_sync.dart";
import "../../core/notifications/notification_handoff.dart";
import "../../core/notifications/push_service.dart";
import "../../core/session/login_prompts.dart";
import "../../core/session/prompt_data.dart";
import "../../core/utils/tour_seen.dart";
import "../../core/startup/launch_timing.dart";
import "../../core/calendar/device_calendar_sync.dart";
import "../../core/supabase/supabase_service.dart";
import "../../core/utils/charges_due.dart";
import "../../core/utils/date_utils.dart";
import "../cache/bootstrap_cache.dart";
import "../models/client_info.dart";
import "../models/quiet_nudge.dart";
import "dashboard_extras.dart";
import "dashboard_load.dart";
import "../models/booking.dart";
import "../models/challenge.dart";
import "../models/charge.dart";
import "../models/client_record.dart";
import "../models/comm_message.dart";
import "../models/earned_badge.dart";
import "../models/membership_plan.dart";
import "../models/points_ledger_entry.dart";
import "../models/squad.dart";
import "../models/squad_chat_append.dart";
import "../models/trainer.dart";
import "../models/waiver_doc.dart";
import "../models/waiver_signature_record.dart";
import "client_providers.dart";
import "platform_settings_provider.dart";
import "role_provider.dart";
import "beep_providers.dart";
import "../../features/trainer/shell/trainer_shell_state.dart";
import "trainer_providers.dart";
import "coach_permissions_provider.dart";

/// Runs once at app startup: restores the Supabase Auth session (if any),
/// then defers to [loadAndSeedCoreData] for the actual fetch+seed+restore
/// work — mirrors App.jsx's own "Step 1: core entities" bootstrap effect
/// (loadRoster/loadTrainers/loadBookings, then getSessionProfile-based
/// restore) as closely as possible while every other domain (badges,
/// points, memberships, programs, etc.) still runs on local mock state.
final supabaseBootstrapProvider = FutureProvider<void>((ref) async {
  // Supabase opens secure storage and may refresh a token. That happens
  // after the first frame, so the native splash is only the theme read.
  await SupabaseService.initialize();
  LaunchTiming.phase("supabase ready");
  final uri = ref.read(webLaunchUriProvider);
  if (uri != null && planWebLaunch(uri).kind == WebLaunchKind.setPassword) {
    await consumeWebLaunch(uri);
  }
  await SupabaseService.ensureSession();
  LaunchTiming.markSessionRestored();
  if (SupabaseService.currentUser == null) {
    // Nobody signed in: the only screens reachable are the sign-in and
    // sign-up pages, which need nothing but platform settings (the coach
    // signup's session types). Show them straight away and skip the full
    // load — every sign-in path runs loadAndSeedCoreData itself once the
    // credentials have been checked.
    unawaited(_loadSignedOutBasics(ref));
    LaunchTiming.markDashboardUsable("sign-in screen");
  } else {
    await loadAndSeedCoreData(ref);
  }
  _subscribeRealtimeUpdates(ref);
});

Future<void> _loadSignedOutBasics(Ref ref) async {
  try {
    final settings = await SupabaseService.loadPlatformSettings();
    if (settings != null) ref.read(platformSettingsProvider.notifier).update((_) => settings);
  } catch (e) {
    // The signup form falls back to its defaults; nothing to recover.
    // ignore: avoid_print
    print("[bootstrap] platform settings load failed: $e");
  }
}

AppLifecycleListener? _bookingsLifecycle;
Timer? _bookingsTimer;

/// The provider ref from startup. Sign-in screens pass a WidgetRef that
/// dies when the shell replaces them, so the live channel keeps this one.
Ref? _realtimeRef;
RealtimeChannel? _messagesChannel;
int _messagesGeneration = 0;
Timer? _messagesResubscribe;
int _messagesResubscribeAttempt = 0;
LiveMessageController? _liveMessages;
bool _messagesArmed = false;
final Set<String> _announcedMessageIds = {};

/// Live-updates every already-open session (a coach editing exercises
/// while a client is mid-workout-builder, an owner changing a membership
/// plan while a client is on the Membership Hub, a policy change while
/// someone's mid-booking) — mirrors subscribeMembershipPlans/
/// subscribeExercises/subscribePlatformSettings in supabaseData.js. Set up
/// once here (this provider's own body only runs once per app session,
/// unlike loadAndSeedCoreData which reruns on every sign-in) rather than
/// per-screen, so it stays live regardless of which screen is on top.
/// Never explicitly unsubscribed — same as the source, which leaves these
/// live for the whole tab/session.
void _subscribeRealtimeUpdates(Ref ref) {
  _realtimeRef = ref;
  // Session-log entries saved on this phone while offline (or left when the app
  // was closed) are sent as soon as the app is up.
  LiveLogOutbox.init();

  SupabaseService.client
      .channel("membership_plans_live")
      .onPostgresChanges(
        event: PostgresChangeEvent.all,
        schema: "public",
        table: "membership_plans",
        callback: (payload) async {
          var rows = await SupabaseService.fetchPlanRows();
          if (ref.read(roleProvider) == "client") {
            rows = mergeHeldGhostRows(rows, await SupabaseService.fetchHeldGhostPlanRows());
          }
          final plans = SupabaseService.plansFromRows(rows);
          if (plans.isNotEmpty) ref.read(membershipPlansProvider.notifier).setAll(plans);
        },
      )
      .subscribe();

  SupabaseService.client
      .channel("exercises_live")
      .onPostgresChanges(
        event: PostgresChangeEvent.all,
        schema: "public",
        table: "exercises",
        callback: (payload) async {
          await _loadExerciseCatalog(
            ref.read(exerciseCatalogProvider.notifier),
            ref.read(exerciseCatalogStatusProvider.notifier),
            fresh: true,
          );
        },
      )
      .subscribe();

  // Chat. Re-reads the affected thread rather than patching from the
  // payload, so a message that RLS hides (a blocked user's) never slips in
  // through the realtime path — the select policy is applied on the reread.
  // Torn down and opened again on every sign-in and sign-out, because a
  // channel left from the previous account keeps that account's session.
  _bindMessagesChannel(ref);

  SupabaseService.client
      .channel("message_reactions_live")
      .onPostgresChanges(
        event: PostgresChangeEvent.all,
        schema: "public",
        table: "message_reactions",
        callback: (payload) async {
          final row = payload.newRecord.isNotEmpty ? payload.newRecord : payload.oldRecord;
          final clientId = row["client_id"] as String?;
          if (clientId == null) return;
          try {
            final thread = await SupabaseService.loadMessagesFor(clientId);
            final ordered = thread.reversed.toList();
            _applyLiveThread(ref, clientId, ordered);
          } catch (e) {
            debugPrint("[realtime reactions] $e");
            try {
              await _liveMessagesFor(ref).reload();
            } catch (reloadError) {
              debugPrint("[realtime reactions] fallback reload failed: $reloadError");
            }
          }
        },
      )
      .subscribe();

  // A client's saved programs, nutrition plan, intake answers and logs all
  // live on this row. Without this, a program the owner assigned only showed
  // up after the client fully restarted the app.
  SupabaseService.client
      .channel("client_records_live")
      .onPostgresChanges(
        event: PostgresChangeEvent.all,
        schema: "public",
        table: "client_records",
        callback: (payload) async {
          final row = payload.newRecord.isNotEmpty ? payload.newRecord : payload.oldRecord;
          final profileId = row["profile_id"] as String?;
          if (profileId == null) return;
          try {
            // Re-read rather than trusting the payload, so RLS decides what
            // this user may actually see.
            final record = await SupabaseService.loadClientRecord(profileId);
            // Chat lives in the messages table. The record's own comms blob
            // is an older copy and must not hide a message that just arrived.
            final onScreen = ref.read(trainerClientRecordsProvider)[profileId]?.comms ?? const <CommMessage>[];
            final signedIn = ref.read(clientInfoProvider).id == profileId;
            final live = signedIn ? commsKeepingLive(onScreen, ref.read(clientRecordProvider).comms) : onScreen;
            final merged = record.copyWith(comms: commsKeepingLive(record.comms, live));
            ref.read(trainerClientRecordsProvider.notifier).update(profileId, (_) => merged);
            ref.read(trainerClientRecordsProvider.notifier).mergeComms({profileId: merged.comms});
            if (signedIn) {
              ref.read(clientRecordProvider.notifier).update((_) => merged);
            }
          } catch (e) {
            // ignore: avoid_print
            print("[realtime client_records] reload failed: $e");
          }
        },
      )
      .subscribe();

  // A client's membership, freeze and cancellation live on their `clients`
  // row. When staff cancel or freeze it, every open app — the client's own
  // and other staff — picks the change up here. Only delivers once `clients`
  // is in the supabase_realtime publication; until then the on-resume
  // refresh (refreshClientInfos) covers it.
  SupabaseService.client
      .channel("clients_live")
      .onPostgresChanges(
        event: PostgresChangeEvent.all,
        schema: "public",
        table: "clients",
        callback: (payload) async {
          final row = payload.newRecord.isNotEmpty ? payload.newRecord : payload.oldRecord;
          final id = row["profile_id"] as String?;
          if (id == null) return;
          try {
            await refreshClientInfos(ref, onlyId: id);
          } catch (e) {
            // ignore: avoid_print
            print("[realtime clients] reload failed: $e");
          }
        },
      )
      .subscribe();

  // Merit Badges are otherwise fetched once, at bootstrap. The ONE Fitness
  // badge is awarded the instant a plan is bought (migration 18's trigger
  // on clients.membership_plan_id), so without this a client who just
  // bought a membership would see no badge until they next restarted the
  // app — indistinguishable, from their side, from it not being awarded at
  // all. The same applies to a coach awarding a PR badge while the client
  // is looking at their gallery.
  SupabaseService.client
      .channel("merit_badges_live")
      .onPostgresChanges(
        event: PostgresChangeEvent.all,
        schema: "public",
        table: "merit_badges",
        callback: (payload) async {
          final row = payload.newRecord.isNotEmpty ? payload.newRecord : payload.oldRecord;
          final clientId = row["client_id"] as String?;
          if (clientId == null) return;
          try {
            // Re-fetch rather than patch from the payload: RLS decides what
            // this viewer may see, and a revoke arrives as an update whose
            // old row is the one worth replacing.
            final fresh = await SupabaseService.loadMeritBadgesFor(clientId);
            ref.read(earnedBadgesProvider.notifier).replaceForClient(clientId, fresh);
          } catch (e) {
            // ignore: avoid_print
            print("[realtime merit_badges] reload failed: $e");
          }
        },
      )
      .subscribe();

  SupabaseService.client
      .channel("platform_settings_live")
      .onPostgresChanges(
        event: PostgresChangeEvent.all,
        schema: "public",
        table: "platform_settings",
        callback: (payload) async {
          final settings = await SupabaseService.loadPlatformSettings();
          if (settings != null) ref.read(platformSettingsProvider.notifier).update((_) => settings);
        },
      )
      .subscribe();

  // Bookings. Loaded once at sign-in otherwise, so a booking or cancellation
  // made on one device never reached the other. Every insert, update and
  // delete is mirrored into both booking providers; a cancellation (a delete,
  // or a row stamped cancelled_at) leaves both sides.
  SupabaseService.client
      .channel("bookings_live")
      .onPostgresChanges(
        event: PostgresChangeEvent.all,
        schema: "public",
        table: "bookings",
        callback: (payload) {
          try {
            final all = ref.read(allBookingsProvider.notifier);
            final mine = ref.read(clientBookingsProvider.notifier);
            if (payload.eventType == PostgresChangeEvent.delete) {
              final id = payload.oldRecord["id"]?.toString();
              if (id == null) return;
              all.cancelBooking(id);
              mine.cancelBooking(id);
              return;
            }
            final row = payload.newRecord;
            if (row.isEmpty) return;
            final id = row["id"]?.toString();
            if (id == null) return;
            if (row["cancelled_at"] != null) {
              all.cancelBooking(id);
              mine.cancelBooking(id);
              return;
            }
            final booking = SupabaseService.bookingFromRealtimeRow(row);
            if (booking == null) return;
            // A client keeps their own row. Other people's rows are not
            // stored; open-spot counts refresh on the timer instead.
            if (ref.read(clientSignedInProvider) == true &&
                booking.clientId != ref.read(clientInfoProvider).id) {
              return;
            }
            all.upsert(booking);
            if (ref.read(clientSignedInProvider) == true &&
                booking.clientId == ref.read(clientInfoProvider).id) {
              mine.upsert(booking);
            }
          } catch (e) {
            // ignore: avoid_print
            print("[realtime bookings] apply failed: $e");
          }
        },
      )
      .subscribe();

  // Safety net for the live feed above. A phone that was asleep or lost its
  // connection can silently miss the "checked in" update, which left a client's
  // calendar showing a missed (red) or upcoming (white) day for a session the
  // coach had already checked them in to. So the bookings are also re-read when
  // the app comes back to the foreground and every little while it's open; a
  // client's own list is small, so theirs refreshes most often.
  Future<void> refreshBookings() async {
    try {
      if (SupabaseService.currentUser == null) return;
      final isClient = ref.read(clientSignedInProvider) == true;
      final clientId = isClient ? ref.read(clientInfoProvider).id : null;
      final bookings = _fullBookingsLoaded
          ? await SupabaseService.loadBookings(clientId: clientId)
          : await SupabaseService.loadDashboardBookings(clientId: clientId);
      ref.read(allBookingsProvider.notifier).setAll(bookings);
      if (clientId != null) {
        ref.read(clientBookingsProvider.notifier).setAll(bookings);
      }
      try {
        final spots = await SupabaseService.loadOpenSpots();
        ref.read(openSpotsProvider.notifier).ready(spots);
      } catch (_) {
        // The previous counts stay. A missing function is the old database.
      }
    } catch (_) {
      // Next tick tries again.
    }
  }

  _bookingsLifecycle?.dispose();
  _bookingsLifecycle = AppLifecycleListener(
    onResume: () {
      unawaited(refreshBookings());
      unawaited(DeviceCalendarSync.instance.reconcileFrom(ref, verify: true));
      // Messages too. A phone that slept through the socket still shows a
      // reply within this reload, without a force-quit.
      _liveMessagesFor(ref).onResume();
      unawaited(retryClientHomeRecordOnResume(ref));
    },
    onPause: () => _liveMessagesFor(ref).pause(),
    onInactive: () => _liveMessagesFor(ref).pause(),
    onHide: () => _liveMessagesFor(ref).pause(),
  );
  _bookingsTimer?.cancel();
  var bookingsTick = 0;
  _bookingsTimer = Timer.periodic(const Duration(seconds: 30), (_) {
    if (WidgetsBinding.instance.lifecycleState != AppLifecycleState.resumed) return;
    bookingsTick++;
    final isClient = ref.read(clientSignedInProvider) == true;
    // Staff load the whole gym's bookings, so they refresh every 2 minutes.
    if (isClient || bookingsTick % 4 == 0) refreshBookings();
  });
  // Messages poll on their own 30 second timer, on every screen, and only
  // while the app is in front. Bookings stay on the slower staff cadence.
  final messages = _liveMessagesFor(ref);
  messages.start();
  liveMessageRefresh = ({bool incremental = false}) => messages.reload(incremental: incremental);
  PushService.onForegroundMessage = (data) {
    if (!isLiveChatPush(data)) return;
    unawaited(messages.reload());
  };
  PushService.adaptForegroundBanner = (data) => _adaptForegroundBanner(ref, data);
  unawaited(_refreshUnread(ref));

  // Phone calendar. The listener covers bookings made on this phone and
  // ones that arrive over realtime. Resume checks that the events are
  // still on the calendar the person picked.
  ref.listen<List<Booking>>(allBookingsProvider, (_, _) {
    unawaited(DeviceCalendarSync.instance.reconcileFrom(ref));
  });
  unawaited(DeviceCalendarSync.instance.reconcileFrom(ref, verify: true));

  // Live sessions and Beep Your Coach. These have their own subscriber
  // because they carry state as well as a stream — which session is running,
  // and which beeps are still outstanding — and because the coach's alert
  // has to fire the moment a row lands, not on the next screen build.
  unawaited(ref.read(beepRealtimeProvider).start());
}

LiveMessageController _liveMessagesFor(Ref ref) {
  final existing = _liveMessages;
  if (existing != null) return existing;
  final created = LiveMessageController(
    loadAll: SupabaseService.loadAllMessages,
    loadSince: SupabaseService.loadMessagesSince,
    latestHeldAt: () => latestMessageAt(_heldMessages(ref)),
    onLoaded: (loaded, {required announce}) => _onControllerLoaded(ref, loaded, announce: announce),
    isResumed: () {
      final state = WidgetsBinding.instance.lifecycleState;
      return state == null || state == AppLifecycleState.resumed;
    },
    hasSession: () {
      try {
        return SupabaseService.currentUser != null;
      } catch (_) {
        return false;
      }
    },
    announcementsArmed: () => _messagesArmed,
    markArmed: () { _messagesArmed = true; },
    log: (error) => debugPrint("[messages] reload failed: $error"),
  );
  _liveMessages = created;
  return created;
}

void _resetChatSession(dynamic ref) {
  _messagesArmed = false;
  _announcedMessageIds.clear();
  OpenChatThread.clear();
  _messagesResubscribe?.cancel();
  _messagesResubscribeAttempt = 0;
  final live = _realtimeRef;
  if (live != null) _bindMessagesChannel(live);
  try {
    ref.read(unreadChatKeysProvider.notifier).resetForSession();
  } catch (error) {
    debugPrint("[messages] unread reset failed: $error");
  }
}

void _bindMessagesChannel(Ref ref) {
  final generation = ++_messagesGeneration;
  final previous = _messagesChannel;
  _messagesChannel = null;
  if (previous != null) {
    try {
      SupabaseService.client.removeChannel(previous);
    } catch (error) {
      debugPrint("[realtime messages] remove failed: $error");
    }
  }
  unawaited(_openMessagesChannel(ref, generation));
}

Future<void> _openMessagesChannel(Ref ref, int generation) async {
  try {
    final token = SupabaseService.client.auth.currentSession?.accessToken;
    if (token != null && token.isNotEmpty) {
      // Join as the person who just signed in. A null token is left alone:
      // sign-out already points realtime at the anon key, and passing null
      // would keep the previous person's token.
      await SupabaseService.client.realtime.setAuth(token);
    } else {
      await Future<void>.delayed(Duration.zero);
    }
  } catch (error) {
    debugPrint("[realtime messages] session refresh failed: $error");
  }
  if (generation != _messagesGeneration) return;
  try {
    final channel = SupabaseService.client
        .channel("messages_live")
        .onPostgresChanges(
          event: PostgresChangeEvent.all,
          schema: "public",
          table: "messages",
          callback: (payload) => unawaited(_onMessagesRealtime(ref, payload, generation)),
        )
        .subscribe((status, error) {
          if (generation != _messagesGeneration) return;
          final signal = _signalFor(status);
          if (signal == LiveChannelSignal.subscribed) {
            _messagesResubscribeAttempt = 0;
            unawaited(_liveMessagesFor(ref).reload());
            return;
          }
          if (signal != null && shouldResubscribeLiveChannel(signal)) {
            debugPrint("[realtime messages] $status ${error ?? ""}");
            _scheduleMessagesResubscribe(ref);
          }
        });
    if (generation != _messagesGeneration) {
      try {
        SupabaseService.client.removeChannel(channel);
      } catch (_) {}
      return;
    }
    _messagesChannel = channel;
  } catch (error) {
    debugPrint("[realtime messages] subscribe failed: $error");
    _scheduleMessagesResubscribe(ref);
  }
}

LiveChannelSignal? _signalFor(RealtimeSubscribeStatus status) {
  switch (status) {
    case RealtimeSubscribeStatus.subscribed:
      return LiveChannelSignal.subscribed;
    case RealtimeSubscribeStatus.closed:
      return LiveChannelSignal.closed;
    case RealtimeSubscribeStatus.channelError:
      return LiveChannelSignal.error;
    case RealtimeSubscribeStatus.timedOut:
      return LiveChannelSignal.timedOut;
  }
}

void _scheduleMessagesResubscribe(Ref ref) {
  if (_messagesResubscribe?.isActive ?? false) return;
  final delay = resubscribeDelay(_messagesResubscribeAttempt);
  _messagesResubscribeAttempt += 1;
  _messagesResubscribe = Timer(delay, () {
    final state = WidgetsBinding.instance.lifecycleState;
    if (state != null && state != AppLifecycleState.resumed) return;
    _bindMessagesChannel(ref);
  });
}

Future<void> _onMessagesRealtime(Ref ref, PostgresChangePayload payload, int generation) async {
  if (generation != _messagesGeneration) return;
  final row = payload.newRecord.isNotEmpty ? payload.newRecord : payload.oldRecord;
  final clientId = row["client_id"] as String?;
  if (clientId == null || clientId.isEmpty) return;
  final loaded = ref.read(trainerClientRecordsProvider).containsKey(clientId);
  await deliverRealtimeMessage(
    clientId: clientId,
    recordLoaded: loaded,
    log: (error) => debugPrint("[realtime messages] $error"),
    reload: () => _liveMessagesFor(ref).reload(),
    patch: () async {
      final thread = await SupabaseService.loadMessagesFor(clientId);
      // Newest first, matching how every chat screen reads `comms`.
      final ordered = thread.reversed.toList();
      final before = _heldMessageIds(ref);
      final records = ref.read(trainerClientRecordsProvider.notifier);
      // Remember the thread before touching the record, so a record refresh
      // that arrives a moment later still has these messages.
      records.mergeComms({clientId: ordered});
      if (!ref.read(trainerClientRecordsProvider).containsKey(clientId)) {
        throw StateError("no client record for $clientId");
      }
      _mergeSignedInClient(ref, clientId, ordered);
      if (_messagesArmed) _announce(ref, before, {clientId: ordered});
      unawaited(_refreshUnread(ref));
      reloadMessageSurfaces();
    },
  );
}

void _applyLiveThread(Ref ref, String clientId, List<CommMessage> ordered) {
  final before = _heldMessageIds(ref);
  final records = ref.read(trainerClientRecordsProvider.notifier);
  records.mergeComms({clientId: ordered});
  if (!ref.read(trainerClientRecordsProvider).containsKey(clientId)) {
    debugPrint("[realtime messages] no client record for $clientId; reloading");
    unawaited(_liveMessagesFor(ref).reload());
    return;
  }
  _mergeSignedInClient(ref, clientId, ordered);
  if (_messagesArmed) _announce(ref, before, {clientId: ordered});
  unawaited(_refreshUnread(ref));
  reloadMessageSurfaces();
}

void _onControllerLoaded(Ref ref, Map<String, List<CommMessage>> loaded, {required bool announce}) {
  final before = _heldMessageIds(ref);
  ref.read(trainerClientRecordsProvider.notifier).mergeComms(loaded);
  final own = _signedInClientId(ref);
  if (own != null) {
    final thread = loaded[own];
    if (thread != null) _mergeSignedInClient(ref, own, thread);
  }
  if (announce) _announce(ref, before, loaded);
  unawaited(_refreshUnread(ref));
  reloadMessageSurfaces();
}

void _deliverFetchedMessages(_Hold hold, Map<String, List<CommMessage>> byClient, String? own) {
  final ref = _realtimeRef;
  final before = ref == null ? const <String>{} : _heldMessageIds(ref);
  hold.records.mergeComms(byClient);
  final thread = own == null ? null : byClient[own];
  if (thread != null && own != null) {
    hold.ownRecord.update((record) => record.copyWith(comms: mergeMessagesById(record.comms, thread)));
  }
  if (_messagesArmed && ref != null) _announce(ref, before, byClient);
  _messagesArmed = true;
  if (ref != null) unawaited(_refreshUnread(ref));
  reloadMessageSurfaces();
}

Iterable<CommMessage> _heldMessages(dynamic ref) sync* {
  yield* ref.read(trainerClientRecordsProvider.notifier).cachedMessages();
  final own = _signedInClientId(ref);
  if (own != null) yield* ref.read(clientRecordProvider).comms;
}

Set<String> _heldMessageIds(dynamic ref) => {for (final message in _heldMessages(ref)) message.id};

void _mergeSignedInClient(dynamic ref, String clientId, List<CommMessage> ordered) {
  if (_signedInClientId(ref) != clientId) return;
  ref.read(clientRecordProvider.notifier).update(
        (record) => record.copyWith(comms: mergeMessagesById(record.comms, ordered)),
      );
}

String? _signedInClientId(dynamic ref) {
  try {
    if (ref.read(roleProvider) != "client") return null;
    if (ref.read(clientSignedInProvider) != true) return null;
    final id = ref.read(clientInfoProvider).id;
    if (id.isEmpty) return null;
    return id;
  } catch (_) {
    return null;
  }
}

ChatViewerKind? _viewerKind(dynamic ref) {
  try {
    if (ref.read(roleProvider) == "client" && ref.read(clientSignedInProvider) == true) {
      return ChatViewerKind.client;
    }
    final auth = ref.read(trainerAuthProvider);
    if (auth == null || auth.isEmpty) return null;
    if (auth == "owner") return ChatViewerKind.owner;
    return ChatViewerKind.coach;
  } catch (_) {
    return null;
  }
}

String? _trainerAuth(dynamic ref) {
  try {
    return ref.read(trainerAuthProvider);
  } catch (_) {
    return null;
  }
}

String _bannerTitle(dynamic ref, ChatViewerKind kind, String clientId, CommMessage message) {
  if (kind == ChatViewerKind.client) {
    final trainer = message.trainerId;
    final owners = ref.read(ownerDirectoryProvider);
    final business = trainer == null || trainer.isEmpty || owners.any((owner) => owner.id == trainer);
    String? coachName;
    if (!business) {
      for (final row in ref.read(trainersProvider)) {
        if (row.id == trainer) {
          coachName = row.coachName;
          break;
        }
      }
    }
    return messageBannerTitle(clientFacingSenderLabel(businessThread: business, coachName: coachName));
  }
  String? name;
  for (final client in ref.read(trainerRosterProvider)) {
    if (client.id == clientId) {
      name = client.name;
      break;
    }
  }
  return messageBannerTitle(staffFacingSenderLabel(name));
}

void _announce(dynamic ref, Set<String> before, Map<String, List<CommMessage>> loaded) {
  final viewer = _viewerKind(ref);
  if (viewer == null) return;
  final plan = planIncomingMessages(
    alreadyHeld: before,
    alreadyClaimed: _announcedMessageIds,
    loaded: loaded,
    viewer: viewer,
    trainerAuth: _trainerAuth(ref),
    openThreadKey: OpenChatThread.key,
    titleFor: (clientId, message) => _bannerTitle(ref, viewer, clientId, message),
  );
  _announcedMessageIds.addAll(plan.claimIds);
  for (final key in plan.markReadKeys) {
    _silenceThread(ref, key);
  }
  final banner = plan.banner;
  if (banner == null) return;
  try {
    ref.read(unreadChatKeysProvider.notifier).noteUnread(banner.threadKey);
  } catch (error) {
    debugPrint("[messages] unread dot failed: $error");
  }
  final data = <String, dynamic>{
    "type": "chat",
    "title": banner.title,
    "body": banner.body,
    "message_id": banner.message.id,
    "client_id": banner.clientId,
    "open_key": banner.threadKey,
  };
  if (viewer == ChatViewerKind.client) data["thread_id"] = banner.threadKey;
  if (viewer == ChatViewerKind.owner) {
    final trainer = banner.message.trainerId;
    data["coach_key"] = banner.message.routedTo == "business" || trainer == null || trainer.isEmpty
        ? "business"
        : trainer;
  }
  unawaited(LocalPush.present(data));
}

void _silenceThread(dynamic ref, String key) {
  try {
    ref.read(unreadChatKeysProvider.notifier).clear(key);
  } catch (error) {
    debugPrint("[messages] unread clear failed: $error");
  }
  try {
    unawaited(SupabaseService.markChatRead(key));
  } catch (error) {
    debugPrint("[messages] mark read failed: $error");
  }
}

Future<void> _refreshUnread(dynamic ref) async {
  try {
    await ref.read(unreadChatKeysProvider.notifier).refresh();
  } catch (error) {
    debugPrint("[messages] unread refresh failed: $error");
  }
}

Map<String, dynamic>? _adaptForegroundBanner(Ref ref, Map<String, dynamic> data) {
  if (!isLiveChatPush(data)) return data;
  final id = (data["message_id"] ?? data["messageId"])?.toString() ?? "";
  if (id.isNotEmpty && _announcedMessageIds.contains(id)) return null;
  if (pushTargetsOpenThread(data, OpenChatThread.key)) {
    if (id.isNotEmpty) _announcedMessageIds.add(id);
    final key = OpenChatThread.key;
    if (key != null) _silenceThread(ref, key);
    return null;
  }
  if (id.isNotEmpty) _announcedMessageIds.add(id);
  final type = (data["type"] ?? data["kind"] ?? "").toString().toLowerCase();
  if (type == "team-chat" || type == "team-message" || type == "staff-chat") {
    return _stripChatPushBody(data);
  }
  final viewer = _viewerKind(ref);
  if (viewer == null) return _stripChatPushBody(data);
  final title = _pushBannerTitle(ref, viewer, data);
  if (title == null) return _stripChatPushBody(data);
  return _stripChatPushBody({...data, "title": title});
}

Map<String, dynamic> _stripChatPushBody(Map<String, dynamic> data) {
  final body = data["body"]?.toString();
  if (body == null || body.isEmpty) return data;
  return {...data, "body": stripChatFormatting(body)};
}

String? _pushBannerTitle(dynamic ref, ChatViewerKind viewer, Map<String, dynamic> data) {
  if (viewer == ChatViewerKind.client) {
    final thread = (data["thread_id"] ?? data["threadId"] ?? data["trainer_id"] ?? data["trainerId"] ?? "").toString();
    final owners = ref.read(ownerDirectoryProvider);
    final business = thread.isEmpty || thread == "business" || owners.any((owner) => owner.id == thread);
    String? coachName;
    if (!business) {
      for (final row in ref.read(trainersProvider)) {
        if (row.id == thread) {
          coachName = row.coachName;
          break;
        }
      }
    }
    return messageBannerTitle(clientFacingSenderLabel(businessThread: business, coachName: coachName));
  }
  final clientId = (data["client_id"] ?? data["clientId"] ?? "").toString();
  String? name;
  if (clientId.isNotEmpty) {
    for (final client in ref.read(trainerRosterProvider)) {
      if (client.id == clientId) {
        name = client.name;
        break;
      }
    }
  }
  return messageBannerTitle(staffFacingSenderLabel(name));
}

/// Fetches what the first screen needs and paints it, then loads the rest.
///
/// Called by the startup bootstrap above when a session already exists, and
/// right after every successful sign-in in client_auth_screen.dart /
/// trainer_auth_screen.dart / the signup screens.
///
/// A saved snapshot for this user paints the whole first screen at once,
/// then a refresh replaces it. Sign-out deletes that snapshot. A different
/// account never reads it: the key is the user id, and signing in as
/// someone else drops the previous person's copy.
///
/// The sign-in button returns when the greeting, the booking window, and
/// the plan list are in. Habit logs, programs, contacts, billing, push, and
/// the on-device snapshot do not hold that up. A warm open skips the
/// network entirely until the saved screen is on display.
///
/// Takes `dynamic` rather than `Ref` on purpose: Riverpod's `Ref` (used by
/// providers) and `WidgetRef` (used by widgets, e.g. a ConsumerState's
/// `ref`) are deliberately unrelated types with no common supertype, but
/// both expose the same `.read<T>(provider)` — this needs to be callable
/// from both a FutureProvider body and a sign-in screen's widget state.
/// The background phase must not touch `ref` itself: a sign-in screen is
/// disposed as soon as the shell replaces it, and its WidgetRef dies with
/// it. It works through notifiers read up front instead, which live on in
/// the ProviderScope.
///
/// [roleGate] is the role read started by the sign-in button, so it overlaps
/// the first data round instead of sitting in front of it. When it disagrees
/// with [knownRole] the session is cleared and the button shows the error.
Future<void> loadAndSeedCoreData(
  dynamic ref, {
  String? knownRole,
  Future<String?>? roleGate,
}) async {
  _installSignOutHook();
  clearLoadedComms();
  // A different account must not keep the previous person's socket, dot,
  // or "already shown" message ids.
  _resetChatSession(ref);
  final generation = ++_loadGeneration;
  _payGeneration = -1;
  _homeInflight = null;
  _homeRecordStale = false;
  _resetSections(generation);
  final hold = _Hold.read(ref);
  hold.markPay(false);
  unawaited(_primeOpenSpots(hold, generation));
  final showing = _shellVisible(ref);
  if (!showing) hold.details.set(false);

  String? userId;
  try {
    userId = SupabaseService.currentUser?.id;
  } catch (_) {}

  final window = dashboardBookingWindow(DateTime.now());
  // Plans and settings are the same for every role. Bookings are not: a
  // client must not ask for every row. The read waits until the role is
  // known (the sign-in screen, or the saved snapshot) before it chooses.
  final bookingF = _timed(
    "bookings",
    _bookingRowsForRole(
      knownRole: knownRole,
      userId: userId,
      roleGate: roleGate,
      from: window.from,
      to: window.to,
    ),
    <Map<String, dynamic>>[],
  );
  final planF = _timed("plans", SupabaseService.fetchPlanRows(), <Map<String, dynamic>>[]);
  final settingsF = _timed("settings", SupabaseService.fetchSettingsJson(), null);
  final waiverF = _timed("waivers", SupabaseService.fetchWaiverRows(), <Map<String, dynamic>>[]);

  if (userId != null) PromptData.beginLoad();

  final cached = userId == null ? null : await _cachedScreen(userId);
  if (generation != _loadGeneration) return;
  if (cached != null) {
    LoginPrompts.finishDashboardLoad();
    hold.details.set(true);
    if (cached.isClient) hold.homeLoad.markLoaded();
    _paint(
      hold,
      cached.profile,
      cached.roster,
      cached.trainers,
      cached.bookings,
      cached.records,
      cached.plans,
      cached.waivers,
      cached.settings,
      keepPay: false,
    );
    if (cached.payReady) hold.markPay(true);
    _applyExtras(hold, cached.extras);
    final ownId = _restoreSession(
      hold,
      cached.profile,
      cached.roster,
      cached.trainers,
      cached.bookings,
      cached.records,
    );
    if (ownId == _signedOut) {
      PromptData.reset();
      return;
    }
    LaunchTiming.markDashboardUsable("cached dashboard");
    LaunchQueryLog.note("warm open from cache for $userId; refresh in the background");
    final cachedRole = cached.profile?["role"] as String?;
    unawaited(_openForRole(
      hold: hold,
      generation: generation,
      userId: userId,
      role: cachedRole,
      clearSamples: false,
      bookingF: bookingF,
      planF: planF,
      settingsF: settingsF,
      waiverF: waiverF,
    ));
    return;
  }

  final expected = knownRole;
  Future<List<Map<String, dynamic>>>? clientF;
  Future<HomeRecordRead>? homeRecordF;
  Future<List<Map<String, dynamic>>>? directoryF;
  // A cold open does not know the role yet. The client row is one small
  // read, so it starts anyway and overlaps the role call. A staff sign-in
  // already knows, and starts the directory instead.
  if (userId != null && expected != "coach" && expected != "owner") {
    clientF = _timed(
      "client-row",
      SupabaseService.fetchClientRows([userId], includeBilling: false),
      <Map<String, dynamic>>[],
    );
    homeRecordF = _beginHomeRecordRead(userId);
  } else if (expected == "coach" || expected == "owner") {
    directoryF = _timed("directory", _directory(), <Map<String, dynamic>>[], fatal: true);
  }

  final role = await (roleGate ?? Future<String?>.value(expected ?? await SupabaseService.currentRole()));
  if (generation != _loadGeneration) return;
  if (knownRole != null && role != knownRole) {
    _loadGeneration++;
    await SupabaseService.signOut();
    throw Exception(_wrongRoleMessage(knownRole));
  }
  LaunchTiming.phase("role ${role ?? "none"}");
  if (knownRole != null) LaunchQueryLog.note("signed in as $knownRole");

  await _openForRole(
    hold: hold,
    generation: generation,
    userId: userId,
    role: role,
    clearSamples: true,
    bookingF: bookingF,
    planF: planF,
    settingsF: settingsF,
    waiverF: waiverF,
    clientF: clientF,
    homeRecordF: homeRecordF,
    directoryF: directoryF,
  );
}

Future<void> _primeOpenSpots(_Hold hold, int generation) async {
  try {
    if (SupabaseService.currentUser == null) return;
    final spots = await SupabaseService.loadOpenSpots();
    if (generation == _loadGeneration) hold.spots.ready(spots);
  } catch (e) {
    // ignore: avoid_print
    print("[open spots] $e");
  }
}

/// Own rows for a client. The whole list for a coach or the owner.
/// A client snapshot on this phone counts as knowing the role, so a warm
/// open does not wait on the network before choosing the narrower read.
Future<List<Map<String, dynamic>>> _bookingRowsForRole({
  required String? knownRole,
  required String? userId,
  required Future<String?>? roleGate,
  required String from,
  required String to,
}) async {
  var role = knownRole;
  if (role == null && userId != null) {
    final saved = await BootstrapCache.read(userId);
    if (saved?["isClient"] == true) role = "client";
  }
  role ??= await (roleGate ?? SupabaseService.currentRole());
  if (role == "client" && userId != null) {
    return SupabaseService.fetchBookingRows(from: from, to: to, clientId: userId);
  }
  if (role == "coach" || role == "owner") {
    return SupabaseService.fetchBookingRows(from: from, to: to);
  }
  return const [];
}

String _wrongRoleMessage(String role) {
  if (role == "client") return "This account isn't set up as a client.";
  if (role == "owner") return "This account isn't the owner account.";
  return "This account isn't set up as a coach.";
}

bool _shellVisible(dynamic ref) {
  try {
    if (ref.read(clientSignedInProvider) == true) return true;
    if (ref.read(trainerAuthProvider) != null) return true;
  } catch (_) {}
  return false;
}

Future<CachedFirstScreen?> _cachedScreen(String userId) async {
  await BootstrapCache.activate(userId);
  final json = await BootstrapCache.read(userId);
  if (json == null) return null;
  return SupabaseService.decodeFirstScreen(json);
}

Future<List<Map<String, dynamic>>> _directory() async {
  try {
    return await SupabaseService.loadProfileDirectoryOffMain();
  } catch (e) {
    LaunchQueryLog.note("directory off-main failed, using the client library: $e");
    return SupabaseService.loadProfileDirectory();
  }
}

Future<void> _openForRole({
  required _Hold hold,
  required int generation,
  required String? userId,
  required String? role,
  required bool clearSamples,
  required Future<List<Map<String, dynamic>>> bookingF,
  required Future<List<Map<String, dynamic>>> planF,
  required Future<Map<String, dynamic>?> settingsF,
  required Future<List<Map<String, dynamic>>> waiverF,
  Future<List<Map<String, dynamic>>>? clientF,
  Future<HomeRecordRead>? homeRecordF,
  Future<List<Map<String, dynamic>>>? directoryF,
}) async {
  if (role == "client" && userId != null) {
    await _openClient(
      hold: hold,
      generation: generation,
      me: userId,
      clearSamples: clearSamples,
      bookingF: bookingF,
      planF: planF,
      settingsF: settingsF,
      waiverF: waiverF,
      clientF: clientF,
      homeRecordF: homeRecordF,
    );
    return;
  }
  if (role == "coach" || role == "owner") {
    PromptData.markReadyViaStaff();
    await _openStaff(
      hold: hold,
      generation: generation,
      userId: userId,
      clearSamples: clearSamples,
      bookingF: bookingF,
      planF: planF,
      settingsF: settingsF,
      waiverF: waiverF,
      directoryF: directoryF,
    );
    return;
  }
  PromptData.reset();
  LoginPrompts.finishDashboardLoad();
  LaunchTiming.markDashboardUsable("no profile");
}

Future<void> _openClient({
  required _Hold hold,
  required int generation,
  required String me,
  required bool clearSamples,
  required Future<List<Map<String, dynamic>>> bookingF,
  required Future<List<Map<String, dynamic>>> planF,
  required Future<Map<String, dynamic>?> settingsF,
  required Future<List<Map<String, dynamic>>> waiverF,
  Future<List<Map<String, dynamic>>>? clientF,
  Future<HomeRecordRead>? homeRecordF,
}) async {
  final heldF = SupabaseService.fetchHeldGhostPlanRows();
  clientF ??= _timed(
    "client-row",
    SupabaseService.fetchClientRows([me], includeBilling: false),
    <Map<String, dynamic>>[],
  );
  // Not [_timed] with an empty-list fallback. A slow or failed read used to
  // come back as [] — the same shape as a client who really has no row — so
  // both intakes looked incomplete and that blank snapshot was saved.
  homeRecordF ??= _beginHomeRecordRead(me);
  if (clearSamples) hold.homeLoad.markLoading();
  // A failed read must throw. An empty list is a client who has not signed,
  // and the two used to look the same.
  final signaturesF = _timed(
    "waiver-signatures",
    SupabaseService.loadWaiverSignatures(clientId: me),
    <WaiverSignatureRecord>[],
    fatal: true,
  );
  final clientRows = await clientF;
  final bookingRows = await bookingF;
  final planRows = mergeHeldGhostRows(await planF, await heldF);
  if (generation != _loadGeneration) return;
  final homeRead = await _ifReady(homeRecordF);
  final profile = SupabaseService.provisionalProfile(role: "client");
  final roster = SupabaseService.rosterFromParts([profile], clientRows);
  final bookings = SupabaseService.bookingsFromRows(bookingRows);
  final plans = SupabaseService.plansFromRows(planRows);
  final records = homeRead != null && homeRead.succeeded
      ? SupabaseService.recordsFromDashboardRows(homeRead.rows)
      : <String, ClientRecord>{};
  if (clearSamples) _clearSamples(hold);
  _paint(
    hold,
    profile,
    roster,
    const [],
    bookings,
    records,
    plans,
    const [],
    null,
    keepPay: hold.payReady,
    replaceTrainers: clearSamples,
    replaceRecords: records.isNotEmpty || clearSamples,
    replaceWaivers: clearSamples,
  );
  if (clearSamples) {
    final ownId = _restoreSession(hold, profile, roster, const [], bookings, records);
    if (ownId == _signedOut) {
      PromptData.reset();
      return;
    }
  } else {
    final homeRecord = records[me];
    if (homeRecord != null) {
      hold.ownRecord.update((existing) => existing.mergeHomeFrom(homeRecord));
    }
  }
  _applyTourSeenFromClientRows(hold, clientRows, me);
  unawaited(_applyWaiverSignatures(hold, signaturesF, generation));
  LoginPrompts.finishDashboardLoad();
  LaunchTiming.markDashboardUsable("client home");
  LaunchQueryLog.note("client home painted; rounds=${blockingSignInRounds("client")}");
  _clientHomeParts = _ClientHomeParts(
    userId: me,
    directory: [profile],
    clientRows: clientRows,
    bookingRows: bookingRows,
    planRows: planRows,
  );
  _applyWhenReady(hold, generation, settingsF, waiverF);
  if (homeRead != null) {
    _noteHomeLoad(hold, generation, me, homeRead);
  } else {
    unawaited(homeRecordF.then((read) {
      if (generation != _loadGeneration) return;
      if (read.succeeded) _mergeHomeRows(hold, me, read.rows);
      _noteHomeLoad(hold, generation, me, read);
    }));
  }
  unawaited(_clientBehind(hold, generation, me, profile, clientRows, bookings));
  _loadExtras(hold, generation, me);
  unawaited(prefetchNetworkImages(_aboveFoldPhotos(
    profile: profile,
    roster: roster,
    trainers: const [],
    bookings: bookings,
  )));
}

Future<void> _openStaff({
  required _Hold hold,
  required int generation,
  required String? userId,
  required bool clearSamples,
  required Future<List<Map<String, dynamic>>> bookingF,
  required Future<List<Map<String, dynamic>>> planF,
  required Future<Map<String, dynamic>?> settingsF,
  required Future<List<Map<String, dynamic>>> waiverF,
  Future<List<Map<String, dynamic>>>? directoryF,
}) async {
  directoryF ??= _timed("directory", _directory(), <Map<String, dynamic>>[], fatal: true);
  final directory = await directoryF;
  if (generation != _loadGeneration) return;
  final profile = SupabaseService.sessionProfileIn(directory);
  final clientIds = [
    for (final p in directory)
      if (p["role"] == "client" && p["id"] is String) p["id"] as String,
  ];
  final coachIds = [
    for (final p in directory)
      if (p["role"] == "coach" && p["id"] is String) p["id"] as String,
  ];
  // Bookings and plans have been in flight since the directory started.
  // Contacts start with the row reads so the first paint already has email
  // and phone. The RPC still returns a row only to that person or the owner.
  final contactCopies = [for (final p in directory) Map<String, dynamic>.from(p)];
  final rows = await Future.wait<List<Map<String, dynamic>>>([
    _timed(
      "client-rows",
      SupabaseService.fetchClientRows(clientIds, includeBilling: false),
      <Map<String, dynamic>>[],
    ),
    _timed(
      "trainer-rows",
      SupabaseService.fetchTrainerRows(coachIds, columns: dashboardTrainerColumns),
      <Map<String, dynamic>>[],
    ),
    _timed(
      "profile_contact_for",
      SupabaseService.attachContacts(contactCopies).then((_) => contactCopies),
      contactCopies,
    ),
  ]);
  final bookingRows = await bookingF;
  final planRows = await planF;
  final settingsJson = await settingsF;
  if (generation != _loadGeneration) return;
  final clientRows = rows[0];
  final trainerRows = rows[1];
  final withContacts = rows[2];
  final roster = SupabaseService.rosterFromParts(withContacts, clientRows);
  final trainers = SupabaseService.trainersFromParts(withContacts, trainerRows);
  final bookings = SupabaseService.bookingsFromRows(bookingRows);
  final plans = SupabaseService.plansFromRows(planRows);
  final settings = SupabaseService.settingsFromJson(settingsJson);
  if (clearSamples) _clearSamples(hold);
  _paint(
    hold,
    profile,
    roster,
    trainers,
    bookings,
    const {},
    plans,
    const [],
    settings,
    keepPay: hold.payReady,
    replaceRecords: clearSamples,
    replaceWaivers: clearSamples,
  );
  if (clearSamples) {
    final ownId = _restoreSession(hold, profile, roster, trainers, bookings, const {});
    if (ownId == _signedOut) {
      PromptData.reset();
      return;
    }
  }
  LoginPrompts.finishDashboardLoad();
  LaunchTiming.markDashboardUsable("staff home");
  LaunchQueryLog.note("staff home painted; rounds=${blockingSignInRounds(profile?["role"] as String? ?? "coach")}");
  _applyWhenReady(hold, generation, settingsF, waiverF);
  _rememberScreen(
    userId: userId,
    directory: withContacts,
    clientRows: clientRows,
    trainerRows: trainerRows,
    bookingRows: bookingRows,
    recordRows: const [],
    ownRecord: null,
    planRows: planRows,
    waiverRows: const [],
    settings: settingsJson,
    isClient: false,
  );
  unawaited(_staffBehind(hold, generation, userId, withContacts, clientRows, trainerRows, bookingRows, planRows, settingsJson, roster, bookings));
  _loadExtras(hold, generation, userId);
  // The owner used to download the rest of the gym before the home screen
  // could open. It still starts now, after the schedule is visible.
  if (profile?["role"] == "owner") {
    unawaited(_loadPay(hold, generation));
    _startDeferred(hold, generation, null);
  }
  unawaited(prefetchNetworkImages(_aboveFoldPhotos(
    profile: SupabaseService.sessionProfileIn(withContacts) ?? profile,
    roster: roster,
    trainers: trainers,
    bookings: bookings,
  )));
}

void _applyTourSeenFromClientRows(
  _Hold hold,
  List<Map<String, dynamic>> clientRows,
  String me,
) {
  Map<String, dynamic>? row;
  for (final r in clientRows) {
    if (r["profile_id"]?.toString() == me) {
      row = r;
      break;
    }
  }
  if (row == null) return;
  final flags = tourSeenFromJson(row["tour_seen"] ?? row["tourSeen"]);
  if (!flags.dashboard && !flags.drawer) return;
  hold.ownRecord.update(
    (r) => r.copyWith(
      tourSeenDashboard: r.tourSeenDashboard || flags.dashboard,
      tourSeenDrawer: r.tourSeenDrawer || flags.drawer,
    ),
  );
}

Future<void> _applyWaiverSignatures(
  _Hold hold,
  Future<List<WaiverSignatureRecord>> signaturesF,
  int generation,
) async {
  try {
    final rows = await signaturesF;
    if (generation != _loadGeneration) return;
    final docs = [for (final row in rows) row.toSignedDocument()];
    if (docs.isNotEmpty) {
      hold.ownRecord.update((r) => r.mergeSignaturesFrom(docs));
    }
    PromptData.signaturesLoaded();
  } catch (e) {
    debugPrint("[bootstrap] waiver signatures: $e");
    if (generation == _loadGeneration) PromptData.signaturesFailedLoad();
  }
}

/// Loads the signed-in client's waiver signatures again. Returns true when
/// the list is known. A failure leaves whatever was already on screen and
/// does not mark those documents unsigned.
Future<bool> retryClientWaiverSignatures(dynamic ref) async {
  final me = SupabaseService.currentUser?.id;
  if (me == null) {
    PromptData.signaturesFailedLoad();
    return false;
  }
  final hold = _Hold.read(ref);
  try {
    final rows = await SupabaseService.loadWaiverSignatures(clientId: me);
    final docs = [for (final row in rows) row.toSignedDocument()];
    if (docs.isNotEmpty) {
      hold.ownRecord.update((r) => r.mergeSignaturesFrom(docs));
    }
    final ids = [
      for (final doc in ref.read(waiversProvider) as List<WaiverDoc>) doc.id,
    ];
    try {
      hold.equivalents.setAll(await SupabaseService.loadWaiverEquivalents(ids));
    } catch (e) {
      debugPrint("[bootstrap] waiver equivalents: $e");
    }
    PromptData.signaturesLoaded();
    return true;
  } catch (e) {
    debugPrint("[bootstrap] waiver signatures: $e");
    PromptData.signaturesFailedLoad();
    return false;
  }
}

void _applyWhenReady(
  _Hold hold,
  int generation,
  Future<Map<String, dynamic>?> settingsF,
  Future<List<Map<String, dynamic>>> waiverF,
) {
  unawaited(settingsF.then((row) {
    if (generation != _loadGeneration) return;
    final settings = SupabaseService.settingsFromJson(row);
    if (settings != null) hold.settings.update((_) => settings);
  }));
  unawaited(waiverF.then((rows) async {
    if (generation != _loadGeneration) return;
    final docs = SupabaseService.waiversFromRows(rows);
    hold.waivers.setAll(docs);
    _sectionInflight[GymSection.waivers] = Future<void>.value();
    PromptData.waiversLoaded();
    try {
      final pairs = await SupabaseService.loadWaiverEquivalents([
        for (final doc in docs) doc.id,
      ]);
      if (generation != _loadGeneration) return;
      hold.equivalents.setAll(pairs);
    } catch (e) {
      debugPrint("[bootstrap] waiver equivalents: $e");
    }
  }).catchError((Object _) {
    if (generation == _loadGeneration) PromptData.waiversLoaded();
  }));
}

Future<void> _clientBehind(
  _Hold hold,
  int generation,
  String me,
  Map<String, dynamic> profile,
  List<Map<String, dynamic>> clientRows,
  List<Booking> bookings,
) async {
  try {
    final directory = await _timed("directory", _directory(), <Map<String, dynamic>>[]);
    if (generation != _loadGeneration || directory.isEmpty) return;
    Map<String, dynamic>? self;
    for (final p in directory) {
      if (p["id"] == me) self = p;
    }
    final merged = <String, dynamic>{...profile, ...?self};
    await SupabaseService.attachContacts([merged]);
    if (generation != _loadGeneration) return;
    await SupabaseService.attachBilling(clientRows);
    if (generation != _loadGeneration) return;
    final roster = SupabaseService.rosterFromParts([merged], clientRows);
    hold.roster.setAll(roster);
    if (roster.isNotEmpty) hold.info.update((_) => roster.first);
    final coachIds = [
      for (final p in directory)
        if (p["role"] == "coach" && p["id"] is String) p["id"] as String,
    ];
    final trainerRows = await _timed(
      "trainer-rows",
      SupabaseService.fetchTrainerRows(coachIds, columns: dashboardTrainerColumns),
      <Map<String, dynamic>>[],
    );
    if (generation != _loadGeneration) return;
    final trainers = SupabaseService.trainersFromParts(directory, trainerRows);
    hold.trainers.setAll(trainers);
    unawaited(prefetchNetworkImages(_aboveFoldPhotos(
      profile: merged,
      roster: roster,
      trainers: trainers,
      bookings: bookings,
    )));
  } catch (e) {
    // ignore: avoid_print
    print("[loadAndSeedCoreData] client background failed: $e");
  }
}

Future<void> _staffBehind(
  _Hold hold,
  int generation,
  String? userId,
  List<Map<String, dynamic>> directory,
  List<Map<String, dynamic>> clientRows,
  List<Map<String, dynamic>> trainerRows,
  List<Map<String, dynamic>> bookingRows,
  List<Map<String, dynamic>> planRows,
  Map<String, dynamic>? settingsJson,
  List<ClientInfo> roster,
  List<Booking> bookings,
) async {
  try {
    final copies = [for (final p in directory) Map<String, dynamic>.from(p)];
    await SupabaseService.attachContacts(copies);
    if (generation != _loadGeneration) return;
    await SupabaseService.attachBilling(clientRows);
    if (generation != _loadGeneration) return;
    final nextRoster = SupabaseService.rosterFromParts(copies, clientRows);
    hold.roster.setAll(nextRoster);
    // The first paint already merged contacts. This refresh keeps pay that
    // loaded in between, then replaces the coach list. My Profile and the
    // Staff editor read email and phone off these trainers; a blank one is
    // kept from the coach already on screen so a missed contact read cannot
    // wipe a value the form just loaded.
    final nextTrainers = trainersKeepingPay(
      SupabaseService.trainersFromParts(copies, trainerRows),
      hold.trainers.snapshot(),
    );
    hold.paintedTrainers = nextTrainers;
    hold.trainers.setAll(nextTrainers);
    final recordRows = await _timed(
      "program-records",
      SupabaseService.fetchRecordRowsOffMain(staffDetailRecordColumns),
      <Map<String, dynamic>>[],
    );
    if (generation != _loadGeneration) return;
    final records = SupabaseService.recordsFromDashboardRows(recordRows);
    hold.records.setAll(records);
    hold.details.set(true);
    _rememberScreen(
      userId: userId,
      directory: copies,
      clientRows: clientRows,
      trainerRows: trainerRows,
      bookingRows: bookingRows,
      recordRows: recordRows,
      ownRecord: null,
      planRows: planRows,
      waiverRows: const [],
      settings: settingsJson,
      isClient: false,
    );
    unawaited(prefetchNetworkImages(_aboveFoldPhotos(
      profile: SupabaseService.sessionProfileIn(copies),
      roster: nextRoster,
      trainers: nextTrainers,
      bookings: bookings,
    )));
  } catch (e) {
    if (generation == _loadGeneration) hold.details.set(true);
    // ignore: avoid_print
    print("[loadAndSeedCoreData] staff background failed: $e");
  }
}

void _loadExtras(_Hold hold, int generation, String? me) {
  unawaited(_timed("renewals", SupabaseService.syncPackageRenewals(), <Map<String, dynamic>>[]).then((rows) {
    _patchExtras(hold, generation, (e) => e.copyWith(renewals: rows));
  }));
  unawaited(_timed("quiet-nudges", SupabaseService.loadQuietNudges(), <QuietNudge>[]).then((nudges) {
    _patchExtras(hold, generation, (e) => e.copyWith(nudges: nudges));
  }));
  unawaited(_timed("live-days", LiveActivity.openDays(), <String, String>{}).then((days) {
    _patchExtras(hold, generation, (e) => e.copyWith(liveDays: days));
  }));
  unawaited(_timed("charges", SupabaseService.loadCharges(), <Charge>[]).then((charges) {
    if (generation != _loadGeneration) return;
    // loadCharges selects stripe_payment_intent_id, so the owner banner
    // can count unpaid rows as soon as this background load lands.
    hold.charges.setAll(charges, paymentIntentKnown: true);
    _sectionInflight[GymSection.charges] = Future<void>.value();
  }));
  if (me == null) return;
  unawaited(_timed("badges", SupabaseService.loadMeritBadgesFor(me), <EarnedBadge>[]).then((badges) {
    if (generation != _loadGeneration) return;
    hold.badges.setAll(badges);
    _sectionInflight[GymSection.badges] = Future<void>.value();
  }));
  unawaited(_timed("balance", SupabaseService.loadBalanceCents(me), 0).then((cents) {
    _patchExtras(
      hold,
      generation,
      (e) => e.copyWith(balanceCents: cents < 0 ? cents : null, clearBalance: cents >= 0),
    );
  }));
}

void _patchExtras(_Hold hold, int generation, DashboardExtras Function(DashboardExtras current) change) {
  if (generation != _loadGeneration) return;
  hold.extras.update(change);
}

/// Resolves with [future]'s value when it has already finished, otherwise
/// null so the caller can paint and apply the value later.
Future<T?> _ifReady<T>(Future<T> future) {
  final finished = Completer<T?>();
  future.then(finished.complete, onError: (_) {
    if (!finished.isCompleted) finished.complete(null);
  });
  return Future.any<T?>([
    finished.future,
    Future<T?>.delayed(Duration.zero, () => null),
  ]);
}

Map<String, dynamic> _recordPayload(Map<String, dynamic> row) =>
    SupabaseService.recordPayloadFromRow(row);

void _rememberScreen({
  required String? userId,
  required List<Map<String, dynamic>> directory,
  required List<Map<String, dynamic>> clientRows,
  required List<Map<String, dynamic>> trainerRows,
  required List<Map<String, dynamic>> bookingRows,
  required List<Map<String, dynamic>> recordRows,
  required Map<String, dynamic>? ownRecord,
  required List<Map<String, dynamic>> planRows,
  required List<Map<String, dynamic>> waiverRows,
  required Map<String, dynamic>? settings,
  required bool isClient,
}) {
  _saveSnapshot(userId, () {
    final payload = SupabaseService.encodeFirstScreen(
      directory: directory,
      clientRows: clientRows,
      trainerRows: trainerRows,
      bookingRows: bookingRows,
      recordRows: recordRows,
      ownRecord: ownRecord,
      planRows: planRows,
      waiverRows: waiverRows,
      settings: settings,
      payRows: _pendingPayload?["payRows"] is List ? SupabaseService.payRowsFrom(_pendingPayload!["payRows"]) : null,
      isClient: isClient,
    );
    final extras = _pendingPayload?["extras"];
    if (extras is Map) payload["extras"] = extras;
    return payload;
  });
}

const _signedOut = "__signed_out__";

Map<String, dynamic>? _pendingPayload;
String? _pendingUser;

Future<T> _timed<T>(String name, Future<T> future, T fallback, {bool fatal = false}) {
  final sw = Stopwatch()..start();
  return future.then((value) {
    LaunchQueryLog.note("$name ${sw.elapsedMilliseconds}ms");
    LaunchTiming.phase("$name ${sw.elapsedMilliseconds}ms");
    return value;
  }).catchError((Object e) {
    LaunchQueryLog.note("$name failed ${sw.elapsedMilliseconds}ms: $e");
    LaunchTiming.phase("$name failed ${sw.elapsedMilliseconds}ms");
    if (fatal) throw e;
    debugPrint("[bootstrap] $name fallback: $e");
    return fallback;
  });
}

/// A client home-record read. [succeeded] is false only when the read failed.
/// An empty [rows] list with [succeeded] is a real "no row" result.
class HomeRecordRead {
  const HomeRecordRead.success(this.rows) : failed = false;
  const HomeRecordRead.failed()
      : rows = const [],
        failed = true;

  final List<Map<String, dynamic>> rows;
  final bool failed;

  bool get succeeded => !failed;
}

/// Two pauses after the first attempt. The dashboard stays on the loading
/// state until one attempt returns or these are used up.
@visibleForTesting
const homeRecordRetryDelays = <Duration>[
  Duration(milliseconds: 500),
  Duration(milliseconds: 1500),
];

typedef HomeRecordFetcher = Future<List<Map<String, dynamic>>> Function();

/// True when [read] is a finished successful read, including an empty row
/// list. A failure, and a read that has not finished, must not be saved.
@visibleForTesting
bool shouldPersistClientHomeSnapshot(HomeRecordRead? read) => read != null && read.succeeded;

@visibleForTesting
Future<HomeRecordRead> readClientHomeRecord(
  String profileId, {
  HomeRecordFetcher? fetch,
  Future<void> Function(Duration delay)? wait,
}) async {
  final fetcher = fetch ??
      () => SupabaseService.fetchRecordRowsOffMain(clientHomeRecordColumns, profileId: profileId);
  final pause = wait ?? (Duration delay) => Future<void>.delayed(delay);
  final sw = Stopwatch()..start();
  final attempts = homeRecordRetryDelays.length + 1;
  Object? lastError;
  for (var attempt = 0; attempt < attempts; attempt++) {
    if (attempt > 0) await pause(homeRecordRetryDelays[attempt - 1]);
    try {
      final rows = await fetcher();
      LaunchQueryLog.note("home-record ${sw.elapsedMilliseconds}ms");
      LaunchTiming.phase("home-record ${sw.elapsedMilliseconds}ms");
      return HomeRecordRead.success(rows);
    } catch (e) {
      lastError = e;
      debugPrint("[bootstrap] home-record fallback (attempt ${attempt + 1}/$attempts): $e");
      LaunchQueryLog.note("home-record fallback ${sw.elapsedMilliseconds}ms: $e");
      LaunchTiming.phase("home-record fallback ${sw.elapsedMilliseconds}ms");
    }
  }
  debugPrint("[bootstrap] home-record fallback exhausted: $lastError");
  LaunchQueryLog.note("home-record fallback exhausted: $lastError");
  return const HomeRecordRead.failed();
}

Future<HomeRecordRead>? _homeInflight;

/// Last home-record attempt failed, even if a previous good snapshot is
/// still on screen. Coming back to the app tries the read again.
bool _homeRecordStale = false;

Future<HomeRecordRead> _beginHomeRecordRead(String profileId) {
  final running = _homeInflight;
  if (running != null) return running;
  late final Future<HomeRecordRead> future;
  future = readClientHomeRecord(profileId).whenComplete(() {
    if (identical(_homeInflight, future)) _homeInflight = null;
  });
  _homeInflight = future;
  return future;
}

class _ClientHomeParts {
  const _ClientHomeParts({
    required this.userId,
    required this.directory,
    required this.clientRows,
    required this.bookingRows,
    required this.planRows,
  });

  final String userId;
  final List<Map<String, dynamic>> directory;
  final List<Map<String, dynamic>> clientRows;
  final List<Map<String, dynamic>> bookingRows;
  final List<Map<String, dynamic>> planRows;
}

_ClientHomeParts? _clientHomeParts;

void _mergeHomeRows(_Hold hold, String me, List<Map<String, dynamic>> rows) {
  final record = SupabaseService.recordsFromDashboardRows(rows)[me];
  if (record == null) return;
  hold.ownRecord.update((existing) => existing.mergeHomeFrom(record));
  hold.records.setAll({me: record});
}

void _noteHomeLoad(_Hold hold, int generation, String me, HomeRecordRead read) {
  if (generation != _loadGeneration) return;
  _homeRecordStale = !read.succeeded;
  if (!read.succeeded) {
    // A refresh that fails keeps the record already on screen. Only the
    // first load, with nothing successful behind it, is a failure the
    // dashboard can show.
    if (!hold.homeLoad.isLoaded) hold.homeLoad.markFailed();
    return;
  }
  hold.details.set(true);
  hold.homeLoad.markLoaded();
  final parts = _clientHomeParts;
  if (parts == null || parts.userId != me || !shouldPersistClientHomeSnapshot(read)) return;
  _rememberScreen(
    userId: parts.userId,
    directory: parts.directory,
    clientRows: parts.clientRows,
    trainerRows: const [],
    bookingRows: parts.bookingRows,
    recordRows: const [],
    ownRecord: read.rows.isEmpty ? null : _recordPayload(read.rows.first),
    planRows: parts.planRows,
    waiverRows: const [],
    settings: null,
    isClient: true,
  );
}

/// Asks for the home record again after a failed read. A tap on the
/// dashboard row and a return to the foreground both come through here.
Future<void> retryClientHomeRecord(dynamic ref) async {
  if (_homeInflight != null) {
    await _homeInflight;
    return;
  }
  final String me;
  try {
    if (ref.read(clientSignedInProvider) != true) return;
    final id = ref.read(clientInfoProvider).id;
    if (id is! String || id.isEmpty) return;
    if (SupabaseService.currentUser == null) return;
    me = id;
  } catch (e) {
    debugPrint("[bootstrap] home-record fallback: $e");
    return;
  }
  final hold = _Hold.read(ref);
  final generation = _loadGeneration;
  if (!hold.homeLoad.isLoaded) hold.homeLoad.markLoading();
  final read = await _beginHomeRecordRead(me);
  if (read.succeeded) _mergeHomeRows(hold, me, read.rows);
  _noteHomeLoad(hold, generation, me, read);
}

/// Retries only when the last home-record attempt failed.
Future<void> retryClientHomeRecordOnResume(dynamic ref) {
  if (!_homeRecordStale) return Future<void>.value();
  return retryClientHomeRecord(ref);
}

final homeRecordRetryProvider = Provider<Future<void> Function()>((ref) {
  return () => retryClientHomeRecord(ref);
});

Map<String, String> _liveDaysFrom(Object? raw) {
  final out = <String, String>{};
  if (raw is Map) {
    for (final entry in raw.entries) {
      final day = entry.value?.toString() ?? "";
      if (day.isNotEmpty) out[entry.key.toString()] = day;
    }
  } else if (raw is List) {
    for (final row in raw) {
      if (row is! Map) continue;
      final id = row["client_id"]?.toString() ?? "";
      final day = row["day_id"]?.toString() ?? "";
      if (id.isNotEmpty && day.isNotEmpty) out[id] = day;
    }
  }
  return out;
}

List<String?> _aboveFoldPhotos({
  required Map<String, dynamic>? profile,
  required List<ClientInfo> roster,
  required List<Trainer> trainers,
  required List<Booking> bookings,
}) {
  final today = isoDate(DateTime.now());
  final urls = <String?>[profile?["photo_url"] as String?];
  final people = {for (final c in roster) c.id: c.photo};
  final coaches = {for (final t in trainers) t.id: t.photo};
  for (final b in bookings.where((b) => b.date == today)) {
    urls.add(people[b.clientId]);
    urls.add(coaches[b.trainerId]);
  }
  return urls;
}

void _applyExtras(_Hold hold, Map<String, dynamic> extras) {
  if (extras.containsKey("badges")) {
    hold.badges.setAll(SupabaseService.badgesFromRows(SupabaseService.asRowList(extras["badges"])));
    _sectionInflight[GymSection.badges] = Future<void>.value();
  }
  if (extras.containsKey("charges")) {
    final rows = SupabaseService.asRowList(extras["charges"]);
    // The bootstrap RPC omits stripe_payment_intent_id. An empty list has
    // nothing to mis-count; a list whose rows include the key (the direct
    // charges query, or a later snapshot of it) is safe to count.
    hold.charges.setAll(
      SupabaseService.chargesFromRows(rows),
      paymentIntentKnown: chargeRowsKnowPaymentIntent(rows),
    );
    _sectionInflight[GymSection.charges] = Future<void>.value();
  }
  final nudges = [
    for (final row in SupabaseService.asRowList(extras["quietNudges"]))
      if (QuietNudge.fromJson(row) != null) QuietNudge.fromJson(row)!,
  ];
  final balance = extras["balanceCents"];
  hold.extras.replace(DashboardExtras(
    balanceCents: balance is num && balance < 0 ? balance.toInt() : null,
    renewals: SupabaseService.asRowList(extras["renewals"]),
    liveDays: _liveDaysFrom(extras["liveDays"]),
    nudges: nudges,
  ));
}

/// Encodes and writes the snapshot after the dashboard has a chance to
/// paint. The disk write used to finish before the shell was allowed up.
void _saveSnapshot(String? userId, Map<String, dynamic> Function() build) {
  if (userId == null) return;
  unawaited(Future<void>(() async {
    try {
      final payload = build();
      _pendingPayload = payload;
      _pendingUser = userId;
      await BootstrapCache.write(userId, payload);
    } catch (e) {
      // ignore: avoid_print
      print("[bootstrap] snapshot save failed: $e");
    }
  }));
}

void _paint(
  _Hold hold,
  Map<String, dynamic>? profile,
  List<ClientInfo> roster,
  List<Trainer> trainers,
  List<Booking> bookings,
  Map<String, ClientRecord> records,
  List<MembershipPlan> plans,
  List<WaiverDoc> waivers,
  PlatformSettings? settings, {
  required bool keepPay,
  bool replaceTrainers = true,
  bool replaceRecords = true,
  bool replaceWaivers = true,
}) {
  var next = trainers;
  if (keepPay && hold.pay.ready) {
    next = trainersKeepingPay(trainers, hold.trainers.snapshot());
  }
  hold.paintedTrainers = next;
  hold.roster.setAll(roster);
  if (replaceTrainers) hold.trainers.setAll(next);
  hold.bookings.setAll(bookings);
  // Server lists replace the built-in sample, including an empty list.
  hold.plans.setAll(plans);
  if (replaceWaivers) hold.waivers.setAll(waivers);
  if (settings != null) hold.settings.update((_) => settings);
  if (replaceRecords) hold.records.setAll(records);
  // profile is restored by the caller; kept in the signature so a paint
  // always travels with the person it belongs to.
  assert(profile == null || profile["id"] != null);
}

/// Returns the signed-in client id, null for staff, or [_signedOut].
String? _restoreSession(
  _Hold hold,
  Map<String, dynamic>? profile,
  List<ClientInfo> roster,
  List<Trainer> trainers,
  List<Booking> bookings,
  Map<String, ClientRecord> records,
) {
  if (profile == null) return null;
  final role = profile["role"] as String?;
  final id = profile["id"] as String;
  if (role == "owner") {
    hold.role.set("trainer");
    hold.auth.signIn("owner");
  } else if (role == "coach" && trainers.any((t) => t.id == id)) {
    hold.role.set("trainer");
    hold.auth.signIn(id);
  } else if (role == "coach") {
    unawaited(SupabaseService.signOut());
    return _signedOut;
  } else if (role == "client") {
    final matches = roster.where((c) => c.id == id);
    if (matches.isEmpty) {
      unawaited(SupabaseService.signOut());
      return _signedOut;
    }
    hold.role.set("client");
    hold.ownClientId = id;
    hold.info.update((_) => matches.first);
    hold.ownRecord.update((_) => records[id] ?? ClientRecord(id: id));
    hold.clientBookings.setAll(bookings.where((b) => b.clientId == id).toList());
    hold.signedIn.signIn();
    _armPush(hold, prompt: false);
    LoginPrompts.arm();
    return id;
  }
  if (role == "owner" || role == "coach") _armPush(hold, prompt: role == "owner");
  if (role == "coach") LoginPrompts.arm();
  return null;
}

bool _pushPrompted = false;

void _armPush(_Hold _, {required bool prompt}) {
  unawaited(PushService.attachHandlers());
  if (prompt && !_pushPrompted) {
    _pushPrompted = true;
    unawaited(PushService.registerForCurrentUser());
  }
  PushService.onOpenRoute = NotificationHandoff.receive;
}

void _clearSamples(_Hold hold) {
  hold.points.setAll(const <PointsLedgerEntry>[]);
  hold.badges.setAll(const <EarnedBadge>[]);
  hold.challenges.setAll(const <Challenge>[]);
  hold.charges.setAll(const <Charge>[], paymentIntentKnown: false);
}

void _startDeferred(_Hold hold, int generation, String? ownClientId) {
  void later<T>(Future<T> f, String what, void Function(T) apply) {
    unawaited(f.then((v) {
      if (generation == _loadGeneration) apply(v);
    }).catchError((Object e) {
      // ignore: avoid_print
      print("[loadAndSeedCoreData] $what load failed: $e");
    }));
  }

  // The owner's per-coach switches. The owner gets every coach's row, a coach
  // gets their own. Until this answers the app hides nothing; the server
  // enforces every switch regardless.
  hold.permissions.clear();
  if (ownClientId == null) {
    later(SupabaseService.loadCoachPermissionRows(), "coach permissions", (rows) {
      hold.permissions.setAll({
        for (final e in rows.entries) e.key: CoachPermissions.fromRow(e.value),
      });
    });
  }
  later(SupabaseService.loadPointsLedgerAll(), "points", hold.points.setAll);
  later(SupabaseService.loadMeritBadgesAll(), "badges", hold.badges.setAll);
  later(SupabaseService.loadChallenges(), "challenges", hold.challenges.setAll);
  later(SupabaseService.loadChallengeTemplates(), "challenge_templates", hold.templates.setAll);
  later(SupabaseService.loadCharges(), "charges", (rows) {
    hold.charges.setAll(rows, paymentIntentKnown: true);
  });
  later(SupabaseService.loadBlockedTime(), "blocked time", hold.blocked.setAll);
  later(SupabaseService.loadProducts(), "products", hold.products.setAll);
  later(SupabaseService.loadCoupons(), "coupons", hold.coupons.setAll);
  later(SupabaseService.loadProgramsLibrary(), "programs", hold.programs.setAll);
  later(SupabaseService.loadNutritionLibrary(), "nutrition", hold.nutrition.setAll);
  later(SupabaseService.loadCustomMeals(), "custom meals", hold.meals.setAll);
  // Not gated on [generation]: see [_loadExerciseCatalog].
  unawaited(_loadExerciseCatalog(hold.exercises, hold.exerciseStatus));
  later(SupabaseService.loadSquads(), "squads", hold.squads.setAll);
  later(SupabaseService.loadWaitlist(clientId: hold.ownClientId), "waitlist", hold.waitlist.setAll);
  later(SupabaseService.loadPackageCategories(), "package categories", hold.categories.setAll);
  later(SupabaseService.loadEquipment(), "equipment", hold.equipment.setAll);
  later(SupabaseService.loadIntakeFormTemplates(), "intake forms", hold.forms.setAll);
  later(SupabaseService.loadCoachMeritBadges(), "coach badges", hold.coachBadges.setAll);
  later(SupabaseService.loadCoachPrEvents(), "coach PR events", hold.prEvents.setAll);
  final own = ownClientId;
  later(SupabaseService.loadAllMessages(), "messages", (Map<String, List<CommMessage>> byClient) {
    _deliverFetchedMessages(hold, byClient, own);
  });
}

final Map<GymSection, Future<void>> _sectionInflight = {};

Future<void>? _exerciseLoad;

/// Loads the exercise library and shows it.
///
/// The library is one gym-wide table that every signed-in account reads the
/// same way, so a result is applied even when a newer sign-in load started
/// while it was in flight. Before, a result that arrived after the load
/// generation moved on was dropped without a word, and the page kept
/// showing the built-in sample list. A non-empty list is never replaced
/// with an empty one. [fresh] waits out a load already running and then
/// reads again, for a change that may have landed after it started.
Future<void> _loadExerciseCatalog(
  ExerciseCatalogNotifier catalog,
  ExerciseCatalogStatusNotifier status, {
  bool fresh = false,
}) {
  final running = _exerciseLoad;
  if (running != null) {
    if (!fresh) return running;
    return running.then((_) => _loadExerciseCatalog(catalog, status));
  }
  final load = () async {
    try {
      final rows = await SupabaseService.loadExercises();
      if (rows.isNotEmpty || catalog.isEmpty) catalog.setAll(rows);
      status.set(ExerciseCatalogStatus.loaded);
    } catch (e) {
      if (!status.isLoaded) status.set(ExerciseCatalogStatus.failed);
      // ignore: avoid_print
      print("[exercises] load failed: $e");
    } finally {
      _exerciseLoad = null;
    }
  }();
  _exerciseLoad = load;
  return load;
}

/// Asks for the exercise library again, for the Exercises page's
/// "Try again" button and for a page opened before the first load landed.
Future<void> reloadExerciseCatalog(WidgetRef ref) {
  final status = ref.read(exerciseCatalogStatusProvider.notifier);
  if (!status.isLoaded) status.set(ExerciseCatalogStatus.loading);
  return _loadExerciseCatalog(ref.read(exerciseCatalogProvider.notifier), status);
}
bool _fullBookingsLoaded = false;
final Map<String, Future<void>> _fullRecords = {};

void _installSignOutHook() {
  SupabaseService.afterSignOut ??= () {
    LoginPrompts.reset();
    _pushPrompted = false;
    _sectionInflight.clear();
    _fullRecords.clear();
    _fullBookingsLoaded = false;
    _homeInflight = null;
    _homeRecordStale = false;
    _clientHomeParts = null;
    clearLoadedComms();
    final ref = _realtimeRef;
    if (ref != null) _resetChatSession(ref);
  };
}

void _resetSections(int generation) {
  if (_sectionGeneration == generation) return;
  _sectionGeneration = generation;
  _sectionInflight.clear();
}

int _sectionGeneration = -1;

typedef ClientRecordRowsFetcher = Future<List<Map<String, dynamic>>> Function(
  String columns, {
  String? profileId,
});

@visibleForTesting
void resetSectionsForTest() {
  _sectionInflight.clear();
}

Future<void> ensureClientSections(
  dynamic ref,
  String screen, {
  @visibleForTesting ClientRecordRowsFetcher? fetchRecordRows,
  @visibleForTesting String? clientId,
}) =>
    _ensureAll(
      ref,
      sectionsForClientScreen(screen),
      fetchRecordRows: fetchRecordRows,
      clientId: clientId,
    );

Future<void> ensureStaffSections(dynamic ref, String screen) =>
    _ensureAll(ref, sectionsForStaffScreen(screen));

Future<void> _ensureAll(
  dynamic ref,
  Set<GymSection> sections, {
  ClientRecordRowsFetcher? fetchRecordRows,
  String? clientId,
}) async {
  final hasSession = clientId != null ? clientId.isNotEmpty : _hasSession();
  if (sections.isEmpty || !hasSession) return;
  final hold = _Hold.read(ref);
  final generation = _loadGeneration;
  await Future.wait(
    sections.map(
      (section) => _ensureOne(
        hold,
        generation,
        section,
        fetchRecordRows: fetchRecordRows,
        clientId: clientId,
      ),
    ),
  );
}

bool _hasSession() {
  try {
    return SupabaseService.currentUser != null;
  } catch (_) {
    return false;
  }
}

String? _currentUserId() {
  try {
    final id = SupabaseService.currentUser?.id;
    return (id == null || id.isEmpty) ? null : id;
  } catch (_) {
    return null;
  }
}

Future<void> _ensureOne(
  _Hold hold,
  int generation,
  GymSection section, {
  ClientRecordRowsFetcher? fetchRecordRows,
  String? clientId,
}) {
  final existing = _sectionInflight[section];
  if (existing != null) return existing;
  final future = _loadSection(
    hold,
    generation,
    section,
    fetchRecordRows: fetchRecordRows,
    clientId: clientId,
  );
  _sectionInflight[section] = future;
  return future;
}

Future<void> _loadSection(
  _Hold hold,
  int generation,
  GymSection section, {
  ClientRecordRowsFetcher? fetchRecordRows,
  String? clientId,
}) async {
  try {
    switch (section) {
      case GymSection.bookingsRest:
        final own = hold.ownClientId;
        final rows = await SupabaseService.loadBookings(clientId: own);
        if (generation != _loadGeneration) return;
        _fullBookingsLoaded = true;
        hold.bookings.setAll(rows);
        if (own != null) hold.clientBookings.setAll(rows);
        try {
          final spots = await SupabaseService.loadOpenSpots();
          if (generation == _loadGeneration) hold.spots.ready(spots);
        } catch (e) {
          // ignore: avoid_print
          print("[open spots] $e");
        }
      case GymSection.points:
        final rows = await SupabaseService.loadPointsLedgerAll();
        if (generation == _loadGeneration) hold.points.setAll(rows);
      case GymSection.badges:
        final rows = await SupabaseService.loadMeritBadgesAll();
        if (generation == _loadGeneration) hold.badges.setAll(rows);
      case GymSection.challenges:
        final rows = await SupabaseService.loadChallenges();
        if (generation == _loadGeneration) hold.challenges.setAll(rows);
      case GymSection.challengeTemplates:
        final rows = await SupabaseService.loadChallengeTemplates();
        if (generation == _loadGeneration) hold.templates.setAll(rows);
      case GymSection.charges:
        final rows = await SupabaseService.loadCharges();
        if (generation == _loadGeneration) hold.charges.setAll(rows, paymentIntentKnown: true);
      case GymSection.blocked:
        final rows = await SupabaseService.loadBlockedTime();
        if (generation == _loadGeneration) hold.blocked.setAll(rows);
      case GymSection.products:
        final rows = await SupabaseService.loadProducts();
        if (generation == _loadGeneration) hold.products.setAll(rows);
      case GymSection.coupons:
        // Clients check one code. The catalog is for the coach and the owner.
        if (hold.ownClientId != null) return;
        final rows = await SupabaseService.loadCoupons();
        if (generation == _loadGeneration) hold.coupons.setAll(rows);
      case GymSection.programs:
        final rows = await SupabaseService.loadProgramsLibrary();
        if (generation == _loadGeneration) hold.programs.setAll(rows);
      case GymSection.nutritionLibrary:
        final rows = await SupabaseService.loadNutritionLibrary();
        if (generation == _loadGeneration) hold.nutrition.setAll(rows);
      case GymSection.meals:
        final rows = await SupabaseService.loadCustomMeals();
        if (generation == _loadGeneration) hold.meals.setAll(rows);
      case GymSection.exercises:
        await _loadExerciseCatalog(hold.exercises, hold.exerciseStatus);
        // Never remember a load that didn't land, so opening Exercises
        // again asks the server again instead of keeping an empty page.
        if (!hold.exerciseStatus.isLoaded) _sectionInflight.remove(section);
      case GymSection.squads:
        final rows = await SupabaseService.loadSquads();
        if (generation == _loadGeneration) hold.squads.setAll(rows);
      case GymSection.waitlist:
        final rows = await SupabaseService.loadWaitlist(clientId: hold.ownClientId);
        if (generation == _loadGeneration) hold.waitlist.setAll(rows);
      case GymSection.categories:
        final rows = await SupabaseService.loadPackageCategories();
        if (generation == _loadGeneration) hold.categories.setAll(rows);
      case GymSection.equipment:
        final rows = await SupabaseService.loadEquipment();
        if (generation == _loadGeneration) hold.equipment.setAll(rows);
      case GymSection.forms:
        final rows = await SupabaseService.loadIntakeFormTemplates();
        if (generation == _loadGeneration) hold.forms.setAll(rows);
      case GymSection.coachBadges:
        final rows = await SupabaseService.loadCoachMeritBadges();
        if (generation == _loadGeneration) hold.coachBadges.setAll(rows);
      case GymSection.prEvents:
        final rows = await SupabaseService.loadCoachPrEvents();
        if (generation == _loadGeneration) hold.prEvents.setAll(rows);
      case GymSection.messages:
        final byClient = await SupabaseService.loadAllMessages();
        if (generation != _loadGeneration) return;
        _deliverFetchedMessages(hold, byClient, hold.ownClientId);
      case GymSection.plans:
        var rows = await SupabaseService.fetchPlanRows();
        if (hold.ownClientId != null) {
          rows = mergeHeldGhostRows(rows, await SupabaseService.fetchHeldGhostPlanRows());
        }
        final plans = SupabaseService.plansFromRows(rows);
        if (generation == _loadGeneration) hold.plans.setAll(plans);
      case GymSection.waivers:
        final rows = SupabaseService.waiversFromRows(await SupabaseService.fetchWaiverRows());
        if (generation == _loadGeneration) hold.waivers.setAll(rows);
      case GymSection.clientPlans:
        final own = clientId ?? hold.ownClientId ?? _currentUserId();
        if (own == null || own.isEmpty) {
          if (generation == _loadGeneration) _sectionInflight.remove(section);
          return;
        }
        final fetcher = fetchRecordRows ?? SupabaseService.fetchRecordRowsOffMain;
        final rows = await fetcher(clientPlansRecordColumns, profileId: own);
        if (generation != _loadGeneration) return;
        final loaded = SupabaseService.recordsFromDashboardRows(rows)[own];
        if (loaded != null) {
          hold.ownRecord.update((r) => r.mergePlansFrom(loaded));
        }
      case GymSection.clientProgress:
        final own = clientId ?? hold.ownClientId ?? _currentUserId();
        if (own == null || own.isEmpty) {
          if (generation == _loadGeneration) _sectionInflight.remove(section);
          return;
        }
        final fetcher = fetchRecordRows ?? SupabaseService.fetchRecordRowsOffMain;
        final rows = await fetcher(clientProgressRecordColumns, profileId: own);
        if (generation != _loadGeneration) return;
        final loaded = SupabaseService.recordsFromDashboardRows(rows)[own];
        if (loaded != null) {
          hold.ownRecord.update((r) => r.mergeProgressFrom(loaded));
        }
    }
  } catch (e) {
    // A failed section can be asked for again the next time its screen opens.
    if (generation == _loadGeneration) _sectionInflight.remove(section);
    // ignore: avoid_print
    print("[loadAndSeedCoreData] $section load failed: $e");
  }
}

/// The full client record, including workout logs. The coach dashboard's
/// first read leaves those out.
Future<void> ensureFullClientRecord(dynamic ref, String clientId) {
  if (clientId.isEmpty) return Future.value();
  return _fullRecords[clientId] ??= _loadFullClientRecord(ref, clientId);
}

Future<void> _loadFullClientRecord(dynamic ref, String clientId) async {
  try {
    final record = await SupabaseService.loadClientRecord(clientId);
    final current = Map<String, ClientRecord>.from(ref.read(trainerClientRecordsProvider));
    final existing = current[clientId];
    final signedIn = ref.read(clientInfoProvider).id == clientId;
    final live = signedIn
        ? commsKeepingLive(existing?.comms ?? const <CommMessage>[], ref.read(clientRecordProvider).comms)
        : (existing?.comms ?? const <CommMessage>[]);
    final merged = record.copyWith(comms: commsKeepingLive(record.comms, live));
    current[clientId] = merged;
    final records = ref.read(trainerClientRecordsProvider.notifier);
    records.setAll(current);
    records.mergeComms({clientId: merged.comms});
    if (signedIn) {
      ref.read(clientRecordProvider.notifier).update((_) => merged);
    }
  } catch (e) {
    _fullRecords.remove(clientId);
    // ignore: avoid_print
    print("[ensureFullClientRecord] $e");
  }
}

Future<void> _loadPay(_Hold hold, int generation) async {
  if (_payGeneration == generation) return;
  try {
    if (SupabaseService.currentUser == null) return;
  } catch (_) {
    return;
  }
  _payGeneration = generation;
  try {
    final paid = await SupabaseService.attachTrainerPay(hold.paintedTrainers);
    if (generation != _loadGeneration) return;
    // Contacts can land while this read is in flight. Keep the names,
    // email, and phone now on screen, and take pay from this read.
    final latest = hold.paintedTrainers;
    final payById = {for (final t in paid) t.id: t};
    final updated = [
      for (final t in latest)
        if (payById[t.id] == null) t else t.withPayFrom(payById[t.id]!),
    ];
    hold.paintedTrainers = updated;
    hold.trainers.setAll(updated);
    hold.markPay(true);
    final payload = _pendingPayload;
    final user = _pendingUser;
    if (payload != null && user != null) {
      payload["payRows"] = [
        for (final t in updated)
          {
            "profile_id": t.id,
            "commission_rate": t.commissionRate,
            "payout_mode": t.payoutMode,
            "payout_rate_cents": t.payoutRateCents,
            "referral_commission_percent": t.referralCommissionPercent,
          },
      ];
      await BootstrapCache.write(user, payload);
    }
  } catch (e) {
    if (generation == _loadGeneration) _payGeneration = -1;
    // ignore: avoid_print
    print("[ensureTrainerPay] $e");
  }
}

Future<void> ensureTrainerPay(dynamic ref) {
  final hold = _Hold.read(ref);
  hold.paintedTrainers = List<Trainer>.from(ref.read(trainersProvider) as List<Trainer>);
  hold.payReady = ref.read(trainerPayReadyProvider);
  return _loadPay(hold, _loadGeneration);
}

class TrainerPayReady extends Notifier<bool> {
  @override
  bool build() => false;
  void set(bool value) => state = value;
  bool get ready => state;
}

final trainerPayReadyProvider = NotifierProvider<TrainerPayReady, bool>(TrainerPayReady.new);

class _Hold {
  _Hold.read(dynamic ref)
      : roster = ref.read(trainerRosterProvider.notifier),
        trainers = ref.read(trainersProvider.notifier),
        bookings = ref.read(allBookingsProvider.notifier),
        plans = ref.read(membershipPlansProvider.notifier),
        waivers = ref.read(waiversProvider.notifier),
        equivalents = ref.read(waiverEquivalentsProvider.notifier),
        settings = ref.read(platformSettingsProvider.notifier),
        records = ref.read(trainerClientRecordsProvider.notifier),
        role = ref.read(roleProvider.notifier),
        auth = ref.read(trainerAuthProvider.notifier),
        info = ref.read(clientInfoProvider.notifier),
        ownRecord = ref.read(clientRecordProvider.notifier),
        clientBookings = ref.read(clientBookingsProvider.notifier),
        signedIn = ref.read(clientSignedInProvider.notifier),
        mode = ref.read(trainerModeProvider.notifier),
        pay = ref.read(trainerPayReadyProvider.notifier),
        points = ref.read(pointsLedgerProvider.notifier),
        badges = ref.read(earnedBadgesProvider.notifier),
        challenges = ref.read(challengesProvider.notifier),
        templates = ref.read(challengeTemplatesProvider.notifier),
        charges = ref.read(chargesProvider.notifier),
        permissions = ref.read(coachPermissionsProvider.notifier),
        blocked = ref.read(blockedTimesProvider.notifier),
        products = ref.read(productsProvider.notifier),
        coupons = ref.read(couponsProvider.notifier),
        programs = ref.read(programsLibraryProvider.notifier),
        nutrition = ref.read(nutritionLibraryProvider.notifier),
        meals = ref.read(customMealsProvider.notifier),
        exercises = ref.read(exerciseCatalogProvider.notifier),
        exerciseStatus = ref.read(exerciseCatalogStatusProvider.notifier),
        squads = ref.read(squadsProvider.notifier),
        waitlist = ref.read(waitlistProvider.notifier),
        spots = ref.read(openSpotsProvider.notifier),
        categories = ref.read(packageCategoriesProvider.notifier),
        equipment = ref.read(equipmentProvider.notifier),
        forms = ref.read(intakeFormTemplatesProvider.notifier),
        coachBadges = ref.read(coachMeritBadgesProvider.notifier),
        prEvents = ref.read(coachPrEventsProvider.notifier),
        owners = ref.read(ownerDirectoryProvider.notifier),
        extras = ref.read(dashboardExtrasProvider.notifier),
        details = ref.read(homeDetailsReadyProvider.notifier),
        homeLoad = ref.read(homeRecordLoadProvider.notifier),
        ownClientId = _readOwnClientId(ref);

  final TrainerRosterNotifier roster;
  final TrainersNotifier trainers;
  final AllBookingsNotifier bookings;
  final MembershipPlansNotifier plans;
  final WaiversNotifier waivers;
  final WaiverEquivalentsNotifier equivalents;
  final PlatformSettingsNotifier settings;
  final TrainerClientRecordsNotifier records;
  final RoleNotifier role;
  final TrainerAuthNotifier auth;
  final CoachPermissionsNotifier permissions;
  final ClientInfoNotifier info;
  final ClientRecordNotifier ownRecord;
  final ClientBookingsNotifier clientBookings;
  final ClientSignedIn signedIn;
  final TrainerModeNotifier mode;
  final TrainerPayReady pay;
  final PointsLedgerNotifier points;
  final EarnedBadgesNotifier badges;
  final ChallengesNotifier challenges;
  final ChallengeTemplatesNotifier templates;
  final ChargesNotifier charges;
  final BlockedTimesNotifier blocked;
  final ProductsNotifier products;
  final CouponsNotifier coupons;
  final ProgramsLibraryNotifier programs;
  final NutritionLibraryNotifier nutrition;
  final CustomMealsNotifier meals;
  final ExerciseCatalogNotifier exercises;
  final ExerciseCatalogStatusNotifier exerciseStatus;
  final SquadsNotifier squads;
  final WaitlistNotifier waitlist;
  final OpenSpotsNotifier spots;
  final PackageCategoriesNotifier categories;
  final EquipmentNotifier equipment;
  final IntakeFormTemplatesNotifier forms;
  final CoachMeritBadgesNotifier coachBadges;
  final CoachPrEventsNotifier prEvents;
  final OwnerDirectory owners;
  final DashboardExtrasNotifier extras;
  final HomeDetailsReady details;
  final HomeRecordLoadNotifier homeLoad;

  bool payReady = false;
  List<Trainer> paintedTrainers = const [];
  String? ownClientId;

  static String? _readOwnClientId(dynamic ref) {
    try {
      if (ref.read(clientSignedInProvider) != true) return null;
      final id = ref.read(clientInfoProvider).id as String;
      return id.isEmpty ? null : id;
    } catch (_) {
      return null;
    }
  }

  void markPay(bool ready) {
    payReady = ready;
    pay.set(ready);
  }
}

/// Bumped by every [loadAndSeedCoreData] call; see `later` inside it.
int _loadGeneration = 0;

/// Matches [_loadGeneration] once pay rates for that sign-in have been read.
int _payGeneration = -1;


/// Re-reads membership state — plan, freeze, cancellation — from the
/// server so a change made on another device shows here. A signed-in
/// client refreshes their own row; staff refresh the roster ([onlyId]
/// limits that to one client). Called when the app comes back to the
/// foreground and by the `clients` realtime channel.
Future<void> refreshClientInfos(dynamic ref, {String? onlyId}) async {
  if (SupabaseService.currentUser == null) return;
  if (ref.read(clientSignedInProvider) == true) {
    final ownId = ref.read(clientInfoProvider).id as String;
    if (ownId.isEmpty || (onlyId != null && onlyId != ownId)) return;
    final fresh = await SupabaseService.loadClientById(ownId);
    if (fresh != null) ref.read(clientInfoProvider.notifier).update((_) => fresh);
    return;
  }
  if (ref.read(trainerAuthProvider) == null) return;
  if (onlyId != null) {
    final fresh = await SupabaseService.loadClientById(onlyId);
    if (fresh != null) ref.read(trainerRosterProvider.notifier).update(onlyId, (_) => fresh);
  } else {
    ref.read(trainerRosterProvider.notifier).setAll(await SupabaseService.loadRoster());
  }
}

/// Shared by squad_dashboard_screen.dart (client) and squad_tab.dart (coach)
/// — every Squad mutation in both follows this same compute-then-persist-
/// then-apply shape. Returns whether the write succeeded; local state is
/// only ever updated after the real write does, so a failed save can't
/// leave the UI showing something the database doesn't actually have.
Future<bool> mutateSquad(dynamic ref, Squad squad, Squad Function(Squad) f) async {
  final next = f(squad);
  try {
    // A chat send is `chat: [entry, ...squad.chat]` and nothing else.
    // That goes through append_squad_chat_message, which prepends one
    // message and forces `from` to the caller. Other member edits still
    // update the row, and they leave chat alone when it did not change.
    if (isSquadChatPrepend(squad, next)) {
      await SupabaseService.appendSquadChatMessage(squad.id, next.chat.first);
    } else {
      await SupabaseService.updateSquadRow(
        squad.id,
        name: next.name,
        memberIds: next.memberIds,
        memberMeta: next.memberMeta,
        maxSize: next.maxSize,
        pendingInvites: next.pendingInvites,
        activity: next.activity,
        billingShared: next.billingShared,
        chat: sameSquadChat(squad.chat, next.chat) ? null : next.chat,
      );
    }
  } catch (e) {
    return false;
  }
  ref.read(squadsProvider.notifier).update(squad.id, (_) => next);
  return true;
}
