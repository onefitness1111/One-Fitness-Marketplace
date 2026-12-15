/// One busy slot, with no other client's name or id.
///
/// [seats] is how many bookings still hold a seat at this coach, date,
/// time, session type, and discipline. [waiting] is how many people are
/// queued for this coach, date, and time. The same waiting count is repeated
/// on every session type that shares that time.
class OpenSpot {
  const OpenSpot({
    required this.trainerId,
    required this.date,
    required this.slot,
    required this.sessionType,
    required this.discipline,
    required this.seats,
    required this.waiting,
  });

  final String trainerId;
  final String date;
  final int slot;
  final String sessionType;
  final String discipline;
  final int seats;
  final int waiting;
}

/// Loaded open spots. [ready] is false until a successful read, so a failed
/// call is not mistaken for an empty gym.
class OpenSpotSnapshot {
  const OpenSpotSnapshot({this.spots = const [], this.ready = false});

  final List<OpenSpot> spots;
  final bool ready;

  OpenSpotSnapshot readyWith(List<OpenSpot> next) => OpenSpotSnapshot(spots: next, ready: true);
}
