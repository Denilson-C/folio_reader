import 'package:material_ui/material_ui.dart';

import 'screens/main_shell.dart';
import 'services/google_drive_service.dart';
import 'services/preferences_service.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await PreferencesService.instance.init();
  await GoogleDriveService.instance.init();
  runApp(const FolioReaderApp());
}

class FolioReaderApp extends StatelessWidget {
  const FolioReaderApp({super.key});

  @override
  Widget build(BuildContext context) {
    final prefs = PreferencesService.instance;
    return AnimatedBuilder(
      animation: prefs,
      builder: (context, _) {
        return MaterialApp(
          title: 'Folio Reader',
          debugShowCheckedModeBanner: false,
          themeMode: prefs.isDarkTheme ? ThemeMode.dark : ThemeMode.light,
          theme: ThemeData(
            useMaterial3: true,
            colorScheme: ColorScheme.fromSeed(
              seedColor: const Color(0xFF4FB3BF),
              brightness: Brightness.light,
            ),
          ),
          darkTheme: ThemeData(
            useMaterial3: true,
            brightness: Brightness.dark,
            scaffoldBackgroundColor: const Color(0xFF000000),
            cardColor: const Color(0xFF141417),
            colorScheme: const ColorScheme.dark(
              primary: Color(0xFFFFFFFF),
              secondary: Color(0xFF4FB3BF),
              surface: Color(0xFF141417),
            ),
          ),
          home: const MainShell(),
        );
      },
    );
  }
}
