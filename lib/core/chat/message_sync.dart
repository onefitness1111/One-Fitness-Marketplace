import "dart:async";

import "package:flutter/foundation.dart";

/// Installed by the app bootstrap so a chat screen can ask for a reload
/// without holding the startup provider's [Ref].
typedef MessageRefresh = Future<void> Function({bool incremental});

MessageRefresh? liveMessageRefresh;

/// Staff-chat screens register here. The message timer calls them so a
/// Coach Chat thread updates even when its own socket has gone quiet.
final List<void Function()> liveMessageSurfaces = [];

Future<void> requestMessageRefresh({bool incremental = false}) {
  final refresh = liveMessageRefresh;
  if (refresh == null) return Future<void>.value();
  return refresh(incremental: incremental);
}

void registerMessageSurface(void Function() reload) {
  if (!liveMessageSurfaces.contains(reload)) liveMessageSurfaces.add(reload);
}

void unregisterMessageSurface(void Function() reload) {
  liveMessageSurfaces.remove(reload);
}

void reloadMessageSurfaces() {
  for (final reload in List<void Function()>.of(liveMessageSurfaces)) {
    try {
      reload();
    } catch (error) {
      debugPrint("[messages] surface reload failed: $error");
    }
  }
}
