import 'dart:typed_data';
import 'dart:ui' as ui;
import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart' show Ticker;
import '../services/ui_prefs.dart';
import '../theme/app_theme.dart';

// ═══════════════════════════════════════════════════════════════════════════
// UI kit (v3.30) : briques visuelles communes à tous les onglets.
// Purement cosmétique, aucun texte : identique en FR et en EN.
// ═══════════════════════════════════════════════════════════════════════════

/// Couleurs d'accent des outils (en plus de AppColors).
class UiColors {
  UiColors._();
  static const info = Color(0xFF4FA3FF);
  static const purple = Color(0xFFC084FC);
  static const cyan = Color(0xFF22D3EE);
  static const countText = Color(0xFFCFE6FF);
}

/// En-tête d'onglet : laisse la place au bouton menu (posé par HomeScreen),
/// titre + sous-titre, actions en boutons carrés à droite.
class TabHeader extends StatelessWidget {
  final String title;
  final String? subtitle;
  final List<Widget> actions;
  final Widget? leading;
  const TabHeader({super.key, required this.title, this.subtitle, this.actions = const [], this.leading});

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(64, 10, 16, 10),
      child: Row(children: [
        if (leading != null) ...[leading!, const SizedBox(width: 12)],
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
            FittedBox(
              fit: BoxFit.scaleDown,
              alignment: Alignment.centerLeft,
              child: Text(title,
                  style: const TextStyle(color: AppColors.text, fontSize: 22, fontWeight: FontWeight.w800, letterSpacing: -0.3)),
            ),
            if (subtitle != null && subtitle!.isNotEmpty)
              Text(subtitle!,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(color: AppColors.textMuted, fontSize: 12)),
          ]),
        ),
        for (final a in actions) ...[const SizedBox(width: 8), a],
      ]),
    );
  }
}

/// Bouton carré de l'en-tête (38×38).
class HeaderIconButton extends StatelessWidget {
  final IconData icon;
  final VoidCallback? onTap;
  final String? tooltip;
  final Color? color;
  final bool busy;
  const HeaderIconButton({super.key, required this.icon, this.onTap, this.tooltip, this.color, this.busy = false});

  @override
  Widget build(BuildContext context) {
    final enabled = onTap != null && !busy;
    final btn = Material(
      color: AppColors.surface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(12),
        side: const BorderSide(color: AppColors.border),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: enabled ? onTap : null,
        child: SizedBox(
          width: 38,
          height: 38,
          child: Center(
            child: busy
                ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2, color: AppColors.textSecondary))
                : Icon(icon, size: 20, color: enabled ? (color ?? AppColors.textSecondary) : AppColors.textMuted.withValues(alpha: 0.5)),
          ),
        ),
      ),
    );
    return tooltip == null ? btn : Tooltip(message: tooltip!, child: btn);
  }
}

/// Titre de section en petites majuscules grises.
class SectionLabel extends StatelessWidget {
  final String label;
  final IconData? icon;
  final Widget? trailing;
  final EdgeInsetsGeometry padding;
  const SectionLabel(this.label, {super.key, this.icon, this.trailing, this.padding = const EdgeInsets.fromLTRB(2, 18, 2, 10)});

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: padding,
      child: Row(children: [
        if (icon != null) ...[Icon(icon, size: 15, color: AppColors.textMuted), const SizedBox(width: 6)],
        Expanded(
          child: Text(label.toUpperCase(),
              style: const TextStyle(color: AppColors.textMuted, fontSize: 11, fontWeight: FontWeight.w700, letterSpacing: 1.2)),
        ),
        if (trailing != null) trailing!,
      ]),
    );
  }
}

/// Lien texte à droite d'une section (« Tout voir », « Vider »…).
class SectionAction extends StatelessWidget {
  final String label;
  final VoidCallback? onTap;
  const SectionAction(this.label, {super.key, this.onTap});

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      behavior: HitTestBehavior.opaque,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 2, vertical: 2),
        child: Text(label,
            style: const TextStyle(color: AppColors.textSecondary, fontSize: 12, fontWeight: FontWeight.w600)),
      ),
    );
  }
}

