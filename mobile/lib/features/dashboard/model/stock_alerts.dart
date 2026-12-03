import '../../../core/data/product_record.dart';

/// Ringkasan stok dari katalog toko aktif. Ambang batas mengikuti tiap produk.
class StockAlerts {
  StockAlerts(Iterable<ProductRecord> products)
    : empty = List.unmodifiable(
        products.where((product) => product.stock == 0),
      ),
      low = List.unmodifiable(
        products.where(
          (product) =>
              product.stock > 0 && product.stock <= product.lowStockThreshold,
        ),
      );

  final List<ProductRecord> empty;
  final List<ProductRecord> low;

  int get count => empty.length + low.length;
}
