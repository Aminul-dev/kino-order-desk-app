import 'dart:async';
import 'dart:ui';
import 'package:flutter/material.dart';
import 'package:flutter_background_service/flutter_background_service.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'api_service.dart';

const String _bgChannelId = 'kino_bg_service';
const String _alertChannelId = 'kino_order_alerts';
const int _bgNotificationId = 8801;

final FlutterLocalNotificationsPlugin _notificationsPlugin =
    FlutterLocalNotificationsPlugin();

@pragma('vm:entry-point')
void onNotificationServiceStart(ServiceInstance service) async {
  DartPluginRegistrant.ensureInitialized();

  await _initLocalNotificationsPlugin();

  Timer? pollTimer;

  service.on('stopService').listen((_) {
    pollTimer?.cancel();
    service.stopSelf();
  });

  if (service is AndroidServiceInstance) {
    service.setForegroundNotificationInfo(
      title: 'Kino Order Desk',
      content: 'Live order alerts active (Cancel / Return / Complete)',
    );
  }

  Future<void> runPoll() async {
    try {
      final token = await ApiService.getToken();
      if (token == null || token.isEmpty) return;
      final events = await ApiService.fetchNewNotifications();
      for (final ev in events) {
        await NotificationService.showOrderStatusNotification(ev);
      }
    } catch (_) {
      // Transient network errors will be retried on next poll
    }
  }

  // Initial quick poll, then poll every 15 seconds for near-instant alerts
  Timer(const Duration(seconds: 2), runPoll);
  pollTimer = Timer.periodic(const Duration(seconds: 15), (_) => runPoll());
}

Future<void> _initLocalNotificationsPlugin() async {
  const androidInit = AndroidInitializationSettings('@mipmap/ic_launcher');
  const initSettings = InitializationSettings(android: androidInit);
  await _notificationsPlugin.initialize(initSettings);

  final androidPlugin = _notificationsPlugin
      .resolvePlatformSpecificImplementation<
          AndroidFlutterLocalNotificationsPlugin>();
  if (androidPlugin != null) {
    await androidPlugin.createNotificationChannel(
      const AndroidNotificationChannel(
        _bgChannelId,
        'Order Desk Background Sync',
        description: 'Keeps live order status alerts active in background',
        importance: Importance.low,
        playSound: false,
        enableVibration: false,
        showBadge: false,
      ),
    );
    await androidPlugin.createNotificationChannel(
      const AndroidNotificationChannel(
        _alertChannelId,
        'Order Status Alerts',
        description:
            'Instant alerts when an order is cancelled, returned, or completed',
        importance: Importance.max,
        playSound: true,
        enableVibration: true,
        enableLights: true,
      ),
    );
  }
}

class NotificationService {
  static bool _initialized = false;

  static Future<void> init() async {
    if (_initialized) return;
    await _initLocalNotificationsPlugin();

    final service = FlutterBackgroundService();
    await service.configure(
      androidConfiguration: AndroidConfiguration(
        onStart: onNotificationServiceStart,
        autoStart: false,
        autoStartOnBoot: true,
        isForegroundMode: true,
        notificationChannelId: _bgChannelId,
        initialNotificationTitle: 'Kino Order Desk',
        initialNotificationContent: 'Live order alerts active',
        foregroundServiceNotificationId: _bgNotificationId,
        foregroundServiceTypes: [AndroidForegroundType.dataSync],
      ),
      iosConfiguration: IosConfiguration(
        autoStart: false,
      ),
    );
    _initialized = true;
  }

  static Future<void> ensureStarted() async {
    await init();
    final androidPlugin = _notificationsPlugin
        .resolvePlatformSpecificImplementation<
            AndroidFlutterLocalNotificationsPlugin>();
    await androidPlugin?.requestNotificationsPermission();

    final token = await ApiService.getToken();
    if (token == null || token.isEmpty) return;

    await ApiService.initNotificationCursor();

    final service = FlutterBackgroundService();
    final running = await service.isRunning();
    if (!running) {
      await service.startService();
    }
  }

  static Future<void> stop() async {
    final service = FlutterBackgroundService();
    if (await service.isRunning()) {
      service.invoke('stopService');
    }
  }

  static Future<void> showOrderStatusNotification(
    Map<String, dynamic> ev,
  ) async {
    final eventId = (ev['id'] as num?)?.toInt() ??
        DateTime.now().millisecondsSinceEpoch.remainder(100000);
    final orderId = (ev['order_id'] as num?)?.toInt() ?? 0;
    final status = (ev['new_status'] ?? '').toString().toLowerCase();
    final customer = (ev['customer'] ?? 'Customer').toString();
    final phone = (ev['phone'] ?? '').toString();
    final total = (ev['total'] as num?)?.toDouble() ?? 0;

    final String title;
    final Color accentColor;
    switch (status) {
      case 'cancelled':
        title = '❌ Order #$orderId Cancelled';
        accentColor = const Color(0xFFDC2626);
        break;
      case 'returned':
        title = '↩️ Order #$orderId Returned';
        accentColor = const Color(0xFFD97706);
        break;
      case 'completed':
        title = '✅ Order #$orderId Completed';
        accentColor = const Color(0xFF16A34A);
        break;
      default:
        title = 'Order #$orderId Updated';
        accentColor = const Color(0xFFF85606);
    }

    final totalText = '৳${total.toStringAsFixed(0)}';
    final lines = <String>[
      '$customer • $totalText',
      if (phone.isNotEmpty) 'Phone: $phone',
    ];
    final body = lines.join('\n');

    final details = NotificationDetails(
      android: AndroidNotificationDetails(
        _alertChannelId,
        'Order Status Alerts',
        channelDescription:
            'Instant alerts when an order is cancelled, returned, or completed',
        importance: Importance.max,
        priority: Priority.high,
        playSound: true,
        enableVibration: true,
        color: accentColor,
        styleInformation: BigTextStyleInformation(
          body,
          contentTitle: title,
          summaryText: 'Kino.bd Order Desk',
        ),
        groupKey: _alertChannelId,
        category: AndroidNotificationCategory.message,
        visibility: NotificationVisibility.public,
      ),
    );

    await _notificationsPlugin.show(
      100000 + eventId,
      title,
      body,
      details,
    );
  }

  static Future<void> showTestNotification() async {
    await ensureStarted();
    await showOrderStatusNotification({
      'id': 999999,
      'order_id': 1001,
      'new_status': 'completed',
      'customer': 'Test Customer',
      'phone': '01700000000',
      'total': 1250,
    });
  }
}
