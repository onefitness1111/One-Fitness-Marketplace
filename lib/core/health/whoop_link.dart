import "dart:async";

import "package:url_launcher/url_launcher.dart";

import "../supabase/supabase_service.dart";
import "health_stats.dart";

/// Result of the WHOOP browser handing back to onefitness://whoop.
class WhoopReturn {
  const WhoopReturn({required this.ok, this.reason});

  final bool ok;
  final String? reason;
}

class WhoopReturns {
  WhoopReturns._();

  static final _controller = StreamController<WhoopReturn>.broadcast(sync: true);

  static Stream<WhoopReturn> get stream => _controller.stream;

  static void handle(Uri uri) {
    if (uri.scheme != "onefitness" || uri.host != "whoop") return;
    final result = uri.queryParameters["result"];
    _controller.add(WhoopReturn(ok: result == "connected", reason: uri.queryParameters["reason"]));
  }
}

class WhoopLinkStatus {
  const WhoopLinkStatus({required this.connected, this.lastSyncedAt, this.error});

  const WhoopLinkStatus.disconnected() : connected = false, lastSyncedAt = null, error = null;

  final bool connected;
  final DateTime? lastSyncedAt;
  final String? error;
}

class WhoopBoard {
  const WhoopBoard({required this.status, this.days = const [], this.workouts = const []});

  final WhoopLinkStatus status;
  final List<HealthDay> days;
  final List<HealthWorkout> workouts;

  static const empty = WhoopBoard(status: WhoopLinkStatus.disconnected());
}

/// Talks to the WHOOP edge functions and reads the client's own health rows.
/// Tokens never come back to the phone.
class WhoopGateway {
  const WhoopGateway();

  Future<WhoopBoard> load() async {
    if (!SupabaseService.isReady) return WhoopBoard.empty;
    try {
      final status = await _status();
      if (!status.connected && status.error == null) return WhoopBoard(status: status);
      final days = await _days();
      final workouts = await _workouts();
      return WhoopBoard(status: status, days: days, workouts: workouts);
    } catch (_) {
      return WhoopBoard.empty;
    }
  }

  Future<String> start() async {
    final data = await SupabaseService.invokeFunction("wearable-connect-start", const {});
    final url = data["url"];
    if (url is! String || url.isEmpty) {
      throw Exception(whoopErrorMessage(null));
    }
    return url;
  }

  Future<WhoopBoard> sync() async {
    await SupabaseService.invokeFunction("wearable-sync", const {});
    return load();
  }

  Future<void> disconnect() async {
    await SupabaseService.invokeFunction("wearable-disconnect", const {});
  }

  Future<void> setShare(String? accountId, bool share) async {
    final id = accountId?.trim() ?? "";
    if (id.isEmpty || !SupabaseService.isReady) return;
    final db = SupabaseService.client;
    final now = DateTime.now().toUtc().toIso8601String();
    final existing = await db.from("health_connections").select("source").eq("client_id", id).maybeSingle();
    if (existing == null) {
      await db.from("health_connections").insert({
        "client_id": id,
        "source": "whoop",
        "share_with_coach": share,
        "updated_at": now,
      });
      return;
    }
    await db.from("health_connections").update({"share_with_coach": share, "updated_at": now}).eq("client_id", id);
  }

  Future<bool> open(Uri uri) {
    return launchUrl(uri, mode: LaunchMode.externalApplication);
  }

  Future<WhoopLinkStatus> _status() async {
    final data = await SupabaseService.invokeFunction("wearable-sync", const {"action": "status"});
    final connected = data["connected"] == true;
    final synced = DateTime.tryParse("${data["lastSyncedAt"]}")?.toLocal();
    final error = data["error"]?.toString();
    return WhoopLinkStatus(
      connected: connected,
      lastSyncedAt: synced,
      error: error == null || error.isEmpty ? null : error,
    );
  }

  Future<List<HealthDay>> _days() async {
    final since = isoDay(DateTime.now().subtract(const Duration(days: 90)));
    final rows = await SupabaseService.client
        .from("health_daily_stats")
        .select()
        .eq("client_id", SupabaseService.currentUser?.id ?? "")
        .gte("day", since)
        .order("day");
    return [
      for (final row in rows as List)
        if (row is Map) ?HealthDay.fromRow(Map<String, dynamic>.from(row)),
    ];
  }

  Future<List<HealthWorkout>> _workouts() async {
    final rows = await SupabaseService.client
        .from("health_workouts")
        .select()
        .eq("client_id", SupabaseService.currentUser?.id ?? "")
        .eq("source", "whoop")
        .order("started_at", ascending: false)
        .limit(30);
    return [
      for (final row in rows as List)
        if (row is Map) ?HealthWorkout.fromRow(Map<String, dynamic>.from(row)),
    ];
  }
}
