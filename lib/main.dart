import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:material_ui/material_ui.dart';
import 'package:tugaspertemuan8/notification_service.dart';

import 'firebase_options.dart';
import 'pages/splash_page.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();

  await Firebase.initializeApp(options: DefaultFirebaseOptions.currentPlatform);

  // Handler background hanya untuk platform yang mendukung FCM.
  // Di web, FCM butuh service worker + VAPID key tersendiri.
  if (!kIsWeb) {
    // Wajib didaftarkan sebelum runApp agar pesan yang masuk saat aplikasi
    // di background / terminated tetap tertangani.
    FirebaseMessaging.onBackgroundMessage(firebaseMessagingBackgroundHandler);
  }

  runApp(const MyApp());

  // Inisialisasi notifikasi setelah UI berjalan supaya:
  // - dialog izin notifikasi muncul di atas aplikasi, dan
  // - Navigator sudah siap saat notifikasi diklik.
  await NotificationService.init();
}

class MyApp extends StatelessWidget {
  const MyApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Latihan Firebase',
      navigatorKey: navigatorKey,
      debugShowCheckedModeBanner: false,
      theme: ThemeData(colorSchemeSeed: Colors.indigo),
      home: const SplashPage(),
    );
  }
}