/// Carte de base (surface, bordure fine, coins 18), teinte optionnelle.
class UiCard extends StatelessWidget {
  final Widget child;
  final EdgeInsetsGeometry padding;
  final EdgeInsetsGeometry margin;
  final Color? tint;
  final Color? borderColor;
  final VoidCallback? onTap;
  final VoidCallback? onLongPress;
  final double radius;
  const UiCard({
    super.key,
    required this.child,
    this.padding = const EdgeInsets.all(16),
    this.margin = EdgeInsets.zero,
    this.tint,
    this.borderColor,
    this.onTap,
    this.onLongPress,
    this.radius = 18,
  });

  @override
  Widget build(BuildContext context) {
    final deco = BoxDecoration(
      color: AppColors.surface,
      gradient: tint == null
          ? null
          : LinearGradient(
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
              colors: [
                Color.alphaBlend(tint!.withValues(alpha: 0.16), AppColors.surface),
                AppColors.surface,
              ],
              stops: const [0.0, 0.7],
            ),
      borderRadius: BorderRadius.circular(radius),
      border: Border.all(color: borderColor ?? (tint != null ? tint!.withValues(alpha: 0.25) : AppColors.border)),
    );
    final content = Padding(padding: padding, child: child);
    return Padding(
      padding: margin,
      child: Material(
        color: Colors.transparent,
        child: Ink(
          decoration: deco,
          child: onTap == null && onLongPress == null
              ? content
              : InkWell(
                  onTap: onTap,
                  onLongPress: onLongPress,
                  borderRadius: BorderRadius.circular(radius),
                  child: content,
                ),
        ),
      ),
    );
  }
}

/// Carré d'icône coloré.
class IconTile extends StatelessWidget {
  final IconData icon;
  final Color color;
  final double size;
  final double radius;
  final double iconSize;
  final Color? background;
  const IconTile(this.icon, this.color, {super.key, this.size = 42, this.radius = 13, this.iconSize = 22, this.background});

  @override
  Widget build(BuildContext context) {
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        color: background ?? color.withValues(alpha: 0.16),
        borderRadius: BorderRadius.circular(radius),
      ),
      child: Icon(icon, color: color, size: iconSize),
    );
  }
}

/// Tuile verticale : icône colorée + libellé (grilles d'actions).
class ActionTile extends StatelessWidget {
  final IconData icon;
  final String label;
  final Color color;
  final VoidCallback? onTap;
  final bool compact;
  final bool busy;
  const ActionTile({super.key, required this.icon, required this.label, required this.color, this.onTap, this.compact = false, this.busy = false});

  @override
  Widget build(BuildContext context) {
    final enabled = onTap != null && !busy;
    final c = enabled ? color : AppColors.textMuted;
    return Opacity(
      opacity: enabled ? 1 : 0.5,
      child: UiCard(
        radius: compact ? 14 : 18,
        padding: EdgeInsets.symmetric(vertical: compact ? 9 : 12, horizontal: 6),
        onTap: enabled ? onTap : null,
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          busy
              ? SizedBox(
                  width: compact ? 30 : 38,
                  height: compact ? 30 : 38,
                  child: Center(child: SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2, color: color))))
              : IconTile(icon, c, size: compact ? 30 : 38, radius: compact ? 10 : 12, iconSize: compact ? 17 : 20),
          SizedBox(height: compact ? 5 : 6),
          Text(label,
              textAlign: TextAlign.center,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(color: AppColors.text, fontSize: compact ? 12 : 11.5, fontWeight: compact ? FontWeight.w700 : FontWeight.w600)),
        ]),
      ),
    );
  }
}

