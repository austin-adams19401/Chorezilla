import 'dart:async';

import 'package:chorezilla/logic/kiosk_idle.dart';
import 'package:chorezilla/models/common.dart';
import 'package:chorezilla/state/app_state.dart';
import 'package:chorezilla/themes/app_theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Notifies when the root navigator pushes or pops, so the idle clock can
/// tell the profile grid apart from a kid's own screens.
class KioskRouteSignals extends NavigatorObserver {
  final ValueNotifier<int> changes = ValueNotifier<int>(0);
  bool _returnedToRoot = false;

  void _bump() => changes.value++;

  /// True once after a pop or removal whose route underneath is the profile grid.
  bool consumeReturnedToRoot() {
    final value = _returnedToRoot;
    _returnedToRoot = false;
    return value;
  }

  void _noteIfGrid(Route<dynamic>? underneath) {
    if (underneath?.isFirst == true) _returnedToRoot = true;
  }

  @override
  void didPush(Route<dynamic> route, Route<dynamic>? previousRoute) => _bump();

  @override
  void didPop(Route<dynamic> route, Route<dynamic>? previousRoute) {
    _noteIfGrid(previousRoute);
    _bump();
  }

  @override
  void didRemove(Route<dynamic> route, Route<dynamic>? previousRoute) {
    _noteIfGrid(previousRoute);
    _bump();
  }

  @override
  void didReplace({Route<dynamic>? newRoute, Route<dynamic>? oldRoute}) =>
      _bump();
}

/// Wraps the app navigator. While a kid is past the profile grid, shows a
/// "Still there?" countdown in the last seconds and then pops back to the grid.
class KioskIdleGuard extends StatefulWidget {
  const KioskIdleGuard({
    super.key,
    required this.child,
    this.navigatorKey,
    this.routeSignals,
    this.controller,
    this.sessionActive,
    this.selectedMemberId,
    this.kidView,
    this.onReturn,
    this.tickInterval = const Duration(milliseconds: 250),
  });

  final Widget child;
  final GlobalKey<NavigatorState>? navigatorKey;
  final KioskRouteSignals? routeSignals;

  /// Test hook. Production builds its own controller.
  final KioskIdleController? controller;

  /// Test hook. When set, the guard does not read [AppState] or preferences.
  final ValueNotifier<bool>? sessionActive;

  /// Test hook standing in for [AppState.currentMemberId].
  final ValueNotifier<String?>? selectedMemberId;

  /// Test hook standing in for kid view. Defaults to true when [selectedMemberId] is set.
  final ValueNotifier<bool>? kidView;

  /// Test hook. Replaces popping the navigator and clearing the kid.
  final VoidCallback? onReturn;

  final Duration tickInterval;

  @override
  State<KioskIdleGuard> createState() => _KioskIdleGuardState();
}

class _KioskIdleGuardState extends State<KioskIdleGuard> {
  late final KioskIdleController _controller;
  late final bool _ownsController;
  final ValueNotifier<int?> _warningSeconds = ValueNotifier<int?>(null);

  AppState? _app;
  Timer? _ticker;
  int _reloadGen = 0;
  bool _prefsReady = false;

