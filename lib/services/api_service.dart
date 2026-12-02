import 'dart:convert';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

class ApiService {
  static const String defaultSiteUrl = 'https://kino.bd';
  static const String _siteUrlKey = 'kino_app_site_url';
  static const String _tokenKey = 'kino_app_token';
  static const String _userKey = 'kino_app_user';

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
  }

  static Future<Map<String, dynamic>> login(
    String siteUrl,
    String username,
    String password,
  ) async {
    final normalizedSite = normalizeSiteUrl(siteUrl);
    final res = await http.post(
      Uri.parse('$normalizedSite/wp-json/kino-app/v1/login'),
      headers: {'Content-Type': 'application/json'},
      body: jsonEncode({'username': username, 'password': password}),
    );
    final data = jsonDecode(res.body) as Map<String, dynamic>;
    if (res.statusCode == 200 && data['token'] != null) {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_siteUrlKey, normalizedSite);
      await prefs.setString(_tokenKey, data['token'].toString());
      await prefs.setString(_userKey, jsonEncode(data['user'] ?? {}));
      return data;
    }
    throw Exception(data['message'] ?? 'Login failed (${res.statusCode})');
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
    final res = await http.get(uri, headers: await _authHeaders());
    final data = jsonDecode(res.body) as Map<String, dynamic>;
    if (res.statusCode == 200) return data;
    throw Exception(data['message'] ?? 'Failed to fetch orders');
  }

  static Future<void> updateStatus(int orderId, String status) async {
    final baseUrl = await _apiBase();
    final res = await http.post(
      Uri.parse('$baseUrl/orders/status'),
      headers: await _authHeaders(),
      body: jsonEncode({'order_id': orderId, 'status': status}),
    );
    if (res.statusCode != 200) {
      final data = jsonDecode(res.body);
      throw Exception(data['message'] ?? 'Failed to update status');
    }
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

    final res = await http.post(
      Uri.parse('$baseUrl/orders/edit'),
      headers: await _authHeaders(),
      body: jsonEncode(body),
    );
    if (res.statusCode != 200) {
      final data = jsonDecode(res.body);
      throw Exception(data['message'] ?? 'Failed to save changes');
    }
  }

  static Future<Map<String, dynamic>> fetchLiveScore(String phone, {bool force = false}) async {
    final baseUrl = await _apiBase();
    final res = await http.post(
      Uri.parse('$baseUrl/courier/score'),
      headers: await _authHeaders(),
      body: jsonEncode({'phone': phone, 'force': force}),
    );
    final data = jsonDecode(res.body) as Map<String, dynamic>;
    if (res.statusCode == 200) return data;
    throw Exception(data['message'] ?? 'Failed to fetch score');
  }

  static Future<Map<String, dynamic>> sendToCourier(int orderId, String courier) async {
    final baseUrl = await _apiBase();
    final res = await http.post(
      Uri.parse('$baseUrl/courier/send'),
      headers: await _authHeaders(),
      body: jsonEncode({'order_id': orderId, 'courier': courier}),
    );
    final data = jsonDecode(res.body) as Map<String, dynamic>;
    if (res.statusCode == 200) return data;
    throw Exception(data['message'] ?? 'Courier dispatch failed');
  }

  static Future<Map<String, dynamic>> fetchIncomplete() async {
    final baseUrl = await _apiBase();
    final res = await http.get(
      Uri.parse('$baseUrl/incomplete'),
      headers: await _authHeaders(),
    );
    final data = jsonDecode(res.body) as Map<String, dynamic>;
    if (res.statusCode == 200) return data;
    throw Exception(data['message'] ?? 'Failed to load incomplete orders');
  }

  static Future<int> convertIncomplete(int incId) async {
    final baseUrl = await _apiBase();
    final res = await http.post(
      Uri.parse('$baseUrl/incomplete/convert'),
      headers: await _authHeaders(),
      body: jsonEncode({'inc_id': incId}),
    );
    final data = jsonDecode(res.body) as Map<String, dynamic>;
    if (res.statusCode == 200) return (data['order_id'] as num).toInt();
    throw Exception(data['message'] ?? 'Failed to convert');
  }

  static Future<void> deleteIncomplete(int incId) async {
    final baseUrl = await _apiBase();
    final res = await http.post(
      Uri.parse('$baseUrl/incomplete/delete'),
      headers: await _authHeaders(),
      body: jsonEncode({'inc_id': incId}),
    );
    if (res.statusCode != 200) {
      throw Exception('Failed to delete incomplete order');
    }
  }

  static Future<List<dynamic>> fetchProducts() async {
    final baseUrl = await _apiBase();
    final res = await http.get(
      Uri.parse('$baseUrl/products'),
      headers: await _authHeaders(),
    );
    final data = jsonDecode(res.body) as Map<String, dynamic>;
    if (res.statusCode == 200) return (data['products'] as List<dynamic>? ?? []);
    return [];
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
    final res = await http.post(
      Uri.parse('$baseUrl/quick-order'),
      headers: await _authHeaders(),
      body: jsonEncode({
        'name': name,
        'phone': phone,
        'address': address,
        'product_id': productId,
        'qty': qty,
        'shipping': shipping,
        'note': note,
      }),
    );
    final data = jsonDecode(res.body) as Map<String, dynamic>;
    if (res.statusCode == 200) return (data['order_id'] as num).toInt();
    throw Exception(data['message'] ?? 'Failed to create order');
  }
}