/// Ligne : icône colorée + titre + sous-titre + élément à droite.
class RowTile extends StatelessWidget {
  final IconData icon;
  final Color color;
  final String title;
  final String? subtitle;
  final Widget? trailing;
  final Widget? badge;
  final VoidCallback? onTap;
  final double iconSize;
  final bool dense;
  final bool monoTitle;
  const RowTile({
    super.key,
    required this.icon,
    required this.color,
    required this.title,
    this.subtitle,
    this.trailing,
    this.badge,
    this.onTap,
    this.iconSize = 42,
    this.dense = false,
    this.monoTitle = false,
  });

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(14),
      child: Padding(
        padding: EdgeInsets.symmetric(horizontal: 12, vertical: dense ? 9 : 11),
        child: Row(children: [
          IconTile(icon, color, size: iconSize, radius: iconSize * 0.3, iconSize: iconSize * 0.52),
          const SizedBox(width: 12),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Row(children: [
                Flexible(
                  child: Text(title,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                          color: AppColors.text,
                          fontSize: monoTitle ? 12.5 : 14,
                          fontWeight: monoTitle ? FontWeight.w500 : FontWeight.w700,
                          fontFamily: monoTitle ? 'monospace' : null)),
                ),
                if (badge != null) ...[const SizedBox(width: 6), badge!],
              ]),
              if (subtitle != null && subtitle!.isNotEmpty) ...[
                const SizedBox(height: 2),
                Text(subtitle!,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(color: AppColors.textSecondary, fontSize: 12, height: 1.3)),
              ],
            ]),
          ),
          if (trailing != null) ...[const SizedBox(width: 8), trailing!]
          else if (onTap != null) const Icon(Icons.chevron_right_rounded, color: AppColors.textMuted),
        ]),
      ),
    );
  }
}

/// Carte contenant une liste de lignes séparées par un trait fin.
class GroupCard extends StatelessWidget {
  final List<Widget> children;
  const GroupCard({super.key, required this.children});

  @override
  Widget build(BuildContext context) {
    final items = <Widget>[];
    for (var i = 0; i < children.length; i++) {
      if (i > 0) items.add(const Divider(height: 1, thickness: 1, color: AppColors.border, indent: 12, endIndent: 12));
      items.add(children[i]);
    }
    return UiCard(padding: const EdgeInsets.all(4), child: Column(children: items));
  }
}

/// Pastille d'info.
class InfoChip extends StatelessWidget {
  final IconData? icon;
  final String label;
  final Color? color;
  final Color? background;
  final VoidCallback? onTap;
  final bool selected;
  const InfoChip({super.key, this.icon, required this.label, this.color, this.background, this.onTap, this.selected = false});

  @override
  Widget build(BuildContext context) {
    final fg = selected ? Colors.white : (color ?? AppColors.textSecondary);
    final chip = Container(
      height: 28,
      padding: const EdgeInsets.symmetric(horizontal: 10),
      decoration: BoxDecoration(
        color: selected ? AppColors.accent : (background ?? Colors.white.withValues(alpha: 0.06)),
        borderRadius: BorderRadius.circular(14),
      ),
      child: Row(mainAxisSize: MainAxisSize.min, children: [
        if (icon != null) ...[Icon(icon, size: 14, color: fg), const SizedBox(width: 5)],
        Text(label, style: TextStyle(color: fg, fontSize: 11.5, fontWeight: FontWeight.w600)),
      ]),
    );
    if (onTap == null) return chip;
    return GestureDetector(onTap: onTap, behavior: HitTestBehavior.opaque, child: chip);
  }
}

/// Pastille « état » avec point coloré.
class StatusPill extends StatelessWidget {
  final String label;
  final Color color;
  const StatusPill({super.key, required this.label, required this.color});

  @override
  Widget build(BuildContext context) {
    return Container(
      height: 26,
      padding: const EdgeInsets.symmetric(horizontal: 10),
      decoration: BoxDecoration(color: color.withValues(alpha: 0.12), borderRadius: BorderRadius.circular(13)),
      child: Row(mainAxisSize: MainAxisSize.min, children: [
        Container(width: 7, height: 7, decoration: BoxDecoration(color: color, shape: BoxShape.circle)),
        const SizedBox(width: 6),
        Text(label, style: TextStyle(color: color, fontSize: 11.5, fontWeight: FontWeight.w700)),
      ]),
    );
  }
}

/// Sélecteur à boutons (remplace les menus déroulants).
class SegmentedPills<T> extends StatelessWidget {
  final List<(T, String, IconData?)> options;
  final T selected;
  final ValueChanged<T>? onChanged;
  final bool deep;
  const SegmentedPills({super.key, required this.options, required this.selected, this.onChanged, this.deep = false});

