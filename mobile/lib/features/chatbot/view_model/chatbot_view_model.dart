import 'package:flutter/foundation.dart';

import '../../../core/config/env.dart';
import '../../../core/config/firebase_bootstrap.dart';
import '../../../core/config/server_clock.dart';
import '../../../core/data/app_database.dart' show CheckoutLine;
import '../../../core/data/product_record.dart';
import '../../../core/data/transaction_repository.dart';
import '../../../core/session/app_session.dart';
import '../../catalog/model/catalog_product.dart';
import '../../dashboard/model/dashboard_period.dart';
import '../model/chat_action.dart';
import '../model/chat_message.dart';
import '../service/groq_service.dart';

/// State percakapan chatbot.
///
/// Model hanya membaca tool lokal dan menyiapkan draft. Penulisan butuh pengguna.
class ChatbotViewModel extends ChangeNotifier {
  ChatbotViewModel({GroqService? service})
    : _service = service ?? GroqService() {
    _messages.add(const ChatMessage(text: greeting, isUser: false));
  }

  final GroqService _service;
  AppSession? session;
  bool _disposed = false;
  int _operation = 0;
  final List<ChatAction> actions = [];
  final Set<String> _searchedIds = {};
  final Set<String> _ambiguousIds = {};
  final Set<String> _selectedIds = {};
  List<ProductRecord> choices = [];
  final Set<String> _searchedTransactionIds = {};
  final Set<String> _ambiguousTransactionIds = {};
  final Set<String> _selectedTransactionIds = {};
  List<TransactionRecord> transactionChoices = [];

  static const Set<String> _allowedSummaryScopes = {
    'all',
    'sales',
    'stock',
    'products',
    'peak_hours',
    'payments',
    'inventory_margin',
    'profile',
  };

  void refreshDraft() => _notify();

  void selectProduct(String id) {
    if (!choices.any((p) => p.id == id)) return;
    _selectedIds.add(id);
    _notify();
  }

  void selectTransaction(String id) {
    if (!transactionChoices.any((t) => t.id == id)) return;
    _selectedTransactionIds.add(id);
    _notify();
  }

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  static String _text(Map<String, dynamic> args, String key) {
    final value = args[key];
    if (value is! String || value.trim().isEmpty || value.length > 160) {
      throw FormatException('$key wajib diisi (maksimal 160 karakter).');
    }
    return value.trim();
  }

  static int _number(
    Map<String, dynamic> args,
    String key, {
    int min = 0,
    int max = 1000000000,
  }) {
    final value = args[key];
    if (value is! int || value < min || value > max) {
      throw FormatException('$key harus bilangan bulat $min–$max.');
    }
    return value;
  }

  static bool _boolean(Map<String, dynamic> args, String key) {
    final value = args[key];
    if (value is! bool) {
      throw FormatException('$key harus bernilai benar/salah.');
    }
    return value;
  }

  static void _keys(Map<String, dynamic> args, Set<String> allowed) {
    if (args.keys.any((key) => !allowed.contains(key))) {
      throw const FormatException('Kolom tidak diizinkan.');
    }
  }

  String _summaryText(Map<String, Object?> data) {
    final top = (data['terlaris'] as List?) ?? const [];
    return 'Ringkasan toko — ${data['waktu_perangkat']} (${data['zona_waktu']})\n'
        '${data['cakupan']}\nProfil toko: ${data['profil_toko']}\n'
        'Penjualan bersih: Rp${data['penjualan_bersih']}\n'
        'Jumlah nota: ${data['jumlah_nota']}\nRata-rata per nota: Rp${data['rata_rata']}\n'
        'Jumlah produk: ${data['jumlah_produk']}\nStok menipis (tidak termasuk habis): ${data['stok_menipis']}\n'
        'Stok habis: ${data['stok_habis']}\n'
        'Terlaris: ${top.isEmpty ? 'Belum ada penjualan hari ini' : top.map((e) => '${(e as Map)['nama']} (${e['jumlah']})').join(', ')}\n'
        'Laba: ${data['laba']}';
  }

