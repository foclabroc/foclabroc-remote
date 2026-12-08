import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../models/app_state.dart';
import '../services/machine_store.dart';
import '../theme/app_theme.dart';

// ═══════════════════════════════════════════════════════════════════════════
// Choix de la machine Batocera affichée hors ligne (bibliothèque, historique,
// images en cache, jeux épinglés…). Chaque machine a ses propres données.
// ═══════════════════════════════════════════════════════════════════════════

String _fmtSize(int b) {
  if (b < 1024 * 1024) return '${(b / 1024).toStringAsFixed(0)} Ko';
  if (b < 1024 * 1024 * 1024) return '${(b / (1024 * 1024)).toStringAsFixed(1)} Mo';
  return '${(b / (1024 * 1024 * 1024)).toStringAsFixed(2)} Go';
}

String _fmtSeen(DateTime d) {
  String two(int v) => v.toString().padLeft(2, '0');
  return '${two(d.day)}/${two(d.month)}/${d.year} ${two(d.hour)}:${two(d.minute)}';
}

/// Ouvre la liste des machines connues ; renvoie true si la machine a changé.
Future<bool> showMachinePicker(BuildContext context) async {
  final machines = await MachineStore.machines();
  if (!context.mounted) return false;
  final sizes = <String, int>{for (final m in machines) m.id: await MachineStore.sizeOf(m.id)};
  if (!context.mounted) return false;
  final picked = await showModalBottomSheet<String>(
    context: context,
    backgroundColor: AppColors.surface,
    isScrollControlled: true,
    shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(20))),
    builder: (ctx) => SafeArea(
      child: ConstrainedBox(
        constraints: BoxConstraints(maxHeight: MediaQuery.of(ctx).size.height * 0.7),
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
          const Padding(
            padding: EdgeInsets.fromLTRB(20, 18, 20, 4),
            child: Text('Machine affichée hors ligne',
                style: TextStyle(color: AppColors.text, fontSize: 17, fontWeight: FontWeight.w800)),
          ),
          const Padding(
            padding: EdgeInsets.fromLTRB(20, 0, 20, 10),
            child: Text('Chaque Batocera garde sa propre bibliothèque, son historique et ses images.',
                style: TextStyle(color: Colors.white54, fontSize: 12)),
          ),
          if (machines.isEmpty)
            const Padding(
              padding: EdgeInsets.fromLTRB(20, 10, 20, 24),
              child: Text('Aucune machine enregistrée : connecte-toi une fois à Batocera.',
                  style: TextStyle(color: Colors.white54, fontSize: 13)),
            )
          else
            Flexible(
              child: ListView(shrinkWrap: true, padding: const EdgeInsets.fromLTRB(12, 0, 12, 16), children: [
                for (final m in machines)
                  _MachineTile(
                    machine: m,
                    size: sizes[m.id] ?? 0,
                    active: m.id == MachineStore.activeId,
                    onTap: () => Navigator.pop(ctx, m.id),
                  ),
              ]),
            ),
        ]),
      ),
    ),
  );
  if (picked == null || picked == MachineStore.activeId || !context.mounted) return false;
  await context.read<AppState>().selectOfflineMachine(picked);
  return true;
}

class _MachineTile extends StatelessWidget {
  final MachineInfo machine;
  final int size;
  final bool active;
  final VoidCallback onTap;
  const _MachineTile({required this.machine, required this.size, required this.active, required this.onTap});

  @override
  Widget build(BuildContext context) {
    final accent = active ? AppColors.accent : Colors.white38;
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Material(
        color: active ? AppColors.accent.withValues(alpha: 0.10) : Colors.white.withValues(alpha: 0.04),
        borderRadius: BorderRadius.circular(14),
        child: InkWell(
          borderRadius: BorderRadius.circular(14),
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
            child: Row(children: [
              Icon(Icons.dns_rounded, color: accent, size: 22),
              const SizedBox(width: 12),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(machine.label,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(color: AppColors.text, fontSize: 14, fontWeight: FontWeight.w700)),
                  const SizedBox(height: 2),
                  Text(
                    [
                      if (machine.name.isNotEmpty) machine.host,
                      'Vue le ${_fmtSeen(machine.lastSeen)}',
                      _fmtSize(size),
                    ].join(' · '),
                    maxLines: 2,
                    style: const TextStyle(color: Colors.white54, fontSize: 11.5),
                  ),
                ]),
              ),
              if (active) const Icon(Icons.check_circle_rounded, color: AppColors.accent, size: 20),
            ]),
          ),
        ),
      ),
    );
  }
}

/// Puce « machine affichée » pour les écrans hors ligne : touche = changer.
class OfflineMachineChip extends StatelessWidget {
  const OfflineMachineChip({super.key});

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<String>(
      valueListenable: MachineStore.active,
      builder: (context, id, _) => FutureBuilder<List<MachineInfo>>(
        future: MachineStore.machines(),
        builder: (context, snap) {
          final list = snap.data ?? const <MachineInfo>[];
          if (list.isEmpty) return const SizedBox.shrink();
          final cur = list.where((m) => m.id == id).toList();
          final label = cur.isEmpty ? 'Choisir la machine' : cur.first.label;
          return InkWell(
            borderRadius: BorderRadius.circular(20),
            onTap: () => showMachinePicker(context),
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
              decoration: BoxDecoration(
                color: AppColors.warning.withValues(alpha: 0.14),
                borderRadius: BorderRadius.circular(20),
                border: Border.all(color: AppColors.warning.withValues(alpha: 0.35)),
              ),
              child: Row(mainAxisSize: MainAxisSize.min, children: [
                const Icon(Icons.dns_rounded, color: AppColors.warning, size: 14),
                const SizedBox(width: 6),
                ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 160),
                  child: Text(label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(color: AppColors.warning, fontSize: 11.5, fontWeight: FontWeight.w700)),
                ),
                if (list.length > 1) ...[
                  const SizedBox(width: 4),
                  const Icon(Icons.swap_horiz_rounded, color: AppColors.warning, size: 15),
                ],
              ]),
            ),
          );
        },
      ),
    );
  }
}
