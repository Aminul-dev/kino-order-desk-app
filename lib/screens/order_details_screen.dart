import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:url_launcher/url_launcher.dart';
import '../services/api_service.dart';

class OrderDetailsScreen extends StatefulWidget {
  final Map<String, dynamic> order;
  final Map<String, dynamic> statuses;

  const OrderDetailsScreen({
    super.key,
    required this.order,
    required this.statuses,
  });

  @override
  State<OrderDetailsScreen> createState() => _OrderDetailsScreenState();
}

class _OrderDetailsScreenState extends State<OrderDetailsScreen> {
  late Map<String, dynamic> _order;
  late String _selectedStatus;
  bool _busy = false;
  Map<String, dynamic>? _score;

  @override
  void initState() {
    super.initState();
    _order = Map<String, dynamic>.from(widget.order);
    _selectedStatus = (_order['status'] ?? 'processing').toString();
    _score = _order['score'] as Map<String, dynamic>?;
  }

  void _toast(String msg) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(msg)));
  }

  Future<void> _updateStatus() async {
    setState(() => _busy = true);
    try {
      await ApiService.updateStatus((_order['id'] as num).toInt(), _selectedStatus);
      setState(() => _order['status'] = _selectedStatus);
      _toast('Status updated to $_selectedStatus');
    } catch (e) {
      _toast(e.toString().replaceFirst('Exception: ', ''));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _sendCourier(String courier) async {
    setState(() => _busy = true);
    try {
      await ApiService.sendToCourier((_order['id'] as num).toInt(), courier);
      _toast('Order #${_order['id']} sent to ${courier.toUpperCase()}');
    } catch (e) {
      _toast(e.toString().replaceFirst('Exception: ', ''));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _editPrice(Map<String, dynamic> item) async {
    final ctrl = TextEditingController(text: item['unit_price'].toString());
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Edit Unit Price'),
        content: TextField(
          controller: ctrl,
          keyboardType: TextInputType.number,
          decoration: InputDecoration(labelText: '${item['name']} (৳)', border: const OutlineInputBorder()),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Save')),
        ],
      ),
    );
    if (ok == true) {
      final val = double.tryParse(ctrl.text);
      if (val == null || val < 0) return;
      await ApiService.editOrder(
        orderId: (_order['id'] as num).toInt(),
        itemId: (item['item_id'] as num).toInt(),
        unitPrice: val,
      );
      setState(() {
        item['unit_price'] = val;
      });
      _toast('Price updated');
    }
  }

  Future<void> _editAddress() async {
    final ctrl = TextEditingController(text: (_order['address'] ?? '').toString());
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Edit Delivery Address'),
        content: TextField(
          controller: ctrl,
          maxLines: 3,
          decoration: const InputDecoration(labelText: 'Shipping Address', border: OutlineInputBorder()),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Save')),
        ],
      ),
    );
    if (ok == true) {
      await ApiService.editOrder(
        orderId: (_order['id'] as num).toInt(),
        address: ctrl.text.trim(),
      );
      setState(() => _order['address'] = ctrl.text.trim());
      _toast('Address updated');
    }
  }

  Future<void> _openBreakdownModal() async {
    final phone = (_order['phone'] ?? '').toString();
    if (_score == null && phone.isNotEmpty) {
      setState(() => _busy = true);
      try {
        _score = await ApiService.fetchLiveScore(phone);
      } catch (e) {
        _toast(e.toString().replaceFirst('Exception: ', ''));
      } finally {
        if (mounted) setState(() => _busy = false);
      }
    }
    if (!mounted || _score == null) return;

    final bd = (_score!['breakdown'] as Map<String, dynamic>?) ?? {};
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('Courier Breakdown — $phone', style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w800)),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Row(
                children: [
                  _kpiChip('Success Rate', '${_score!['ratio']}%', const Color(0xFFDCFCE7), const Color(0xFF059669)),
                  const SizedBox(width: 6),
                  _kpiChip('Total', '${_score!['total']}', const Color(0xFFF1F5F9), const Color(0xFF0F172A)),
                ],
              ),
              const SizedBox(height: 6),
              Row(
                children: [
                  _kpiChip('Delivered', '${_score!['delivered']}', const Color(0xFFECFDF5), const Color(0xFF059669)),
                  const SizedBox(width: 6),
                  _kpiChip('Cancelled', '${_score!['cancelled']}', const Color(0xFFFEF2F2), const Color(0xFFDC2626)),
                ],
              ),
              const Divider(height: 18),
              for (final entry in bd.entries)
                _courierRow(entry.key, entry.value as Map<String, dynamic>),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () async {
              Navigator.pop(ctx);
              try {
                final fresh = await ApiService.fetchLiveScore(phone, force: true);
                setState(() => _score = fresh);
                _openBreakdownModal();
              } catch (_) {}
            },
            child: const Text('Refresh Live Score'),
          ),
          FilledButton(onPressed: () => Navigator.pop(ctx), child: const Text('Close')),
        ],
      ),
    );
  }

  Widget _kpiChip(String label, String val, Color bg, Color fg) {
    return Expanded(
      child: Container(
        padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 6),
        decoration: BoxDecoration(color: bg, borderRadius: BorderRadius.circular(8)),
        child: Column(
          children: [
            Text(val, style: TextStyle(fontWeight: FontWeight.w900, fontSize: 15, color: fg)),
            Text(label, style: const TextStyle(fontSize: 10, color: Color(0xFF475569))),
          ],
        ),
      ),
    );
  }

  Widget _courierRow(String name, Map<String, dynamic> c) {
    final t = c['total'] ?? 0;
    final d = c['delivered'] ?? 0;
    final x = c['cancelled'] ?? 0;
    final r = c['ratio'] ?? 0;
    final lower = name.toLowerCase();
    Color pillColor = const Color(0xFF1E293B);
    if (lower.contains('pathao')) pillColor = const Color(0xFFDC2626);
    if (lower.contains('steadfast')) pillColor = const Color(0xFF059669);
    if (lower.contains('redx')) pillColor = const Color(0xFFEF4444);
    if (lower.contains('paperfly')) pillColor = const Color(0xFF0EA5E9);

    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 5),
      child: Row(
        children: [
          Container(
            width: 92,
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
            decoration: BoxDecoration(
              color: Colors.white,
              border: Border.all(color: const Color(0xFFCBD5E1)),
              borderRadius: BorderRadius.circular(99),
            ),
            alignment: Alignment.center,
            child: Text(name, style: TextStyle(fontSize: 11, fontWeight: FontWeight.w800, color: pillColor), overflow: TextOverflow.ellipsis),
          ),
          const Spacer(),
          Text('$t', style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 12)),
          const SizedBox(width: 10),
          Text('$d', style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 12, color: Color(0xFF059669))),
          const SizedBox(width: 10),
          Text('$x', style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 12, color: Color(0xFFDC2626))),
          const SizedBox(width: 10),
          Text('$r%', style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 12)),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final items = (_order['items'] as List<dynamic>?) ?? [];
    final timeline = (_order['timeline'] as List<dynamic>?) ?? [];
    final phone = (_order['phone'] ?? '').toString();
    final printUrl = (_order['print_url'] ?? '').toString();

    return Scaffold(
      appBar: AppBar(
        backgroundColor: const Color(0xFFF85606),
        title: Text('Order #${_order['id']}', style: const TextStyle(fontWeight: FontWeight.w800)),
        actions: [
          if (_busy)
            const Padding(
              padding: EdgeInsets.all(14),
              child: SizedBox(width: 18, height: 18, child: CircularProgressIndicator(color: Colors.white, strokeWidth: 2)),
            ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.all(12),
        children: [
          // 1. Product Information + Status & Courier Send inside it
          Card(
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
            child: Padding(
              padding: const EdgeInsets.all(14),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text('PRODUCT INFORMATION', style: TextStyle(fontSize: 11, fontWeight: FontWeight.w800, color: Color(0xFF64748B))),
                  const SizedBox(height: 10),
                  for (final it in items)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 8),
                      child: Row(
                        children: [
                          Container(
                            width: 44,
                            height: 44,
                            decoration: BoxDecoration(color: const Color(0xFFF1F5F9), borderRadius: BorderRadius.circular(8)),
                            child: const Icon(Icons.inventory_2_outlined, color: Color(0xFF475569)),
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text('${it['name']}', style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 13)),
                                Text('Qty: ${it['qty']} × ৳${it['unit_price']}', style: const TextStyle(fontSize: 12, color: Color(0xFF64748B))),
                              ],
                            ),
                          ),
                          TextButton(
                            onPressed: () => _editPrice(it as Map<String, dynamic>),
                            child: const Text('✎ Price'),
                          ),
                        ],
                      ),
                    ),
                  const Divider(),
                  const Text('Order Status', style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: Color(0xFF64748B))),
                  const SizedBox(height: 6),
                  Row(
                    children: [
                      Expanded(
                        child: DropdownButtonFormField<String>(
                          value: widget.statuses.containsKey('wc-$_selectedStatus') ? _selectedStatus : null,
                          decoration: const InputDecoration(isDense: true, border: OutlineInputBorder(), contentPadding: EdgeInsets.symmetric(horizontal: 10, vertical: 8)),
                          items: widget.statuses.entries.map((e) {
                            return DropdownMenuItem(value: e.key.replaceFirst('wc-', ''), child: Text(e.value.toString(), style: const TextStyle(fontSize: 13)));
                          }).toList(),
                          onChanged: (v) {
                            if (v != null) setState(() => _selectedStatus = v);
                          },
                        ),
                      ),
                      const SizedBox(width: 8),
                      FilledButton(
                        style: FilledButton.styleFrom(backgroundColor: const Color(0xFFF85606)),
                        onPressed: _busy ? null : _updateStatus,
                        child: const Text('Update'),
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  const Text('Courier Send', style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: Color(0xFF64748B))),
                  const SizedBox(height: 6),
                  Row(
                    children: [
                      Expanded(
                        child: FilledButton.icon(
                          style: FilledButton.styleFrom(backgroundColor: const Color(0xFF059669)),
                          icon: const Icon(Icons.local_shipping, size: 16),
                          label: const Text('Send Steadfast', style: TextStyle(fontSize: 12)),
                          onPressed: _busy ? null : () => _sendCourier('steadfast'),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: FilledButton.icon(
                          style: FilledButton.styleFrom(backgroundColor: const Color(0xFFDC2626)),
                          icon: const Icon(Icons.delivery_dining, size: 16),
                          label: const Text('Send Pathao', style: TextStyle(fontSize: 12)),
                          onPressed: _busy ? null : () => _sendCourier('pathao'),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),

          // 2. Customer Section
          Card(
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
            child: Padding(
              padding: const EdgeInsets.all(14),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Text('${_order['customer']}', style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 15)),
                      const SizedBox(width: 8),
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                        decoration: BoxDecoration(color: const Color(0xFFEEF2FF), borderRadius: BorderRadius.circular(99)),
                        child: Text('${_order['customer_orders'] ?? 1} Orders', style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w800, color: Color(0xFF4F46E5))),
                      ),
                      const Spacer(),
                      TextButton(onPressed: _editAddress, child: const Text('✎ Edit')),
                    ],
                  ),
                  const SizedBox(height: 6),
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                    decoration: BoxDecoration(
                      color: const Color(0xFFF8FAFC),
                      border: Border.all(color: const Color(0xFFE2E8F0)),
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: Row(
                      children: [
                        Text(phone, style: const TextStyle(fontWeight: FontWeight.w900, fontSize: 17)),
                        const SizedBox(width: 8),
                        OutlinedButton(
                          onPressed: () {
                            Clipboard.setData(ClipboardData(text: phone));
                            _toast('Phone number copied');
                          },
                          style: OutlinedButton.styleFrom(visualDensity: VisualDensity.compact),
                          child: const Text('Copy', style: TextStyle(fontSize: 11)),
                        ),
                        const Spacer(),
                        IconButton.filledTonal(
                          icon: const Icon(Icons.call, size: 18),
                          onPressed: () => launchUrl(Uri.parse('tel:$phone')),
                        ),
                        IconButton.filledTonal(
                          icon: const Icon(Icons.chat, size: 18, color: Color(0xFF15803D)),
                          onPressed: () {
                            final clean = phone.replaceAll(RegExp(r'\D+'), '');
                            final wa = clean.startsWith('88') ? clean : '88$clean';
                            launchUrl(Uri.parse('https://wa.me/$wa'), mode: LaunchMode.externalApplication);
                          },
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 8),
                  const Text('Shipping Address', style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: Color(0xFF64748B))),
                  const SizedBox(height: 2),
                  Text('${_order['address']}', style: const TextStyle(fontSize: 13, color: Color(0xFF334155))),
                ],
              ),
            ),
          ),

          // 3. Customer Profile
          Card(
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
            child: Padding(
              padding: const EdgeInsets.all(14),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text('CUSTOMER PROFILE', style: TextStyle(fontSize: 11, fontWeight: FontWeight.w800, color: Color(0xFF64748B))),
                  const SizedBox(height: 8),
                  Row(
                    children: [
                      _kpiChip('Total Order', '${_score?['total'] ?? 0}', const Color(0xFFF8FAFC), const Color(0xFF0F172A)),
                      const SizedBox(width: 8),
                      _kpiChip('Success Rate', '${_score?['ratio'] ?? 0}%', const Color(0xFFECFDF5), const Color(0xFF059669)),
                    ],
                  ),
                  const SizedBox(height: 8),
                  SizedBox(
                    width: double.infinity,
                    child: OutlinedButton.icon(
                      icon: const Icon(Icons.visibility_outlined, size: 16),
                      label: const Text('View Courier Score'),
                      onPressed: _openBreakdownModal,
                    ),
                  ),
                ],
              ),
            ),
          ),

          // 4. Order Summary
          Card(
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
            child: Padding(
              padding: const EdgeInsets.all(14),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text('ORDER SUMMARY', style: TextStyle(fontSize: 11, fontWeight: FontWeight.w800, color: Color(0xFF64748B))),
                  const SizedBox(height: 8),
                  _sumRow('Sub Total', '৳${_order['subtotal'] ?? 0}'),
                  _sumRow('Shipping Charge', '৳${_order['shipping'] ?? 0}'),
                  _sumRow('Discount', '- ৳${_order['discount'] ?? 0}', color: const Color(0xFF059669)),
                  _sumRow('Paid Amount', '৳${_order['advance'] ?? 0}', color: const Color(0xFF059669)),
                  const Divider(),
                  _sumRow('Total', '৳${_order['total'] ?? 0}', bold: true),
                  _sumRow('Due Amount (COD)', '৳${_order['due'] ?? 0}', bold: true, color: const Color(0xFFDC2626)),
                ],
              ),
            ),
          ),

          // 5. Courier Timeline
          Card(
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
            child: Padding(
              padding: const EdgeInsets.all(14),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text('COURIER TIMELINE', style: TextStyle(fontSize: 11, fontWeight: FontWeight.w800, color: Color(0xFF64748B))),
                  const SizedBox(height: 8),
                  if (timeline.isEmpty)
                    const Text('No courier updates or notes yet.', style: TextStyle(color: Color(0xFF64748B), fontSize: 12)),
                  for (final t in timeline)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 8),
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Container(width: 8, height: 8, margin: const EdgeInsets.only(top: 5, right: 8), decoration: const BoxDecoration(color: Color(0xFFF85606), shape: BoxShape.circle)),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text('${t['content']}', style: const TextStyle(fontSize: 12)),
                                Text('${t['date']}', style: const TextStyle(fontSize: 10.5, color: Color(0xFF94A3B8))),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                ],
              ),
            ),
          ),
        ],
      ),
      bottomNavigationBar: SafeArea(
        child: Container(
          padding: const EdgeInsets.all(12),
          color: Colors.white,
          child: FilledButton.icon(
            style: FilledButton.styleFrom(backgroundColor: const Color(0xFFF85606), padding: const EdgeInsets.symmetric(vertical: 13)),
            icon: const Icon(Icons.print),
            label: const Text('Print Courier Invoice (Thermal / POS)', style: TextStyle(fontWeight: FontWeight.w700)),
            onPressed: printUrl.isEmpty ? null : () => launchUrl(Uri.parse(printUrl), mode: LaunchMode.externalApplication),
          ),
        ),
      ),
    );
  }

  Widget _sumRow(String label, String val, {bool bold = false, Color? color}) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 3),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Text(label, style: TextStyle(fontSize: 13, fontWeight: bold ? FontWeight.w800 : FontWeight.w500)),
          Text(val, style: TextStyle(fontSize: 13, fontWeight: bold ? FontWeight.w900 : FontWeight.w700, color: color)),
        ],
      ),
    );
  }
}