  @override
  void initState() {
    super.initState();
    _ownsController = widget.controller == null;
    _controller = widget.controller ?? KioskIdleController();
    _controller.addListener(_onController);
    widget.sessionActive?.addListener(_sync);
    widget.selectedMemberId?.addListener(_sync);
    widget.kidView?.addListener(_sync);
    widget.routeSignals?.changes.addListener(_onRouteChanged);
    HardwareKeyboard.instance.addHandler(_onHardwareKey);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _sync();
    });
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (widget.sessionActive != null || widget.selectedMemberId != null) return;
    final app = context.read<AppState>();
    if (identical(app, _app)) return;
    _app?.removeListener(_sync);
    _app = app;
    app.addListener(_sync);
  }

  @override
  void dispose() {
    HardwareKeyboard.instance.removeHandler(_onHardwareKey);
    widget.sessionActive?.removeListener(_sync);
    widget.selectedMemberId?.removeListener(_sync);
    widget.kidView?.removeListener(_sync);
    widget.routeSignals?.changes.removeListener(_onRouteChanged);
    _app?.removeListener(_sync);
    _controller.removeListener(_onController);
    _stopTicker();
    _warningSeconds.dispose();
    if (_ownsController) _controller.dispose();
    super.dispose();
  }

  void _onRouteChanged() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _clearMemberIfBackOnGrid();
      _sync();
    });
  }

  /// A kid who presses back stays on the profile grid, but [AppState.currentMemberId]
  /// used to stay set. A PIN dialog on that grid is a route, so the idle clock
  /// would treat it as the kid's screen and pop it.
  void _clearMemberIfBackOnGrid() {
    final signals = widget.routeSignals;
    if (signals == null || !signals.consumeReturnedToRoot()) return;
    final nav = widget.navigatorKey?.currentState;
    if (nav == null || nav.canPop()) return;
    final selected = widget.selectedMemberId;
    if (selected != null) {
      if ((widget.kidView?.value ?? true) && selected.value != null) {
        selected.value = null;
      }
      return;
    }
    final app = _app;
    if (app == null || app.viewMode != AppViewMode.kid) return;
    if (app.currentMemberId != null) app.setCurrentMember(null);
  }

  bool _wantsSession() {
    final override = widget.sessionActive;
    if (override != null) return override.value;
    final nav = widget.navigatorKey?.currentState;
    if (nav == null || !nav.canPop()) return false;
    final selected = widget.selectedMemberId;
    if (selected != null) {
      final kid = widget.kidView?.value ?? true;
      return kid && selected.value != null;
    }
    final app = _app;
    if (app == null) return false;
    return app.viewMode == AppViewMode.kid && app.currentMemberId != null;
  }

  void _sync() {
    if (!mounted) return;
    if (!_wantsSession()) {
      _reloadGen++;
      _controller.endSession();
      _stopTicker();
      return;
    }
    // An injected clock must keep the timeout the test set. Preferences are
    // read only for the controller this guard created.
    if (widget.sessionActive != null || !_ownsController) {
      _controller.startSession();
      _ensureTicker();
      return;
    }
    if (_controller.sessionActive && _prefsReady) {
      _controller.startSession();
      _ensureTicker();
      return;
    }
    _reloadThenStart();
  }

  Future<void> _reloadThenStart() async {
    final gen = ++_reloadGen;
    final timeout = await _readTimeout();
    if (!mounted || gen != _reloadGen) return;
    _prefsReady = true;
    _controller.setTimeout(timeout);
    if (!mounted || gen != _reloadGen) return;
    if (!_wantsSession() || !_controller.enabled) {
      _controller.endSession();
      _stopTicker();
      return;
    }
    _controller.startSession();
    _ensureTicker();
  }

  Future<Duration> _readTimeout() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      if (!prefs.containsKey(KioskIdleTimeouts.storageKey)) {
        return KioskIdleTimeouts.defaultTimeout;
      }
      return KioskIdleTimeouts.fromStored(
        prefs.getInt(KioskIdleTimeouts.storageKey),
      );
    } catch (_) {
      return KioskIdleTimeouts.defaultTimeout;
    }
  }

  void _ensureTicker() {
    _ticker ??= Timer.periodic(widget.tickInterval, (_) {
      _controller.tick();
    });
  }

  void _stopTicker() {
    _ticker?.cancel();
    _ticker = null;
  }

  void _onController() {
    // Photo and reward holds pause from didChangeDependencies, which is
    // mid-build. A timer tick is idle and must apply immediately: an idle
    // screen may not have another frame coming, and the return would wait
    // forever if it only queued a post-frame callback.
    final shouldReturn = _controller.consumeReturn();
    void apply() {
      if (!mounted) return;
      final seconds = _controller.warningSeconds;
      if (_warningSeconds.value != seconds) {
        _warningSeconds.value = seconds;
      }
      if (shouldReturn) _returnToPicker();
    }

    final phase = WidgetsBinding.instance.schedulerPhase;
    final duringFrame =
        phase == SchedulerPhase.persistentCallbacks ||
        phase == SchedulerPhase.midFrameMicrotasks ||
        phase == SchedulerPhase.transientCallbacks ||
        phase == SchedulerPhase.postFrameCallbacks;
    if (duringFrame) {
      WidgetsBinding.instance.addPostFrameCallback((_) => apply());
      WidgetsBinding.instance.scheduleFrame();
      return;
    }
    apply();
  }

  void _returnToPicker() {
    if (!mounted) return;
    if (widget.onReturn != null) {
      _controller.endSession();
      _stopTicker();
      widget.onReturn!();
      return;
    }
    final app = _app ?? context.read<AppState>();
    _controller.endSession();
    _stopTicker();
    if (app.viewMode != AppViewMode.kid) return;
    widget.navigatorKey?.currentState?.popUntil((route) => route.isFirst);
    if (app.currentMemberId != null) {
      app.setCurrentMember(null);
    }
  }

  void _onPointer(PointerEvent _) {
    _controller.noteInteraction();
  }

  /// Hardware keys do not produce pointer events. A soft keyboard still taps
  /// the profile name field, which notifies the same clock from that page.
  bool _onHardwareKey(KeyEvent event) {
    if (event is KeyDownEvent || event is KeyRepeatEvent) {
      _controller.noteInteraction();
    }
    return false;
  }

  @override
  Widget build(BuildContext context) {
    return KioskIdleScope(
      controller: _controller,
      child: Listener(
        behavior: HitTestBehavior.translucent,
        onPointerDown: _onPointer,
        onPointerMove: _onPointer,
        onPointerSignal: _onPointer,
        child: Stack(
          children: [
            widget.child,
            ValueListenableBuilder<int?>(
              valueListenable: _warningSeconds,
              builder: (context, seconds, _) {
                if (seconds == null) return const SizedBox.shrink();
                return _StillThereBanner(seconds: seconds);
              },
            ),
          ],
        ),
      ),
    );
  }
}