  @override
  Widget build(BuildContext context) {
    final enabled = onChanged != null;
    return Opacity(
      opacity: enabled ? 1 : 0.5,
      child: Container(
        padding: const EdgeInsets.all(4),
        decoration: BoxDecoration(
          color: deep ? AppColors.bgDeep : AppColors.surface,
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: AppColors.border),
        ),
        child: Row(children: [
          for (final o in options)
            Expanded(
              child: GestureDetector(
                onTap: enabled ? () => onChanged!(o.$1) : null,
                behavior: HitTestBehavior.opaque,
                child: AnimatedContainer(
                  duration: const Duration(milliseconds: 180),
                  height: 36,
                  margin: const EdgeInsets.symmetric(horizontal: 2),
                  decoration: BoxDecoration(
                    color: o.$1 == selected ? AppColors.accent : Colors.transparent,
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Row(mainAxisAlignment: MainAxisAlignment.center, children: [
                    if (o.$3 != null) ...[
                      Icon(o.$3, size: 16, color: o.$1 == selected ? Colors.white : AppColors.textSecondary),
                      const SizedBox(width: 5),
                    ],
                    Flexible(
                      child: Text(o.$2,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                              color: o.$1 == selected ? Colors.white : AppColors.textSecondary,
                              fontSize: 13,
                              fontWeight: FontWeight.w600)),
                    ),
                  ]),
                ),
              ),
            ),
        ]),
      ),
    );
  }
}

/// Ligne de stat avec barre de progression.
class StatBar extends StatelessWidget {
  final IconData icon;
  final String label;
  final String value;
  final double ratio;
  final Color color;
  const StatBar({super.key, required this.icon, required this.label, required this.value, required this.ratio, required this.color});

  @override
  Widget build(BuildContext context) {
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Row(children: [
        Icon(icon, size: 16, color: AppColors.textSecondary),
        const SizedBox(width: 6),
        Expanded(child: Text(label, style: const TextStyle(color: AppColors.textSecondary, fontSize: 12.5))),
        Text(value, style: const TextStyle(color: AppColors.text, fontSize: 13, fontWeight: FontWeight.w700)),
      ]),
      const SizedBox(height: 6),
      ClipRRect(
        borderRadius: BorderRadius.circular(3),
        child: LinearProgressIndicator(
          value: ratio.clamp(0.0, 1.0),
          minHeight: 6,
          color: color,
          backgroundColor: Colors.white.withValues(alpha: 0.08),
        ),
      ),
    ]);
  }
}

/// Petite case chiffre (tableaux de bord).
class MiniStat extends StatelessWidget {
  final String label;
  final String value;
  final String? sub;
  final bool dark;
  final VoidCallback? onTap;
  final bool active;
  const MiniStat({super.key, required this.label, required this.value, this.sub, this.dark = false, this.onTap, this.active = false});

  @override
  Widget build(BuildContext context) {
    final child = Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
      Row(children: [
        Expanded(
          child: Text(label, maxLines: 1, overflow: TextOverflow.ellipsis,
              style: TextStyle(color: active ? AppColors.accent : AppColors.textMuted, fontSize: 11)),
        ),
        if (onTap != null)
          Icon(Icons.unfold_more_rounded, size: 13, color: active ? AppColors.accent : AppColors.textMuted),
      ]),
      const SizedBox(height: 2),
      // Réduit le texte s'il est trop long au lieu de le couper
      FittedBox(
        fit: BoxFit.scaleDown,
        alignment: Alignment.centerLeft,
        child: Text(value,
            maxLines: 1,
            style: TextStyle(color: AppColors.text, fontSize: dark ? 13 : 16, fontWeight: FontWeight.w800)),
      ),
      if (sub != null) Text(sub!, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(color: AppColors.textMuted, fontSize: 11)),
    ]);
    if (dark) {
      return Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 9),
        decoration: BoxDecoration(color: Colors.black.withValues(alpha: 0.25), borderRadius: BorderRadius.circular(12)),
        child: child,
      );
    }
    return UiCard(
      padding: const EdgeInsets.all(12),
      onTap: onTap,
      borderColor: active ? AppColors.accent.withValues(alpha: 0.6) : null,
      child: child,
    );
  }
}