  Future<Map<String, Object?>> storeSummary({
    String scope = 'all',
    int days = 1,
  }) async {
    final local = session;
    if (local == null) throw StateError('Sesi lokal belum tersedia.');
    if (!_allowedSummaryScopes.contains(scope)) {
      throw const FormatException('Cakupan statistik tidak dikenal.');
    }
    if (days < 1 || days > 365) {
      throw const FormatException('Periode hari harus 1–365.');
    }
    final now = ServerClock.now().toLocal();
    final period = DashboardPeriod(now, days);
    final products = await local.productRepository.listProducts();
    final transactions = await local.transactionRepository.listForPeriod(
      period.start,
      period.end,
    );

    final store = local.currentStore;
    final storeProfile = store == null
        ? 'Belum diatur'
        : (store.address?.trim().isNotEmpty == true
              ? '${store.name} (${store.address!.trim()})'
              : store.name);

    final net = transactions.fold<int>(0, (sum, row) => sum + row.totalAmount);
    final totalDiscount = transactions.fold<int>(
      0,
      (sum, row) => sum + row.discountAmount,
    );
    final itemsSold = transactions.fold<int>(
      0,
      (sum, row) => sum + row.itemCount,
    );

    final productById = {for (final p in products) p.id: p};
    final soldById = <String, ({String name, int qty, int revenue})>{};
    var cashCount = 0;
    var cashTotal = 0;
    var qrisCount = 0;
    var qrisTotal = 0;
    var pagi = 0;
    var siang = 0;
    var sore = 0;
    var malam = 0;
    var trackedRevenue = 0;
    var trackedCost = 0;
    var untrackedItems = 0;

    for (final row in transactions) {
      if (row.paymentMethod == 'qris') {
        qrisCount++;
        qrisTotal += row.totalAmount;
      } else {
        cashCount++;
        cashTotal += row.totalAmount;
      }
      final hour = row.createdAt.toLocal().hour;
      if (hour >= 5 && hour < 11) {
        pagi++;
      } else if (hour >= 11 && hour < 15) {
        siang++;
      } else if (hour >= 15 && hour < 18) {
        sore++;
      } else {
        malam++;
      }
      for (final item in row.items) {
        final prev = soldById[item.productId];
        soldById[item.productId] = (
          name: prev?.name ?? item.productName,
          qty: (prev?.qty ?? 0) + item.quantity,
          revenue: (prev?.revenue ?? 0) + item.subtotal,
        );
        final prod = productById[item.productId];
        if (prod != null && prod.costPrice > 0) {
          trackedRevenue += item.subtotal;
          trackedCost += prod.costPrice * item.quantity;
        } else {
          untrackedItems++;
        }
      }
    }

    final topSold = soldById.values.toList()
      ..sort((a, b) => b.qty.compareTo(a.qty));
    final slowMoving =
        products
            .map((p) => (product: p, sold: soldById[p.id]?.qty ?? 0))
            .toList()
          ..sort((a, b) => a.sold.compareTo(b.sold));

    final lowStockProducts = products
        .where((p) => p.stock > 0 && p.stock <= p.lowStockThreshold)
        .toList();
    final outOfStockProducts = products.where((p) => p.stock == 0).toList();

    final categoryCounts = <String, int>{};
    var inventorySaleValue = 0;
    var inventoryCostValue = 0;
    var productsWithCost = 0;
    var totalUnits = 0;
    for (final p in products) {
      categoryCounts.update(p.category, (n) => n + 1, ifAbsent: () => 1);
      inventorySaleValue += p.salePrice * p.stock;
      totalUnits += p.stock;
      if (p.costPrice > 0) {
        productsWithCost++;
        inventoryCostValue += p.costPrice * p.stock;
      }
    }

    final marginProducts = products.where((p) => p.costPrice > 0).toList()
      ..sort(
        (a, b) => ((b.salePrice - b.costPrice) / b.salePrice).compareTo(
          (a.salePrice - a.costPrice) / a.salePrice,
        ),
      );

    final String profitLabel;
    if (transactions.isEmpty || trackedCost == 0) {
      profitLabel = 'Belum tersedia; tidak dihitung dari modal yang belum tercatat.';
    } else if (untrackedItems > 0) {
      profitLabel =
          'Estimasi laba kotor Rp${trackedRevenue - trackedCost} (hanya dari item yang memiliki modal tercatat; $untrackedItems baris item belum punya modal).';
    } else {
      profitLabel =
          'Estimasi laba kotor Rp${trackedRevenue - totalDiscount - trackedCost} (omzet Rp${trackedRevenue - totalDiscount} - modal Rp$trackedCost).';
    }

    final isOnlineServer =
        local.database == null &&
        FirebaseBootstrap.isReady &&
        FirebaseBootstrap.storeSyncEnabled;
    final result = <String, Object?>{
      'cakupan': isOnlineServer
          ? 'Data server toko (real-time)'
          : 'Data lokal perangkat ini',
      'waktu_perangkat': now.toIso8601String(),
      'zona_waktu': now.timeZoneName,
      'periode_hari': days,
      'scope': scope,
    };

    final includeAll = scope == 'all';
    if (includeAll || scope == 'profile') {
      result['profil_toko'] = storeProfile;
      result['nama_toko'] = store?.name ?? 'Belum diatur';
      result['alamat_toko'] = store?.address ?? 'Belum diatur';
      result['peran_pengguna'] = local.role.label;
    }
    if (includeAll || scope == 'sales') {
      result['penjualan_bersih'] = net;
      result['total_diskon'] = totalDiscount;
      result['jumlah_nota'] = transactions.length;
      result['rata_rata'] = transactions.isEmpty ? 0 : net / transactions.length;
      result['total_unit_terjual'] = itemsSold;
      if (days > 1) {
        final dailyPoints = period.dailyTotals(transactions);
        result['tren_harian'] = [
          for (final point in dailyPoints)
            if (point.total > 0)
              {
                'tanggal':
                    '${point.date.year}-${point.date.month.toString().padLeft(2, '0')}-${point.date.day.toString().padLeft(2, '0')}',
                'omzet': point.total,
              },
        ];
      }
    }
    if (includeAll || scope == 'payments') {
      result['metode_pembayaran'] = {
        'tunai': {'jumlah_nota': cashCount, 'total': cashTotal},
        'qris': {'jumlah_nota': qrisCount, 'total': qrisTotal},
      };
    }
    if (includeAll || scope == 'peak_hours') {
      result['jam_sibuk'] = {
        'pagi_05_11': pagi,
        'siang_11_15': siang,
        'sore_15_18': sore,
        'malam_18_05': malam,
      };
    }
    if (includeAll || scope == 'stock') {
      result['jumlah_produk'] = products.length;
      result['total_unit_inventaris'] = totalUnits;
      result['stok_menipis'] = lowStockProducts.length;
      result['stok_habis'] = outOfStockProducts.length;
      result['daftar_stok_menipis'] = [
        for (final p in lowStockProducts.take(15))
          {
            'nama': p.name,
            'stok': p.stock,
            'ambang_batas': p.lowStockThreshold,
            'satuan': p.unit,
          },
      ];
      result['daftar_stok_habis'] = [
        for (final p in outOfStockProducts.take(15))
          {'nama': p.name, 'satuan': p.unit},
      ];
    }
    if (includeAll || scope == 'products') {
      result['terlaris'] = [
        for (final entry in topSold.take(5))
          {'nama': entry.name, 'jumlah': entry.qty, 'omzet': entry.revenue},
      ];
      result['lambat_laku'] = [
        for (final entry in slowMoving.take(5))
          {
            'nama': entry.product.name,
            'terjual': entry.sold,
            'stok': entry.product.stock,
            'satuan': entry.product.unit,
          },
      ];
      result['kategori'] = categoryCounts;
    }
    if (includeAll || scope == 'inventory_margin') {
      result['nilai_jual_inventaris'] = inventorySaleValue;
      result['nilai_modal_inventaris'] = inventoryCostValue;
      result['produk_dengan_modal'] = productsWithCost;
      result['laba'] = profitLabel;
      result['margin_tertinggi'] = [
        for (final p in marginProducts.take(5))
          {
            'nama': p.name,
            'harga_jual': p.salePrice,
            'modal': p.costPrice,
            'margin_persen':
                (((p.salePrice - p.costPrice) / p.salePrice) * 100).round(),
          },
      ];
    }
    return result;
  }

