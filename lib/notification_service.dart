import 'dart:async';
import 'dart:convert';

import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tugaspertemuan8/api/api_service.dart';
import 'package:tugaspertemuan8/firebase_options.dart';
import 'package:tugaspertemuan8/notification_detail_screen.dart';
import 'package:tugaspertemuan8/screens/chat_room_screen.dart';

/// Kunci global Navigator, supaya kita bisa pindah halaman
/// dari luar widget (misalnya saat notifikasi di-klik).
final GlobalKey<NavigatorState> navigatorKey = GlobalKey<NavigatorState>();

/// HANDLER BACKGROUND / TERMINATED
/// - Wajib fungsi top-level (di luar class).
/// - Wajib diberi @pragma('vm:entry-point') agar tidak dibuang saat build release.
/// - Dipanggil saat pesan masuk ketika aplikasi di background / mati.
@pragma('vm:entry-point')
Future<void> firebaseMessagingBackgroundHandler(RemoteMessage message) async {
  await Firebase.initializeApp(options: DefaultFirebaseOptions.currentPlatform);
  debugPrint('[FCM] Pesan BACKGROUND: ${message.messageId}');
  debugPrint('[FCM] Data: ${message.data}');
  // Catatan: notifikasi di system tray sudah ditampilkan otomatis oleh
  // Android jika payload memiliki bagian "notification".
}

class NotificationService {
  NotificationService._();

  static final FirebaseMessaging _messaging = FirebaseMessaging.instance;
  static final FlutterLocalNotificationsPlugin _localNotif =
      FlutterLocalNotificationsPlugin();

  /// [Materi 9] Siaran "ada pesan baru masuk saat aplikasi dibuka".
  /// Dashboard mendengarkan stream ini untuk memperbarui badge kotak masuk.
  static final StreamController<RemoteMessage> _foregroundController =
      StreamController<RemoteMessage>.broadcast();

  static Stream<RemoteMessage> get onForegroundMessage =>
      _foregroundController.stream;

  /// [Materi 9] Ambil FCM token HP ini (untuk didaftarkan ke backend).
  static Future<String?> getToken() async {
    try {
      // ignore: deprecated_member_use
      return await _messaging.getToken();
    } catch (e) {
      debugPrint('[FCM] Gagal mengambil token: $e');
      return null;
    }
  }

  /// Channel Android (Android 8+ wajib punya channel).
  /// ID ini HARUS sama dengan yang ada di AndroidManifest.xml
  /// dan di payload Postman ("channel_id").
  static const AndroidNotificationChannel _channel = AndroidNotificationChannel(
    'high_importance_channel', // id
    'Notifikasi Penting', // nama yang terlihat di pengaturan HP
    description: 'Channel untuk notifikasi dari Firebase Cloud Messaging',
    importance: Importance.max,
  );

  static Future<void> init() async {
    // Notifikasi FCM + lokal di project ini dikonfigurasi untuk Android.
    // FCM di web butuh firebase-messaging-sw.js dan VAPID key tersendiri.
    if (kIsWeb) {
      debugPrint('[FCM] Notifikasi dilewati di web (belum dikonfigurasi).');
      return;
    }

    try {
      // 1. Minta izin notifikasi (Android 13+ akan muncul dialog izin)
      final settings = await _messaging.requestPermission(
        alert: true,
        badge: true,
        sound: true,
      );
      debugPrint('[FCM] Status izin: ${settings.authorizationStatus}');

      // 2. Inisialisasi flutter_local_notifications + buat channel
      const androidInit = AndroidInitializationSettings('@mipmap/ic_launcher');
      await _localNotif.initialize(
        settings: const InitializationSettings(android: androidInit),
        // Dipanggil saat notifikasi LOKAL (foreground) di-klik
        onDidReceiveNotificationResponse: (NotificationResponse response) {
          _handlePayload(response.payload);
        },
      );
      await _localNotif
          .resolvePlatformSpecificImplementation<
            AndroidFlutterLocalNotificationsPlugin
          >()
          ?.createNotificationChannel(_channel);

      // 3. Ambil FCM Token (alamat tujuan notifikasi untuk device ini)
      final token = await getToken();
      debugPrint('[FCM] TOKEN: $token');

      // ignore: deprecated_member_use
      _messaging.onTokenRefresh.listen((newToken) async {
        debugPrint('[FCM] TOKEN BARU: $newToken');
        // [Materi 9] Token berganti -> beri tahu backend (jika sedang login)
        if (FirebaseAuth.instance.currentUser != null) {
          try {
            await ApiService.registerDevice(newToken);
          } on ApiException catch (e) {
            debugPrint('[API] Gagal memperbarui token: $e');
          }
        }
      });

      // 4. Subscribe ke topic "kelas" (untuk kirim ke banyak device sekaligus)
      await _messaging.subscribeToTopic('kelas');

      // 5. FOREGROUND: pesan masuk saat aplikasi sedang dibuka
      FirebaseMessaging.onMessage.listen(_showForegroundNotification);

      // 6. BACKGROUND -> klik notifikasi -> aplikasi kembali terbuka
      FirebaseMessaging.onMessageOpenedApp.listen((RemoteMessage message) {
        debugPrint('[FCM] Dibuka dari BACKGROUND');
        _openDetail(_messageToMap(message));
      });

      // 7. TERMINATED -> klik notifikasi -> aplikasi dijalankan dari awal
      final initialMessage = await _messaging.getInitialMessage();
      if (initialMessage != null) {
        debugPrint('[FCM] Dibuka dari kondisi MATI (terminated)');
        _openDetail(_messageToMap(initialMessage));
      }

      // 8. Aplikasi dibuka dari notifikasi LOKAL saat app sudah mati
      final launchDetails = await _localNotif.getNotificationAppLaunchDetails();
      final payload = launchDetails?.notificationResponse?.payload;
      if ((launchDetails?.didNotificationLaunchApp ?? false) &&
          payload != null) {
        _handlePayload(payload);
      }
    } catch (e, stackTrace) {
      // Jangan sampai aplikasi gagal jalan hanya karena notifikasi error.
      debugPrint('[FCM] Gagal inisialisasi notifikasi: $e');
      debugPrint('[FCM] $stackTrace');
    }
  }

