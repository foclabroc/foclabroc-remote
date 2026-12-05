import 'package:flutter/material.dart';
import '../models/app_state.dart';
import '../theme/app_theme.dart';

class StatusBadge extends StatelessWidget {
  final ConnectionStatus status;
  const StatusBadge({super.key, required this.status});

  @override
  Widget build(BuildContext context) {
    final (color, icon, label) = switch (status) {
      ConnectionStatus.connected => (
          AppColors.success,
          Icons.link_rounded,
          'Connected'
        ),
      ConnectionStatus.connecting => (
          AppColors.warning,
          Icons.sync_rounded,
          'Connecting...'
        ),
      ConnectionStatus.error => (
          AppColors.danger,
          Icons.link_off_rounded,
          'Error'
        ),
      ConnectionStatus.disconnected => (
          AppColors.textMuted,
          Icons.link_off_rounded,
          'Disconnected'
        ),
    };

    return AnimatedContainer(
      duration: const Duration(milliseconds: 250),
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(30),
        border: Border.all(color: color.withValues(alpha: 0.35)),
        boxShadow: status == ConnectionStatus.connected
            ? [BoxShadow(color: color.withValues(alpha: 0.25), blurRadius: 14)]
            : null,
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          status == ConnectionStatus.connecting
              ? SizedBox(
                  width: 14,
                  height: 14,
                  child: CircularProgressIndicator(
                      strokeWidth: 1.5, color: color),
                )
              : Icon(icon, color: color, size: 14),
          const SizedBox(width: 8),
          Text(label,
              style: TextStyle(
                  color: color, fontSize: 13, fontWeight: FontWeight.w700, letterSpacing: 0.2)),
        ],
      ),
    );
  }
}