/// Bouton de lecture compact (listes de jeux).
class PlayButton extends StatelessWidget {
  final VoidCallback? onTap;
  final double size;
  const PlayButton({super.key, this.onTap, this.size = 34});

  @override
  Widget build(BuildContext context) {
    final on = onTap != null;
    final c = on ? AppColors.accent : Colors.white24;
    return GestureDetector(
      onTap: onTap,
      behavior: HitTestBehavior.opaque,
      child: Container(
        width: size,
        height: size,
        decoration: BoxDecoration(color: c.withValues(alpha: 0.15), borderRadius: BorderRadius.circular(size * 0.32)),
        child: Icon(Icons.play_arrow_rounded, color: c, size: size * 0.6),
      ),
    );
  }
}

/// Interrupteur compact (style iOS-like, aux couleurs de l'appli).
class UiSwitchRow extends StatelessWidget {
  final String label;
  final bool value;
  final ValueChanged<bool>? onChanged;
  const UiSwitchRow({super.key, required this.label, required this.value, this.onChanged});

  @override
  Widget build(BuildContext context) {
    return Row(children: [
      Expanded(child: Text(label, style: const TextStyle(color: AppColors.textSecondary, fontSize: 13))),
      Switch(
        value: value,
        onChanged: onChanged,
        activeThumbColor: Colors.white,
        activeTrackColor: AppColors.accent,
        inactiveThumbColor: const Color(0xFFBBBBBB),
        inactiveTrackColor: Colors.white.withValues(alpha: 0.12),
        materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
      ),
    ]);
  }
}

/// Couleur associée à un système (fond teinté des tuiles de la Bibliothèque).
Color systemTint(String name) {
  const known = <String, int>{
    'nes': 0xFFC92A2A, 'famicom': 0xFFC92A2A, 'fds': 0xFFC92A2A,
    'snes': 0xFF5F3DC4, 'sfc': 0xFF5F3DC4, 'satellaview': 0xFF5F3DC4,
    'n64': 0xFF2B8A3E, 'gamecube': 0xFF5C3D99, 'wii': 0xFF4DABF7, 'wiiu': 0xFF1C7ED6, 'switch': 0xFFE03131,
    'gb': 0xFF7A8B3A, 'gbc': 0xFF9C36B5, 'gba': 0xFF3B5BDB, 'nds': 0xFF868E96, '3ds': 0xFFC92A2A,
    'megadrive': 0xFF1864AB, 'genesis': 0xFF1864AB, 'mastersystem': 0xFF0B7285, 'gamegear': 0xFF343A40,
    'segacd': 0xFF1864AB, 'sega32x': 0xFFC2255C, 'saturn': 0xFF495057, 'dreamcast': 0xFFE8590C,
    'psx': 0xFF495057, 'ps2': 0xFF1C3D6E, 'ps3': 0xFF212529, 'psp': 0xFF343A40, 'psvita': 0xFF1971C2,
    'arcade': 0xFFE67700, 'mame': 0xFFE67700, 'fbneo': 0xFFE67700, 'neogeo': 0xFFC92A2A, 'naomi': 0xFFF08C00,
    'pcengine': 0xFFE8590C, 'atari2600': 0xFF8B5A2B, 'atari7800': 0xFF8B5A2B, 'lynx': 0xFFF59F00,
    'dos': 0xFF2F9E44, 'windows': 0xFF1C7ED6, 'ports': 0xFF0CA678, 'scummvm': 0xFF2B8A3E, 'amiga500': 0xFFC92A2A,
    'c64': 0xFF5C7CFA, 'msx1': 0xFF3BC9DB, 'msx2': 0xFF3BC9DB, 'amstradcpc': 0xFFE03131, 'zxspectrum': 0xFF364FC7,
  };
  final v = known[name.toLowerCase()];
  if (v != null) return Color(v);
  // Couleur stable dérivée du nom
  var h = 0;
  for (final c in name.codeUnits) {
    h = (h * 31 + c) & 0x7fffffff;
  }
  return HSLColor.fromAHSL(1, (h % 360).toDouble(), 0.45, 0.40).toColor();
}

