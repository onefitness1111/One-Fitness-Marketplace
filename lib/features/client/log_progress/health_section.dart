import "dart:async";

import "package:flutter/foundation.dart" show kIsWeb;
import "package:flutter/material.dart";
import "package:flutter_riverpod/flutter_riverpod.dart";

import "../../../core/health/health_connection.dart";
import "../../../core/health/health_stats.dart";
import "../../../core/health/health_sync.dart";
import "../../../core/health/wearable_reader.dart";
import "../../../core/health/whoop_link.dart";
import "../../../core/platform/web_fallback.dart";
import "../../../core/supabase/supabase_service.dart";
import "../../../core/theme/app_colors.dart";
import "../../../core/widgets/app_buttons.dart";
import "../../../core/widgets/app_card.dart";
import "../../../core/widgets/elastic_switch.dart";
import "../../../data/models/health_display.dart";
import "../../../data/models/widget_board.dart";
import "../../../data/providers/client_providers.dart";
import "../hidden_widgets.dart";
import "../widget_board.dart";
import "connect_device_sheet.dart";
import "health_panel.dart";

/// Overview on Log Progress. On-device numbers stay on screen even when the
/// health tables are not in the database yet. Sharing stays off until the
/// client turns it on and the save succeeds.
class HealthSection extends ConsumerStatefulWidget {
  const HealthSection({
    super.key,
    this.platform,
    this.read,
    this.save,
    this.loadShare,
    this.loadConnected,
    this.saveConnected,
    this.probeAccess,
    this.resumeRead,
    this.accountId,
    this.resolveAccount = true,
    this.loadWhoopBoard,
    this.startWhoop,
    this.openWhoop,
    this.syncWhoop,
    this.disconnectWhoop,
    this.setWhoopShare,
  });

  final HealthPlatform? platform;
  final Future<HealthReading?> Function()? read;
  final Future<HealthPersistOutcome> Function(HealthReading reading, bool share)? save;
  final Future<bool?> Function(String accountId)? loadShare;

  /// Saved "this account connected on this phone" flag. Defaults to
  /// [HealthConnectionStore], keyed by the account id.
  final Future<bool> Function(String? accountId)? loadConnected;
  final Future<void> Function(String? accountId, bool connected)? saveConnected;

  /// What the system will say about read access, without a permission sheet.
  /// On iOS that answer is null. Tests pass this so the widget never opens
  /// the health plugin.
  final Future<HealthAccessProbe> Function()? probeAccess;

  /// Read the phone's health data without requesting permission. Used on
  /// launch and on Refresh once a connection has been saved.
  final Future<HealthReading> Function()? resumeRead;

  /// Used when [resolveAccount] is false, so tests can save without a session.
  final String? accountId;
  final bool resolveAccount;

  /// WHOOP is optional. Tests pass these so the widget never calls the network.
  /// A null loader does nothing unless Supabase is already started.
  final Future<WhoopBoard> Function()? loadWhoopBoard;
  final Future<String> Function()? startWhoop;
  final Future<bool> Function(Uri uri)? openWhoop;
  final Future<WhoopBoard> Function()? syncWhoop;
  final Future<void> Function()? disconnectWhoop;
  final Future<void> Function(bool share)? setWhoopShare;

  @override
  ConsumerState<HealthSection> createState() => _HealthSectionState();
}

class _HealthSectionState extends ConsumerState<HealthSection> {
  HealthReading? _reading;
  bool _connected = false;
  bool _share = false;
  bool _busy = false;
  bool _linking = false;
  bool _checking = false;
  String? _note;
  WhoopLinkStatus _whoop = const WhoopLinkStatus.disconnected();
  List<HealthDay> _serverDays = const [];
  List<HealthWorkout> _serverWorkouts = const [];
  StreamSubscription<WhoopReturn>? _whoopReturns;

  HealthPlatform get _platform => widget.platform ?? WearableReader.platform;

  /// Phone builds, and tests that inject a resume, restore a saved connection
  /// before they offer Connect. The website has nothing to restore.
  bool get _tracksConnection =>
      widget.loadConnected != null ||
      widget.resumeRead != null ||
      widget.probeAccess != null ||
      _platform != HealthPlatform.other;