  Future<Map<String, Object?>> handleTool(
    String name,
    Map<String, dynamic> args,
  ) async {
    if (_disposed) throw StateError('Layar ditutup.');
    final local = session;
    if (local == null) throw StateError('Sesi lokal belum tersedia.');
    if (name == 'get_store_summary') {
      _keys(args, {'scope', 'days'});
      final scope = args.containsKey('scope') && args['scope'] != null
          ? _text(args, 'scope')
          : 'all';
      final days = args.containsKey('days') && args['days'] != null
          ? _number(args, 'days', min: 1, max: 365)
          : 1;
      return storeSummary(scope: scope, days: days);
    }
    if (name == 'search_products') {
      _keys(args, {'query'});
      final query = _text(args, 'query').toLowerCase();
      final records = await local.productRepository.listProducts();
      final found = records
          .where(
            (p) => p.name.toLowerCase().contains(query) || p.barcode == query,
          )
          .toList();
      final shown = found.take(8).toList();
      _searchedIds.addAll(shown.map((p) => p.id));
      if (found.length > 1) {
        _ambiguousIds.addAll(shown.map((p) => p.id));
        choices = shown;
        _notify();
      } else if (choices.isNotEmpty) {
        choices = [];
        _notify();
      }
      return {
        'products': [
          for (final p in shown)
            {
              'id': p.id,
              'name': p.name,
              'price': p.salePrice,
              'stock': p.stock,
              'unit': p.unit,
              'category': p.category,
            },
        ],
        'more': found.length > shown.length,
        'selection_required': found.length > 1,
      };
    }
    if (name == 'list_transactions') {
      _keys(args, {'days', 'query', 'limit'});
      final days = args.containsKey('days') && args['days'] != null
          ? _number(args, 'days', min: 1, max: 90)
          : 7;
      final limit = args.containsKey('limit') && args['limit'] != null
          ? _number(args, 'limit', min: 1, max: 20)
          : 10;
      final query =
          args.containsKey('query') &&
              args['query'] != null &&
              args['query'].toString().trim().isNotEmpty
          ? _text(args, 'query').toLowerCase()
          : null;
      final period = DashboardPeriod(ServerClock.now().toLocal(), days);
      final records = await local.transactionRepository.listForPeriod(
        period.start,
        period.end,
      );
      final filtered = query == null
          ? records
          : records.where((t) {
              if (t.id.toLowerCase().contains(query) ||
                  t.summaryTitle.toLowerCase().contains(query)) {
                return true;
              }
              return t.items.any(
                (item) => item.productName.toLowerCase().contains(query),
              );
            }).toList();
      final shown = filtered.take(limit).toList();
      _searchedTransactionIds.addAll(shown.map((t) => t.id));
      if (filtered.length > 1) {
        _ambiguousTransactionIds.addAll(shown.map((t) => t.id));
        transactionChoices = shown;
        _notify();
      } else if (transactionChoices.isNotEmpty) {
        transactionChoices = [];
        _notify();
      }
      return {
        'periode_hari': days,
        'transactions': [
          for (final t in shown)
            {
              'id': t.id,
              'created_at': t.createdAt.toLocal().toIso8601String(),
              'total_amount': t.totalAmount,
              'discount_amount': t.discountAmount,
              'payment_method': t.paymentMethod,
              'summary_title': t.summaryTitle,
              'item_count': t.itemCount,
              'items': [
                for (final item in t.items)
                  {
                    'product_id': item.productId,
                    'product_name': item.productName,
                    'quantity': item.quantity,
                    'unit_price': item.unitPrice,
                    'subtotal': item.subtotal,
                  },
              ],
            },
        ],
        'more': filtered.length > shown.length,
        'selection_required': filtered.length > 1,
      };
    }
    if (name != 'prepare_product' &&
        name != 'prepare_delete_product' &&
        name != 'prepare_sale' &&
        name != 'prepare_delete_transaction') {
      throw const FormatException('Tool tidak diizinkan.');
    }
    // Satu draft per giliran. Respons model lanjutan tidak boleh mereplay aksi.
    final action = ChatAction(
      id: 'chat-${ServerClock.now().microsecondsSinceEpoch}-${_operation++}',
      kind: name,
      arguments: Map.of(args),
    );
    await validateAction(action);
    if (_disposed) throw StateError('Layar ditutup.');
    if (actions.length >= 20) {
      throw const FormatException('Batas draft tercapai. Bersihkan obrolan.');
    }
    actions.add(action);
    if (name == 'prepare_sale' || name == 'prepare_delete_product') {
      choices = [];
    }
    if (name == 'prepare_delete_transaction') {
      transactionChoices = [];
    }
    _notify();
    return {
      'operation_id': action.id,
      'kind': action.kind,
      'status': 'draft_requires_user_confirmation',
      if (action.kind == 'prepare_sale' ||
          action.kind == 'prepare_delete_transaction')
        'total': action.total,
      'saved': false,
      'paid': false,
      'deleted': false,
    };
  }

