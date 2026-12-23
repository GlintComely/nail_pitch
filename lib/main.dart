import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'app.dart';
import 'core/storage/session_repository.dart';
import 'core/storage/settings_controller.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await SystemChrome.setPreferredOrientations([
    DeviceOrientation.portraitUp,
    DeviceOrientation.landscapeLeft,
    DeviceOrientation.landscapeRight,
  ]);

  final settingsController = SettingsController();
  final sessionRepository = SessionRepository();
  await Future.wait([
    settingsController.load(),
    sessionRepository.load(),
  ]);

  runApp(
    NailPitchApp(
      settingsController: settingsController,
      sessionRepository: sessionRepository,
    ),
  );
}
