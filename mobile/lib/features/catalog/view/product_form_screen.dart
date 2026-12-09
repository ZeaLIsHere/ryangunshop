import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:pdf/widgets.dart' as pw;

import '../../../core/config/server_clock.dart';
import '../../../core/session/app_session.dart';

import '../../../core/theme/app_colors.dart';
import '../../../core/theme/app_radius.dart';
import '../../../core/theme/app_spacing.dart';
import '../../../core/widgets/primary_action.dart';
import '../../../core/widgets/sample_badge.dart';
import '../model/barcode_labels.dart';
import '../model/catalog_product.dart';
import '../sample/catalog_sample.dart';

/// Layar formulir tambah / edit produk mobile satu kolom dengan section bertahap.
class ProductFormScreen extends StatefulWidget {
  const ProductFormScreen({
    this.initialProduct,
    this.initialBarcode,
    this.existingProducts = const [],
    this.isLocal = false,
    this.onSave,
    super.key,
  });

  final CatalogProduct? initialProduct;
  final String? initialBarcode;
  final List<CatalogProduct> existingProducts;
  final bool isLocal;
  final ValueChanged<CatalogProduct>? onSave;

  @override
  State<ProductFormScreen> createState() => _ProductFormScreenState();
}

class _ProductFormScreenState extends State<ProductFormScreen> {
  final _formKey = GlobalKey<FormState>();

  late final TextEditingController _nameController;
  late final TextEditingController _priceController;
  late final TextEditingController _costPriceController;
  late final TextEditingController _stockController;
  late final TextEditingController _thresholdController;
  late final TextEditingController _barcodeController;

  String _selectedUnit = 'bungkus';
  String _selectedCategory = 'Sembako';
  String _selectedFixtureId = 'contoh-rak-sembako';
  bool _hasSamplePhoto = false;

  List<String> get _units => {
    'bungkus',
    'botol',
    'kotak',
    'pcs',
    'kg',
    'sachet',
    'kaleng',
    _selectedUnit,
  }.toList();
  List<String> get _categories => {
    ...CatalogSample.categories.where(
      (category) => category != CatalogSample.allCategoryLabel,
    ),
    _selectedCategory,
  }.toList();

  @override
  void initState() {
    super.initState();
    final p = widget.initialProduct;
    _nameController = TextEditingController(text: p?.name ?? '');
    _priceController = TextEditingController(
      text: p != null ? p.price.toString() : '',
    );
    _costPriceController = TextEditingController(
      text: p == null || p.costPrice == 0 ? '' : p.costPrice.toString(),
    );
    _stockController = TextEditingController(text: p?.stock.toString() ?? '');
    _thresholdController = TextEditingController(
      text: p != null ? p.lowStockThreshold.toString() : '5',
    );
    _barcodeController = TextEditingController(
      text: p?.barcode ?? widget.initialBarcode ?? '',
    );
    _hasSamplePhoto = p?.hasSamplePhoto ?? false;
    _barcodeController.addListener(() {
      if (mounted) setState(() {});
    });
    if (p != null) {
      _selectedUnit = p.unit;
      _selectedFixtureId = p.fixtureId;
      _selectedCategory = p.category;
    }
  }

  @override
  void dispose() {
    _nameController.dispose();
    _priceController.dispose();
    _costPriceController.dispose();
    _stockController.dispose();
    _thresholdController.dispose();
    _barcodeController.dispose();
    super.dispose();
  }

