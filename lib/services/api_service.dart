import 'dart:convert';
import 'dart:io';
import 'package:http/http.dart' as http;
import 'package:http/io_client.dart';
import 'package:shared_preferences/shared_preferences.dart';

class ApiService {
  static const String appVersion = 'v1.0.2+3';
  static const String defaultSiteUrl = 'https://kino.bd';
  static const String _siteUrlKey = 'kino_app_site_url';
  static const String _tokenKey = 'kino_app_token';
  static const String _userKey = 'kino_app_user';
  static const String _lastNotifIdKey = 'kino_app_last_notif_id';

  static final Map<String, String> _dohCache = {};

  static String normalizeSiteUrl(String raw) {
    var url = raw.trim();
    if (url.isEmpty) return defaultSiteUrl;
    if (!url.startsWith('http://') && !url.startsWith('https://')) {
      url = 'https://$url';
    }
    return url.replaceAll(RegExp(r'/+$'), '');
  }

  static Future<String> getSiteUrl() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getString(_siteUrlKey) ?? defaultSiteUrl;
  }

  static Future<String> _apiBase() async {
    final site = await getSiteUrl();
    return '$site/wp-json/kino-app/v1';
  }

  static Future<String?> getToken() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getString(_tokenKey);
  }

  static Future<void> logout() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(_tokenKey);
    await prefs.remove(_userKey);
    await prefs.remove(_lastNotifIdKey);
  }

  static bool _isHostLookupError(Object err) {
    final msg = err.toString().toLowerCase();
    return msg.contains('failed host lookup') ||
        msg.contains('no address associated with hostname') ||
        msg.contains('errno = 7');
  }

  /// Resolves [host] via DNS-over-HTTPS using raw resolver IPs when system DNS fails.
  static Future<String?> _resolveViaDoh(String host) async {
    final cached = _dohCache[host];
    if (cached != null) return cached;

    final endpoints = [
      Uri.parse('https://1.1.1.1/dns-query?name=$host&type=A'),
      Uri.parse('https://8.8.8.8/resolve?name=$host&type=A'),
    ];

    for (final endpoint in endpoints) {
      try {
        final res = await http
            .get(endpoint, headers: {'Accept': 'application/dns-json'})
            .timeout(const Duration(seconds: 5));
        if (res.statusCode == 200) {
          final json = jsonDecode(res.body);
          if (json is Map<String, dynamic>) {
            final answers = json['Answer'];
            if (answers is List) {
              for (final ans in answers) {
                if (ans is Map && ans['type'] == 1 && ans['data'] is String) {
                  final ip = ans['data'] as String;
                  if (InternetAddress.tryParse(ip) != null) {
                    _dohCache[host] = ip;
                    return ip;
                  }
                }
              }
            }
          }
        }
      } catch (_) {
        // Try next DoH resolver
      }
    }
    return null;
  }

  static Future<http.Response> _dispatchWithClient(
    http.Client client,
    String method,
    Uri uri, {
    Map<String, String>? headers,
    String? body,
  }) async {
    if (method == 'POST') {
      return client
          .post(uri, headers: headers, body: body)
          .timeout(const Duration(seconds: 25));
    }
    return client
        .get(uri, headers: headers)
        .timeout(const Duration(seconds: 25));
  }

  static Future<Map<String, dynamic>> _requestJson(
    String method,
    Uri uri, {
    Map<String, String>? headers,
    Map<String, dynamic>? body,
    String fallbackError = 'Request failed',
  }) async {
    final encodedBody = body != null ? jsonEncode(body) : null;
    http.Response res;

    final cachedIp = _dohCache[uri.host];
    if (cachedIp != null) {
      res = await _requestWithResolvedIp(
        cachedIp,
        method,
        uri,
        headers: headers,
        body: encodedBody,
      );
    } else {
      try {
        final client = http.Client();
        try {
          res = await _dispatchWithClient(
            client,
            method,
            uri,
            headers: headers,
            body: encodedBody,
          );
        } finally {
          client.close();
        }
      } catch (e) {
        if (!_isHostLookupError(e) || InternetAddress.tryParse(uri.host) != null) {
          rethrow;
        }
        final resolvedIp = await _resolveViaDoh(uri.host);
        if (resolvedIp == null) {
          throw Exception(
            'Cannot reach ${uri.host} (DNS & network check failed). '
            'Check your internet connection. If you upgraded from an older APK, '
            'uninstall the old app completely and install $appVersion.',
          );
        }
        res = await _requestWithResolvedIp(
          resolvedIp,
          method,
          uri,
          headers: headers,
          body: encodedBody,
        );
      }
    }

    Map<String, dynamic> data;
    try {
      final decoded = jsonDecode(res.body);
      data = decoded is Map<String, dynamic> ? decoded : <String, dynamic>{};
    } catch (_) {
      throw Exception('$fallbackError (HTTP ${res.statusCode})');
    }

    if (res.statusCode >= 200 && res.statusCode < 300) {
      return data;
    }
    throw Exception(data['message'] ?? '$fallbackError (${res.statusCode})');
  }

  static Future<http.Response> _requestWithResolvedIp(
    String resolvedIp,
    String method,
    Uri uri, {
    Map<String, String>? headers,
    String? body,
  }) async {
    final rawHttp = HttpClient();
    rawHttp.connectionFactory = (Uri targetUri, String? proxyHost, int? proxyPort) {
      final targetHost = targetUri.host == uri.host ? resolvedIp : targetUri.host;
      final port = targetUri.hasPort
          ? targetUri.port
          : (targetUri.scheme == 'https' ? 443 : 80);
      return Socket.startConnect(targetHost, port);
    };
    final ioClient = IOClient(rawHttp);
    try {
      return await _dispatchWithClient(
        ioClient,
        method,
        uri,
        headers: headers,
        body: body,
      );
    } finally {
      ioClient.close();
    }
  }

  static Future<Map<String, dynamic>> login(
    String siteUrl,
    String username,
    String password,
  ) async {
    final normalizedSite = normalizeSiteUrl(siteUrl);
    final data = await _requestJson(
      'POST',
      Uri.parse('$normalizedSite/wp-json/kino-app/v1/login'),
      headers: {'Content-Type': 'application/json'},
      body: {'username': username, 'password': password},
      fallbackError: 'Login failed',
    );
    if (data['token'] != null) {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_siteUrlKey, normalizedSite);
      await prefs.setString(_tokenKey, data['token'].toString());
      await prefs.setString(_userKey, jsonEncode(data['user'] ?? {}));
      await initNotificationCursor();
      return data;
    }
    throw Exception(data['message'] ?? 'Login failed');
  }

  static Future<Map<String, String>> _authHeaders() async {
    final token = await getToken();
    return {
      'Content-Type': 'application/json',
      if (token != null) 'Authorization': 'Bearer $token',
    };
  }

  static Future<Map<String, dynamic>> fetchOrders({
    String tab = 'all',
    String search = '',
    String dateFrom = '',
    String dateTo = '',
    int page = 1,
  }) async {
    final baseUrl = await _apiBase();
    final uri = Uri.parse('$baseUrl/orders').replace(queryParameters: {
      'tab': tab,
      if (search.isNotEmpty) 'search': search,
      if (dateFrom.isNotEmpty) 'date_from': dateFrom,
      if (dateTo.isNotEmpty) 'date_to': dateTo,
      'page': page.toString(),
    });
    return _requestJson(
      'GET',
      uri,
      headers: await _authHeaders(),
      fallbackError: 'Failed to fetch orders',
    );
  }

  static Future<void> updateStatus(int orderId, String status) async {
    final baseUrl = await _apiBase();
    await _requestJson(
      'POST',
      Uri.parse('$baseUrl/orders/status'),
      headers: await _authHeaders(),
      body: {'order_id': orderId, 'status': status},
      fallbackError: 'Failed to update status',
    );
  }

  static Future<void> editOrder({
    required int orderId,
    String? address,
    int? itemId,
    double? unitPrice,
    String? courierNote,
  }) async {
    final baseUrl = await _apiBase();
    final body = <String, dynamic>{'order_id': orderId};
    if (address != null) body['address'] = address;
    if (itemId != null && unitPrice != null) {
      body['item_id'] = itemId;
      body['unit_price'] = unitPrice;
    }
    if (courierNote != null) body['courier_note'] = courierNote;

    await _requestJson(
      'POST',
      Uri.parse('$baseUrl/orders/edit'),
      headers: await _authHeaders(),
      body: body,
      fallbackError: 'Failed to save changes',
    );
  }

  static Future<Map<String, dynamic>> fetchLiveScore(String phone, {bool force = false}) async {
    final baseUrl = await _apiBase();
    return _requestJson(
      'POST',
      Uri.parse('$baseUrl/courier/score'),
      headers: await _authHeaders(),
      body: {'phone': phone, 'force': force},
      fallbackError: 'Failed to fetch score',
    );
  }

  static Future<Map<String, dynamic>> sendToCourier(int orderId, String courier) async {
    final baseUrl = await _apiBase();
    return _requestJson(
      'POST',
      Uri.parse('$baseUrl/courier/send'),
      headers: await _authHeaders(),
      body: {'order_id': orderId, 'courier': courier},
      fallbackError: 'Courier dispatch failed',
    );
  }

  static Future<Map<String, dynamic>> fetchIncomplete() async {
    final baseUrl = await _apiBase();
    return _requestJson(
      'GET',
      Uri.parse('$baseUrl/incomplete'),
      headers: await _authHeaders(),
      fallbackError: 'Failed to load incomplete orders',
    );
  }

  static Future<int> convertIncomplete(int incId) async {
    final baseUrl = await _apiBase();
    final data = await _requestJson(
      'POST',
      Uri.parse('$baseUrl/incomplete/convert'),
      headers: await _authHeaders(),
      body: {'inc_id': incId},
      fallbackError: 'Failed to convert',
    );
    return (data['order_id'] as num).toInt();
  }

  static Future<void> deleteIncomplete(int incId) async {
    final baseUrl = await _apiBase();
    await _requestJson(
      'POST',
      Uri.parse('$baseUrl/incomplete/delete'),
      headers: await _authHeaders(),
      body: {'inc_id': incId},
      fallbackError: 'Failed to delete incomplete order',
    );
  }

  static Future<List<dynamic>> fetchProducts() async {
    final baseUrl = await _apiBase();
    try {
      final data = await _requestJson(
        'GET',
        Uri.parse('$baseUrl/products'),
        headers: await _authHeaders(),
        fallbackError: 'Failed to load products',
      );
      return (data['products'] as List<dynamic>? ?? []);
    } catch (_) {
      return [];
    }
  }

  static Future<int> createQuickOrder({
    required String name,
    required String phone,
    required String address,
    required int productId,
    int qty = 1,
    double shipping = 0,
    String note = '',
  }) async {
    final baseUrl = await _apiBase();
    final data = await _requestJson(
      'POST',
      Uri.parse('$baseUrl/quick-order'),
      headers: await _authHeaders(),
      body: {
        'name': name,
        'phone': phone,
        'address': address,
        'product_id': productId,
        'qty': qty,
        'shipping': shipping,
        'note': note,
      },
      fallbackError: 'Failed to create order',
    );
    return (data['order_id'] as num).toInt();
  }

  static Future<void> initNotificationCursor() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final token = prefs.getString(_tokenKey);
      if (token == null || token.isEmpty) return;
      final baseUrl = await _apiBase();
      final data = await _requestJson(
        'GET',
        Uri.parse('$baseUrl/notifications').replace(queryParameters: {'init': '1'}),
        headers: await _authHeaders(),
        fallbackError: 'Failed to sync notifications',
      );
      final latestId = (data['latest_id'] as num?)?.toInt() ?? 0;
      await prefs.setInt(_lastNotifIdKey, latestId);
    } catch (_) {
      // Ignore if endpoint is not yet deployed or temporarily unreachable
    }
  }

  static Future<List<Map<String, dynamic>>> fetchNewNotifications() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.reload();
    final token = prefs.getString(_tokenKey);
    if (token == null || token.isEmpty) return [];

    if (!prefs.containsKey(_lastNotifIdKey)) {
      await initNotificationCursor();
      return [];
    }

    final sinceId = prefs.getInt(_lastNotifIdKey) ?? 0;
    final baseUrl = await _apiBase();
    final data = await _requestJson(
      'GET',
      Uri.parse('$baseUrl/notifications').replace(
        queryParameters: {'since_id': sinceId.toString()},
      ),
      headers: await _authHeaders(),
      fallbackError: 'Failed to check notifications',
    );

    final latestId = (data['latest_id'] as num?)?.toInt() ?? sinceId;
    if (latestId > sinceId) {
      await prefs.setInt(_lastNotifIdKey, latestId);
    }

    final rawEvents = data['events'] as List<dynamic>? ?? [];
    return rawEvents
        .whereType<Map>()
        .map((e) => Map<String, dynamic>.from(e))
        .toList();
  }
}
