import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

// ═══════════════════════════════════════════════════════════════════════════
// Options d'affichage (onglet Paramètres). Chargées au démarrage, appliquées
// en direct par les écrans qui écoutent ces ValueNotifier.
// Aucun texte affiché ici : identique en FR et en EN.
// ═══════════════════════════════════════════════════════════════════════════

class UiPrefs {
  UiPrefs._();

  /// Image du jeu floutée en fond (fiche d'un jeu, Jeu en cours).
  static final ambient = ValueNotifier<bool>(true);

  /// Contour lumineux aux couleurs du jeu (Jeu en cours).
  static final glow = ValueNotifier<bool>(true);

  /// Balayer gauche / droite sur la fiche = jeu suivant / précédent.
  static final swipe = ValueNotifier<bool>(true);

  /// Reflet animé sur les formes grises de chargement.
  static final animatedLoading = ValueNotifier<bool>(true);
  // Stay connected in the background (Android service with a notification)
  static final backgroundConnection = ValueNotifier<bool>(true);

  /// Taille du texte des descriptions (fiche d'un jeu).
  static final descSize = ValueNotifier<double>(12);
  static const descSizes = [12.0, 14.0, 16.0, 18.0];

  static Future<void> setDescSize(double v) async {
    descSize.value = v;
    try {
      final p = await SharedPreferences.getInstance();
      await p.setDouble('ui_desc_size', v);
    } catch (_) {}
  }

  /// Couleur d'accent (valeur ARGB), choisie parmi [accents].
  static final accent = ValueNotifier<int>(0xFFE5383B);
  static const accents = [
    0xFFE5383B, // rouge (d'origine)
    0xFFFF7A1A, // orange
    0xFFF5B700, // jaune
    0xFF2EC27E, // vert
    0xFF14B8C4, // turquoise
    0xFF3B82F6, // bleu
    0xFF8B5CF6, // violet
    0xFFEC4899, // rose
  ];

  static Future<void> setAccent(int argb) async {
    accent.value = argb;
    try {
      final p = await SharedPreferences.getInstance();
      await p.setInt('ui_accent', argb);
    } catch (_) {}
  }

  static const _keys = {
    'ui_ambient': 0,
    'ui_glow': 1,
    'ui_swipe': 2,
    'ui_anim_loading': 3,
    'ui_bg_connection': 4,
  };

  static List<ValueNotifier<bool>> get _all => [ambient, glow, swipe, animatedLoading, backgroundConnection];

  static Future<void> load() async {
    try {
      final p = await SharedPreferences.getInstance();
      _keys.forEach((k, i) {
        final v = p.getBool(k);
        if (v != null) _all[i].value = v;
      });
      final a = p.getInt('ui_accent');
      if (a != null && accents.contains(a)) accent.value = a;
      final d = p.getDouble('ui_desc_size');
      if (d != null && descSizes.contains(d)) descSize.value = d;
    } catch (_) {}
  }

  static Future<void> set(ValueNotifier<bool> n, bool v) async {
    n.value = v;
    final i = _all.indexOf(n);
    final key = _keys.entries.firstWhere((e) => e.value == i).key;
    try {
      final p = await SharedPreferences.getInstance();
      await p.setBool(key, v);
    } catch (_) {}
  }
}