  /// Menampilkan notifikasi saat aplikasi di FOREGROUND.
  /// Android TIDAK menampilkan notifikasi FCM secara otomatis
  /// jika aplikasi sedang dibuka, jadi kita tampilkan sendiri.
  static Future<void> _showForegroundNotification(RemoteMessage message) async {
    // [Materi 9] Beri tahu Dashboard bahwa ada pesan masuk (perbarui badge).
    _foregroundController.add(message);

    // [Materi 10] Pesan dari chat yang SEDANG DIBUKA → tidak perlu pop-up,
    // ruang chat sudah memperbarui dirinya lewat stream di atas.
    final isChat = message.data['type'] == 'chat';
    if (isChat && message.data['chat_id'] == '${ChatRoomScreen.activeChatId}') return;

    final notification = message.notification;

    // Dukung juga pesan data-only yang tidak punya bagian "notification".
    final title =
        notification?.title ?? message.data['title']?.toString() ?? '';
    final body = notification?.body ?? message.data['body']?.toString() ?? '';

    debugPrint('[FCM] Pesan FOREGROUND: $title');
    if (title.isEmpty && body.isEmpty) return;

    await _localNotif.show(
      // [Materi 10] id sama per chat → notifikasi chat yang sama saling menggantikan
      id: isChat
          ? 100000 + (int.tryParse('${message.data['chat_id']}') ?? 0)
          : message.messageId?.hashCode ??
              DateTime.now().millisecondsSinceEpoch.remainder(1 << 31),
      title: title.isEmpty ? null : title,
      body: body.isEmpty ? null : body,
      notificationDetails: NotificationDetails(
        android: AndroidNotificationDetails(
          _channel.id,
          _channel.name,
          channelDescription: _channel.description,
          importance: Importance.max,
          priority: Priority.high,
          icon: '@mipmap/ic_launcher',
        ),
      ),
      payload: jsonEncode(_messageToMap(message)),
    );
  }

  /// Gabungkan data, title, dan body menjadi satu Map.
  /// Data payload ditaruh lebih dulu supaya title/body selalu konsisten.
  static Map<String, dynamic> _messageToMap(RemoteMessage message) {
    return {
      ...message.data,
      'title':
          message.notification?.title ??
          message.data['title']?.toString() ??
          '-',
      'body':
          message.notification?.body ?? message.data['body']?.toString() ?? '-',
    };
  }

  /// Decode payload JSON dari notifikasi lokal dengan aman.
  static void _handlePayload(String? payload) {
    if (payload == null || payload.isEmpty) return;

    try {
      final decoded = jsonDecode(payload);
      if (decoded is Map<String, dynamic>) {
        _openDetail(decoded);
      } else if (decoded is Map) {
        _openDetail(Map<String, dynamic>.from(decoded));
      }
    } catch (e) {
      debugPrint('[FCM] Payload notifikasi tidak valid: $e');
    }
  }

  /// True setelah SplashPage selesai memilih halaman awal.
  /// Selama splash masih berjalan, detail notifikasi disimpan dulu supaya
  /// tidak ikut tertimpa `pushReplacement` dari splash ke Dashboard/Login.
  static bool _uiReady = false;
  static Map<String, dynamic>? _pendingDetail;

  /// Dipanggil SplashPage setelah navigasi awalnya selesai.
  static void markUiReady() {
    _uiReady = true;
  }

  /// Dipanggil SplashPage setelah halaman awal tampil, untuk membuka
  /// detail notifikasi yang datang saat aplikasi baru start (cold start).
  static void openPendingDetail() {
    final data = _pendingDetail;
    _pendingDetail = null;
    if (data != null) _openDetailNow(data);
  }

  /// Buka halaman detail notifikasi.
  static void _openDetail(Map<String, dynamic> data) {
    // Belum lewat splash: tunda dulu, nanti dibuka oleh openPendingDetail().
    if (!_uiReady) {
      _pendingDetail = data;
      return;
    }
    _openDetailNow(data);
  }

  /// [Materi 10] Notifikasi chat (type = "chat") membuka RUANG CHAT.
  static void _openDetailNow(Map<String, dynamic> data) {
    void push() {
      final Widget page;
      if (data['type'] == 'chat') {
        final chatId = int.parse('${data['chat_id']}');
        if (ChatRoomScreen.activeChatId == chatId) return; // sudah terbuka
        page = ChatRoomScreen(
          chatId: chatId,
          title: '${data['chat_title'] ?? data['title']}',
          avatarSeed: int.tryParse('${data['sender_id']}') ?? chatId,
        );
      } else {
        page = NotificationDetailScreen(data: data);
      }
      navigatorKey.currentState?.push(MaterialPageRoute(builder: (_) => page));
    }

    // Jika Navigator belum siap (aplikasi baru start), tunggu frame pertama.
    if (navigatorKey.currentState != null) {
      push();
    } else {
      WidgetsBinding.instance.addPostFrameCallback((_) => push());
    }
  }
}
