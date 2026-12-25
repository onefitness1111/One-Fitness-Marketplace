/// One field on one set, with the time it was written. A null [value] with
/// a timestamp is an explicit clear (tombstone).
class LiveFieldStamp {
  const LiveFieldStamp({this.value, this.at, this.cleared = false});

  final num? value;
  final DateTime? at;
  final bool cleared;
}

/// Newest timestamp wins. An explicit clear is kept when it is newer than
/// the previous value, so a coach or client wipe is not filled back in.
LiveFieldStamp mergeLiveField(LiveFieldStamp current, LiveFieldStamp incoming) {
  if (incoming.at == null) return current;
  if (current.at == null || incoming.at!.isAfter(current.at!)) {
    return incoming;
  }
  return current;
}

/// Merge two maps of set fields. Keys are `exerciseId__set__field`.
Map<String, LiveFieldStamp> mergeLiveSetMaps(
  Map<String, LiveFieldStamp> local,
  Map<String, LiveFieldStamp> remote,
) {
  final next = Map<String, LiveFieldStamp>.from(local);
  remote.forEach((key, incoming) {
    next[key] = mergeLiveField(next[key] ?? const LiveFieldStamp(), incoming);
  });
  return next;
}

/// Repeated saves of the same payload are a no-op once the stamp matches.
bool liveSaveIsIdempotent({
  required LiveFieldStamp stored,
  required LiveFieldStamp request,
}) {
  if (request.at == null) return true;
  if (stored.at == null) return false;
  if (request.at!.isBefore(stored.at!)) return true;
  if (request.at!.isAtSameMomentAs(stored.at!) &&
      stored.value == request.value &&
      stored.cleared == request.cleared) {
    return true;
  }
  return false;
}
