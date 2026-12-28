import 'dart:async';

import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tugaspertemuan8/api/api_service.dart';
import 'package:tugaspertemuan8/fcm_token_card.dart';
import 'package:tugaspertemuan8/models/user_profile.dart';
import 'package:tugaspertemuan8/notification_service.dart';
import 'package:tugaspertemuan8/pages/login_page.dart';
import 'package:tugaspertemuan8/screens/chat_list_screen.dart';
import 'package:tugaspertemuan8/screens/inbox_screen.dart';
import 'package:tugaspertemuan8/screens/profile_screen.dart';

/// Dashboard setelah login (pengganti halaman profil lama).
///
/// Saat dibuka:
/// 1. POST /api/me/login -> user tercatat di MySQL, profil diambil
/// 2. POST /api/me/devices -> FCM token HP ini didaftarkan ke backend
/// 3. GET /api/me/notifications?unread=1 -> jumlah belum dibaca (badge)
/// 4. GET /api/me/chats -> jumlah pesan chat belum dibaca ([Materi 10])
class DashboardScreen extends StatefulWidget {
  final User user;

  const DashboardScreen({super.key, required this.user});

  @override
  State<DashboardScreen> createState() => _DashboardScreenState();
}

class _DashboardScreenState extends State<DashboardScreen> {
  late Future<UserProfile> _profileFuture;
  int _unread = 0;
  int _chatUnread = 0; // [Materi 10]
  StreamSubscription<RemoteMessage>? _messageSub;

  @override
  void initState() {
    super.initState();
    _profileFuture = _syncWithBackend();

    // Ada notifikasi masuk saat aplikasi dibuka -> perbarui badge.
    _messageSub = NotificationService.onForegroundMessage.listen(
      (_) => _loadUnread(),
    );
  }

  @override
  void dispose() {
    _messageSub?.cancel();
    super.dispose();
  }

  Future<UserProfile> _syncWithBackend() async {
    final profile = await ApiService.login();

    // Daftarkan device. Jika gagal, profil tetap ditampilkan.
    try {
      final token = await NotificationService.getToken();
      if (token != null) await ApiService.registerDevice(token);
    } on ApiException catch (e) {
      debugPrint('[API] Gagal mendaftarkan device: $e');
    }

    _loadUnread();
    return profile;
  }

  Future<void> _loadUnread() async {
    try {
      final page = await ApiService.getNotifications(unreadOnly: true);
      if (mounted) setState(() => _unread = page.unreadCount);
    } on ApiException catch (e) {
      debugPrint('[API] Gagal memuat jumlah belum dibaca: $e');
    }
    // [Materi 10] badge chat
    try {
      final chats = await ApiService.getChats();
      if (mounted) setState(() => _chatUnread = chats.totalUnread);
    } on ApiException catch (e) {
      debugPrint('[API] Gagal memuat jumlah chat belum dibaca: $e');
    }
  }

  void _retry() {
    setState(() {
      _profileFuture = _syncWithBackend();
    });
  }

  Future<void> _logout() async {
    // Hapus token dari backend agar HP ini tidak menerima notifikasi
    // user ini lagi. Lakukan SEBELUM signOut().
    try {
      final token = await NotificationService.getToken();
      if (token != null) await ApiService.unregisterDevice(token);
    } on ApiException catch (e) {
      debugPrint('[API] Gagal menghapus device: $e');
    }

    await FirebaseAuth.instance.signOut();
    if (!mounted) return;

    Navigator.pushReplacement(
      context,
      MaterialPageRoute(builder: (_) => const MyLogin()),
    );
  }

  Future<void> _openProfile(UserProfile profile) async {
    final updated = await Navigator.push<UserProfile>(
      context,
      MaterialPageRoute(builder: (_) => ProfileScreen(profile: profile)),
    );
    if (updated != null) {
      setState(() {
        _profileFuture = Future.value(updated);
      });
    }
  }

  Future<void> _openInbox() async {
    await Navigator.push(
      context,
      MaterialPageRoute(builder: (_) => const InboxScreen()),
    );
    _loadUnread();
  }