// ─── Fond « ambiance » ─────────────────────────────────────────────────────

/// Fond flouté tiré de l'image d'un jeu (jaquette ou screenshot), assombri
/// vers le bas pour garder le texte lisible. Image décodée en tout petit
/// puis agrandie avec lissage : quasi gratuit à l'affichage.
class AmbientBackdrop extends StatelessWidget {
  final Uint8List? image;
  final Widget child;
  final double opacity;
  const AmbientBackdrop({super.key, required this.image, required this.child, this.opacity = 0.55});

  @override
  Widget build(BuildContext context) {
    // Option « Fond ambiance » (Paramètres) : désactivée → fond uni
    return ValueListenableBuilder<bool>(
      valueListenable: UiPrefs.ambient,
      builder: (context, on, _) => on ? _build() : child,
    );
  }

  Widget _build() {
    final img = image;
    return Stack(children: [
      Positioned.fill(
        child: RepaintBoundary(
          child: AnimatedSwitcher(
            duration: const Duration(milliseconds: 600),
            child: img == null || img.length < 100
                ? const SizedBox.expand(key: ValueKey('none'))
                : SizedBox.expand(
                    key: ValueKey(img.length ^ img.hashCode),
                    // Image décodée en minuscule puis agrandie avec lissage : rendu
                    // flou sans filtre de flou (qui était recalculé à chaque image
                    // affichée pendant le défilement et faisait ramer)
                    child: Opacity(
                      opacity: opacity,
                      child: Image.memory(img,
                          fit: BoxFit.cover,
                          cacheWidth: 20,
                          filterQuality: FilterQuality.high,
                          gaplessPlayback: true,
                          errorBuilder: (_, __, ___) => const SizedBox.shrink()),
                    ),
                  ),
          ),
        ),
      ),
      const Positioned.fill(
        child: IgnorePointer(
          child: DecoratedBox(
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: [Color(0x66000000), Color(0xCC0B0D12), AppColors.bg],
                stops: [0.0, 0.55, 1.0],
              ),
            ),
          ),
        ),
      ),
      child,
    ]);
  }
}

/// Couleur dominante (moyenne saturée) d'une image, mise en cache.
class AmbientColor {
  AmbientColor._();
  static final Map<int, Color?> _cache = {};

  static Future<Color?> of(Uint8List? bytes) async {
    if (bytes == null || bytes.length < 100) return null;
    final key = bytes.length ^ bytes.hashCode;
    if (_cache.containsKey(key)) return _cache[key];
    Color? c;
    try {
      final codec = await ui.instantiateImageCodec(bytes, targetWidth: 12, targetHeight: 12);
      final frame = await codec.getNextFrame();
      final data = await frame.image.toByteData(format: ui.ImageByteFormat.rawRgba);
      frame.image.dispose();
      if (data != null) {
        var r = 0, g = 0, b = 0, n = 0;
        for (var i = 0; i + 3 < data.lengthInBytes; i += 4) {
          final pr = data.getUint8(i), pg = data.getUint8(i + 1), pb = data.getUint8(i + 2), pa = data.getUint8(i + 3);
          if (pa < 128) continue;
          final mx = [pr, pg, pb].reduce((a, b) => a > b ? a : b);
          final mn = [pr, pg, pb].reduce((a, b) => a < b ? a : b);
          // Ignore les pixels presque gris / noirs / blancs
          if (mx < 40 || mx - mn < 25) continue;
          r += pr; g += pg; b += pb; n++;
        }
        if (n > 0) {
          final hsl = HSLColor.fromColor(Color.fromARGB(255, r ~/ n, g ~/ n, b ~/ n));
          c = hsl.withSaturation((hsl.saturation * 1.3).clamp(0.35, 0.9)).withLightness(hsl.lightness.clamp(0.45, 0.62)).toColor();
        }
      }
    } catch (_) {}
    if (_cache.length > 64) _cache.clear();
    _cache[key] = c;
    return c;
  }
}

// ─── Chargements « fantômes » ──────────────────────────────────────────────