  Future<void> validateAction(ChatAction action) async {
    final local = session;
    if (local == null) throw StateError('Sesi lokal belum tersedia.');
    final args = action.arguments;
    if (action.kind == 'prepare_product') {
      if (!local.role.canManageProducts) {
        throw const FormatException('Hanya pemilik boleh menambah produk.');
      }
      final records = await local.productRepository.listProducts();
      _keys(args, {
        'name',
        'sale_price',
        'cost_price',
        'stock',
        'category',
        'unit',
        'barcode',
      });
      final name = _text(args, 'name');
      final category = _text(args, 'category');
      final unit = _text(args, 'unit');
      if (!{
        'bungkus',
        'botol',
        'kotak',
        'pcs',
        'kg',
        'sachet',
        'kaleng',
      }.contains(unit)) {
        throw const FormatException(
          'Satuan: bungkus, botol, kotak, pcs, kg, sachet, kaleng.',
        );
      }
      final barcode = args['barcode'] == null || args['barcode'] == ''
          ? null
          : _text(args, 'barcode');
      if (records.any(
        (p) => p.id != action.id && barcode != null && p.barcode == barcode,
      )) {
        throw const FormatException(
          'Barcode sudah dipakai. Pilih produk di Katalog; tidak ditimpa.',
        );
      }
      final normalized = name.toLowerCase().replaceAll(RegExp(r'\s+'), ' ');
      final similar = records.where((p) {
        final existing = p.name.toLowerCase().replaceAll(RegExp(r'\s+'), ' ');
        return p.id != action.id &&
            (existing.contains(normalized) || normalized.contains(existing));
      }).toList();
      if (similar.isNotEmpty) {
        throw FormatException(
          'Nama serupa: ${similar.take(3).map((p) => p.name).join(', ')}. Pilih di Katalog atau ubah nama agar berbeda; tidak ditimpa.',
        );
      }
      action.product = ProductRecord(
        id: action.id,
        name: name,
        salePrice: _number(args, 'sale_price', min: 1),
        costPrice: _number(args, 'cost_price'),
        stock: _number(args, 'stock', max: 1000000),
        category: category,
        unit: unit,
        barcode: barcode,
      );
    } else if (action.kind == 'prepare_delete_product') {
      if (!local.role.canManageProducts) {
        throw const FormatException('Hanya pemilik boleh menghapus produk.');
      }
      _keys(args, {'product_id'});
      final id = _text(args, 'product_id');
      if (!_searchedIds.contains(id)) {
        throw const FormatException(
          'Cari produk terlebih dahulu sebelum menghapus.',
        );
      }
      if (_ambiguousIds.contains(id) && !_selectedIds.contains(id)) {
        throw const FormatException(
          'Produk ambigu. Pengguna harus memilih produk pada daftar pilihan.',
        );
      }
      final records = await local.productRepository.listProducts();
      final matches = records.where((p) => p.id == id).toList();
      if (matches.length != 1) {
        throw const FormatException('Produk tidak ditemukan atau sudah dihapus.');
      }
      action.product = matches.single;
    } else if (action.kind == 'prepare_delete_transaction') {
      _keys(args, {'transaction_id', 'restore_stock'});
      final id = _text(args, 'transaction_id');
      if (args.containsKey('restore_stock') &&
          args['restore_stock'] != null) {
        _boolean(args, 'restore_stock');
      }
      if (!_searchedTransactionIds.contains(id)) {
        throw const FormatException(
          'Cari daftar transaksi terlebih dahulu sebelum menghapus.',
        );
      }
      if (_ambiguousTransactionIds.contains(id) &&
          !_selectedTransactionIds.contains(id)) {
        throw const FormatException(
          'Transaksi ambigu. Pengguna harus memilih transaksi pada daftar pilihan.',
        );
      }
      final tx = await local.transactionRepository.findById(id);
      if (tx == null) {
        throw const FormatException(
          'Transaksi tidak ditemukan atau sudah dihapus.',
        );
      }
      action.transaction = tx;
      action.subtotal = tx.totalAmount + tx.discountAmount;
      action.total = tx.totalAmount;
    } else if (action.kind == 'prepare_sale') {
      final records = await local.productRepository.listProducts();
      _keys(args, {'items', 'discount', 'cash_received'});
      final items = args['items'];
      if (items is! List || items.isEmpty || items.length > 20) {
        throw const FormatException('Pilih 1–20 produk.');
      }
      final chosen = <ProductRecord>[];
      final ids = <String>{};
      var subtotal = 0;
      for (final item in items) {
        if (item is! Map<String, dynamic>) {
          throw const FormatException('Barang tidak valid.');
        }
        _keys(item, {'product_id', 'quantity'});
        final id = _text(item, 'product_id');
        if (!ids.add(id) || !_searchedIds.contains(id)) {
          throw const FormatException(
            'Cari dan pilih ID produk dahulu; jangan duplikasi barang.',
          );
        }
        if (_ambiguousIds.contains(id) && !_selectedIds.contains(id)) {
          throw const FormatException(
            'Produk ambigu. Pengguna harus memilih produk pada daftar pilihan.',
          );
        }
        final matches = records.where((p) => p.id == id).toList();
        if (matches.length != 1) {
          throw const FormatException('Produk tidak ditemukan. Cari ulang.');
        }
        final p = matches.single;
        final quantity = _number(item, 'quantity', min: 1, max: 1000000);
        if (p.stock < quantity || p.salePrice <= 0) {
          throw FormatException(
            'Stok atau harga ${p.name} tidak valid. Stok tersedia: ${p.stock}.',
          );
        }
        chosen.add(p);
        subtotal += p.salePrice * quantity;
      }
      final discount = args.containsKey('discount')
          ? _number(args, 'discount')
          : 0;
      if (discount >= subtotal) {
        throw const FormatException('Diskon melebihi subtotal.');
      }
      final cash = args.containsKey('cash_received')
          ? _number(args, 'cash_received')
          : null;
      if (cash != null && cash < subtotal - discount) {
        throw const FormatException('Uang diterima kurang.');
      }
      action.products = chosen;
      action.subtotal = subtotal;
      action.total = subtotal - discount;
      action.change = (cash ?? action.total) - action.total;
    }
  }

