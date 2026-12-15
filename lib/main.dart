//Auth
import 'package:chorezilla/Auth/auth_gate.dart';
import 'package:chorezilla/components/kiosk_idle_guard.dart';
import 'package:chorezilla/pages/family_setup/parent_setup_screen.dart';
//Pages
import 'package:chorezilla/pages/startup/login_page.dart';
import 'package:chorezilla/pages/startup/kid_join_page.dart';
import 'package:chorezilla/pages/startup/parent_join_page.dart';
import 'package:chorezilla/pages/startup/register_page.dart';

import 'package:chorezilla/pages/kid_pages/kid_dashboard.dart';
import 'package:chorezilla/pages/family_setup/add_kids_page.dart';
import 'package:chorezilla/pages/family_setup/edit_family_page.dart';
import 'package:chorezilla/pages/parent_dashboard/parent_dashboard.dart';
import 'package:chorezilla/themes/app_theme.dart';

//Flutter libraries
import 'dart:async';
import 'dart:ui';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
//Firebase
import 'package:chorezilla/data/chorezilla_repo.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_crashlytics/firebase_crashlytics.dart';
import 'package:chorezilla/firebase_options.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
//App State
import 'package:chorezilla/models/common.dart';
import 'package:chorezilla/state/app_state.dart';
import 'package:chorezilla/services/purchase_service.dart';
import 'package:chorezilla/services/sprite_cache_service.dart';

final GlobalKey<NavigatorState> _rootNavigatorKey = GlobalKey<NavigatorState>();
final KioskRouteSignals _kioskRouteSignals = KioskRouteSignals();

/// 🔔 FCM background handler
/// Must be a top-level function.
Future<void> _firebaseMessagingBackgroundHandler(RemoteMessage message) async {
  // Re-init Firebase in the background isolate
  await Firebase.initializeApp(options: DefaultFirebaseOptions.currentPlatform);
  debugPrint('BG message: ${message.data}');
}

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await Firebase.initializeApp(options: DefaultFirebaseOptions.currentPlatform);

  // Crashlytics: catch Flutter framework errors
  FlutterError.onError = FirebaseCrashlytics.instance.recordFlutterFatalError;
  // Crashlytics: catch async errors not caught by Flutter
  PlatformDispatcher.instance.onError = (error, stack) {
    FirebaseCrashlytics.instance.recordError(error, stack, fatal: true);
    return true;
  };

  // Register background handler for FCM
  FirebaseMessaging.onBackgroundMessage(_firebaseMessagingBackgroundHandler);

  // Initialize RevenueCat (anonymous until user signs in)
  await PurchaseService.init();

  // Set up local cache directory for sprite sheets, then download in background
  await SpriteSheetCacheService.init();
  SpriteSheetCacheService.startBackgroundDownload();

  final repo = ChorezillaRepo(firebaseDB: FirebaseFirestore.instance);
  final auth = FirebaseAuth.instance;

  runApp(
    ChangeNotifierProvider(
      create: (_) => AppState(repo: repo, auth: auth)
        ..attachAuthListener()
        ..loadViewMode(),
      child: const Chorezilla(),
    ),
  );
}

class Chorezilla extends StatelessWidget {
  const Chorezilla({super.key});

  @override
  Widget build(BuildContext context) {
    final themeMode = context.select<AppState, ThemeMode>((s) => s.themeMode);

    return MaterialApp(
      navigatorKey: _rootNavigatorKey,
      navigatorObservers: [_kioskRouteSignals],
      theme: AppTheme.light,
      darkTheme: AppTheme.dark,
      themeMode: themeMode,
      debugShowCheckedModeBanner: false,
      title: 'Chorezilla',
      home: const AuthGate(),
      routes: {
        // Logins
        '/login': (_) => const LoginPage(),
        '/register': (_) => const RegisterPage(),
        // Family Setup
        '/parent-setup': (_) => const ParentSetupPage(),
        '/add-kids': (_) => const AddKidsPage(),
        '/edit': (_) => const EditFamilyPage(),
        // Dashboards
        '/parent': (_) => const ParentDashboardPage(),
        '/kids': (_) => const KidDashboardPage(),
        // Join family with a code
        '/kid-join': (_) => const KidJoinPage(),
        '/parent-join': (_) => const ParentJoinPage(),
      },
      builder: (context, child) {
        return KioskIdleGuard(
          navigatorKey: _rootNavigatorKey,
          routeSignals: _kioskRouteSignals,
          child: NotificationTapHandler(
            child: child ?? const SizedBox.shrink(),
          ),
        );
      },
    );
  }
}

/// Takes a parent to the screen a tapped notification is about.
///
/// Returns to the first route instead of pushing the dashboard, so AuthGate
/// still decides on login, setup, and kid view. [navigator] is passed in
/// because the tap handler sits above the app's Navigator.
@visibleForTesting
void openNotification(
  Map<String, dynamic> data, {
  required AppState app,
  required NavigatorState? navigator,
}) {
  final type = data['type'];
  if (type != 'assignment_review' && type != 'reward_out_of_stock') return;

  // Leaving kid view needs the parent PIN, so a tap there only opens the app.
  if (app.viewMode == AppViewMode.kid) return;

  if (type == 'assignment_review') {
    app.setAssignmentReviewIntent(
      assignmentId: data['assignmentId'] as String? ?? '',
    );
  }
  navigator?.popUntil((route) => route.isFirst);
}

class NotificationTapHandler extends StatefulWidget {
  const NotificationTapHandler({super.key, required this.child});

  final Widget child;

  @override
  State<NotificationTapHandler> createState() => _NotificationTapHandlerState();
}

class _NotificationTapHandlerState extends State<NotificationTapHandler> {
  StreamSubscription<RemoteMessage>? _openedSub;

  @override
  void initState() {
    super.initState();
    // App was in the background and the user tapped the notification.
    _openedSub = FirebaseMessaging.onMessageOpenedApp.listen(_handleTap);
    _handleLaunchMessage();
  }

  /// App was launched by tapping a notification (cold start).
  Future<void> _handleLaunchMessage() async {
    final message = await FirebaseMessaging.instance.getInitialMessage();
    if (!mounted || message == null) return;
    _handleTap(message);
  }

  void _handleTap(RemoteMessage message) => openNotification(
    message.data,
    app: context.read<AppState>(),
    navigator: _rootNavigatorKey.currentState,
  );

  @override
  void dispose() {
    _openedSub?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return widget.child;
  }
}