  void _generateBarcode() {
    final id =
        widget.initialProduct?.id ??
        'prod-${ServerClock.now().microsecondsSinceEpoch}';
    final used = widget.existingProducts
        .map((p) => p.barcode)
        .whereType<String>()
        .toList();
    final generated = internalBarcode(id, used);
    setState(() {
      _barcodeController.text = generated;
    });
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text('Barcode $generated berhasil dibuat'),
        duration: const Duration(seconds: 2),
      ),
    );
  }

  void _showBarcodeModal(
    BuildContext context,
    String barcode,
    String productName,
  ) {
    showModalBottomSheet<void>(
      context: context,
      backgroundColor: Colors.transparent,
      isScrollControlled: true,
      builder: (context) => Container(
        decoration: const BoxDecoration(
          color: AppColors.surface,
          borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
        ),
        padding: const EdgeInsets.all(AppSpacing.screen),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Center(
              child: Container(
                width: 40,
                height: 4,
                margin: const EdgeInsets.only(bottom: AppSpacing.md),
                decoration: BoxDecoration(
                  color: AppColors.muted.withValues(alpha: 0.3),
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
            ),
            Text(
              productName.isEmpty ? 'Barcode Produk' : productName,
              style: Theme.of(context).textTheme.titleMedium
                  ?.copyWith(fontWeight: FontWeight.bold),
              textAlign: TextAlign.center,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
            ),
            const SizedBox(height: AppSpacing.md),
            Container(
              padding: const EdgeInsets.all(AppSpacing.md),
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: AppRadius.controlBorder,
                border: Border.all(color: AppColors.borderSubtle),
              ),
              child: Column(
                children: [
                  SizedBox(
                    height: 56,
                    width: double.infinity,
                    child: CustomPaint(painter: _FormBarcodePainter(barcode)),
                  ),
                  const SizedBox(height: AppSpacing.sm),
                  Text(
                    barcode,
                    style: const TextStyle(
                      fontFamily: 'monospace',
                      fontWeight: FontWeight.bold,
                      fontSize: 16,
                      letterSpacing: 1.5,
                      color: AppColors.ink,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    isInternalBarcode(barcode)
                        ? 'Barcode Internal RyanGunshop (Code128)'
                        : 'Barcode Produk (Code128)',
                    style: Theme.of(context).textTheme.bodySmall
                        ?.copyWith(color: AppColors.muted),
                  ),
                ],
              ),
            ),
            const SizedBox(height: AppSpacing.lg),
            FilledButton(
              onPressed: () => Navigator.of(context).pop(),
              child: const Text('Tutup'),
            ),
          ],
        ),
      ),
    );
  }

  void _saveProduct() {
    if (!AppSessionScope.of(context).role.canManageProducts) return;
    if (!(_formKey.currentState?.validate() ?? false)) return;

    final product = CatalogProduct(
      id:
          widget.initialProduct?.id ??
          'prod-${ServerClock.now().microsecondsSinceEpoch}',
      name: _nameController.text.trim(),
      price: int.parse(_priceController.text.trim()),
      stock: int.parse(_stockController.text.trim()),
      unit: _selectedUnit,
      fixtureId: _selectedFixtureId,
      locationLabel: widget.initialProduct?.locationLabel ?? 'Etalase Toko',
      category: _selectedCategory,
      costPrice: int.tryParse(_costPriceController.text.trim()) ?? 0,
      barcode: _barcodeController.text.trim().isEmpty
          ? null
          : _barcodeController.text.trim(),
      lowStockThreshold: int.tryParse(_thresholdController.text.trim()) ?? 5,
      hasSamplePhoto: _hasSamplePhoto,
    );

    widget.onSave?.call(product);
    Navigator.of(context).pop(product);
  }

  @override
  Widget build(BuildContext context) {
    final isEdit = widget.initialProduct != null;
    if (!AppSessionScope.of(context).role.canManageProducts) {
      return Scaffold(
        appBar: AppBar(title: const Text('Akses terbatas')),
        body: const Center(
          child: Padding(
            padding: EdgeInsets.all(AppSpacing.screen),
            child: Text('Hanya pemilik boleh menambah atau mengubah produk.'),
          ),
        ),
      );
    }

    return Scaffold(
      appBar: AppBar(
        title: Text(isEdit ? 'Edit Produk' : 'Tambah Produk Baru'),
      ),
      body: SafeArea(
        child: Form(
          key: _formKey,
          autovalidateMode: AutovalidateMode.onUserInteraction,
          child: Column(
            children: [
              Expanded(
                child: SingleChildScrollView(
                  padding: const EdgeInsets.all(AppSpacing.screen),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Align(
                        alignment: Alignment.centerLeft,
                        child: SampleBadge(
                          label: widget.isLocal
                              ? 'Produk lokal • foto contoh'
                              : 'Pratinjau data contoh',
                        ),
                      ),
                      const SizedBox(height: AppSpacing.lg),
                      _SectionHeader(
                        number: '1',
                        title: 'Foto Produk',
                        subtitle: 'Foto untuk kartu katalog dan kasir',
                      ),
                      const SizedBox(height: AppSpacing.sm),
                      Container(
                        padding: const EdgeInsets.all(AppSpacing.md),
                        decoration: const BoxDecoration(
                          color: AppColors.canvas,
                          borderRadius: AppRadius.cardBorder,
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            Row(
                              children: [
                                Icon(
                                  _hasSamplePhoto
                                      ? Icons.image_outlined
                                      : Icons.add_photo_alternate_outlined,
                                  color: AppColors.primary,
                                  size: AppSpacing.xl,
                                ),
                                const SizedBox(width: AppSpacing.sm),
                                Expanded(
                                  child: Text(
                                    _hasSamplePhoto
                                        ? 'Pratinjau foto contoh aktif'
                                        : 'Belum ada foto produk',
                                    style: Theme.of(context)
                                        .textTheme
                                        .bodyMedium,
                                  ),
                                ),
                              ],
                            ),
                            const SizedBox(height: AppSpacing.sm),
                            OutlinedButton.icon(
                              style: OutlinedButton.styleFrom(
                                minimumSize: const Size(
                                  double.infinity,
                                  AppSpacing.minTouchTarget,
                                ),
                              ),
                              icon: Icon(
                                _hasSamplePhoto
                                    ? Icons.delete_outline
                                    : Icons.photo_library_outlined,
                              ),
                              label: Text(
                                _hasSamplePhoto
                                    ? 'Hapus pratinjau'
                                    : 'Gunakan pratinjau contoh',
                              ),
                              onPressed: () => setState(
                                () => _hasSamplePhoto = !_hasSamplePhoto,
                              ),
                            ),
                            const SizedBox(height: AppSpacing.xs),
                            Text(
                              'Pratinjau ini hanya contoh; belum memilih atau menyimpan berkas foto.',
                              style: Theme.of(context).textTheme.bodySmall
                                  ?.copyWith(color: AppColors.muted),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(height: AppSpacing.lg),

                      // Section 2: Identitas Produk
                      _SectionHeader(
                        number: '2',
                        title: 'Identitas Produk',
                        subtitle: 'Nama, kategori, dan barcode barang',
                      ),
                      const SizedBox(height: AppSpacing.sm),
                      TextFormField(
                        controller: _nameController,
                        inputFormatters: [LengthLimitingTextInputFormatter(80)],
                        decoration: const InputDecoration(
                          labelText: 'Nama Produk *',
                          hintText: 'Misal: Beras Pandan Wangi 1 kg',
                          prefixIcon: Icon(Icons.shopping_bag_outlined),
                        ),
                        validator: (value) {
                          if (value == null || value.trim().isEmpty) {
                            return 'Nama produk wajib diisi';
                          }
                          return null;
                        },
                      ),
                      const SizedBox(height: AppSpacing.sm),
                      DropdownButtonFormField<String>(
                        initialValue: _selectedCategory,
                        isExpanded: true,
                        decoration: const InputDecoration(
                          labelText: 'Kategori Produk',
                          prefixIcon: Icon(Icons.category_outlined),
                        ),
                        items: [
                          for (final cat in _categories)
                            DropdownMenuItem(value: cat, child: Text(cat)),
                        ],
                        onChanged: (val) {
                          if (val != null) {
                            setState(() => _selectedCategory = val);
                          }
                        },
                      ),
                      const SizedBox(height: AppSpacing.sm),
                      TextFormField(
                        controller: _barcodeController,
                        inputFormatters: [LengthLimitingTextInputFormatter(40)],
                        decoration: InputDecoration(
                          labelText: 'Barcode / SKU (Opsional)',
                          hintText: '899275321001',
                          prefixIcon: const Icon(Icons.qr_code),
                          suffixIcon: IconButton(
                            icon: const Icon(Icons.qr_code_scanner),
                            tooltip: 'Generate Barcode Otomatis',
                            onPressed: () {
                              final generated =
                                  'RG-${ServerClock.now().millisecondsSinceEpoch.toString().substring(7)}';
                              _barcodeController.text = generated;
                            },
                          ),
                        ),
                        validator: (value) {
                          final barcode = value?.trim();
                          if (barcode == null || barcode.isEmpty) return null;
                          final duplicate = widget.existingProducts.any(
                            (product) =>
                                product.id != widget.initialProduct?.id &&
                                product.barcode?.toLowerCase() ==
                                    barcode.toLowerCase(),
                          );
                          return duplicate
                              ? 'Barcode sudah dipakai produk lain'
                              : null;
                        },
                      ),
                      const SizedBox(height: AppSpacing.xs),
                      Align(
                        alignment: Alignment.centerLeft,
                        child: OutlinedButton.icon(
                          icon: Icon(
                            _barcodeController.text.trim().isEmpty
                                ? Icons.qr_code
                                : Icons.visibility_outlined,
                            size: 18,
                          ),
                          label: Text(
                            _barcodeController.text.trim().isEmpty
                                ? 'Buat barcode'
                                : 'Lihat Barcode',
                          ),
                          onPressed: () {
                            if (_barcodeController.text.trim().isEmpty) {
                              _generateBarcode();
                            } else {
                              _showBarcodeModal(
                                context,
                                _barcodeController.text.trim(),
                                _nameController.text.trim(),
                              );
                            }
                          },
                        ),
                      ),
                      const SizedBox(height: AppSpacing.lg),

                      // Section 3: Harga & Stok
                      _SectionHeader(
                        number: '3',
                        title: 'Harga & Stok',
                        subtitle: 'Penetapan harga jual, modal, dan kuantitas',
                      ),
                      const SizedBox(height: AppSpacing.sm),
                      TextFormField(
                        controller: _priceController,
                        keyboardType: TextInputType.number,
                        inputFormatters: [
                          FilteringTextInputFormatter.digitsOnly,
                        ],
                        decoration: const InputDecoration(
                          labelText: 'Harga Jual *',
                          prefixText: 'Rp ',
                        ),
                        validator: (value) {
                          if (value == null || value.trim().isEmpty) {
                            return 'Harga jual wajib diisi';
                          }
                          final price = int.tryParse(value.trim());
                          return price == null || price <= 0
                              ? 'Masukkan harga jual lebih dari nol'
                              : null;
                        },
                      ),
                      const SizedBox(height: AppSpacing.sm),
                      TextFormField(
                        controller: _costPriceController,
                        keyboardType: TextInputType.number,
                        inputFormatters: [
                          FilteringTextInputFormatter.digitsOnly,
                        ],
                        decoration: const InputDecoration(
                          labelText: 'Harga Modal (Opsional)',
                          prefixText: 'Rp ',
                        ),
                        validator: (value) {
                          if (value == null || value.trim().isEmpty) {
                            return null;
                          }
                          return int.tryParse(value.trim()) == null
                              ? 'Masukkan harga modal berupa angka'
                              : null;
                        },
                      ),
                      const SizedBox(height: AppSpacing.sm),
                      TextFormField(
                        controller: _stockController,
                        keyboardType: TextInputType.number,
                        inputFormatters: [
                          FilteringTextInputFormatter.digitsOnly,
                        ],
                        decoration: const InputDecoration(
                          labelText: 'Stok Saat Ini *',
                        ),
                        validator: (value) {
                          if (value == null || value.trim().isEmpty) {
                            return 'Stok wajib diisi';
                          }
                          return int.tryParse(value.trim()) == null
                              ? 'Masukkan stok berupa angka nol atau lebih'
                              : null;
                        },
                      ),
                      const SizedBox(height: AppSpacing.sm),
                      DropdownButtonFormField<String>(
                        initialValue: _selectedUnit,
                        isExpanded: true,
                        decoration: const InputDecoration(labelText: 'Satuan'),
                        items: [
                          for (final unit in _units)
                            DropdownMenuItem(value: unit, child: Text(unit)),
                        ],
                        onChanged: (val) {
                          if (val != null) setState(() => _selectedUnit = val);
                        },
                      ),
                      const SizedBox(height: AppSpacing.sm),
                      TextFormField(
                        controller: _thresholdController,
                        keyboardType: TextInputType.number,
                        inputFormatters: [
                          FilteringTextInputFormatter.digitsOnly,
                        ],
                        decoration: const InputDecoration(
                          labelText: 'Batas Peringatan Stok Menipis',
                          hintText: 'Misal: 5',
                          prefixIcon: Icon(Icons.warning_amber_rounded),
                        ),
                        validator: (value) {
                          if (value == null || value.trim().isEmpty) {
                            return null;
                          }
                          return int.tryParse(value.trim()) == null
                              ? 'Masukkan batas stok berupa angka'
                              : null;
                        },
                      ),
                    ],
                  ),
                ),
              ),

              // Bottom Sticky Save Button
              Container(
                padding: const EdgeInsets.all(AppSpacing.screen),
                decoration: BoxDecoration(
                  color: AppColors.surface,
                  boxShadow: [
                    BoxShadow(
                      color: Colors.black.withValues(alpha: 0.05),
                      blurRadius: 10,
                      offset: const Offset(0, -3),
                    ),
                  ],
                ),
                child: PrimaryAction(
                  label: isEdit ? 'Simpan Perubahan' : 'Simpan Produk',
                  icon: Icons.check,
                  onPressed: _saveProduct,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _SectionHeader extends StatelessWidget {
  const _SectionHeader({
    required this.number,
    required this.title,
    required this.subtitle,
  });

  final String number;
  final String title;
  final String subtitle;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        CircleAvatar(
          radius: 12,
          backgroundColor: AppColors.primary,
          child: Text(
            number,
            style: const TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.bold,
              color: Colors.white,
            ),
          ),
        ),
        const SizedBox(width: AppSpacing.xs),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                title,
                style: theme.textTheme.titleSmall?.copyWith(
                  fontWeight: FontWeight.bold,
                ),
              ),
              Text(
                subtitle,
                style: theme.textTheme.bodySmall?.copyWith(
                  color: AppColors.muted,
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class _FormBarcodePainter extends CustomPainter {
  _FormBarcodePainter(this.code);
  final String code;

  @override
  void paint(Canvas canvas, Size size) {
    try {
      final geometry = barcodeLabelGeometry(code, size.width);
      final bars = pw.Barcode.code128().make(
        code,
        width: geometry.bars,
        height: size.height,
        drawText: false,
      );
      final paint = Paint()
        ..color = Colors.black
        ..isAntiAlias = false;
      for (final bar in bars) {
        if (bar is pw.BarcodeBar && bar.black) {
          canvas.drawRect(
            Rect.fromLTWH(
              geometry.quiet + bar.left,
              bar.top,
              bar.width,
              bar.height,
            ),
            paint,
          );
        }
      }
    } catch (_) {
      final textPainter = TextPainter(
        text: TextSpan(
          text: code,
          style: const TextStyle(color: AppColors.muted, fontSize: 14),
        ),
        textDirection: TextDirection.ltr,
      )..layout(maxWidth: size.width);
      textPainter.paint(
        canvas,
        Offset(
          (size.width - textPainter.width) / 2,
          (size.height - textPainter.height) / 2,
        ),
      );
    }
  }

  @override
  bool shouldRepaint(_FormBarcodePainter oldDelegate) =>
      oldDelegate.code != code;
}
