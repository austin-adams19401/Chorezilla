import 'package:chorezilla/data/chorezilla_repo.dart';
import 'package:chorezilla/main.dart';
import 'package:chorezilla/models/common.dart';
import 'package:chorezilla/pages/parent_dashboard/approve_tab.dart';
import 'package:chorezilla/pages/parent_dashboard/manage_chores_tab.dart';
import 'package:chorezilla/state/app_state.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _SignedOutAuth extends Fake implements FirebaseAuth {
  @override
  User? get currentUser => null;

  @override
  Stream<User?> authStateChanges() => const Stream.empty();
}

class _NoFirestore extends Fake implements FirebaseFirestore {}

const _review = {'type': 'assignment_review', 'assignmentId': 'a1'};

void main() {
  late AppState app;
  late GlobalKey<NavigatorState> navKey;

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    navKey = GlobalKey<NavigatorState>();
    app = AppState(
      auth: _SignedOutAuth(),
      repo: ChorezillaRepo(firebaseDB: _NoFirestore()),
    );
  });

  tearDown(() => app.dispose());

  void tapNotification(Map<String, dynamic> data) =>
      openNotification(data, app: app, navigator: navKey.currentState);

  Future<void> pumpWithSecondRoute(WidgetTester tester) async {
    await tester.pumpWidget(
      MaterialApp(navigatorKey: navKey, home: const Text('home')),
    );
    navKey.currentState!.push(
      MaterialPageRoute<void>(builder: (_) => const Text('settings')),
    );
    await tester.pumpAndSettle();
    expect(find.text('settings'), findsOneWidget);
  }

  testWidgets('a review tap returns to the first route and asks for Approve', (
    tester,
  ) async {
    await pumpWithSecondRoute(tester);
    tapNotification(_review);
    await tester.pumpAndSettle();

    expect(find.text('home'), findsOneWidget);
    expect(find.text('settings'), findsNothing);
    expect(app.pendingNavTarget, 'parent_approve');
  });

  testWidgets('an out of stock tap returns to the first route only', (
    tester,
  ) async {
    await pumpWithSecondRoute(tester);
    tapNotification({'type': 'reward_out_of_stock', 'rewardId': 'r1'});
    await tester.pumpAndSettle();

    expect(find.text('home'), findsOneWidget);
    expect(app.pendingNavTarget, isNull);
  });

  testWidgets('unknown types and kid view are left alone', (tester) async {
    await pumpWithSecondRoute(tester);
    tapNotification({});
    tapNotification({'type': 'something_else'});
    await app.setViewMode(AppViewMode.kid);
    tapNotification(_review);
    await tester.pumpAndSettle();

    expect(find.text('settings'), findsOneWidget);
    expect(app.pendingNavTarget, isNull);
  });

  test('a cold start tap before the navigator exists keeps the request', () {
    tapNotification(_review);
    expect(app.pendingNavTarget, 'parent_approve');
  });

  test('a cold start tap is dropped once kid view is restored', () async {
    SharedPreferences.setMockInitialValues({'viewMode': 'kid'});
    tapNotification(_review);
    await app.loadViewMode();
    expect(app.viewMode, AppViewMode.kid);
    expect(app.pendingNavTarget, isNull);
  });

  test('a cold start tap survives restoring parent view', () async {
    SharedPreferences.setMockInitialValues({'viewMode': 'parent'});
    tapNotification(_review);
    await app.loadViewMode();
    expect(app.pendingNavTarget, 'parent_approve');
  });

  group('Chores tab', () {
    // Same wiring as ParentDashboardPage.
    Future<void> pumpTab(WidgetTester tester) => tester.pumpWidget(
      ChangeNotifierProvider<AppState>.value(
        value: app,
        child: MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (context) {
                final target = context.select(
                  (AppState s) => s.pendingNavTarget,
                );
                return ParentChoresTab(
                  initialTabIndex: target == 'parent_approve' ? 1 : 0,
                );
              },
            ),
          ),
        ),
      ),
    );

    TabController controller(WidgetTester tester) =>
        tester.widget<TabBarView>(find.byType(TabBarView)).controller!;

    testWidgets('a tap while it is already open shows Approve every time', (
      tester,
    ) async {
      await pumpTab(tester);
      await tester.pumpAndSettle();
      expect(controller(tester).index, 0);

      for (var i = 0; i < 2; i++) {
        tapNotification(_review);
        await tester.pumpAndSettle();
        expect(controller(tester).index, 1);
        expect(find.byType(ApproveTab), findsOneWidget);
        // A request left pending would lock the parent to the Chores tab.
        expect(app.pendingNavTarget, isNull);

        controller(tester).animateTo(0);
        await tester.pumpAndSettle();
        expect(controller(tester).index, 0);
      }
    });

    testWidgets('a request made before it opens starts on Approve', (
      tester,
    ) async {
      tapNotification(_review);
      await pumpTab(tester);
      await tester.pumpAndSettle();
      expect(controller(tester).index, 1);
      expect(app.pendingNavTarget, isNull);
    });
  });
}
