import 'package:flutter/material.dart';

import '../../../core/data/auth_repository.dart';
import '../../../core/theme/app_colors.dart';
import '../../../core/theme/app_radius.dart';
import '../../../core/theme/app_spacing.dart';
import '../../../core/widgets/app_text_field.dart';
import '../../../core/widgets/brand_spinner.dart';
import '../../../core/widgets/primary_action.dart';
import '../../auth/model/user_account.dart';

class InviteCashierSheet extends StatefulWidget {
  const InviteCashierSheet({
    required this.onCheckEmail,
    required this.onInvite,
    this.getErrorMessage,
    super.key,
  });

  final Future<UserAccount> Function(String email) onCheckEmail;
  final Future<bool> Function(String email) onInvite;
  final String? Function()? getErrorMessage;

  @override
  State<InviteCashierSheet> createState() => _InviteCashierSheetState();
}

class _InviteCashierSheetState extends State<InviteCashierSheet> {
  final _emailController = TextEditingController();
  bool _isChecking = false;
  bool _isSubmitting = false;
  String? _error;
  UserAccount? _verifiedCashier;

  @override
  void dispose() {
    _emailController.dispose();
    super.dispose();
  }

  Future<void> _checkEmail() async {
    final email = _emailController.text.trim();
    if (email.isEmpty || !email.contains('@')) {
      setState(() {
        _error = 'Format email tidak valid.';
        _verifiedCashier = null;
      });
      return;
    }

    setState(() {
      _isChecking = true;
      _error = null;
      _verifiedCashier = null;
    });

    try {
      final cashier = await widget.onCheckEmail(email);
      if (!mounted) return;
      setState(() {
        _verifiedCashier = cashier;
        _isChecking = false;
      });
    } on AuthException catch (e) {
      if (!mounted) return;
      setState(() {
        _error = e.message;
        _verifiedCashier = null;
        _isChecking = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _error = 'Gagal memeriksa email kasir. Silakan coba lagi.';
        _verifiedCashier = null;
        _isChecking = false;
      });
    }
  }

  Future<void> _submit() async {
    final cashier = _verifiedCashier;
    if (cashier == null) return;

    setState(() {
      _isSubmitting = true;
      _error = null;
    });

    final success = await widget.onInvite(cashier.email);
    if (!mounted) return;

    if (success) {
      Navigator.of(context).pop(true);
    } else {
      setState(() {
        _isSubmitting = false;
        _error =
            widget.getErrorMessage?.call() ??
            'Gagal mengirim undangan. Silakan coba lagi.';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final bottomInset = MediaQuery.viewInsetsOf(context).bottom;
    final canInvite = _verifiedCashier != null && !_isChecking && !_isSubmitting;

    return SingleChildScrollView(
      padding: EdgeInsets.only(
        left: AppSpacing.screen,
        right: AppSpacing.screen,
        top: AppSpacing.lg,
        bottom: AppSpacing.lg + bottomInset,
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              const Icon(
                Icons.person_add_alt_1_outlined,
                color: AppColors.primary,
                size: 24,
              ),
              const SizedBox(width: AppSpacing.xs),
              Expanded(
                child: Text(
                  'Undang Kasir Baru',
                  style: theme.textTheme.titleMedium?.copyWith(
                    fontWeight: FontWeight.bold,
                    color: AppColors.ink,
                  ),
                ),
              ),
              IconButton(
                icon: const Icon(Icons.close),
                tooltip: 'Tutup',
                onPressed: () => Navigator.of(context).pop(false),
              ),
            ],
          ),
          const SizedBox(height: AppSpacing.xs),
          Text(
            'Masukkan email kasir yang sudah terdaftar, lalu cek ketersediaan akunnya sebelum mengirim undangan.',
            style: theme.textTheme.bodySmall?.copyWith(
              color: AppColors.muted,
            ),
          ),
          const SizedBox(height: AppSpacing.md),
          if (_error != null) ...[
            Container(
              padding: const EdgeInsets.all(AppSpacing.sm),
              decoration: BoxDecoration(
                color: AppColors.error.withValues(alpha: 0.08),
                borderRadius: AppRadius.controlBorder,
                border: Border.all(color: AppColors.error),
              ),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Icon(
                    Icons.error_outline,
                    color: AppColors.error,
                    size: 18,
                  ),
                  const SizedBox(width: AppSpacing.xs),
                  Expanded(
                    child: Text(
                      _error!,
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: AppColors.error,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: AppSpacing.sm),
          ],
          AppTextField(
            label: 'Email Kasir',
            hintText: 'kasir@email.com',
            controller: _emailController,
            keyboardType: TextInputType.emailAddress,
            textInputAction: TextInputAction.search,
            enabled: !_isSubmitting,
            onFieldSubmitted: (_) => _checkEmail(),
            onChanged: (_) {
              if (_error != null || _verifiedCashier != null) {
                setState(() {
                  _error = null;
                  _verifiedCashier = null;
                });
              }
            },
          ),
          const SizedBox(height: AppSpacing.sm),
          OutlinedButton.icon(
            onPressed: (_isChecking || _isSubmitting) ? null : _checkEmail,
            icon: _isChecking
                ? const BrandSpinner(size: 16, color: AppColors.primary)
                : const Icon(Icons.person_search_outlined, size: 18),
            label: Text(_isChecking ? 'Memeriksa Email...' : 'Cek Email Kasir'),
          ),
          if (_verifiedCashier != null) ...[
            const SizedBox(height: AppSpacing.sm),
            Container(
              padding: const EdgeInsets.all(AppSpacing.sm),
              decoration: BoxDecoration(
                color: AppColors.success.withValues(alpha: 0.08),
                borderRadius: AppRadius.controlBorder,
                border: Border.all(color: AppColors.success),
              ),
              child: Row(
                children: [
                  const Icon(
                    Icons.verified_user_outlined,
                    color: AppColors.success,
                    size: 22,
                  ),
                  const SizedBox(width: AppSpacing.sm),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          _verifiedCashier!.name,
                          style: theme.textTheme.titleSmall?.copyWith(
                            fontWeight: FontWeight.bold,
                            color: AppColors.ink,
                          ),
                        ),
                        Text(
                          '${_verifiedCashier!.email} • Akun Kasir ditemukan',
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: AppColors.success,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ],
          const SizedBox(height: AppSpacing.lg),
          PrimaryAction(
            label: 'Kirim Undangan',
            isLoading: _isSubmitting,
            onPressed: canInvite ? _submit : null,
            semanticHint: _verifiedCashier == null
                ? 'Cek email kasir terlebih dahulu sebelum mengirim undangan'
                : null,
          ),
        ],
      ),
    );
  }
}
