import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../theme/app_theme.dart';
import 'ui_kit.dart';

/// Message « Nouveautés » affiché au démarrage, jusqu'à ce que l'utilisateur
/// coche « Ne plus afficher » (mémorisé par version : une nouvelle liste
/// de nouveautés s'affichera de nouveau).
class WhatsNewDialog extends StatefulWidget {
  const WhatsNewDialog({super.key});

  /// Change à chaque nouvelle liste de nouveautés.
  static const version = '3.56';
  static const _prefKey = 'whats_new_hidden_version';

  /// Affiche le message si l'utilisateur ne l'a pas masqué pour cette version.
  static Future<void> maybeShow(BuildContext context) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      if (prefs.getString(_prefKey) == version) return;
      if (!context.mounted) return;
      final hide = await showDialog<bool>(
        context: context,
        useRootNavigator: true,
        barrierDismissible: false,
        builder: (_) => const WhatsNewDialog(),
      );
      if (hide == true) await prefs.setString(_prefKey, version);
    } catch (_) {}
  }

  @override
  State<WhatsNewDialog> createState() => _WhatsNewDialogState();
}

class _WhatsNewDialogState extends State<WhatsNewDialog> {
  bool _hide = false;

  static final _items = <(IconData, Color, String, String)>[
    (Icons.travel_explore_rounded, Colors.lightGreenAccent, 'Scraper ScreenScraper',
        'Fiche d\'un jeu → Scraper : résultats sur le téléphone, choix du jeu et des médias, enregistrés comme le fait Batocera.'),
    (Icons.settings_suggest_rounded, Colors.cyanAccent, 'Options du système',
        'Liste des jeux d\'un système → bouton ⚙ : émulateur, cœur et réglages pour tous ses jeux, comme dans Batocera.'),
    (Icons.tune_rounded, Colors.cyanAccent, 'Options avancées du jeu',
        'Fiche d\'un jeu → Options avancées : émulateur, cœur et réglages propres à ce jeu, comme dans Batocera.'),
    (Icons.radar_rounded, AppColors.success, 'Trouver sa Batocera',
        'Connexion → Rechercher : l\'appli trouve toute seule les Batocera sur ton Wi-Fi, plus besoin de taper l\'adresse.'),
    (Icons.color_lens_rounded, UiColors.purple, 'Couleur d\'accent',
        'Paramètres → Couleur d\'accent : 8 couleurs au choix pour toute l\'appli.'),
    (Icons.tune_rounded, UiColors.info, 'Nouvel onglet Paramètres',
        'Menu → Paramètres : active ou coupe le fond ambiance, le contour coloré, le balayage entre jeux et les chargements animés. La mise en cache des médias et le cache y sont aussi.'),
    (Icons.swipe_rounded, UiColors.purple, 'Jeu suivant / précédent',
        'Sur la fiche d\'un jeu, balaie à gauche ou à droite (ou touche les petites flèches) pour passer au jeu suivant de la liste.'),
    (Icons.bolt_rounded, AppColors.warning, 'Transferts rapides',
        'Images, manuels et fichiers bien plus rapides ; vidéos en streaming, sans attendre le téléchargement.'),
    (Icons.download_for_offline_rounded, UiColors.info, 'Mise en cache des médias',
        'Paramètres → Mettre en cache tous les médias : refait, bien plus rapide, compressé ou original, continue en arrière-plan.'),
    (Icons.keyboard_rounded, AppColors.accent, 'Recherche pendant la frappe',
        'Les résultats s\'affichent enfin pendant que le clavier est ouvert.'),
    (Icons.search_rounded, AppColors.success, 'Recherche instantanée',
        'Résultats dès la première lettre, sans accents ni majuscules, lettres trouvées surlignées.'),
    (Icons.blur_on_rounded, UiColors.purple, 'Fond ambiance',
        'Jeu en cours et fiche d\'un jeu : l\'image du jeu floutée en fond. Nouveau bouton « Voir la fiche du jeu » dans Jeu en cours.'),
    (Icons.dns_rounded, AppColors.accent, 'Plusieurs Batocera',
        'Données gardées par machine (cache, bibliothèque, historique, épinglés). Hors ligne, touche la puce « machine » pour choisir laquelle afficher.'),
    (Icons.auto_awesome_rounded, AppColors.warning, 'Bilan rétro',
        'Historique → icône ✨ : ton temps de jeu, ton jeu n°1, tes systèmes et genres préférés, des records… à partager en image.'),
    (Icons.insights_rounded, UiColors.purple, 'Historique : classements',
        'Touche « Temps de jeu » pour classer tes jeux, « Top » pour classer les systèmes par temps de jeu.'),
    (Icons.emoji_events_rounded, AppColors.warning, 'Succès',
        'Masque ceux déjà débloqués (icône œil), touche un succès pour ouvrir sa page RetroAchievements.'),
    (Icons.apps_rounded, AppColors.accent, 'Tuile « Tous les jeux »',
        'En haut de la Bibliothèque : le total réel (sans collections ni doublons) et la liste complète en un geste.'),
    (Icons.auto_awesome_rounded, AppColors.accent, 'Nouveau look',
        'Tous les onglets redessinés : en-têtes, cartes et tuiles colorées, sélecteurs à boutons.'),
    (Icons.cloud_off_rounded, AppColors.warning, 'Bibliothèque hors ligne',
        'Consultable sans connexion (infos, stats, recherche), mise à jour à chaque connexion.'),
    (Icons.photo_library_rounded, UiColors.info, 'Galerie des screenshots',
        'Onglet Capture : aperçu, plein écran, partage, suppression, et accès au dossier des vidéos.'),
    (Icons.filter_list_rounded, AppColors.success, 'Bibliothèque plus pratique',
        'Filtres Favoris / Succès / Collections, recherche sans doublons, nombre de jeux plus lisible.'),
    (Icons.push_pin_rounded, UiColors.cyan, 'Jeux épinglés',
        'Le jeu déjà lancé est marqué « En cours » et n\'est plus relancé.'),
  ];