/// Pulsation commune à tous les chargements « fantômes » : UNE seule horloge
/// pour toute l'appli (et seulement tant qu'un fantôme est affiché), au lieu
/// d'une animation + d'un masque par élément, qui faisaient ramer.
class SkeletonPulse {
  SkeletonPulse._();
  static final ValueNotifier<double> value = _PulseNotifier();
}

class _PulseNotifier extends ValueNotifier<double> {
  Ticker? _ticker;
  int _listeners = 0;

  _PulseNotifier() : super(0) {
    // Option « Chargements animés » (Paramètres) : coupée → formes fixes
    UiPrefs.animatedLoading.addListener(_sync);
  }

  void _sync() {
    if (!UiPrefs.animatedLoading.value) {
      _ticker?.stop();
      value = 0; // reflet hors des formes : gris uni
    } else if (_listeners > 0) {
      _start();
    }
  }

  void _start() {
    _ticker ??= Ticker((elapsed) {
      // phase de 0 à 1 en 1,3 s (le reflet traverse les formes grises)
      value = (elapsed.inMilliseconds % 1300) / 1300;
    });
    if (!_ticker!.isActive) _ticker!.start();
  }

  @override
  void addListener(VoidCallback listener) {
    super.addListener(listener);
    if (_listeners++ == 0 && UiPrefs.animatedLoading.value) {
      _start();
    }
  }

  @override
  void removeListener(VoidCallback listener) {
    super.removeListener(listener);
    if (--_listeners <= 0) {
      _listeners = 0;
      _ticker?.stop();
    }
  }
}

/// Fait « respirer » ses enfants (formes grises de chargement).
class Shimmer extends StatelessWidget {
  final Widget child;
  const Shimmer({super.key, required this.child});

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<double>(
      valueListenable: SkeletonPulse.value,
      child: child,
      builder: (_, v, c) => Opacity(opacity: 0.6 + 0.4 * (0.5 - 0.5 * math.cos(v * 2 * math.pi)), child: c),
    );
  }
}

/// Dégradé « reflet » qui traverse une forme grise selon la phase [t] (0 → 1).
/// Toutes les formes partagent la même phase : le reflet balaie l'écran d'un
/// seul mouvement, sans masque ni calque coûteux.
LinearGradient skeletonSweep(double t, {double base = 0.06, double shine = 0.17}) {
  final x = -2.2 + 4.4 * t;
  final b = Colors.white.withValues(alpha: base);
  final h = Colors.white.withValues(alpha: shine);
  return LinearGradient(
    begin: Alignment(x - 1.1, -0.3),
    end: Alignment(x + 1.1, 0.3),
    colors: [b, b, h, b, b],
    stops: const [0, 0.38, 0.5, 0.62, 1],
  );
}

/// Forme grise de chargement (animée).
class SkeletonBox extends StatelessWidget {
  final double? width;
  final double height;
  final double radius;
  const SkeletonBox({super.key, this.width, this.height = 12, this.radius = 6});

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<double>(
      valueListenable: SkeletonPulse.value,
      builder: (_, v, __) => Container(
        width: width,
        height: height,
        decoration: BoxDecoration(
          gradient: skeletonSweep(v),
          borderRadius: BorderRadius.circular(radius),
        ),
      ),
    );
  }
}

/// Liste fantôme : lignes avec vignette, titre et sous-titre.
class SkeletonList extends StatelessWidget {
  final int count;
  final bool leading;
  final EdgeInsets padding;
  const SkeletonList({super.key, this.count = 8, this.leading = true, this.padding = const EdgeInsets.fromLTRB(14, 4, 14, 24)});

  @override
  Widget build(BuildContext context) {
    return ListView.builder(
        physics: const NeverScrollableScrollPhysics(),
        padding: padding,
        itemCount: count,
        itemBuilder: (_, i) {
          final w = 0.45 + ((i * 37) % 40) / 100;
          return Container(
            margin: const EdgeInsets.symmetric(vertical: 4),
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
            decoration: BoxDecoration(
              color: AppColors.surface,
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: AppColors.border),
            ),
            child: Row(children: [
              if (leading) ...[const SkeletonBox(width: 44, height: 36, radius: 8), const SizedBox(width: 12)],
              Expanded(
                child: LayoutBuilder(
                  builder: (_, c) => Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    SkeletonBox(width: c.maxWidth * w, height: 13),
                    const SizedBox(height: 8),
                    SkeletonBox(width: c.maxWidth * (w * 0.55), height: 10),
                  ]),
                ),
              ),
            ]),
          );
        },
      );
  }
}