  void cancelAction(ChatAction action) {
    if (!action.editable) return;
    action.state = ChatActionState.cancelled;
    _notify();
  }

  Future<bool> confirmAction(ChatAction action) async {
    if (!action.editable || _disposed) return false;
    final previousState = action.state;
    action.state = ChatActionState.saving;
    action.error = null;
    _notify();
    try {
      final local = session!;
      if (action.kind == 'prepare_sale' &&
          await local.transactionRepository.findById(action.id) != null) {
        action.state = ChatActionState.success;
        await _refreshAfterSale(local, action);
        return true;
      }
      if (action.kind == 'prepare_delete_transaction' &&
          previousState == ChatActionState.failure) {
        final targetId =
            action.transaction?.id ??
            action.arguments['transaction_id'] as String?;
        if (targetId != null &&
            await local.transactionRepository.findById(targetId) == null) {
          action.state = ChatActionState.success;
          await _refreshAfterTransactionDelete(
            local,
            action,
            targetId,
            action.arguments['restore_stock'] as bool? ?? true,
          );
          return true;
        }
      }
      if (action.kind == 'prepare_delete_product' &&
          previousState == ChatActionState.failure) {
        final targetId =
            action.product?.id ?? action.arguments['product_id'] as String?;
        final products = await local.productRepository.listProducts();
        if (targetId != null && !products.any((p) => p.id == targetId)) {
          action.state = ChatActionState.success;
          await _refreshSessionAfterCatalogChange(local);
          return true;
        }
      }
      final previousPrices = action.products.map((p) => p.salePrice).toList();
      await validateAction(action);
      if (action.kind == 'prepare_sale' &&
          !listEquals(
            previousPrices,
            action.products.map((p) => p.salePrice).toList(),
          )) {
        throw const FormatException(
          'Harga berubah. Periksa total baru lalu konfirmasi ulang.',
        );
      }
      if (_disposed) return false;
      if (action.kind == 'prepare_product') {
        // Peran dibaca lagi setelah await; perubahan sesi membatalkan izin.
        if (!local.role.canManageProducts) {
          throw const FormatException('Hanya pemilik boleh menyimpan.');
        }
        await local.productRepository.save(action.product!);
        action.state = ChatActionState.success;
        await _refreshSessionAfterCatalogChange(local);
        return true;
      }
      if (action.kind == 'prepare_delete_product') {
        if (!local.role.canManageProducts) {
          throw const FormatException('Hanya pemilik boleh menghapus produk.');
        }
        final target = action.product!;
        await local.productRepository.delete(target.id);
        action.state = ChatActionState.success;
        await _refreshSessionAfterCatalogChange(local);
        if (!_disposed) {
          final isOnlineServer =
              local.database == null &&
              FirebaseBootstrap.isReady &&
              FirebaseBootstrap.storeSyncEnabled;
          _messages.add(
            ChatMessage(
              text:
                  'Produk "${target.name}" berhasil dihapus '
                  '${isOnlineServer ? 'dari server.' : 'dari perangkat.'}',
              isUser: false,
            ),
          );
        }
        return true;
      }
      if (action.kind == 'prepare_delete_transaction') {
        final tx = action.transaction!;
        final restoreStock = action.arguments['restore_stock'] as bool? ?? true;
        await local.transactionRepository.deleteTransaction(
          tx.id,
          restoreStock: restoreStock,
        );
        action.state = ChatActionState.success;
        await _refreshAfterTransactionDelete(local, action, tx.id, restoreStock);
        return true;
      }
      await local.flushCartDraft();
      if (_disposed) return false;
      if (!local.isLocalCartReady) {
        throw const FormatException(
          'Keranjang gagal dimuat. Coba lagi di Kasir.',
        );
      }
      if (!local.cart.isEmpty) {
        throw const FormatException(
          'Keranjang aktif. Selesaikan atau batalkan keranjang di Kasir dahulu. Keranjang tidak diubah.',
        );
      }
      // Baca ulang sesudah memuat cart. Tidak ada await antara pemeriksaan dan transfer.
      final pricesBeforeTransfer = action.products
          .map((p) => p.salePrice)
          .toList();
      await validateAction(action);
      if (!listEquals(
        pricesBeforeTransfer,
        action.products.map((p) => p.salePrice).toList(),
      )) {
        throw const FormatException(
          'Harga berubah. Periksa total baru lalu konfirmasi ulang.',
        );
      }
      if (_disposed) return false;
      final cart = local.cart;
      if (!cart.isEmpty) {
        throw const FormatException(
          'Keranjang aktif. Selesaikan atau batalkan keranjang di Kasir dahulu. Keranjang tidak diubah.',
        );
      }
      final lines = <CheckoutLine>[];
      final items = action.arguments['items'] as List;
      for (var i = 0; i < action.products.length; i++) {
        final p = action.products[i];
        final qty = (items[i] as Map)['quantity'] as int;
        lines.add(
          CheckoutLine(
            productId: p.id,
            unitPrice: p.salePrice,
            quantity: qty,
            subtotal: p.salePrice * qty,
          ),
        );
      }
      await local.transactionRepository.checkout(
        transactionId: action.id,
        paymentMethod: 'cash',
        totalAmount: action.total,
        discountAmount: action.arguments['discount'] as int? ?? 0,
        cashReceived:
            action.arguments['cash_received'] as int? ?? action.total,
        changeAmount: action.change,
        clearCartDraft: false,
        lines: lines,
      );
      action.state = ChatActionState.success;
      await _refreshAfterSale(local, action);
      return true;
    } on FormatException catch (e) {
      action.error = e.message;
      action.state = ChatActionState.failure;
      return false;
    } catch (_) {
      // Hasil panggilan bisa gagal sesudah commit. Retry tetap memakai ID nota ini.
      if (action.kind == 'prepare_sale') {
        try {
          if (await session!.transactionRepository.findById(action.id) !=
              null) {
            action.state = ChatActionState.success;
            await _refreshAfterSale(session!, action);
            return true;
          }
        } catch (_) {
          // Status belum diketahui; jangan ganti ID saat retry.
        }
      } else if (action.kind == 'prepare_delete_transaction') {
        try {
          final targetId =
              action.transaction?.id ??
              action.arguments['transaction_id'] as String?;
          if (targetId != null &&
              await session!.transactionRepository.findById(targetId) == null) {
            action.state = ChatActionState.success;
            await _refreshAfterTransactionDelete(
              session!,
              action,
              targetId,
              action.arguments['restore_stock'] as bool? ?? true,
            );
            return true;
          }
        } catch (_) {}
      } else if (action.kind == 'prepare_delete_product') {
        try {
          final targetId =
              action.product?.id ?? action.arguments['product_id'] as String?;
          final products = await session!.productRepository.listProducts();
          if (targetId != null && !products.any((p) => p.id == targetId)) {
            action.state = ChatActionState.success;
            await _refreshSessionAfterCatalogChange(session!);
            return true;
          }
        } catch (_) {}
      }
      action.error =
          'Operasi lokal belum terkonfirmasi. Coba lagi dengan draft ini; jangan buat draft baru.';
      action.state = ChatActionState.failure;
      return false;
    } finally {
      _notify();
    }
  }