/// Inherited handle so photo capture, paywall, and reward dialogs can pause
/// the clock without knowing about the guard.
class KioskIdleScope extends InheritedWidget {
  const KioskIdleScope({
    super.key,
    required this.controller,
    required super.child,
  });

  final KioskIdleController controller;

  static KioskIdleController? maybeOf(BuildContext context) {
    return context.getInheritedWidgetOfExactType<KioskIdleScope>()?.controller;
  }

  @override
  bool updateShouldNotify(KioskIdleScope oldWidget) =>
      !identical(controller, oldWidget.controller);
}

/// Pauses the idle clock while a reward animation or purchase sheet is up.
///
/// The pause ends when this widget is removed, or after [maxPause], whichever
/// comes first. A badge, loot box, or paywall left open must not keep the
/// previous kid selected.
class KioskIdleHold extends StatefulWidget {
  const KioskIdleHold({
    super.key,
    required this.child,
    this.maxPause = defaultMaxPause,
  });

  static const Duration defaultMaxPause = Duration(seconds: 12);

  final Widget child;
  final Duration maxPause;

  @override
  State<KioskIdleHold> createState() => _KioskIdleHoldState();
}

class _KioskIdleHoldState extends State<KioskIdleHold> {
  KioskIdleController? _controller;
  bool _holding = false;
  Timer? _cap;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final next = KioskIdleScope.maybeOf(context);
    if (identical(next, _controller)) return;
    _release();
    _controller = next;
    if (next == null) return;
    next.pause();
    _holding = true;
    _cap = Timer(widget.maxPause, _release);
  }

  void _release() {
    _cap?.cancel();
    _cap = null;
    if (!_holding) return;
    _holding = false;
    _controller?.resume();
  }

  @override
  void dispose() {
    _release();
    _controller = null;
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.child;
}

class _StillThereBanner extends StatelessWidget {
  const _StillThereBanner({required this.seconds});

  final int seconds;

  @override
  Widget build(BuildContext context) {
    final label = seconds == 1 ? '1 second' : '$seconds seconds';
    return Positioned(
      left: 16,
      right: 16,
      bottom: 0,
      child: SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.only(bottom: 12),
          child: Material(
            color: AppTheme.deepNavy,
            elevation: 8,
            borderRadius: BorderRadius.circular(18),
            child: Padding(
              key: const Key('kiosk-still-there'),
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
              child: Row(
                children: [
                  const Icon(Icons.timer_outlined, color: Colors.white),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const Text(
                          'Still there?',
                          style: TextStyle(
                            color: Colors.white,
                            fontWeight: FontWeight.w800,
                            fontSize: 16,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          'Back to "Who\'s using Chorezilla?" in $label. Tap anywhere to stay.',
                          style: const TextStyle(
                            color: Colors.white70,
                            fontSize: 13,
                          ),
                        ),
                      ],
                    ),
                  ),
                  Text(
                    '$seconds',
                    style: const TextStyle(
                      color: AppTheme.zillaGreen,
                      fontWeight: FontWeight.w800,
                      fontSize: 28,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
