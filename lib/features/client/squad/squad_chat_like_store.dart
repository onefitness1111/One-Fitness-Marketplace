import "package:flutter/foundation.dart";
import "package:supabase_flutter/supabase_flutter.dart";

import "../../../core/supabase/supabase_service.dart";
import "../../../data/models/squad_chat_like.dart";

/// Hearts already on a squad, and when this person last opened it.
class SquadChatLikeSnapshot {
  const SquadChatLikeSnapshot({required this.likes, required this.lastSeenAt});

  final List<SquadChatLike> likes;
  final DateTime? lastSeenAt;
}

/// A heart arrived, or one was taken back.
class SquadChatLikeEvent {
  const SquadChatLikeEvent.added(this.like) : removedId = null;
  const SquadChatLikeEvent.removed(this.removedId) : like = null;

  final SquadChatLike? like;
  final String? removedId;

  bool get added => like != null;
}

/// Read and write squad hearts. The chat screen owns the list; this only
/// talks to storage and to the live channel.
abstract class SquadChatLikeStore {
  Future<SquadChatLikeSnapshot> load(String squadId);
  Future<SquadChatLike> like({
    required String squadId,
    required String messageId,
    required String userId,
    required String label,
  });
  Future<void> unlike({
    required String squadId,
    required String messageId,
    required String userId,
  });
  Future<void> markSeen({
    required String squadId,
    required String userId,
    required DateTime at,
  });
  void listen(String squadId, void Function(SquadChatLikeEvent event) onEvent);
  void dispose();
}

/// Supabase table `squad_chat_likes`. A quiet no-op until the client is
/// started, so a test that never signs in can still open the chat.
class SupabaseSquadChatLikeStore implements SquadChatLikeStore {
  RealtimeChannel? _channel;
  void Function(SquadChatLikeEvent event)? _onEvent;
  String? _squadId;

  @override
  Future<SquadChatLikeSnapshot> load(String squadId) async {
    if (!SupabaseService.isReady) {
      return const SquadChatLikeSnapshot(likes: [], lastSeenAt: null);
    }
    final me = SupabaseService.currentUser?.id;
    try {
      final rows = await SupabaseService.client
          .from("squad_chat_likes")
          .select("id, squad_id, message_id, user_id, public_label, created_at")
          .eq("squad_id", squadId);
      final likes = <SquadChatLike>[];
      for (final row in (rows as List).cast<Map<String, dynamic>>()) {
        final like = squadChatLikeFromRow(row);
        if (like != null) likes.add(like);
      }
      DateTime? seen;
      if (me != null) {
        final seenRows = await SupabaseService.client
            .from("squad_chat_like_seen")
            .select("last_seen_at")
            .eq("squad_id", squadId)
            .eq("user_id", me)
            .limit(1);
        final list = (seenRows as List).cast<Map<String, dynamic>>();
        if (list.isNotEmpty) {
          seen = DateTime.tryParse(list.first["last_seen_at"]?.toString() ?? "")
              ?.toUtc();
        }
      }
      return SquadChatLikeSnapshot(likes: likes, lastSeenAt: seen);
    } catch (error) {
      debugPrint("[squad likes] load failed: $error");
      return const SquadChatLikeSnapshot(likes: [], lastSeenAt: null);
    }
  }

  @override
  Future<SquadChatLike> like({
    required String squadId,
    required String messageId,
    required String userId,
    required String label,
  }) async {
    if (!SupabaseService.isReady) {
      throw Exception("You're signed out — sign in and try again.");
    }
    final me = SupabaseService.currentUser?.id;
    if (me == null || me != userId) {
      throw Exception("You're signed out — sign in and try again.");
    }
    final row = await SupabaseService.client
        .from("squad_chat_likes")
        .insert({
          "squad_id": squadId,
          "message_id": messageId,
          "user_id": me,
          // The database replaces this with the public name. The phone
          // never gets to choose what other people see.
          "public_label": safeLikeLabel(label),
        })
        .select("id, squad_id, message_id, user_id, public_label, created_at")
        .single();
    final saved = squadChatLikeFromRow(row);
    if (saved == null) throw Exception("That like didn't save.");
    return saved;
  }

  @override
  Future<void> unlike({
    required String squadId,
    required String messageId,
    required String userId,
  }) async {
    if (!SupabaseService.isReady) {
      throw Exception("You're signed out — sign in and try again.");
    }
    final me = SupabaseService.currentUser?.id;
    if (me == null || me != userId) {
      throw Exception("You're signed out — sign in and try again.");
    }
    await SupabaseService.client
        .from("squad_chat_likes")
        .delete()
        .eq("squad_id", squadId)
        .eq("message_id", messageId)
        .eq("user_id", me);
  }

  @override
  Future<void> markSeen({
    required String squadId,
    required String userId,
    required DateTime at,
  }) async {
    if (!SupabaseService.isReady) return;
    final me = SupabaseService.currentUser?.id;
    if (me == null || me != userId) return;
    try {
      await SupabaseService.client.from("squad_chat_like_seen").upsert({
        "user_id": me,
        "squad_id": squadId,
        "last_seen_at": at.toUtc().toIso8601String(),
      }, onConflict: "user_id,squad_id");
    } catch (error) {
      debugPrint("[squad likes] seen mark failed: $error");
    }
  }

  @override
  void listen(String squadId, void Function(SquadChatLikeEvent event) onEvent) {
    _onEvent = onEvent;
    _squadId = squadId;
    if (!SupabaseService.isReady) return;
    final channel = SupabaseService.client.channel(
      "squad_likes_${squadId}_${DateTime.now().microsecondsSinceEpoch}",
    );
    _channel = channel;
    // No column filter. A delete event cannot be filtered, and with row
    // security the old record is only the id. Inserts carry the squad id.
    channel.onPostgresChanges(
      event: PostgresChangeEvent.all,
      schema: "public",
      table: "squad_chat_likes",
      callback: (payload) {
        final handler = _onEvent;
        final watching = _squadId;
        if (handler == null || watching == null) return;
        if (payload.eventType == PostgresChangeEvent.delete) {
          final id = payload.oldRecord["id"]?.toString() ?? "";
          if (id.isNotEmpty) handler(SquadChatLikeEvent.removed(id));
          return;
        }
        final like = squadChatLikeFromRow(payload.newRecord);
        if (like == null || like.squadId != watching) return;
        handler(SquadChatLikeEvent.added(like));
      },
    );
    channel.subscribe();
  }

  @override
  void dispose() {
    _onEvent = null;
    _squadId = null;
    final channel = _channel;
    _channel = null;
    if (channel != null && SupabaseService.isReady) {
      SupabaseService.client.removeChannel(channel);
    }
  }
}

/// One row from `squad_chat_likes`. Null when the row is missing a field.
SquadChatLike? squadChatLikeFromRow(Map<String, dynamic> row) {
  final id = row["id"]?.toString() ?? "";
  final squadId = row["squad_id"]?.toString() ?? "";
  final messageId = row["message_id"]?.toString() ?? "";
  final userId = row["user_id"]?.toString() ?? "";
  if (id.isEmpty || squadId.isEmpty || messageId.isEmpty || userId.isEmpty) return null;
  final created =
      DateTime.tryParse(row["created_at"]?.toString() ?? "")?.toUtc() ??
      DateTime.now().toUtc();
  return SquadChatLike(
    id: id,
    squadId: squadId,
    messageId: messageId,
    userId: userId,
    label: safeLikeLabel(row["public_label"]?.toString() ?? ""),
    createdAt: created,
  );
}