  Future<void> _refreshSessionAfterCatalogChange(AppSession local) async {
    try {
      if (local.database == null) {
        local.notifyCloudDataChanged();
      } else {
        await local.loadLocalSummary(refreshCloud: false);
      }
    } catch (_) {}
  }

  Future<void> _refreshAfterSale(AppSession local, ChatAction action) async {
    try {
      await local.loadLocalSummary();
      final summary = await storeSummary();
      if (!_disposed) {
        _messages.add(ChatMessage(text: _summaryText(summary), isUser: false));
      }
    } catch (_) {
      action.error =
          'Nota sudah tercatat. Ringkasan gagal dimuat; buka Ringkasan toko untuk mencoba lagi.';
    }
  }

  Future<void> _refreshAfterTransactionDelete(
    AppSession local,
    ChatAction action,
    String transactionId,
    bool restoreStock,
  ) async {
    try {
      if (local.database == null) {
        local.notifyCloudDataChanged();
      } else {
        await local.loadLocalSummary(refreshCloud: false);
      }
      if (!_disposed) {
        final isOnlineServer =
            local.database == null &&
            FirebaseBootstrap.isReady &&
            FirebaseBootstrap.storeSyncEnabled;
        _messages.add(
          ChatMessage(
            text:
                'Transaksi $transactionId berhasil dihapus'
                '${isOnlineServer ? ' dari server' : ''}'
                '${restoreStock ? ' dan stok produk dikembalikan.' : '.'}',
            isUser: false,
          ),
        );
      }
    } catch (_) {
      action.error =
          'Transaksi sudah dihapus. Ringkasan gagal dimuat; buka Ringkasan toko untuk mencoba lagi.';
    }
  }

