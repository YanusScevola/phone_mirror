import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:media_kit/media_kit.dart';

import 'core/utils/platform_utils.dart';
import 'features/mirror/presentation/phone_mirror_screen.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  MediaKit.ensureInitialized();
  await PlatformPaths.init();
  await PlatformPaths.instance.ensureDirectories();

  runApp(const ProviderScope(child: PhoneMirrorApp()));
}

class PhoneMirrorApp extends StatelessWidget {
  const PhoneMirrorApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Phone Mirror',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        brightness: Brightness.dark,
        colorScheme: ColorScheme.fromSeed(
          seedColor: const Color(0xFF4EC6B8),
          brightness: Brightness.dark,
        ),
        useMaterial3: true,
      ),
      home: const PhoneMirrorScreen(),
    );
  }
}
