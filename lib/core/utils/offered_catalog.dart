import "domain_labels.dart";

/// The session types and disciplines the gym currently offers (Customize
/// Platform → Services), for the plain helper functions that have no
/// Riverpod access — trainerOfferings and everything built on it (booking
/// slots, the schedule, capacity). PlatformSettingsNotifier keeps this in
/// step on every settings change, so a type or discipline the owner deletes
/// stops being offered anywhere in the app, even if a coach's saved weekly
/// availability still lists it.
class LiveCatalog {
  LiveCatalog._();

  /// Null until settings have loaded — everything counts as offered then,
  /// except the retired assessment session types, which are never offered.
  static Set<String>? sessionTypes;
  static Set<String>? disciplines;

  /// How many clients each session type takes (Customize Platform →
  /// Scheduling → Class size). Only types the owner gave a limit to are in
  /// here; the rest fall back to the built-in defaults in capFor.
  static Map<String, int> caps = const {};

  static bool offersType(String sessionType) =>
      !isRetiredSessionType(sessionType) && (sessionTypes == null || sessionTypes!.contains(sessionType));

  /// A blank discipline means the session type has none (Intake). It is
  /// still offered. "assessment" stays recognized so older rows filed under
  /// that discipline keep matching; it is not a discipline clients pick.
  static bool offersDiscipline(String discipline) =>
      isBlankDiscipline(discipline) ||
      discipline == "assessment" ||
      disciplines == null ||
      disciplines!.contains(discipline);

  static bool offers(String sessionType, String discipline) => offersType(sessionType) && offersDiscipline(discipline);
}