/// Grille fantôme (tuiles de systèmes, captures…).
class SkeletonGrid extends StatelessWidget {
  final int count;
  final int crossAxisCount;
  final double childAspectRatio;
  final EdgeInsets padding;
  const SkeletonGrid({
    super.key,
    this.count = 12,
    this.crossAxisCount = 3,
    this.childAspectRatio = 1.05,
    this.padding = const EdgeInsets.fromLTRB(16, 4, 16, 24),
  });

  @override
  Widget build(BuildContext context) {
    return GridView.builder(
        physics: const NeverScrollableScrollPhysics(),
        padding: padding,
        gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
          crossAxisCount: crossAxisCount,
          childAspectRatio: childAspectRatio,
          crossAxisSpacing: 10,
          mainAxisSpacing: 10,
        ),
        itemCount: count,
        itemBuilder: (_, __) => Container(
          decoration: BoxDecoration(
            color: AppColors.surface,
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: AppColors.border),
          ),
          padding: const EdgeInsets.all(12),
          child: const Column(mainAxisAlignment: MainAxisAlignment.center, children: [
            Expanded(child: SkeletonBox(height: double.infinity, radius: 8)),
            SizedBox(height: 10),
            SkeletonBox(width: 48, height: 9),
          ]),
        ),
      );
  }
}

/// Aperçu fantôme d'une vidéo (cadre 16:9 avec bouton lecture).
class SkeletonVideo extends StatelessWidget {
  final double width;
  const SkeletonVideo({super.key, this.width = 240});

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<double>(
      valueListenable: SkeletonPulse.value,
      builder: (_, v, __) => Container(
        width: width,
        height: width * 9 / 16,
        decoration: BoxDecoration(
          gradient: skeletonSweep(v, base: 0.05, shine: 0.15),
          borderRadius: BorderRadius.circular(12),
        ),
        alignment: Alignment.center,
        child: Icon(Icons.play_circle_outline_rounded, size: width / 5, color: Colors.white.withValues(alpha: 0.16)),
      ),
    );
  }
}

/// Aperçu fantôme d'un document (page avec lignes de texte).
class SkeletonDocument extends StatelessWidget {
  final double width;
  const SkeletonDocument({super.key, this.width = 150});

  @override
  Widget build(BuildContext context) {
    final lines = [1.0, 0.92, 0.97, 0.6, 0.0, 0.95, 0.88, 0.93, 0.7, 0.0, 0.9, 0.5];
    return Container(
        width: width,
        height: width * 1.38,
        padding: EdgeInsets.all(width * 0.1),
        decoration: BoxDecoration(
          color: Colors.white.withValues(alpha: 0.04),
          borderRadius: BorderRadius.circular(8),
        ),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          SkeletonBox(width: width * 0.5, height: width * 0.07, radius: 3),
          SizedBox(height: width * 0.08),
          for (final l in lines)
            Padding(
              padding: EdgeInsets.only(bottom: width * 0.045),
              child: l == 0
                  ? SizedBox(height: width * 0.03)
                  : SkeletonBox(width: width * 0.8 * l, height: width * 0.035, radius: 2),
            ),
        ]),
      );
  }
}

/// Fenêtre de chargement d'un média : aperçu fantôme + libellé.
class SkeletonLoadingCard extends StatelessWidget {
  final bool document;
  final String label;
  const SkeletonLoadingCard({super.key, required this.label, this.document = false});

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Card(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(22, 22, 22, 16),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            document ? const SkeletonDocument() : const SkeletonVideo(),
            const SizedBox(height: 14),
            Text(label, style: const TextStyle(fontSize: 12.5, color: Colors.white70)),
          ]),
        ),
      ),
    );
  }
}
