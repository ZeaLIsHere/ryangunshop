import 'package:flutter/material.dart';

import '../../core/session/app_session.dart';
import '../../core/session/user_role.dart';
import '../../core/theme/app_colors.dart';
import '../../core/theme/app_spacing.dart';
import '../../core/widgets/primary_action.dart';
import '../../features/catalog/view/product_form_screen.dart';
import '../../features/chatbot/view/chatbot_screen.dart';
import '../../features/onboarding/view/onboarding_screen.dart';
import '../../features/panorama/view/panorama_viewer_screen.dart';
import '../../features/reports/view/reports_screen.dart';
import '../../features/scanner/view/product_scanner_screen.dart';
import '../../features/statistics/view/statistics_screen.dart';
import '../../features/auth/view/cashier_pending_invitation_screen.dart';
import '../../features/auth/view/login_screen.dart';
import '../../features/auth/view/register_screen.dart';
import '../../features/cashier_management/view/cashier_management_screen.dart';
import '../shell/app_shell.dart';
import '../splash/splash_screen.dart';

/// Nama rute yang dikenal aplikasi.
abstract final class AppRoutes {
  /// Layar pembuka dengan signature motion.
  static const String splash = '/';

  /// Perkenalan tiga halaman untuk penggunaan pertama.
  static const String onboarding = '/perkenalan';

  /// Kerangka utama berisi navigasi bawah.
  static const String shell = '/utama';

  /// Riwayat dan laporan transaksi.
  static const String reports = '/riwayat';

  /// Pemindai barcode dan kamera.
  static const String scanner = '/pemindai';

  /// Penampil panorama 360 zona warung.
  static const String panorama = '/panorama';

  /// Formulir tambah/edit produk.
  static const String productForm = '/produk-form';

  /// Ringkasan statistik penjualan dan stok.
  static const String statistics = '/statistik';

  /// Chatbot bantuan.
  static const String chatbot = '/chatbot';

  /// Masuk ke akun pengguna.
  static const String login = '/login';

  /// Pendaftaran akun Pemilik atau Kasir baru.
  static const String register = '/register';

  /// Halaman penampung kasir yang belum terhubung toko.
  static const String cashierPending = '/kasir-menunggu';

  /// Halaman pengelolaan kasir oleh Pemilik toko.
  static const String cashierManagement = '/kelola-kasir';
}

/// Pembuat rute aplikasi.
abstract final class AppRouter {
  /// Durasi crossfade antar layar besar.
  static const Duration crossfadeDuration = Duration(milliseconds: 200);

  /// Durasi standar transisi dorong antar layar agar terasa responsif.
  static const Duration routeTransitionDuration = Duration(milliseconds: 190);

  /// Widget untuk sebuah nama rute.
  static Widget pageFor(String? name) {
    switch (name) {
      case AppRoutes.splash:
        return const SplashScreen();
      case AppRoutes.onboarding:
        return const OnboardingScreen();
      case AppRoutes.shell:
        return Builder(
          builder: (context) {
            final session = AppSessionScope.maybeOf(context);
            if (session != null && !session.isAuthenticated) {
              return const LoginScreen();
            }
            if (session != null &&
                session.isCashier &&
                !session.isCashierLinkedToStore) {
              return const CashierPendingInvitationScreen();
            }
            return const AppShell();
          },
        );
      case AppRoutes.reports:
        return const ReportsScreen();
      case AppRoutes.scanner:
        return const ProductScannerScreen();
      case AppRoutes.panorama:
        return const PanoramaViewerScreen();
      case AppRoutes.productForm:
        return const ProductFormScreen();
      case AppRoutes.statistics:
        return Builder(
          builder: (context) =>
              AppSessionScope.maybeOf(context)?.role == UserRole.cashier
              ? const ReportsScreen()
              : const StatisticsScreen(),
        );
      case AppRoutes.chatbot:
        return const ChatbotScreen();
      case AppRoutes.login:
        return const LoginScreen();
      case AppRoutes.register:
        return const RegisterScreen();
      case AppRoutes.cashierPending:
        return const CashierPendingInvitationScreen();
      case AppRoutes.cashierManagement:
        return const CashierManagementScreen();
      default:
        return _UnknownRouteView(routeName: name);
    }
  }

  static Route<dynamic> onGenerateRoute(RouteSettings settings) {
    return smoothRoute<dynamic>(
      pageFor(settings.name),
      settings: settings,
    );
  }

  /// Rute dorong cepat berbasis fade + slide tipis yang menghormati Reduce Motion.
  static Route<T> smoothRoute<T>(
    Widget page, {
    RouteSettings? settings,
    bool? reduceMotion,
  }) {
    final duration = reduceMotion == true
        ? Duration.zero
        : routeTransitionDuration;
    return PageRouteBuilder<T>(
      settings: settings,
      transitionDuration: duration,
      reverseTransitionDuration: duration,
      pageBuilder: (_, _, _) => page,
      transitionsBuilder: (context, animation, _, child) {
        if (reduceMotion == true || MediaQuery.disableAnimationsOf(context)) {
          return child;
        }
        final curved = CurvedAnimation(
          parent: animation,
          curve: Curves.easeOutCubic,
          reverseCurve: Curves.easeInCubic,
        );
        return FadeTransition(
          opacity: curved,
          child: SlideTransition(
            position: Tween<Offset>(
              begin: const Offset(0.03, 0),
              end: Offset.zero,
            ).animate(curved),
            child: child,
          ),
        );
      },
    );
  }

  /// Rute dengan crossfade, atau transisi instan bila animasi dimatikan.
  static Route<dynamic> crossfadeRoute(
    String name, {
    required bool reduceMotion,
  }) {
    final duration = reduceMotion ? Duration.zero : crossfadeDuration;
    return PageRouteBuilder<dynamic>(
      transitionDuration: duration,
      reverseTransitionDuration: duration,
      pageBuilder: (_, _, _) => pageFor(name),
      transitionsBuilder: (_, animation, _, child) =>
          FadeTransition(opacity: animation, child: child),
    );
  }
}

/// Tampilan untuk rute yang belum terdaftar.
class _UnknownRouteView extends StatelessWidget {
  const _UnknownRouteView({required this.routeName});

  final String? routeName;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Scaffold(
      appBar: AppBar(title: const Text('Layar tidak ditemukan')),
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(AppSpacing.screen),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Icon(
                  Icons.help_outline,
                  size: 48,
                  color: AppColors.muted,
                ),
                const SizedBox(height: AppSpacing.md),
                Text(
                  'Rute ${routeName ?? '-'} belum terdaftar pada aplikasi.',
                  textAlign: TextAlign.center,
                  style: theme.textTheme.bodyMedium,
                ),
                const SizedBox(height: AppSpacing.lg),
                PrimaryAction(
                  label: 'Kembali ke beranda',
                  icon: Icons.arrow_back,
                  expand: false,
                  onPressed: () => _backToShell(context),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  void _backToShell(BuildContext context) {
    final navigator = Navigator.of(context);
    if (navigator.canPop()) {
      navigator.pop();
    } else {
      navigator.pushReplacementNamed(AppRoutes.shell);
    }
  }
}
