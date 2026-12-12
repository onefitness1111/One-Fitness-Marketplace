/// Mirrors src/constants/domain.js `DISCIPLINES` / `SESSION_TYPES` display
/// labels — trimmed to the values used by the mock trainer data.
const Map<String, String> kDisciplineLabels = {
  "personal-training": "Personal Training",
  "boxing": "Boxing",
  "hike": "Hike",
  "outdoor-hiit": "Outdoor HIIT",
  "stretch": "Stretch",
  "stick-mobility": "Stick Mobility",
  "yoga": "Yoga",
  // The discipline an intake/assessment booking is filed under. "programmer"
  // is the legacy key still on older rows; both read back as "Assessment".
  "assessment": "Assessment",
  "programmer": "Assessment",
};

const Map<String, String> kSessionTypeLabels = {
  // Stored key stays "semi-private" on bookings, plans, and availability.
  "semi-private": "Semi-Private Coaching",
  "one-on-one": "One-on-One",
  "large-group": "Large Group",
};

/// Retired built-in session types. They are not offered in any picker.
/// Old bookings and availability rows may still store the keys; these names
/// are only so those rows still read clearly. "Intake Call" stays distinct
/// from the owner-added "Intake" session type.
const Map<String, String> kLegacySessionTypeLabels = {
  "assessment-call": "Intake Call",
  "assessment-in-person": "Intake In-Person",
};

const Set<String> kRetiredSessionTypes = {
  "assessment-call",
  "assessment-in-person",
};

/// True for the built-in assessment session types this app no longer offers.
bool isRetiredSessionType(String sessionType) => kRetiredSessionTypes.contains(sessionType);

/// Training sessions are filed under a discipline. Intake is a phone or
/// in-person call the owner added, and it has no discipline.
///
/// A blank discipline is stored as an empty string. That is already how a
/// missing value reads back from JSON and from the bookings table. The older
/// assessment rows were filed under the discipline "assessment" (legacy key
/// "programmer"), which still displays as "Assessment". New Intake does not
/// use that sentinel: it would show clients a discipline this session does
/// not have.
bool sessionTypeUsesDiscipline(String sessionType) => sessionType != "intake";

bool isBlankDiscipline(String? discipline) => discipline == null || discipline.trim().isEmpty;

/// Anything the owner adds themselves (Customize Platform → Services) has no
/// entry in the maps above — its key IS its name, so "aerial-yoga" reads back
/// as "Aerial Yoga".
String prettifyKey(String key) => key
    .split(RegExp(r"[-_\s]+"))
    .where((w) => w.isNotEmpty)
    .map((w) => w[0].toUpperCase() + w.substring(1))
    .join(" ");

String disciplineLabel(String key) {
  if (isBlankDiscipline(key)) return "";
  return kDisciplineLabels[key] ?? prettifyKey(key);
}

String sessionTypeLabel(String key) =>
    kSessionTypeLabels[key] ?? kLegacySessionTypeLabels[key] ?? prettifyKey(key);

/// Name used in "No … sessions" sentences. Semi-Private Coaching keeps its
/// capitals. Other types stay lower case, which is how those sentences
/// were already written.
String sessionTypeInSentence(String sessionType) {
  final label = sessionTypeLabel(sessionType);
  if (sessionType == "semi-private") return label;
  return label.toLowerCase();
}

bool _isPersonalTrainingKey(String key) {
  final k = key.trim().toLowerCase();
  return k == "personal-training" || k == "personal training";
}

/// "Semi-Private Coaching · Boxing", or just the session type when no
/// discipline applies. Semi-private personal training is that service's
/// name, so the pair reads "Semi-Private Coaching". The discipline still
/// reads "Personal Training" on its own and next to every other type.
String typeDisciplineLine(String sessionType, String? discipline) {
  final type = sessionTypeLabel(sessionType);
  if (isBlankDiscipline(discipline)) return type;
  if (sessionType == "semi-private" && _isPersonalTrainingKey(discipline!)) return type;
  return "$type · ${disciplineLabel(discipline!)}";
}

/// The words after "No " when a day or a type has no sessions.
/// [withDiscipline] names the discipline too, except for semi-private
/// personal training, which is already "Semi-Private Coaching".
String noSessionsPhrase(String sessionType, String? discipline, {required bool withDiscipline}) {
  if (withDiscipline && !isBlankDiscipline(discipline)) {
    if (sessionType == "semi-private") return typeDisciplineLine(sessionType, discipline);
    return "${sessionTypeLabel(sessionType).toLowerCase()} ${disciplineLabel(discipline!)}";
  }
  return sessionTypeInSentence(sessionType);
}

/// "Boxing · Coach Chris", or just the coach when the session has no discipline.
String disciplineCoachLine(String? discipline, String coach) {
  final disc = isBlankDiscipline(discipline) ? "" : disciplineLabel(discipline!);
  if (disc.isEmpty) return coach;
  return "$disc · $coach";
}

/// The key stored for a name the owner typed — lower-case, dash-separated,
/// so it round-trips through [prettifyKey] and is safe in a jsonb list.
String slugifyName(String name) => name
    .trim()
    .toLowerCase()
    .replaceAll(RegExp(r"[^a-z0-9]+"), "-")
    .replaceAll(RegExp(r"^-+|-+$"), "");