  static const String greeting =
      'Halo! Saya IyanBoT, asisten operasional dan mentor usaha RyanGunshop. '
      'Saya bisa membantu tanya jawab info & statistik toko, tambah/hapus produk, '
      'catat/hapus transaksi, serta memberi saran untuk meningkatkan kualitas usaha Anda.';

  final List<ChatMessage> _messages = <ChatMessage>[];
  bool _isLoading = false;
  String? _lastError;

  List<ChatMessage> get messages => List.unmodifiable(_messages);
  bool get isEmpty => _messages.isEmpty;
  bool get isLoading => _isLoading;
  String? get lastError => _lastError;

  /// Menandakan apakah kunci API Groq aktif dan siap digunakan.
  bool get isAiActive => AppEnv.hasGroqKey;

  /// Mengirim pesan ke AI Groq atau menampilkan panduan lokal.
  Future<void> send(
    String rawText, {
    List<CatalogProduct>? products,
    int? todayRevenue,
    int? todayTransactions,
  }) async {
    final text = rawText.trim();
    if (_disposed || text.isEmpty || _isLoading) {
      return;
    }

    if (text.length > 2000) {
      _lastError = 'Pesan maksimal 2000 karakter.';
      _notify();
      return;
    }
    if (_messages.length >= 60) {
      _lastError =
          'Batas obrolan tercapai. Bersihkan obrolan untuk melanjutkan.';
      _notify();
      return;
    }
    _messages.add(ChatMessage(text: text, isUser: true));
    _lastError = null;

    if (text.toLowerCase() == 'ringkasan toko' && session != null) {
      _isLoading = true;
      _notify();
      try {
        final data = await storeSummary();
        _messages.add(ChatMessage(text: _summaryText(data), isUser: false));
      } catch (_) {
        _lastError = 'Ringkasan lokal gagal dimuat. Coba lagi.';
        _messages.add(ChatMessage(text: _lastError!, isUser: false));
      } finally {
        _isLoading = false;
        _notify();
      }
      return;
    }
    if (!isAiActive) {
      // Panduan lokal tidak menafsirkan atau menyimpan produk dari teks.
      _messages.add(ChatMessage(text: replyFor(text), isUser: false));
      _notify();
      return;
    }

    _isLoading = true;
    _notify();

    try {
      var prepared = false;
      final actionsBefore = actions.length;
      final reply = await _service.ask(
        userMessage: text,
        history: _messages.sublist(0, _messages.length - 1),
        products: products,
        todayRevenue: todayRevenue,
        todayTransactions: todayTransactions,
        onTool: (name, args) async {
          if (name.startsWith('prepare_')) {
            if (prepared) throw const FormatException('Satu draft per pesan.');
            prepared = true;
          }
          return handleTool(name, args);
        },
      );
      final unsafeClaim = RegExp(
        r'(berhasil|sudah|telah|sukses).{0,40}(bayar|dibayar|lunas|simpan|tersimpan|sinkron|hapus|dihapus|terhapus)|(pembayaran|qris|transaksi).{0,30}(berhasil|sukses|lunas|paid)',
        caseSensitive: false,
      );
      final String safeReply;
      if (actions.length > actionsBefore) {
        final latest = actions.last;
        safeReply = switch (latest.kind) {
          'prepare_delete_product' =>
            'Draft penghapusan produk siap diperiksa pada kartu konfirmasi. Belum dihapus sebelum Anda menekan Hapus Produk.',
          'prepare_delete_transaction' =>
            'Draft penghapusan transaksi siap diperiksa pada kartu konfirmasi. Belum dihapus sebelum Anda menekan Hapus Transaksi.',
          _ =>
            'Draft siap diperiksa pada kartu konfirmasi. Belum tersimpan, belum dibayar.',
        };
      } else if (unsafeClaim.hasMatch(reply)) {
        safeReply =
            'Chat tidak mengonfirmasi penyimpanan, penghapusan, atau pembayaran. Periksa status lokal di Katalog atau Kasir.';
      } else {
        safeReply = reply;
      }
      _messages.add(ChatMessage(text: safeReply, isUser: false));
    } catch (e) {
      _lastError =
          'Layanan AI tidak tersedia. Coba lagi atau gunakan Ringkasan toko, Tambah produk di obrolan ini, dan Kasir.';
      final localReply = replyFor(text);
      _messages.add(
        ChatMessage(
          text:
              '$_lastError\n\n'
              'Balasan cepat asisten:\n$localReply',
          isUser: false,
        ),
      );
    } finally {
      _isLoading = false;
      _notify();
    }
  }

  /// Memperbarui API key sesi berjalan di memori.
  void setApiKey(String key) {
    AppEnv.setRuntimeApiKey(key);
    notifyListeners();
  }

  /// Menghapus riwayat obrolan dan kembali ke sapaan awal.
  void clearHistory() {
    if (_isLoading) return;
    _service.clearHistory();
    _searchedIds.clear();
    _ambiguousIds.clear();
    _selectedIds.clear();
    choices = [];
    _searchedTransactionIds.clear();
    _ambiguousTransactionIds.clear();
    _selectedTransactionIds.clear();
    transactionChoices = [];
    for (final action in actions) {
      cancelAction(action);
    }
    actions.clear();
    _messages.clear();
    _messages.add(const ChatMessage(text: greeting, isUser: false));
    _lastError = null;
    notifyListeners();
  }

