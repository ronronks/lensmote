import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'app/controller.dart';
import 'app/preferences.dart';
import 'ui/home_screen.dart';
import 'ui/monitor_screen.dart';
import 'ui/remote_screen.dart';
import 'ui/strings.dart';
import 'ui/theme.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(LensmoteApp(controller: AppController(await Preferences.load())));
}

class LensmoteApp extends StatelessWidget {
  const LensmoteApp({required this.controller, super.key});

  final AppController controller;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: controller.preferences,
    builder: (context, _) {
      chosenLanguage = controller.preferences.language;
      return _app();
    },
  );

  Widget _app() => MaterialApp(
    title: 'Lensmote',
    debugShowCheckedModeBanner: false,
    theme: buildTheme(),
    home: AnnotatedRegion<SystemUiOverlayStyle>(
      value: SystemUiOverlayStyle.light.copyWith(
        statusBarColor: Colors.transparent,
        systemNavigationBarColor: Tone.surround,
      ),
      child: ListenableBuilder(
        // A new language rebuilds every screen from scratch.
        key: ValueKey(chosenLanguage),
        listenable: controller,
        builder: (context, _) {
          final isHome = controller.stage == Stage.home || controller.stage == Stage.connecting;
          return PopScope(
            canPop: isHome,
            onPopInvokedWithResult: (didPop, _) {
              if (!didPop) controller.leave();
            },
            child: Scaffold(
              body: switch (controller.stage) {
                Stage.monitor => MonitorScreen(controller: controller),
                Stage.remote => RemoteScreen(controller: controller),
                Stage.home || Stage.connecting => HomeScreen(controller: controller),
              },
            ),
          );
        },
      ),
    ),
  );
}
