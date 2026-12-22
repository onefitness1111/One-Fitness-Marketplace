import "chat_formatting.dart";

/// Fields for client-notify `chat-to-staff`.
///
/// [messageId] is the saved messages row. The server uses it so this push
/// and the one from the database trigger are not both delivered.
/// Formatting markers are stripped so a lock-screen preview never shows
/// raw `**` or `__`.
Map<String, dynamic> chatToStaffNotifyFields({
  required String profileId,
  required String body,
  required String messageId,
}) {
  return {
    "profileId": profileId,
    "body": chatOutboundPlainText(body),
    "messageId": messageId,
  };
}