  /// Panduan lokal berdasarkan kata kunci pada [input].
  ///
  /// Tidak memuat data bisnis apa pun; angka dan produk hanya boleh berasal
  /// dari repository atau respons AI.
  @visibleForTesting
  String replyFor(String input) {
    final q = input.toLowerCase();
    bool has(List<String> keys) => keys.any(q.contains);

    if (has([
      'tambah produk',
      'produk baru',
      'belum terdaftar',
      'tidak terdaftar',
      'tidak ditemukan',
      'belum ada',
      'daftarkan',
      'input produk',
      'form',
      'tambah',
    ])) {
      return 'Panduan lokal tidak menafsirkan atau menyimpan produk dari pesan. '
          'Untuk produk yang belum terdaftar, pemilik dapat menekan "Tambah produk" '
          'di obrolan ini untuk membuka formulir. Isi nama, harga jual, modal '
          '(0 hanya jika memang gratis), stok awal, kategori, dan satuan; barcode opsional. '
          'Tekan "Terapkan draft", periksa kartu, lalu "Simpan produk" untuk konfirmasi. '
          'Barang terjual yang belum terdaftar tidak otomatis dibuat atau dicatat. '
          'Saat AI tersambung, contoh pesan: Tambah produk Kopi Senja, harga jual 5000, '
          'modal 3000, stok 10, kategori Minuman, satuan sachet. '
          'AI akan menanyakan nilai wajib yang belum disebut.';
    }
    if (has(['hapus produk', 'buang produk', 'delete produk'])) {
      return 'Pemilik dapat menghapus produk lewat obrolan saat AI terhubung '
          '(misal: "Hapus produk Teh") lalu menekan tombol Hapus Produk pada kartu konfirmasi, '
          'atau menghapus langsung dari tab Katalog.';
    }
    if (has([
      'hapus transaksi',
      'hapus nota',
      'batalkan transaksi',
      'batalkan nota',
    ])) {
      return 'Untuk menghapus nota transaksi dan mengembalikan stok, sambungkan AI lalu '
          'ketik nama barang atau ID nota (misal: "Hapus transaksi terakhir") dan konfirmasi pada kartu.';
    }
    if (has([
      'guru',
      'mentor',
      'saran',
      'tips',
      'strategi',
      'tingkatkan',
      'kualitas usaha',
      'laris',
      'promo',
      'bundling',
      'sepi',
      'untung',
      'margin',
      'kelola usaha',
    ])) {
      return 'Tips praktis meningkatkan kualitas usaha warung:\n'
          '1. Cek barang lambat laku di halaman Statistik lalu buat paket bundling dengan produk terlaris.\n'
          '2. Jaga stok produk terlaris jangan sampai kosong dengan memantau filter Stok menipis di Katalog.\n'
          '3. Catat harga modal pada setiap produk agar margin keuntungan tiap barang terlihat jelas.\n'
          '4. Rapikan penempatan barang cepat laku di posisi paling mudah terlihat lewat Monitor.\n'
          'Saat AI aktif, tanyakan analisis khusus berdasarkan data toko Anda.';
    }
    if (has(['info toko', 'statistik', 'ringkasan'])) {
      return 'Anda dapat menekan tombol "Ringkasan toko" untuk laporan singkat hari ini, '
          'buka halaman Statistik untuk grafik lengkap, atau tanya IyanBoT saat AI aktif '
          'untuk memilih semua statistik maupun bagian tertentu.';
    }
    if (has(['halo', 'hai', 'assalam', 'pagi', 'siang', 'malam'])) {
      return greeting;
    }
    if (has(['stok', 'restok', 'habis', 'menipis'])) {
      return 'Buka tab Katalog lalu gunakan filter "Stok menipis" untuk melihat '
          'stok terkini.';
    }
    if (has(['penjualan', 'omzet', 'omset', 'total', 'laba', 'jual'])) {
      return 'Penjualan dan omzet hari ini dapat dipantau langsung di Beranda '
          'atau buka halaman Statistik untuk analisis transaksi.';
    }
    if (has(['pindai', 'scan', 'barcode', 'kamera'])) {
      return 'Tekan tombol Kasir di navigasi, lalu "Scan". Arahkan '
          'kamera ke barcode, lalu konfirmasi produk ke keranjang.';
    }
    if (has(['qris', 'qr'])) {
      return 'Saat membayar, buka sheet pembayaran lalu pilih '
          '"QRIS Dinamis". Minta pelanggan memindai kode QRIS dengan e-wallet/mobile banking.';
    }
    if (has(['tunai', 'kembalian', 'cash'])) {
      return 'Pilih "Tunai", isi uang diterima atau pakai tombol uang cepat, '
          'lalu kembalian dihitung otomatis.';
    }
    if (has(['beranda', 'home', 'dashboard'])) {
      return 'Tab Beranda menampilkan ringkasan omzet harian, transaksi terbaru, dan aksi cepat operasional warung.';
    }

    if (has(['terima kasih', 'makasih', 'thanks'])) {
      return 'Sama-sama! Semoga harinya lancar.';
    }
    return 'Maaf, saya IyanBoT melayani operasional toko dan bimbingan usaha '
        'RyanGunshop seperti tanya info/statistik toko, tambah/hapus produk, '
        'catat/hapus transaksi, dan saran pengembangan usaha.';
  }

  @override
  void dispose() {
    _disposed = true;
    _service.dispose();
    super.dispose();
  }
}
