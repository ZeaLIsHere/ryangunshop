import 'package:flutter/material.dart';

import '../../../app/routing/app_router.dart';
import '../../../core/data/product_record.dart';
import '../../../core/session/app_session.dart';
import '../../../core/session/user_role.dart';
import '../../../core/theme/app_colors.dart';
import '../../../core/theme/app_spacing.dart';
import '../../../core/widgets/app_card.dart';
import '../../catalog/view/product_catalog.dart';
import '../model/stock_alerts.dart';

/// Pemberitahuan dalam aplikasi, dibaca dari produk toko yang sedang aktif.
class OwnerStockAlertsScreen extends StatefulWidget {
  const OwnerStockAlertsScreen({super.key});

  @override
  State<OwnerStockAlertsScreen> createState() => _OwnerStockAlertsScreenState();
}

class _OwnerStockAlertsScreenState extends State<OwnerStockAlertsScreen> {
  Future<List<ProductRecord>>? _products;
  String? _storeId;
  String? _userId;
  int? _revision;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final session = AppSessionScope.of(context);
    if (_products == null ||
        _storeId != session.activeStoreId ||
        _userId != session.currentUser?.id ||
        _revision != session.dataRevision) {
      _storeId = session.activeStoreId;
      _userId = session.currentUser?.id;
      _revision = session.dataRevision;
      _products = session.role == UserRole.owner
          ? session.productRepository.listProducts()
          : null;
    }
  }

  Future<void> _reload() async {
    final session = AppSessionScope.of(context);
    if (session.role != UserRole.owner) return;
    await session.refreshCloud(force: true);
    if (mounted) {
      setState(() => _products = session.productRepository.listProducts());
    }
  }

  Future<void> _openCatalog() async {
    final session = AppSessionScope.of(context);
    if (session.role != UserRole.owner) return;
    await Navigator.of(context).push<void>(
      AppRouter.smoothRoute(
        Scaffold(
          appBar: AppBar(title: const Text('Kelola Stok')),
          body: SafeArea(
            child: ProductCatalog(repository: session.productRepository),
          ),
        ),
      ),
    );
    if (mounted) _reload();
  }

  @override
  Widget build(BuildContext context) {
    final session = AppSessionScope.of(context);
    return Scaffold(
      appBar: AppBar(title: const Text('Pemberitahuan Stok')),
      body: SafeArea(
        child: session.role != UserRole.owner
            ? const Center(
                child: Text('Hanya pemilik dapat melihat pemberitahuan stok.'),
              )
            : FutureBuilder<List<ProductRecord>>(
                future: _products,
                builder: (context, snapshot) {
                  if (snapshot.connectionState != ConnectionState.done) {
                    return const Center(
                      child: CircularProgressIndicator(
                        semanticsLabel: 'Memuat pemberitahuan stok',
                      ),
                    );
                  }
                  if (snapshot.hasError || !snapshot.hasData) {
                    return Center(
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          const Icon(
                            Icons.error_outline,
                            color: AppColors.error,
                          ),
                          const Text('Pemberitahuan stok gagal dimuat.'),
                          TextButton.icon(
                            onPressed: _reload,
                            icon: const Icon(Icons.refresh),
                            label: const Text('Coba lagi'),
                          ),
                        ],
                      ),
                    );
                  }
                  final alerts = StockAlerts(snapshot.data!);
                  return ListView(
                    padding: const EdgeInsets.all(AppSpacing.screen),
                    children: [
                      if (session.cloudReadThrough?.lastError != null)
                        const AppCard(
                          child: Row(
                            children: [
                              Icon(
                                Icons.cloud_off_outlined,
                                color: AppColors.warning,
                              ),
                              SizedBox(width: AppSpacing.sm),
                              Expanded(
                                child: Text(
                                'Pembacaan server gagal. Stok berdasarkan data tersimpan di perangkat.',
                                ),
                              ),
                            ],
                          ),
                        ),
                      const SizedBox(height: AppSpacing.sm),
                      if (alerts.count == 0) ...[
                        const AppCard(
                          child: Row(
                            children: [
                              Icon(
                                Icons.check_circle_outline,
                                color: AppColors.success,
                              ),
                              SizedBox(width: AppSpacing.sm),
                              Expanded(
                                child: Text(
                                  'Belum ada produk dengan stok kosong atau menipis.',
                                ),
                              ),
                            ],
                          ),
                        ),
                      ] else ...[
                        Text(
                          '${alerts.count} produk perlu perhatian',
                          style: Theme.of(context).textTheme.titleMedium,
                        ),
                        const SizedBox(height: AppSpacing.md),
                        if (alerts.empty.isNotEmpty) ...[
                          Text(
                            'Stok kosong (${alerts.empty.length})',
                            style: Theme.of(context).textTheme.titleMedium,
                          ),
                          for (final product in alerts.empty)
                            _productTile(product, true),
                        ],
                        if (alerts.low.isNotEmpty) ...[
                          const SizedBox(height: AppSpacing.md),
                          Text(
                            'Stok menipis (${alerts.low.length})',
                            style: Theme.of(context).textTheme.titleMedium,
                          ),
                          for (final product in alerts.low)
                            _productTile(product, false),
                        ],
                      ],
                      const SizedBox(height: AppSpacing.md),
                      FilledButton.icon(
                        onPressed: _openCatalog,
                        icon: const Icon(Icons.inventory_2_outlined),
                        label: const Text('Kelola produk'),
                      ),
                      TextButton.icon(
                        onPressed: _reload,
                        icon: const Icon(Icons.refresh),
                        label: const Text('Muat ulang'),
                      ),
                    ],
                  );
                },
              ),
      ),
    );
  }

  Widget _productTile(ProductRecord product, bool empty) => AppCard(
    child: Row(
      children: [
        Icon(
          empty
              ? Icons.remove_shopping_cart_outlined
              : Icons.warning_amber_rounded,
          color: empty ? AppColors.error : AppColors.warning,
        ),
        const SizedBox(width: AppSpacing.sm),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(product.name, style: Theme.of(context).textTheme.titleSmall),
              Text(
                empty
                    ? 'Stok kosong · ${product.locationLabel}'
                    : 'Sisa ${product.stock} · batas ${product.lowStockThreshold} · ${product.locationLabel}',
              ),
            ],
          ),
        ),
      ],
    ),
  );
}
