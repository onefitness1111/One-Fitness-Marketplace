import "dart:async";

/// Serializes program autosaves so an older request cannot overwrite a
/// newer edit. Failures keep the latest unsaved snapshot for retry.
class OrderedProgramSave {
  int _seq = 0;
  int _applied = 0;
  Future<void> _tail = Future<void>.value();
  Object? lastError;
  Object? pending;

  int get sequence => _seq;
  int get applied => _applied;
  bool get hasUnsaved => pending != null && lastError != null;

  /// Queue [work] with a snapshot of the latest edit. Older completions
  /// that finish after a newer one are ignored.
  Future<bool> enqueue({
    required Object snapshot,
    required Future<void> Function() work,
  }) {
    final token = ++_seq;
    pending = snapshot;
    lastError = null;
    final done = Completer<bool>();
    _tail = _tail.then((_) async {
      if (token < _seq) {
        done.complete(false);
        return;
      }
      try {
        await work();
        if (token >= _applied) {
          _applied = token;
          if (token == _seq) {
            pending = null;
            lastError = null;
          }
        }
        done.complete(token == _applied);
      } catch (e) {
        if (token == _seq) lastError = e;
        done.complete(false);
      }
    });
    return done.future;
  }
}
