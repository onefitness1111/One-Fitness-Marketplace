import "squad.dart";
import "squad_chat_message.dart";

/// A chat send is the previous squad plus exactly one new message at the
/// front. Invites, activity, and member meta are unchanged. That write goes
/// through append_squad_chat_message instead of a full-row update.
bool isSquadChatPrepend(Squad before, Squad after) {
  if (!_sameSquadExceptChat(before, after)) return false;
  if (after.chat.length != before.chat.length + 1) return false;
  if (after.chat.isEmpty) return false;
  for (var i = 0; i < before.chat.length; i++) {
    if (!_sameMessage(before.chat[i], after.chat[i + 1])) return false;
  }
  return true;
}

/// True when two chat threads are the same messages in the same order.
/// A member edit that does not touch chat should not write the column.
bool sameSquadChat(List<SquadChatMessage> a, List<SquadChatMessage> b) {
  if (a.length != b.length) return false;
  for (var i = 0; i < a.length; i++) {
    if (!_sameMessage(a[i], b[i])) return false;
  }
  return true;
}

bool _sameSquadExceptChat(Squad a, Squad b) {
  return a.id == b.id &&
      a.name == b.name &&
      a.leadId == b.leadId &&
      _sameStrings(a.memberIds, b.memberIds) &&
      _sameMeta(a.memberMeta, b.memberMeta) &&
      a.maxSize == b.maxSize &&
      _sameMembership(a.membership, b.membership) &&
      _sameInvites(a.pendingInvites, b.pendingInvites) &&
      _sameActivity(a.activity, b.activity) &&
      a.billingShared == b.billingShared;
}

bool _sameMessage(SquadChatMessage a, SquadChatMessage b) {
  return a.id == b.id &&
      a.from == b.from &&
      a.at == b.at &&
      a.text == b.text &&
      a.type == b.type &&
      a.shareKind == b.shareKind &&
      _deepEq(a.payload, b.payload);
}

bool _sameStrings(List<String> a, List<String> b) {
  if (a.length != b.length) return false;
  for (var i = 0; i < a.length; i++) {
    if (a[i] != b[i]) return false;
  }
  return true;
}

/// Payload maps are json: maps, lists, and plain values.
bool _deepEq(Object? a, Object? b) {
  if (a is Map && b is Map) {
    if (a.length != b.length) return false;
    for (final key in a.keys) {
      if (!b.containsKey(key) || !_deepEq(a[key], b[key])) return false;
    }
    return true;
  }
  if (a is List && b is List) {
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (!_deepEq(a[i], b[i])) return false;
    }
    return true;
  }
  return a == b;
}

bool _sameMeta(Map<String, SquadMemberMeta> a, Map<String, SquadMemberMeta> b) {
  if (a.length != b.length) return false;
  for (final entry in a.entries) {
    final other = b[entry.key];
    if (other == null) return false;
    final meta = entry.value;
    if (other.relationship != meta.relationship ||
        other.status != meta.status ||
        other.paymentEnabled != meta.paymentEnabled ||
        other.minBalance != meta.minBalance) {
      return false;
    }
  }
  return true;
}

bool _sameMembership(SquadMembership? a, SquadMembership? b) {
  if (identical(a, b)) return true;
  if (a == null || b == null) return false;
  return a.planName == b.planName &&
      a.kind == b.kind &&
      a.sessionsRemaining == b.sessionsRemaining &&
      a.sessionsTotal == b.sessionsTotal &&
      a.renewalDate == b.renewalDate;
}

bool _sameInvites(List<SquadInvite> a, List<SquadInvite> b) {
  if (a.length != b.length) return false;
  for (var i = 0; i < a.length; i++) {
    if (a[i].clientId != b[i].clientId || a[i].sentAt != b[i].sentAt || a[i].status != b[i].status) {
      return false;
    }
  }
  return true;
}

bool _sameActivity(List<SquadActivityEntry> a, List<SquadActivityEntry> b) {
  if (a.length != b.length) return false;
  for (var i = 0; i < a.length; i++) {
    if (a[i].id != b[i].id ||
        a[i].type != b[i].type ||
        a[i].at != b[i].at ||
        a[i].actorName != b[i].actorName ||
        a[i].description != b[i].description) {
      return false;
    }
  }
  return true;
}
