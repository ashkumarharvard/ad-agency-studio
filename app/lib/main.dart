import 'package:material_ui/material_ui.dart';
import 'package:media_kit/media_kit.dart';

import 'screens/set_password_screen.dart';
import 'screens/home_shell.dart';
import 'screens/login_screen.dart';
import 'state/app_state.dart';
import 'widgets/media_view.dart' show useMediaKit;
import 'theme/brand.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  if (useMediaKit) MediaKit.ensureInitialized();
  final state = AppState();
  runApp(AppScope(state: state, child: const AdAgencyApp()));
  await state.init();
}

class AdAgencyApp extends StatelessWidget {
  const AdAgencyApp({super.key});

  @override
  Widget build(BuildContext context) {
    final state = AppScope.of(context);
    return MaterialApp(
      title: 'Ad Agency Studio',
      debugShowCheckedModeBanner: false,
      theme: Brand.theme(),
      home: state.loading
          ? const Scaffold(body: Center(child: CircularProgressIndicator()))
          : state.signedIn && state.mustChangePassword
          ? const SetPasswordScreen()
          : state.signedIn
          ? const HomeShell()
          : const LoginScreen(),
    );
  }
}
