import 'package:flutter/material.dart';

import 'app/app.dart';
import 'core/config/firebase_bootstrap.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await FirebaseBootstrap.ensureInitialized();
  runApp(const RyanGunshopApp(useLocalStorage: false));
}