  @override
  Widget build(BuildContext context) {
    return Dialog(
      backgroundColor: AppColors.surface,
      insetPadding: const EdgeInsets.symmetric(horizontal: 20, vertical: 32),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(22),
        side: const BorderSide(color: AppColors.borderStrong),
      ),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 460),
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 20, 20, 6),
            child: Row(children: [
              IconTile(Icons.celebration_rounded, Colors.white, background: AppColors.accent, size: 42, radius: 13),
              const SizedBox(width: 12),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  const Text('Quoi de neuf ?',
                      style: TextStyle(color: AppColors.text, fontSize: 19, fontWeight: FontWeight.w800)),
                  Text('Foclabroc Remote ${WhatsNewDialog.version}',
                      style: const TextStyle(color: AppColors.textMuted, fontSize: 12)),
                ]),
              ),
            ]),
          ),
          Flexible(
            child: ListView(
              shrinkWrap: true,
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 4),
              children: [
                for (final it in _items)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 10),
                    child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      IconTile(it.$1, it.$2, size: 34, radius: 10, iconSize: 18),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                          Text(it.$3, style: const TextStyle(color: AppColors.text, fontSize: 13.5, fontWeight: FontWeight.w700)),
                          const SizedBox(height: 2),
                          Text(it.$4, style: const TextStyle(color: AppColors.textSecondary, fontSize: 12, height: 1.35)),
                        ]),
                      ),
                    ]),
                  ),
              ],
            ),
          ),
          const Divider(height: 1, color: AppColors.border),
          Padding(
            padding: const EdgeInsets.fromLTRB(8, 6, 16, 14),
            child: Row(children: [
              Expanded(
                child: InkWell(
                  borderRadius: BorderRadius.circular(10),
                  onTap: () => setState(() => _hide = !_hide),
                  child: Row(children: [
                    Checkbox(
                      value: _hide,
                      onChanged: (v) => setState(() => _hide = v ?? false),
                      activeColor: AppColors.accent,
                      visualDensity: VisualDensity.compact,
                    ),
                    const Flexible(
                      child: Text('Ne plus afficher',
                          style: TextStyle(color: AppColors.textSecondary, fontSize: 13)),
                    ),
                  ]),
                ),
              ),
              ElevatedButton(
                onPressed: () => Navigator.of(context, rootNavigator: true).pop(_hide),
                child: const Text('OK'),
              ),
            ]),
          ),
        ]),
      ),
    );
  }
}
