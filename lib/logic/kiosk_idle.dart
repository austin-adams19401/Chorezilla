import 'dart:async';

/// Idle clock for shared-device kid view.
///
/// The profile grid ("Who's using Chorezilla?") stays up until a kid opens
/// their dashboard. After that, this clock returns the device to the grid
/// when nobody touches the screen. Capture, paywall, and reward animations
/// pause it so those flows are not popped out from under the kid.
class KioskIdleController {
  KioskIdleController({
    this.timeout = defaultTimeout,
    this.warningLead = defaultWarningLead,
    DateTime Function()? clock,
  }) : _clock = clock ?? DateTime.now;

  static const Duration defaultTimeout = Duration(minutes: 2);
  static const Duration defaultWarningLead = Duration(seconds: 10);

  Duration timeout;
  Duration warningLead;
  final DateTime Function() _clock;

  bool enabled = true;

  bool _sessionActive = false;
  int _holds = 0;
  bool _touchedDuringHold = false;
  DateTime? _deadline;
  Duration? _frozenRemaining;
  bool _warning = false;
  bool _returnPending = false;
  bool _returned = false;

  final List<void Function()> _listeners = [];

  /// True from [startSession] until [endSession], including the moment a
  /// return has been requested and the UI has not cleared the session yet.
  bool get sessionActive => _sessionActive;
  bool get isPaused => _holds > 0;
  int get holdCount => _holds;

  bool get isWarning =>
      _warning && _sessionActive && !isPaused && !_returnPending && !_returned;

  /// Time left before returning to the profile grid, while a session is running.
  Duration? get remaining {
    if (!_sessionActive || _returnPending || _returned) return null;
    if (isPaused) return _frozenRemaining;
    final deadline = _deadline;
    if (deadline == null) return null;
    final left = deadline.difference(_clock());
    return left.isNegative ? Duration.zero : left;
  }

  /// Whole seconds shown on the "Still there?" prompt, or null when it is hidden.
  int? get warningSeconds {
    if (!isWarning) return null;
    final left = remaining;
    if (left == null) return null;
    return _ceilSeconds(left);
  }

  void addListener(void Function() listener) {
    _listeners.add(listener);
  }

  void removeListener(void Function() listener) {
    _listeners.remove(listener);
  }

  void dispose() {
    _listeners.clear();
  }

  /// [seconds] comes from local storage. Null keeps the default. Zero or
  /// negative turns the return off. Older installs have no value stored.
  void setTimeout(Duration value) {
    final next = value < Duration.zero ? Duration.zero : value;
    final nextEnabled = next > Duration.zero;
    if (next == timeout && nextEnabled == enabled) return;
    timeout = next;
    enabled = nextEnabled;
    if (!enabled) {
      endSession();
      return;
    }
    if (_sessionActive && _holds == 0 && !_returnPending && !_returned) {
      _restartDeadline();
      _warning = false;
    }
    _notify();
  }

  /// Kid profile is open (a route above the profile grid).
  ///
  /// A session that has already asked to return stays latched until
  /// [endSession], so a rebuild cannot restart the clock before the pop.
  void startSession() {
    if (!enabled || _returned || _returnPending) return;
    if (_sessionActive) return;
    _sessionActive = true;
    _touchedDuringHold = false;
    if (_holds == 0) {
      _restartDeadline();
      _warning = false;
    }
    _notify();
  }

  /// Back on the profile grid, or no longer in kid view.
  void endSession() {
    if (!_sessionActive &&
        !_warning &&
        !_returnPending &&
        !_returned &&
        _deadline == null) {
      return;
    }
    _sessionActive = false;
    _returnPending = false;
    _returned = false;
    _warning = false;
    _deadline = null;
    _frozenRemaining = null;
    _touchedDuringHold = false;
    _notify();
  }

  /// Any pointer or touch in the kid view. Restarts the full timeout.
  /// A touch during a pause is remembered and applied when the pause ends,
  /// so a camera shutter that never reaches Flutter does not look like a tap.
  void noteInteraction() {
    if (!_sessionActive || !enabled || _returnPending || _returned) return;
    if (isPaused) {
      _touchedDuringHold = true;
      return;
    }
    final wasWarning = _warning;
    _restartDeadline();
    _warning = false;
    if (wasWarning) _notify();
  }

