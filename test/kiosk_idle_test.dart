import 'package:chorezilla/components/kiosk_idle_guard.dart';
import 'package:chorezilla/components/kiosk_idle_setting.dart';
import 'package:chorezilla/logic/kiosk_idle.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  group('KioskIdleController', () {
    late DateTime now;
    late KioskIdleController idle;

    setUp(() {
      now = DateTime(2026, 6, 1, 12);
      idle = KioskIdleController(
        timeout: const Duration(seconds: 120),
        warningLead: const Duration(seconds: 10),
        clock: () => now,
      );
    });

    test('does nothing until a kid session starts', () {
      now = now.add(const Duration(minutes: 10));
      expect(idle.tick(), isFalse);
      expect(idle.sessionActive, isFalse);
    });

    test('fires after the idle timeout', () {
      idle.startSession();
      now = now.add(const Duration(seconds: 119));
      expect(idle.tick(), isFalse);
      expect(idle.isWarning, isTrue);
      now = now.add(const Duration(seconds: 1));
      expect(idle.tick(), isTrue);
      expect(idle.consumeReturn(), isTrue);
      expect(idle.tick(), isFalse);
    });

    test('resets the full timeout on interaction', () {
      idle.startSession();
      now = now.add(const Duration(seconds: 100));
      idle.noteInteraction();
      now = now.add(const Duration(seconds: 100));
      expect(idle.tick(), isFalse);
      now = now.add(const Duration(seconds: 20));
      expect(idle.tick(), isTrue);
    });

    test('warns in the last 10 seconds and a tap dismisses it', () {
      idle.startSession();
      now = now.add(const Duration(seconds: 109));
      idle.tick();
      expect(idle.isWarning, isFalse);

      now = now.add(const Duration(seconds: 2));
      idle.tick();
      expect(idle.warningSeconds, 9);

      idle.noteInteraction();
      expect(idle.isWarning, isFalse);
      expect(idle.warningSeconds, isNull);
    });

    test('pauses during capture and does not fire', () {
      idle.startSession();
      now = now.add(const Duration(seconds: 30));
      idle.pause();
      now = now.add(const Duration(minutes: 30));
      expect(idle.tick(), isFalse);
      expect(idle.isPaused, isTrue);
      expect(idle.isWarning, isFalse);

      idle.resume();
      expect(idle.isPaused, isFalse);
      // 90 seconds were left when capture started.
      now = now.add(const Duration(seconds: 89));
      expect(idle.tick(), isFalse);
      now = now.add(const Duration(seconds: 1));
      expect(idle.tick(), isTrue);
    });

    test('a touch during capture restarts the timeout when capture ends', () {
      idle.startSession();
      now = now.add(const Duration(seconds: 110));
      idle.pause();
      idle.noteInteraction();
      now = now.add(const Duration(minutes: 5));
      expect(idle.tick(), isFalse);

      idle.resume();
      now = now.add(const Duration(seconds: 119));
      expect(idle.tick(), isFalse);
      now = now.add(const Duration(seconds: 1));
      expect(idle.tick(), isTrue);
    });

    test('nested pauses stay frozen until the last release', () {
      idle.startSession();
      idle.pause();
      idle.pause();
      now = now.add(const Duration(minutes: 10));
      expect(idle.tick(), isFalse);
      idle.resume();
      expect(idle.isPaused, isTrue);
      expect(idle.tick(), isFalse);
      idle.resume();
      now = now.add(const Duration(seconds: 119));
      expect(idle.tick(), isFalse);
    });

    testWidgets('a used release does not unpause a later photo', (
      tester,
    ) async {
      idle.startSession();
      final releaseFirst = idle.hold(const Duration(minutes: 2));
      releaseFirst();
      expect(idle.isPaused, isFalse);

      final releaseSecond = idle.hold(const Duration(minutes: 2));
      releaseFirst();
      expect(idle.isPaused, isTrue);

      releaseSecond();
      expect(idle.isPaused, isFalse);
    });

    testWidgets('a hold ends at its cap and a late release does nothing', (
      tester,
    ) async {
      idle.startSession();
      final releaseFirst = idle.hold(const Duration(minutes: 2));
      await tester.pump(const Duration(minutes: 2));
      expect(idle.isPaused, isFalse);

      final releaseSecond = idle.hold(const Duration(minutes: 2));
      releaseFirst();
      expect(idle.isPaused, isTrue);
      releaseSecond();
    });

    test(
      'missing preference stays at 2 minutes and zero turns the clock off',
      () {
        expect(
          KioskIdleTimeouts.fromStored(null),
          KioskIdleTimeouts.defaultTimeout,
        );
        expect(KioskIdleTimeouts.fromStored(0), Duration.zero);
        expect(KioskIdleTimeouts.fromStored(-3), Duration.zero);
        expect(KioskIdleTimeouts.fromStored(45), const Duration(seconds: 45));

        idle.setTimeout(Duration.zero);
        idle.startSession();
        now = now.add(const Duration(minutes: 10));
        expect(idle.tick(), isFalse);
        expect(idle.sessionActive, isFalse);
      },
    );

    test('startSession does not undo a return that is waiting to pop', () {
      idle.startSession();
      now = now.add(const Duration(minutes: 2));
      expect(idle.tick(), isTrue);
      expect(idle.consumeReturn(), isTrue);
      idle.startSession();
      now = now.add(const Duration(seconds: 5));
      expect(idle.tick(), isFalse);

      idle.endSession();
      idle.startSession();
      now = now.add(const Duration(seconds: 119));
      expect(idle.tick(), isFalse);
    });
  });

  group('KioskIdleGuard', () {
    const tick = Duration(milliseconds: 250);

    late DateTime now;
    late KioskIdleController idle;
    late ValueNotifier<bool> session;
    late List<String> events;

    setUp(() {
      now = DateTime(2026, 6, 1, 12);
      idle = KioskIdleController(
        timeout: const Duration(seconds: 5),
        warningLead: const Duration(seconds: 2),
        clock: () => now,
      );
      session = ValueNotifier<bool>(true);
      events = <String>[];
    });

    Future<void> pumpIdle(WidgetTester tester, {required Widget child}) {
      return tester.pumpWidget(
        MaterialApp(
          home: KioskIdleGuard(
            controller: idle,
            sessionActive: session,
            tickInterval: tick,
            onReturn: () => events.add('return'),
            child: child,
          ),
        ),
      );
    }

    Future<void> elapse(WidgetTester tester, Duration step) async {
      now = now.add(step);
      await tester.pump(tick);
      // The banner rebuilds on the frame after the tick.
      await tester.pump();
    }

    testWidgets('shows Still there and a tap dismisses it', (tester) async {
      await pumpIdle(tester, child: const Scaffold(body: Text('Kid chores')));

      await elapse(tester, const Duration(seconds: 3));
      expect(find.text('Still there?'), findsOneWidget);
      expect(events, isEmpty);

      await tester.tap(find.text('Still there?'));
      await tester.pump();
      expect(find.text('Still there?'), findsNothing);

      // The tap restarted the 5s clock. Four more seconds must not return.
      await elapse(tester, const Duration(seconds: 4));
      expect(events, isEmpty);

      await elapse(tester, const Duration(seconds: 1));
      expect(events, ['return']);

      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('a capture hold pauses the return', (tester) async {
      final capturing = ValueNotifier<bool>(false);
      addTearDown(capturing.dispose);

      await pumpIdle(
        tester,
        child: ValueListenableBuilder<bool>(
          valueListenable: capturing,
          builder: (context, isCapturing, _) {
            return Scaffold(
              body: Column(
                children: [
                  const Text('Kid chores'),
                  if (isCapturing)
                    const KioskIdleHold(child: Text('Capturing')),
                ],
              ),
            );
          },
        ),
      );

      await elapse(tester, const Duration(seconds: 2));
      capturing.value = true;
      await tester.pump();

      await elapse(tester, const Duration(minutes: 10));
      expect(events, isEmpty);
      expect(find.text('Still there?'), findsNothing);
      expect(find.text('Capturing'), findsOneWidget);

      // The overlay can stay on screen. The pause itself cannot.
      await tester.pump(KioskIdleHold.defaultMaxPause);
      await tester.pump();
      expect(find.text('Capturing'), findsOneWidget);
      expect(events, isEmpty);

      // Two seconds had already run, so three seconds of the 5s timeout remain.
      await elapse(tester, const Duration(seconds: 2));
      expect(events, isEmpty);
      await elapse(tester, const Duration(seconds: 1));
      expect(events, ['return']);
      expect(find.text('Capturing'), findsOneWidget);

      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('stays quiet when no kid session is open', (tester) async {
      session.value = false;
      await pumpIdle(
        tester,
        child: const Scaffold(body: Text('Who\'s using Chorezilla?')),
      );

      await elapse(tester, const Duration(minutes: 10));
      expect(events, isEmpty);
      expect(find.text('Still there?'), findsNothing);

      session.value = true;
      await tester.pump();
      await elapse(tester, const Duration(seconds: 5));
      expect(events, ['return']);

      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('a hardware key resets the idle clock', (tester) async {
      await pumpIdle(tester, child: const Scaffold(body: TextField()));

      await elapse(tester, const Duration(seconds: 3));
      expect(find.text('Still there?'), findsOneWidget);

      await tester.sendKeyEvent(LogicalKeyboardKey.keyA);
      await tester.pump();
      expect(find.text('Still there?'), findsNothing);

      await elapse(tester, const Duration(seconds: 4));
      expect(events, isEmpty);

      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('backing out to the grid clears the kid before a dialog', (
      tester,
    ) async {
      final key = GlobalKey<NavigatorState>();
      final signals = KioskRouteSignals();
      final member = ValueNotifier<String?>('ada');
      addTearDown(member.dispose);
      addTearDown(signals.changes.dispose);

      await tester.pumpWidget(
        MaterialApp(
          navigatorKey: key,
          navigatorObservers: [signals],
          builder: (context, child) {
            return KioskIdleGuard(
              navigatorKey: key,
              routeSignals: signals,
              controller: idle,
              selectedMemberId: member,
              tickInterval: tick,
              onReturn: () => events.add('return'),
              child: child ?? const SizedBox.shrink(),
            );
          },
          home: Builder(
            builder: (context) {
              return Scaffold(
                body: TextButton(
                  onPressed: () {
                    Navigator.of(context).push(
                      MaterialPageRoute<void>(
                        builder: (_) => const Text('dashboard'),
                      ),
                    );
                  },
                  child: const Text('open'),
                ),
              );
            },
          ),
        ),
      );

      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();
      expect(idle.sessionActive, isTrue);

      key.currentState!.pop();
      await tester.pumpAndSettle();
      expect(member.value, isNull);
      expect(idle.sessionActive, isFalse);

      showDialog<void>(
        context: tester.element(find.text('open')),
        builder: (_) => const AlertDialog(title: Text('Enter PIN')),
      );
      await tester.pumpAndSettle();
      expect(find.text('Enter PIN'), findsOneWidget);
      expect(idle.sessionActive, isFalse);

      await elapse(tester, const Duration(minutes: 10));
      expect(events, isEmpty);
      expect(find.text('Enter PIN'), findsOneWidget);

      await tester.pumpWidget(const SizedBox());
    });
  });

  testWidgets('shared screen timeout defaults to 2 minutes and saves locally', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    await tester.pumpWidget(
      const MaterialApp(home: Scaffold(body: KioskIdleSettingCard())),
    );
    await tester.pumpAndSettle();

    final twoMin = tester.widget<ChoiceChip>(
      find.widgetWithText(ChoiceChip, '2 min'),
    );
    expect(twoMin.selected, isTrue);

    await tester.tap(find.text('Off'));
    await tester.pumpAndSettle();

    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getInt(KioskIdleTimeouts.storageKey), 0);
    expect(
      tester
          .widget<ChoiceChip>(find.widgetWithText(ChoiceChip, 'Off'))
          .selected,
      isTrue,
    );
  });
}
