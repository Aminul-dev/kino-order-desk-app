import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:url_launcher/url_launcher.dart';
import '../services/api_service.dart';
import '../services/notification_service.dart';
import 'login_screen.dart';
import 'order_details_screen.dart';

class OrdersScreen extends StatefulWidget {
  const OrdersScreen({super.key});

  @override
  State<OrdersScreen> createState() => _OrdersScreenState();
}

class _OrdersScreenState extends State<OrdersScreen> {
  final _searchCtrl = TextEditingController();
  int _navIndex = 0; // 0: Home, 1: Orders, 2: Incomplete, 3: Menu
  String _tab = 'all';
  String _dateFrom = '';
  String _dateTo = '';
  bool _loading = true;

  List<dynamic> _orders = [];
  List<dynamic> _incomplete = [];
  Map<String, dynamic> _counts = {};
  Map<String, dynamic> _statuses = {};
  double _todaySales = 0;
  int _todayOrders = 0;
  String _siteUrl = '';

  @override
  void initState() {
    super.initState();
    ApiService.getSiteUrl().then((u) {
      if (mounted) setState(() => _siteUrl = u);
    });
    NotificationService.ensureStarted();
    _loadData();
  }

  Future<void> _loadData() async {
    setState(() => _loading = true);
    try {
      final res = await ApiService.fetchOrders(
        tab: _tab,
        search: _searchCtrl.text.trim(),
        dateFrom: _dateFrom,
        dateTo: _dateTo,
      );
      final inc = await ApiService.fetchIncomplete();
      if (!mounted) return;
      setState(() {
        _orders = res['orders'] as List<dynamic>? ?? [];
        _counts = (res['counts'] as Map<String, dynamic>?) ?? {};
        _statuses = (res['statuses'] as Map<String, dynamic>?) ?? {};
        _todaySales = (res['today_sales'] as num?)?.toDouble() ?? 0;
        _todayOrders = (res['today_orders'] as num?)?.toInt() ?? 0;
        _incomplete = inc['orders'] as List<dynamic>? ?? [];
      });
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(e.toString().replaceFirst('Exception: ', ''))),
        );
      }
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _pickDatePreset(String preset) async {
    final now = DateTime.now();
    final fmt = DateFormat('yyyy-MM-dd');
    if (preset == 'all') {
      _dateFrom = '';
      _dateTo = '';
    } else if (preset == 'today') {
      _dateFrom = _dateTo = fmt.format(now);
    } else if (preset == 'yesterday') {
      final y = now.subtract(const Duration(days: 1));
      _dateFrom = _dateTo = fmt.format(y);
    } else if (preset == '7d') {
      _dateFrom = fmt.format(now.subtract(const Duration(days: 6)));
      _dateTo = fmt.format(now);
    } else if (preset == 'custom') {
      final range = await showDateRangePicker(
        context: context,
        firstDate: DateTime(2024),
        lastDate: DateTime.now().add(const Duration(days: 1)),
      );
      if (range == null) return;
      _dateFrom = fmt.format(range.start);
      _dateTo = fmt.format(range.end);
    }
    _loadData();
  }

  Future<void> _openQuickOrderModal() async {
    final products = await ApiService.fetchProducts();
    if (!mounted) return;
    final nameCtrl = TextEditingController();
    final phoneCtrl = TextEditingController();
    final addrCtrl = TextEditingController();
    final qtyCtrl = TextEditingController(text: '1');
    final shipCtrl = TextEditingController(text: '100');
    int? selectedPid = products.isNotEmpty ? (products.first['id'] as num).toInt() : null;

    final created = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setModalState) => Padding(
          padding: EdgeInsets.fromLTRB(16, 16, 16, MediaQuery.of(ctx).viewInsets.bottom + 16),
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                const Text('Create Quick Order', style: TextStyle(fontSize: 17, fontWeight: FontWeight.w800)),
                const SizedBox(height: 12),
                TextField(controller: nameCtrl, decoration: const InputDecoration(labelText: 'Customer Name *', border: OutlineInputBorder())),
                const SizedBox(height: 10),
                TextField(controller: phoneCtrl, keyboardType: TextInputType.phone, decoration: const InputDecoration(labelText: 'Phone Number *', border: OutlineInputBorder())),
                const SizedBox(height: 10),
                TextField(controller: addrCtrl, decoration: const InputDecoration(labelText: 'Delivery Address', border: OutlineInputBorder())),
                const SizedBox(height: 10),
                if (products.isNotEmpty)
                  DropdownButtonFormField<int>(
                    value: selectedPid,
                    decoration: const InputDecoration(labelText: 'Select Product *', border: OutlineInputBorder()),
                    items: products.map((p) => DropdownMenuItem<int>(
                      value: (p['id'] as num).toInt(),
                      child: Text('${p['name']} (৳${p['price']})', overflow: TextOverflow.ellipsis),
                    )).toList(),
                    onChanged: (v) => setModalState(() => selectedPid = v),
                  ),
                const SizedBox(height: 10),
                Row(
                  children: [
                    Expanded(child: TextField(controller: qtyCtrl, keyboardType: TextInputType.number, decoration: const InputDecoration(labelText: 'Qty', border: OutlineInputBorder()))),
                    const SizedBox(width: 10),
                    Expanded(child: TextField(controller: shipCtrl, keyboardType: TextInputType.number, decoration: const InputDecoration(labelText: 'Delivery (৳)', border: OutlineInputBorder()))),
                  ],
                ),
                const SizedBox(height: 14),
                FilledButton(
                  style: FilledButton.styleFrom(backgroundColor: const Color(0xFFF85606), padding: const EdgeInsets.symmetric(vertical: 14)),
                  onPressed: () async {
                    if (nameCtrl.text.trim().isEmpty || phoneCtrl.text.trim().isEmpty || selectedPid == null) return;
                    await ApiService.createQuickOrder(
                      name: nameCtrl.text.trim(),
                      phone: phoneCtrl.text.trim(),
                      address: addrCtrl.text.trim(),
                      productId: selectedPid!,
                      qty: int.tryParse(qtyCtrl.text) ?? 1,
                      shipping: double.tryParse(shipCtrl.text) ?? 0,
                    );
                    if (ctx.mounted) Navigator.pop(ctx, true);
                  },
                  child: const Text('Create Order', style: TextStyle(fontWeight: FontWeight.w700)),
                ),
              ],
            ),
          ),
        ),
      ),
    );
    if (created == true) _loadData();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: _navIndex == 0
          ? _buildHomeTab()
          : _navIndex == 1
              ? _buildOrdersTab()
              : _navIndex == 2
                  ? _buildIncompleteTab()
                  : _buildMenuTab(),
      floatingActionButton: FloatingActionButton(
        backgroundColor: const Color(0xFFF85606),
        foregroundColor: Colors.white,
        onPressed: _openQuickOrderModal,
        child: const Icon(Icons.add),
      ),
      floatingActionButtonLocation: FloatingActionButtonLocation.centerDocked,
      bottomNavigationBar: NavigationBar(
        selectedIndex: _navIndex,
        onDestinationSelected: (idx) => setState(() => _navIndex = idx),
        destinations: [
          const NavigationDestination(icon: Icon(Icons.home_outlined), selectedIcon: Icon(Icons.home), label: 'Home'),
          const NavigationDestination(icon: Icon(Icons.inventory_2_outlined), selectedIcon: Icon(Icons.inventory_2), label: 'Orders'),
          NavigationDestination(
            icon: Badge(label: Text('${_counts['incomplete'] ?? _incomplete.length}'), child: const Icon(Icons.shopping_cart_outlined)),
            label: 'Incomplete',
          ),
          const NavigationDestination(icon: Icon(Icons.menu), label: 'Menu'),
        ],
      ),
    );
  }

  Widget _buildHomeTab() {
    return RefreshIndicator(
      onRefresh: _loadData,
      child: ListView(
        padding: EdgeInsets.zero,
        children: [
          Container(
            padding: const EdgeInsets.fromLTRB(16, 48, 16, 20),
            decoration: const BoxDecoration(
              gradient: LinearGradient(colors: [Color(0xFFF85606), Color(0xFFFF7A18)]),
              borderRadius: BorderRadius.vertical(bottom: Radius.circular(22)),
            ),
            child: Column(
              children: [
                Row(
                  children: [
                    const CircleAvatar(backgroundColor: Colors.white24, child: Text('O', style: TextStyle(color: Colors.white, fontWeight: FontWeight.w900))),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const Text('Order Desk Seller', style: TextStyle(color: Colors.white, fontWeight: FontWeight.w800, fontSize: 16)),
                          Text(_siteUrl, style: const TextStyle(color: Colors.white70, fontSize: 11.5)),
                        ],
                      ),
                    ),
                    IconButton(icon: const Icon(Icons.refresh, color: Colors.white), onPressed: _loadData),
                  ],
                ),
                const SizedBox(height: 16),
                Container(
                  padding: const EdgeInsets.all(14),
                  decoration: BoxDecoration(
                    color: Colors.white.withOpacity(0.18),
                    borderRadius: BorderRadius.circular(14),
                    border: Border.all(color: Colors.white24),
                  ),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const Text("Today's Sales & Orders", style: TextStyle(color: Colors.white70, fontSize: 11.5)),
                          Text('৳ ${_todaySales.toStringAsFixed(0)}', style: const TextStyle(color: Colors.white, fontSize: 22, fontWeight: FontWeight.w900)),
                        ],
                      ),
                      Chip(
                        backgroundColor: Colors.white,
                        label: Text('$_todayOrders Orders', style: const TextStyle(color: Color(0xFFF85606), fontWeight: FontWeight.w800)),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.all(14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text('Order Summary', style: TextStyle(fontWeight: FontWeight.w800, fontSize: 14)),
                const SizedBox(height: 10),
                GridView.count(
                  crossAxisCount: 2,
                  shrinkWrap: true,
                  physics: const NeverScrollableScrollPhysics(),
                  mainAxisSpacing: 10,
                  crossAxisSpacing: 10,
                  childAspectRatio: 2.1,
                  children: [
                    _kpiTile('All Orders', '${_counts['all'] ?? 0}', const Color(0xFF2563EB), () => setState(() { _tab = 'all'; _navIndex = 1; _loadData(); })),
                    _kpiTile('Incomplete', '${_counts['incomplete'] ?? _incomplete.length}', const Color(0xFFF85606), () => setState(() => _navIndex = 2)),
                    _kpiTile('Delivered', '${_counts['delivered'] ?? 0}', const Color(0xFF059669), () => setState(() { _tab = 'delivered'; _navIndex = 1; _loadData(); })),
                    _kpiTile('Cancelled', '${_counts['cancelled'] ?? 0}', const Color(0xFFDC2626), () => setState(() { _tab = 'cancelled'; _navIndex = 1; _loadData(); })),
                  ],
                ),
                const SizedBox(height: 16),
                const Text('Recent Orders', style: TextStyle(fontWeight: FontWeight.w800, fontSize: 14)),
                const SizedBox(height: 8),
                for (final o in _orders.take(5)) _buildOrderCard(o as Map<String, dynamic>),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _kpiTile(String title, String val, Color color, VoidCallback onTap) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(14),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
        decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(14)),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Text(val, style: TextStyle(fontSize: 20, fontWeight: FontWeight.w900, color: color)),
                Text(title, style: const TextStyle(fontSize: 11.5, color: Color(0xFF64748B), fontWeight: FontWeight.w600)),
              ],
            ),
            Icon(Icons.arrow_forward_ios, size: 14, color: color.withOpacity(0.6)),
          ],
        ),
      ),
    );
  }

  Widget _buildOrdersTab() {
    final tabs = [
      {'slug': 'all', 'label': 'All'},
      {'slug': 'processing', 'label': 'Processing'},
      {'slug': 'in-transit', 'label': 'In Transit'},
      {'slug': 'delivered', 'label': 'Delivered'},
      {'slug': 'cancelled', 'label': 'Cancelled'},
      {'slug': 'returned', 'label': 'Returned'},
    ];

    return Scaffold(
      appBar: AppBar(
        title: const Text('Manage Orders', style: TextStyle(fontWeight: FontWeight.w800)),
        actions: [
          PopupMenuButton<String>(
            icon: const Icon(Icons.calendar_month),
            onSelected: _pickDatePreset,
            itemBuilder: (_) => const [
              PopupMenuItem(value: 'all', child: Text('All Dates')),
              PopupMenuItem(value: 'today', child: Text('Today')),
              PopupMenuItem(value: 'yesterday', child: Text('Yesterday')),
              PopupMenuItem(value: '7d', child: Text('Last 7 Days')),
              PopupMenuItem(value: 'custom', child: Text('Custom Range...')),
            ],
          ),
          IconButton(icon: const Icon(Icons.refresh), onPressed: _loadData),
        ],
      ),
      body: Column(
        children: [
          Container(
            color: Colors.white,
            padding: const EdgeInsets.fromLTRB(12, 10, 12, 6),
            child: TextField(
              controller: _searchCtrl,
              onSubmitted: (_) => _loadData(),
              decoration: InputDecoration(
                hintText: 'Search Order #, Name, Phone...',
                filled: true,
                fillColor: const Color(0xFFF3F4F6),
                contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                border: OutlineInputBorder(borderRadius: BorderRadius.circular(99), borderSide: BorderSide.none),
                suffixIcon: IconButton(icon: const Icon(Icons.search), onPressed: _loadData),
              ),
            ),
          ),
          SizedBox(
            height: 46,
            child: ListView.separated(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              itemCount: tabs.length,
              separatorBuilder: (_, __) => const SizedBox(width: 8),
              itemBuilder: (_, i) {
                final t = tabs[i];
                final slug = t['slug']!;
                return ChoiceChip(
                  label: Text('${t['label']} (${_counts[slug] ?? 0})'),
                  selected: _tab == slug,
                  onSelected: (_) {
                    setState(() => _tab = slug);
                    _loadData();
                  },
                );
              },
            ),
          ),
          Expanded(
            child: _loading
                ? const Center(child: CircularProgressIndicator())
                : RefreshIndicator(
                    onRefresh: _loadData,
                    child: ListView.builder(
                      padding: const EdgeInsets.all(12),
                      itemCount: _orders.length,
                      itemBuilder: (_, i) => _buildOrderCard(_orders[i] as Map<String, dynamic>),
                    ),
                  ),
          ),
        ],
      ),
    );
  }

  Widget _buildOrderCard(Map<String, dynamic> o) {
    final items = (o['items'] as List<dynamic>?) ?? [];
    final first = items.isNotEmpty ? items.first as Map<String, dynamic> : null;
    final score = o['score'] as Map<String, dynamic>?;
    final sfId = (o['steadfast_id'] ?? '').toString();
    final ptId = (o['pathao_id'] ?? '').toString();

    return Card(
      margin: const EdgeInsets.only(bottom: 10),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
      child: InkWell(
        borderRadius: BorderRadius.circular(14),
        onTap: () async {
          await Navigator.push(
            context,
            MaterialPageRoute(builder: (_) => OrderDetailsScreen(order: o, statuses: _statuses)),
          );
          _loadData();
        },
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Text('#${o['id']} • ${o['date']}', style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 13)),
                  const Spacer(),
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                    decoration: BoxDecoration(color: const Color(0xFFFFF7ED), borderRadius: BorderRadius.circular(99)),
                    child: Text('${o['status_label']}', style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w800, color: Color(0xFFEA580C))),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              if (first != null)
                Container(
                  padding: const EdgeInsets.all(8),
                  decoration: BoxDecoration(color: const Color(0xFFF9FAFB), borderRadius: BorderRadius.circular(10)),
                  child: Row(
                    children: [
                      const Icon(Icons.inventory_2_outlined, color: Color(0xFF64748B)),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text('${first['name']} × ${first['qty']}  •  COD: ৳${o['due']}', style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 12)),
                      ),
                    ],
                  ),
                ),
              const SizedBox(height: 8),
              Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text('${o['customer']} • ${o['phone']}', style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 12.5)),
                        Text('${o['address']}', maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 11.5, color: Color(0xFF64748B))),
                      ],
                    ),
                  ),
                  if (score != null)
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                      decoration: BoxDecoration(color: const Color(0xFFDCFCE7), borderRadius: BorderRadius.circular(99)),
                      child: Text('${score['ratio']}%', style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w800, color: Color(0xFF059669))),
                    ),
                ],
              ),
              if (sfId.isNotEmpty || ptId.isNotEmpty) ...[
                const SizedBox(height: 6),
                Text(
                  sfId.isNotEmpty ? 'Steadfast: #$sfId' : 'Pathao: #$ptId',
                  style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: sfId.isNotEmpty ? const Color(0xFF059669) : const Color(0xFFDC2626)),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildIncompleteTab() {
    return Scaffold(
      appBar: AppBar(
        title: Text('Incomplete Orders (${_incomplete.length})', style: const TextStyle(fontWeight: FontWeight.w800)),
        actions: [IconButton(icon: const Icon(Icons.refresh), onPressed: _loadData)],
      ),
      body: _incomplete.isEmpty
          ? const Center(child: Text('No incomplete orders found.'))
          : ListView.builder(
              padding: const EdgeInsets.all(12),
              itemCount: _incomplete.length,
              itemBuilder: (_, i) {
                final o = _incomplete[i] as Map<String, dynamic>;
                return Card(
                  margin: const EdgeInsets.only(bottom: 10),
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
                  child: ListTile(
                    title: Text('#${o['id']} — ${o['customer']}', style: const TextStyle(fontWeight: FontWeight.w700)),
                    subtitle: Text('${o['phone']} • ${o['address']}\nTotal: ৳${o['total']}'),
                    isThreeLine: true,
                    trailing: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        IconButton(
                          icon: const Icon(Icons.call, color: Color(0xFF2563EB)),
                          onPressed: () => launchUrl(Uri.parse('tel:${o['phone']}')),
                        ),
                        FilledButton(
                          style: FilledButton.styleFrom(backgroundColor: const Color(0xFF059669)),
                          onPressed: () async {
                            final newId = await ApiService.convertIncomplete((o['id'] as num).toInt());
                            if (!mounted) return;
                            ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Converted to Order #$newId')));
                            _loadData();
                          },
                          child: const Text('Convert'),
                        ),
                      ],
                    ),
                  ),
                );
              },
            ),
    );
  }

  Widget _buildMenuTab() {
    return Scaffold(
      appBar: AppBar(title: const Text('Store & Settings', style: TextStyle(fontWeight: FontWeight.w800))),
      body: ListView(
        padding: const EdgeInsets.all(14),
        children: [
          Card(
            child: ListTile(
              leading: const Icon(Icons.language, color: Color(0xFFF85606)),
              title: const Text('Connected Store', style: TextStyle(fontWeight: FontWeight.w700)),
              subtitle: Text(_siteUrl),
            ),
          ),
          Card(
            child: ListTile(
              leading: const Icon(Icons.notifications_active, color: Color(0xFF16A34A)),
              title: const Text('Live Order Alerts', style: TextStyle(fontWeight: FontWeight.w700)),
              subtitle: const Text('Active for Cancelled, Returned & Completed orders'),
              trailing: TextButton(
                onPressed: () async {
                  await NotificationService.showTestNotification();
                  if (!mounted) return;
                  ScaffoldMessenger.of(context).showSnackBar(
                    const SnackBar(content: Text('Test notification sent')),
                  );
                },
                child: const Text('Test'),
              ),
            ),
          ),
          Card(
            child: ListTile(
              leading: const Icon(Icons.logout, color: Color(0xFFDC2626)),
              title: const Text('Switch Store / Logout', style: TextStyle(fontWeight: FontWeight.w700, color: Color(0xFFDC2626))),
              onTap: () async {
                await NotificationService.stop();
                await ApiService.logout();
                if (!mounted) return;
                Navigator.of(context).pushReplacement(MaterialPageRoute(builder: (_) => const LoginScreen()));
              },
            ),
          ),
        ],
      ),
    );
  }
}