  /// Freeze the clock. Nested pauses (camera + a dialog) stay frozen until
  /// every pause has been released.
  void pause() {
    if (_holds == 0 &&
        _sessionActive &&
        !_returnPending &&
        !_returned &&
        _deadline != null) {
      var left = _deadline!.difference(_clock());
      if (left.isNegative) left = Duration.zero;
      _frozenRemaining = left;
    }
    _holds++;
    if (_warning) {
      _warning = false;
      _notify();
    }
  }

  void resume() {
    if (_holds == 0) return;
    _holds--;
    if (_holds > 0) return;
    if (!_sessionActive || !enabled || _returnPending || _returned) {
      _frozenRemaining = null;
      _touchedDuringHold = false;
      return;
    }
    if (_touchedDuringHold) {
      _touchedDuringHold = false;
      _frozenRemaining = null;
      _restartDeadline();
      _warning = false;
      _notify();
      return;
    }
    final left = _frozenRemaining ?? timeout;
    _frozenRemaining = null;
    if (left <= Duration.zero) {
      _deadline = _clock();
      _markReturn();
      return;
    }
    _deadline = _clock().add(left);
    _warning = left <= warningLead;
    _notify();
  }

  /// Pauses until the returned callback runs, or for at most [maxPause].
  ///
  /// Each caller releases only its own pause, and only once, so a late release
  /// cannot cut short a pause that someone else has started since.
  void Function() hold(Duration maxPause) {
    pause();
    Timer? cap;
    void release() {
      if (cap == null) return;
      cap!.cancel();
      cap = null;
      resume();
    }

    cap = Timer(maxPause, release);
    return release;
  }

  /// True once, when the idle time has elapsed and the device should leave
  /// the kid's screen. Further ticks do nothing until the session restarts.
  bool tick() {
    if (!_sessionActive ||
        !enabled ||
        isPaused ||
        _returnPending ||
        _returned ||
        _deadline == null) {
      return false;
    }
    final left = _deadline!.difference(_clock());
    if (left <= Duration.zero) {
      _markReturn();
      return true;
    }
    final previous = warningSeconds;
    _warning = left <= warningLead;
    if (warningSeconds != previous) _notify();
    return false;
  }

  /// Hands the pending return to the UI exactly once.
  bool consumeReturn() {
    if (!_returnPending) return false;
    _returnPending = false;
    _returned = true;
    return true;
  }

  void _markReturn() {
    _returnPending = true;
    _warning = false;
    _deadline = null;
    _notify();
  }

  void _restartDeadline() {
    _deadline = _clock().add(timeout);
  }

  int _ceilSeconds(Duration left) {
    final secs = (left.inMilliseconds + 999) ~/ 1000;
    final cap = warningLead.inSeconds;
    if (secs < 1) return 1;
    if (cap > 0 && secs > cap) return cap;
    return secs;
  }

  void _notify() {
    for (final listener in List<void Function()>.of(_listeners)) {
      listener();
    }
  }
}

/// Local-only timeout for the shared-device idle return.
///
/// Stored in shared preferences on this device. A missing value means the
/// default (2 minutes). Zero means off. Nothing is written to Firestore.
class KioskIdleTimeouts {
  static const String storageKey = 'kiosk_idle_timeout_seconds';
  static const int defaultSeconds = 120;
  static const Duration defaultTimeout = Duration(seconds: defaultSeconds);

  static const List<KioskIdleTimeoutOption> options = [
    KioskIdleTimeoutOption(0, 'Off'),
    KioskIdleTimeoutOption(60, '1 min'),
    KioskIdleTimeoutOption(120, '2 min'),
    KioskIdleTimeoutOption(300, '5 min'),
  ];

  static Duration fromStored(int? seconds) {
    if (seconds == null) return defaultTimeout;
    if (seconds <= 0) return Duration.zero;
    return Duration(seconds: seconds);
  }
}

class KioskIdleTimeoutOption {
  const KioskIdleTimeoutOption(this.seconds, this.label);
  final int seconds;
  final String label;
}
