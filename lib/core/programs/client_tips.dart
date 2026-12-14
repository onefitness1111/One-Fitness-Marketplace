/// Coach-written tips a client may see.
///
/// Blank text is stored as null. This reads only the string it is given.
/// It does not look at guidelines or any other field.
String? clientProgramTips(String? raw) {
  final text = raw?.trim() ?? "";
  if (text.isEmpty) return null;
  return text;
}
