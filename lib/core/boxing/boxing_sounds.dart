import "package:audioplayers/audioplayers.dart";
import "package:flutter/foundation.dart";

import "boxing_timer_engine.dart";

/// Bells and beeps for the boxing timer.
///
/// The iOS silent switch and Android ringer mute these: the session uses
/// the ambient / notification stream, not the alarm stream, so a phone in
/// a pocket on silent stays quiet. A missing speaker never stops the timer.
class BoxingSounds {
  BoxingSounds._();
  static final BoxingSounds instance = BoxingSounds._();

  final AudioPlayer _player = AudioPlayer(playerId: "boxing_timer");
  bool _ready = false;

  Future<void> _prepare() async {
    if (_ready) return;
    await _player.setAudioContext(
      AudioContext(
        android: const AudioContextAndroid(
          isSpeakerphoneOn: false,
          stayAwake: false,
          contentType: AndroidContentType.sonification,
          usageType: AndroidUsageType.notification,
          audioFocus: AndroidAudioFocus.none,
        ),
        // Ambient follows the silent switch. mixWithOthers is not allowed
        // on this category; the bell stays out of the way of gym music
        // because it is short and uses the notification stream on Android.
        iOS: AudioContextIOS(category: AVAudioSessionCategory.ambient),
      ),
    );
    await _player.setReleaseMode(ReleaseMode.stop);
    _ready = true;
  }

  Future<void> play(BoxingCue cue) async {
    final asset = switch (cue) {
      BoxingCue.tick => "sounds/boxing_tick.wav",
      BoxingCue.bell => "sounds/boxing_bell.wav",
      BoxingCue.warning => "sounds/boxing_warning.wav",
    };
    try {
      await _prepare();
      await _player.stop();
      await _player.play(AssetSource(asset));
    } catch (e) {
      debugPrint("Boxing timer sound skipped: $e");
    }
  }

  Future<void> playAll(List<BoxingCue> cues) async {
    for (final cue in cues) {
      await play(cue);
    }
  }
}
