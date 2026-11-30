import 'package:flutter/foundation.dart';

/// Logs swallowed errors in debug builds only. Constant-folded away in
/// release, so the empty-catch offline-first pattern stays size-neutral
/// while remaining debuggable.
void debugLog(Object error, [StackTrace? stack]) {
  if (kDebugMode) {
    // ignore: avoid_print
    print('MILOS: $error');
    if (stack != null) {
      // ignore: avoid_print
      print(stack);
    }
  }
}