  /// [Materi 10]
  Future<void> _openChats() async {
    await Navigator.push(
      context,
      MaterialPageRoute(builder: (_) => const ChatListScreen()),
    );
    _loadUnread();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Dashboard'),
        actions: [
          // [Materi 10] tombol chat + jumlah pesan belum dibaca
          IconButton(
            tooltip: 'Chat',
            onPressed: _openChats,
            icon: Badge(
              isLabelVisible: _chatUnread > 0,
              label: Text('$_chatUnread'),
              child: const Icon(Icons.chat),
            ),
          ),
          IconButton(
            tooltip: 'Kotak Masuk',
            onPressed: _openInbox,
            icon: Badge(
              isLabelVisible: _unread > 0,
              label: Text('$_unread'),
              child: const Icon(Icons.notifications),
            ),
          ),
          IconButton(
            icon: const Icon(Icons.logout),
            onPressed: _logout,
            tooltip: 'Logout',
          ),
        ],
      ),
      body: FutureBuilder<UserProfile>(
        future: _profileFuture,
        builder: (context, snapshot) {
          if (snapshot.connectionState == ConnectionState.waiting) {
            return const Center(child: CircularProgressIndicator());
          }
          if (snapshot.hasError) {
            return Center(
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Icon(Icons.cloud_off, size: 64, color: Colors.grey),
                    const SizedBox(height: 12),
                    Text(
                      snapshot.error.toString(),
                      textAlign: TextAlign.center,
                    ),
                    const SizedBox(height: 12),
                    ElevatedButton(
                      onPressed: _retry,
                      child: const Text('Coba lagi'),
                    ),
                  ],
                ),
              ),
            );
          }
          return _buildProfile(snapshot.data!);
        },
      ),
    );
  }

  Widget _buildProfile(UserProfile p) {
    final photo = p.photoUrl ?? widget.user.photoURL;
    final initial = p.displayName.isNotEmpty
        ? p.displayName[0].toUpperCase()
        : '?';

    return ListView(
      padding: const EdgeInsets.all(24),
      children: [
        Center(
          child: CircleAvatar(
            radius: 48,
            backgroundImage: photo != null ? NetworkImage(photo) : null,
            child: photo == null
                ? Text(initial, style: const TextStyle(fontSize: 36))
                : null,
          ),
        ),
        const SizedBox(height: 12),
        Text(
          p.displayName,
          textAlign: TextAlign.center,
          style: const TextStyle(fontSize: 22, fontWeight: FontWeight.bold),
        ),
        Text(p.email, textAlign: TextAlign.center),
        const SizedBox(height: 16),
        if (!p.isComplete)
          Card(
            color: Colors.orange.shade50,
            child: ListTile(
              leading: const Icon(Icons.info, color: Colors.orange),
              title: const Text('Lengkapi profil Anda'),
              subtitle: const Text('NIM dan Program Studi belum diisi'),
              onTap: () => _openProfile(p),
            ),
          ),
        Card(
          elevation: 2,
          child: Column(
            children: [
              _row('NIM', p.nim),
              _row('Program Studi', p.prodi),
              _row('Angkatan', p.angkatan?.toString()),
              _row('No. HP', p.phone),
              _row('Role', p.role),
              ListTile(
                trailing: const Icon(Icons.edit),
                title: const Text('Ubah profil'),
                onTap: () => _openProfile(p),
              ),
            ],
          ),
        ),
        Card(
          elevation: 2,
          child: ListTile(
            leading: const Icon(Icons.inbox),
            title: const Text('Kotak Masuk'),
            subtitle: Text(
              _unread > 0 ? '$_unread belum dibaca' : 'Semua sudah dibaca',
            ),
            trailing: const Icon(Icons.chevron_right),
            onTap: _openInbox,
          ),
        ),
        // [Materi 10] kartu Chat
        Card(
          elevation: 2,
          child: ListTile(
            leading: const Icon(Icons.chat, color: Color(0xFF075E54)),
            title: const Text('Chat'),
            subtitle: Text(_chatUnread > 0 ? '$_chatUnread pesan belum dibaca' : 'Kirim pesan ke teman & dosen'),
            trailing: const Icon(Icons.chevron_right),
            onTap: _openChats,
          ),
        ),
        const SizedBox(height: 8),
        // Masih berguna untuk uji coba lewat Postman (Materi 7).
        const ExpansionTile(
          title: Text('Info teknis: FCM Token'),
          children: [FcmTokenCard()],
        ),
      ],
    );
  }

  Widget _row(String label, String? value) => ListTile(
    dense: true,
    title: Text(label, style: const TextStyle(color: Colors.grey)),
    trailing: Text(value ?? '-', style: const TextStyle(fontSize: 15)),
  );
}