  @override
  void initState() {
    super.initState();
    _checking = _tracksConnection;
    _whoopReturns = WhoopReturns.stream.listen((event) {
      if (!mounted) return;
      if (!event.ok) {
        setState(() => _note = whoopErrorMessage(event.reason));
        return;
      }
      _finishWhoop();
    });
    _restore();
  }

  @override
  void dispose() {
    _whoopReturns?.cancel();
    super.dispose();
  }

  String? _account() {
    if (!widget.resolveAccount) return widget.accountId;
    try {
      return SupabaseService.currentUser?.id;
    } catch (_) {
      return null;
    }
  }

  String _coachName() => "your coaches";

  void _applyBoard(WhoopBoard board) {
    _whoop = board.status;
    _serverDays = board.days;
    _serverWorkouts = board.workouts;
  }

  Future<void> _loadWhoopBoard() async {
    try {
      final WhoopBoard board;
      if (widget.loadWhoopBoard != null) {
        board = await widget.loadWhoopBoard!();
      } else if (!SupabaseService.isReady) {
        return;
      } else {
        board = await const WhoopGateway().load();
      }
      if (!mounted) return;
      setState(() => _applyBoard(board));
    } catch (_) {}
  }

  Future<void> _startWhoop() async {
    setState(() {
      _busy = true;
      _note = null;
    });
    try {
      final url = widget.startWhoop != null ? await widget.startWhoop!() : await const WhoopGateway().start();
      final uri = Uri.tryParse(url);
      if (uri == null) {
        if (mounted) setState(() => _note = whoopErrorMessage(null));
        return;
      }
      final open = widget.openWhoop ?? const WhoopGateway().open;
      final opened = await open(uri);
      if (!mounted) return;
      if (!opened) setState(() => _note = "Couldn't open WHOOP sign-in. Try again.");
    } catch (_) {
      if (!mounted) return;
      setState(() => _note = whoopErrorMessage(null));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _finishWhoop() async {
    setState(() {
      _busy = true;
      _note = null;
    });
    try {
      final board = widget.syncWhoop != null ? await widget.syncWhoop!() : await const WhoopGateway().sync();
      if (!mounted) return;
      setState(() {
        _applyBoard(board);
        _note = board.status.connected ? "WHOOP is connected." : whoopErrorMessage(board.status.error);
      });
    } catch (_) {
      if (!mounted) return;
      setState(() => _note = "WHOOP is connected. Couldn't refresh just now.");
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _disconnectWhoop() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: AppColors.card,
        title: const Text("Disconnect WHOOP?"),
        content: const Text(
          "ONE Fitness stops reading recovery, strain, sleep, and the other WHOOP stats. You can connect again later.",
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text("Cancel")),
          TextButton(
            key: const Key("confirm-disconnect-whoop"),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text("Yes, disconnect"),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    setState(() => _busy = true);
    try {
      if (widget.disconnectWhoop != null) {
        await widget.disconnectWhoop!();
      } else if (SupabaseService.isReady) {
        await const WhoopGateway().disconnect();
      }
      if (!mounted) return;
      setState(() {
        _applyBoard(WhoopBoard.empty);
        _note = "WHOOP disconnected. Connect again whenever you want.";
      });
    } catch (_) {
      if (!mounted) return;
      setState(() => _note = "Couldn't disconnect WHOOP. Try again.");
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  double? _weightGoal() {
    final goal = ref.read(clientRecordProvider).progressGoal;
    if (goal == null || goal.kind != "weight") return null;
    return goal.target;
  }

  bool _hasWidget(String id, HealthReading? reading) {
    if (reading == null || !reading.hasAny) return false;
    final now = DateTime.now();
    return switch (id) {
      HealthWidgets.flags => healthFlags(days: reading.days, today: now, weightGoalLb: _weightGoal()).isNotEmpty,
      HealthWidgets.steps ||
      HealthWidgets.activeCal ||
      HealthWidgets.restingHr ||
      HealthWidgets.sleep ||
      HealthWidgets.recovery ||
      HealthWidgets.strain ||
      HealthWidgets.sleepPerformance ||
      HealthWidgets.hrv ||
      HealthWidgets.heartRate => healthStatTile(id, reading, now) != null,
      HealthWidgets.trends => true,
      HealthWidgets.workouts => reading.workouts.isNotEmpty,
      _ => false,
    };
  }

  List<String> _visible(HealthReading? reading, HealthDisplay display) {
    return visibleHealthWidgetIds(
      order: display.widgetOrder,
      hidden: display.hiddenWidgets,
      hasContent: (id) => _hasWidget(id, reading),
    );
  }

  void _persistLayout(HealthDisplay next) {
    final id = ref.read(clientInfoProvider).id;
    ref.read(clientRecordProvider.notifier).update((r) => r.copyWith(healthDisplay: next));
    if (!SupabaseService.isReady || id.isEmpty) return;
    _saveLayout(id, next);
  }

  Future<void> _saveLayout(String id, HealthDisplay next) async {
    try {
      await SupabaseService.updateClientHealthDisplay(id, next);
    } catch (_) {
      if (!mounted) return;
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text("Couldn't save that. Check your connection and try again.")));
    }
  }

  Widget _block(String id, HealthReading reading, {required bool compact}) {
    final now = DateTime.now();
    final goal = _weightGoal();
    return switch (id) {
      HealthWidgets.flags => HealthFlagList(
        flags: healthFlags(days: reading.days, today: now, weightGoalLb: goal),
        compact: compact,
      ),
      HealthWidgets.trends => HealthTrendsBlock(days: reading.days, now: now, weightGoalLb: goal, compact: compact),
      HealthWidgets.workouts => HealthWorkoutList(workouts: reading.workouts, now: now, compact: compact),
      _ => healthStatTile(id, reading, now, compact: compact) ?? const SizedBox.shrink(),
    };
  }

  void _openHidden() {
    showHiddenWidgetsSheet(
      context: context,
      readIds: (ref) => ref.watch(clientRecordProvider).healthDisplay.hiddenWidgets,
      labelOf: HealthWidgets.labelOf,
      showKeyFor: (id) => Key("health-sheet-show-$id"),
      onShow: (ref, id) {
        final display = ref.read(clientRecordProvider).healthDisplay;
        _persistLayout(display.showing(id));
      },
    );
  }

  Future<bool> _loadConnected(String? account) {
    if (widget.loadConnected != null) return widget.loadConnected!(account);
    return HealthConnectionStore().read(account);
  }

  Future<void> _saveFlag(String? account, bool connected) {
    if (widget.saveConnected != null) {
      return widget.saveConnected!(account, connected);
    }
    return HealthConnectionStore().write(account, connected);
  }

  Future<HealthAccessProbe> _probe() async {
    if (widget.probeAccess != null) return widget.probeAccess!();
    if (!WearableReader.supported) return const HealthAccessProbe();
    try {
      return await WearableReader().probeReadAccess();
    } catch (_) {
      return const HealthAccessProbe();
    }
  }

  /// No permission sheet. Null when this build cannot touch the health plugin
  /// and the test did not supply a reader.
  Future<HealthReading?> _silentRead() {
    if (widget.resumeRead != null) return widget.resumeRead!();
    if (!WearableReader.supported) return Future<HealthReading?>.value(null);
    return WearableReader().read();
  }

  Future<void> _restore() async {
    await _loadWhoopBoard();
    if (!mounted) return;
    if (_platform == HealthPlatform.other && widget.read == null && !_tracksConnection) {
      return;
    }
    final account = _account();
    if (account != null && account.isNotEmpty) {
      final savedShare = widget.loadShare != null
          ? await widget.loadShare!(account)
          : await HealthSync().loadShare(account);
      if (!mounted) return;
      if (savedShare != null) setState(() => _share = savedShare);
    }
    if (!_tracksConnection) {
      if (mounted) setState(() => _checking = false);
      return;
    }
    final remembered = await _loadConnected(account);
    if (!mounted) return;
    if (!remembered) {
      setState(() => _checking = false);
      return;
    }
    final probe = await _probe();
    if (!mounted) return;
    final action = planHealthResume(
      remembered: true,
      ios: _platform == HealthPlatform.ios,
      readPermission: probe.granted,
      needsInstall: probe.needsInstall,
    );
    if (action == HealthResumeAction.skip) {
      setState(() => _checking = false);
      return;
    }
    if (action == HealthResumeAction.revoked) {
      await _forget(account, "Access was turned off in the phone's health settings. Connect again to allow it.");
      return;
    }
    if (action == HealthResumeAction.unavailable) {
      setState(() {
        _checking = false;
        _connected = true;
        _note = "Install Health Connect, then come back and connect.";
      });
      return;
    }
    await _applySilentRead(account);
  }

  Future<void> _applySilentRead(String? account) async {
    try {
      final reading = await _silentRead();
      if (!mounted) return;
      if (reading == null) {
        setState(() {
          _checking = false;
          _connected = true;
          _note = "Still connected. Couldn't refresh just now.";
        });
        return;
      }
      await _keep(reading, share: _share);
    } on HealthAccessDenied {
      await _forget(account, "Access was turned off in the phone's health settings. Connect again to allow it.");
    } catch (error) {
      if (isHealthAuthorizationFailure(error)) {
        await _forget(account, "Access was turned off in the phone's health settings. Connect again to allow it.");
        return;
      }
      if (!mounted) return;
      setState(() {
        _connected = true;
        _note = "Still connected. Couldn't refresh just now.";
      });
    } finally {
      if (mounted) setState(() => _checking = false);
    }
  }

  Future<void> _forget(String? account, String note) async {
    await _saveFlag(account, false);
    if (!mounted) return;
    setState(() {
      _checking = false;
      _connected = false;
      _reading = null;
      _note = note;
    });
  }

  Future<void> _connect() async {
    if (kIsWeb || (_platform == HealthPlatform.other && widget.read == null)) {
      setState(
        () => _note = kIsWeb ? kAvailableInMobileApp : "Connect Apple Health on iPhone, or Health Connect on Android.",
      );
      return;
    }
    final choice = await showConnectDeviceSheet(
      context,
      platform: _platform,
      whoop: _whoop,
      healthConnected: _connected,
      connecting: _linking,
    );
    if (choice == null || !mounted) return;
    if (choice == "whoop") {
      await _startWhoop();
      return;
    }
    if (choice == "whoop_disconnect") {
      await _disconnectWhoop();
      return;
    }
    // Watch and Oura share the phone-health permission flow.
    if (choice != "apple_health" && choice != "health_connect") return;
    if (_connected) return;
    setState(() {
      _busy = true;
      _linking = true;
      _note = null;
    });
    try {
      HealthReading? reading;
      if (widget.read != null) {
        reading = await widget.read!();
      } else {
        final attempt = await WearableReader().connectAndRead();
        if (!mounted) return;
        if (attempt.needsInstall) {
          setState(() => _note = "Install Health Connect, then come back and connect.");
          return;
        }
        if (!attempt.granted || attempt.reading == null) {
          setState(() => _note = "Access wasn't allowed. You can turn it on in the phone's health settings.");
          return;
        }
        reading = attempt.reading;
      }
      if (reading == null || !mounted) return;
      await _keep(reading, share: _share);
    } catch (error) {
      if (!mounted) return;
      if (isHealthAuthorizationFailure(error)) {
        setState(() => _note = "Access wasn't allowed. You can turn it on in the phone's health settings.");
        return;
      }
      setState(() => _note = "Couldn't read health data. Try again.");
    } finally {
      if (mounted) {
        setState(() {
          _busy = false;
          _linking = false;
        });
      }
    }
  }

  /// Already connected. Read again. Do not open the system permission sheet.
  Future<void> _refresh() async {
    setState(() {
      _busy = true;
      _note = null;
    });
    try {
      await _applySilentRead(_account());
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _disconnect() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: AppColors.card,
        title: const Text("Disconnect health data?"),
        content: const Text(
          "ONE Fitness stops reading steps, heart rate, sleep, and the rest. "
          "Nothing is removed from the phone's health app. You can connect again later.",
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text("Cancel")),
          TextButton(
            key: const Key("confirm-disconnect-health"),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text("Yes, disconnect"),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    final account = _account();
    await _saveFlag(account, false);
    if (WearableReader.supported) {
      try {
        await WearableReader().disconnect();
      } catch (_) {}
    }
    if (!mounted) return;
    setState(() {
      _connected = false;
      _reading = null;
      _note = "Disconnected. Connect again whenever you want.";
    });
  }

  Future<void> _keep(HealthReading reading, {required bool share}) async {
    await _saveFlag(_account(), true);
    final outcome = await _save(reading, share);
    if (!mounted) return;
    setState(() {
      _reading = reading;
      _connected = true;
      _share = outcome.saved ? share : false;
      _note = reading.hasAny
          ? healthSaveNote(outcome: outcome, coachName: _coachName())
          : "Connected. Nothing from the last 90 days yet.";
    });
  }

  String _deviceButtonLabel(bool connected) {
    if (_checking) return "Checking…";
    if (_linking) return "Asking…";
    if (_busy) return "Refreshing…";
    if (connected) return "Refresh";
    return "Connect a device";
  }

  Future<HealthPersistOutcome> _save(HealthReading reading, bool share) {
    if (widget.save != null) return widget.save!(reading, share);
    return HealthSync().save(accountId: _account(), reading: reading, shareWithCoach: share);
  }

  Future<void> _toggle(bool next) async {
    final reading = _reading;
    if (reading != null && _connected) {
      final previous = _share;
      setState(() => _share = next);
      final outcome = await _save(reading, next);
      if (!mounted) return;
      setState(() {
        _share = outcome.saved ? next : previous;
        _note = healthSaveNote(outcome: outcome, coachName: _coachName());
      });
      return;
    }
    if (!_whoop.connected) return;
    final previous = _share;
    setState(() => _share = next);
    try {
      if (widget.setWhoopShare != null) {
        await widget.setWhoopShare!(next);
      } else if (SupabaseService.isReady) {
        await const WhoopGateway().setShare(_account(), next);
      } else {
        throw StateError("offline");
      }
      if (!mounted) return;
      setState(() {
        _note = healthSaveNote(
          outcome: HealthPersistOutcome(saved: true, storageUnavailable: false, shareApplied: next),
          coachName: _coachName(),
        );
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _share = previous;
        _note = "Couldn't save just now. Your coach can't see this until you turn sharing on.";
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final phone = _reading;
    final reading = overlayHealthReading(
      phone: phone,
      serverDays: _serverDays,
      serverWorkouts: _serverWorkouts,
      whoopSyncedAt: _whoop.lastSyncedAt,
    );
    final coach = _coachName();
    final connected = _connected;
    final record = ref.watch(clientRecordProvider);
    final display = record.healthDisplay;
    final visible = _visible(reading, display);
    final hidden = display.hiddenWidgets;
    final showEmpty = visible.isEmpty && hidden.isNotEmpty && reading != null && reading.hasAny;
    final units = boardUnits(visible: visible, pairs: display.rowPairs);
    return SingleChildScrollView(
      key: const Key("health-section"),
      padding: const EdgeInsets.fromLTRB(18, 12, 18, 24),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          AppCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text("Connected devices", style: TextStyle(fontWeight: FontWeight.w800)),
                const SizedBox(height: 4),
                Text(
                  _checking
                      ? "Checking your health connection…"
                      : connected && reading != null
                      ? syncedLine(reading.syncedAt, DateTime.now(), reading.sourceLabel, reading.deviceNames)
                      : connected
                      ? "Connected. Waiting for the latest numbers."
                      : kIsWeb
                      ? kAvailableInMobileApp
                      : "Nothing connected yet. Read only.",
                  style: TextStyle(fontSize: 12, height: 1.35, color: AppColors.mute),
                ),
                const SizedBox(height: 8),
                BtnGhost(
                  key: const Key("connect-device"),
                  onPressed: _busy || _checking ? null : (connected ? _refresh : _connect),
                  full: true,
                  child: Text(_deviceButtonLabel(connected)),
                ),
                if (connected && !_checking && !kIsWeb) ...[
                  const SizedBox(height: 4),
                  Align(
                    alignment: Alignment.centerLeft,
                    child: TextButton(
                      key: const Key("view-devices"),
                      onPressed: _busy ? null : _connect,
                      style: TextButton.styleFrom(
                        foregroundColor: AppColors.mute,
                        padding: EdgeInsets.zero,
                        minimumSize: Size.zero,
                        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                      ),
                      child: const Text("View devices", style: TextStyle(fontWeight: FontWeight.w700)),
                    ),
                  ),
                ],
                if (connected && !_checking) ...[
                  const SizedBox(height: 4),
                  Align(
                    alignment: Alignment.centerLeft,
                    child: TextButton(
                      key: const Key("disconnect-device"),
                      onPressed: _busy ? null : _disconnect,
                      style: TextButton.styleFrom(
                        foregroundColor: AppColors.mute,
                        padding: EdgeInsets.zero,
                        minimumSize: Size.zero,
                        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                      ),
                      child: const Text("Disconnect", style: TextStyle(fontWeight: FontWeight.w700)),
                    ),
                  ),
                ],
                if (_whoop.connected || _whoop.error != null) ...[
                  const SizedBox(height: 10),
                  Text(
                    "WHOOP",
                    style: TextStyle(fontWeight: FontWeight.w800, color: AppColors.gold),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    _whoop.connected
                        ? whoopConnectedLine(_whoop.lastSyncedAt, DateTime.now())
                        : whoopErrorMessage(_whoop.error),
                    key: const Key("whoop-status-line"),
                    style: TextStyle(fontSize: 12, height: 1.35, color: AppColors.mute),
                  ),
                  if (_whoop.connected) ...[
                    const SizedBox(height: 4),
                    Align(
                      alignment: Alignment.centerLeft,
                      child: TextButton(
                        key: const Key("disconnect-whoop-card"),
                        onPressed: _busy ? null : _disconnectWhoop,
                        style: TextButton.styleFrom(
                          foregroundColor: AppColors.mute,
                          padding: EdgeInsets.zero,
                          minimumSize: Size.zero,
                          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                        ),
                        child: const Text("Disconnect", style: TextStyle(fontWeight: FontWeight.w700)),
                      ),
                    ),
                  ],
                ],
              ],
            ),
          ),
          const WidgetLayoutHint(),
          if (showEmpty) HiddenWidgetsPrompt(buttonKey: const Key("health-add-widget"), onAdd: _openHidden),
          if (reading != null && visible.isNotEmpty)
            ClientWidgetBoard(
              units: units,
              canShare: HealthWidgets.canShareRow,
              itemBuilder: (id, {required compact}) => _block(id, reading, compact: compact),
              onHide: (id) => _persistLayout(display.hiding(id)),
              onMove: (id, gap) {
                final next = moveWidgetToGap(
                  order: display.widgetOrder,
                  visible: visible,
                  pairs: display.rowPairs,
                  units: units,
                  id: id,
                  gapIndex: gap,
                );
                _persistLayout(display.copyWith(widgetOrder: next.order, rowPairs: next.pairs));
              },
              onDrop: (dragged, onto) {
                final next = dropWidgetOnto(
                  order: display.widgetOrder,
                  visible: visible,
                  pairs: display.rowPairs,
                  units: units,
                  dragged: dragged,
                  onto: onto,
                  canShare: HealthWidgets.canShareRow,
                );
                _persistLayout(display.copyWith(widgetOrder: next.order, rowPairs: next.pairs));
              },
              onFullWidth: (id) {
                final next = unpairWidget(order: display.widgetOrder, pairs: display.rowPairs, id: id);
                _persistLayout(display.copyWith(rowPairs: next.pairs));
              },
              dragKey: (id) => Key("health-drag-$id"),
              itemKey: (id) => Key("health-widget-$id"),
              fullWidthKey: (id) => Key("health-full-$id"),
            ),
          AppCard(
            child: Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text("Share health stats with my coach", style: TextStyle(fontWeight: FontWeight.w800)),
                      const SizedBox(height: 4),
                      Text(
                        shareHealthCaption(coach),
                        style: TextStyle(fontSize: 12, height: 1.35, color: AppColors.mute),
                      ),
                    ],
                  ),
                ),
                ElasticSwitch(
                  key: const Key("share-health-toggle"),
                  value: _share,
                  onChanged: !_busy && !_checking && ((connected && phone != null) || _whoop.connected)
                      ? _toggle
                      : null,
                  thumbColor: AppColors.txt,
                  activeTrackColor: AppColors.line,
                  inactiveTrackColor: AppColors.bg,
                ),
              ],
            ),
          ),
          if (_note != null)
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: Text(_note!, style: TextStyle(fontSize: 12, height: 1.35, color: AppColors.mute)),
            ),
          if (hidden.isNotEmpty && !showEmpty)
            HiddenWidgetsList(
              ids: hidden,
              labelOf: HealthWidgets.labelOf,
              showKeyFor: (id) => Key("health-show-$id"),
              onShow: (id) => _persistLayout(display.showing(id)),
            ),
        ],
      ),
    );
  }
}
