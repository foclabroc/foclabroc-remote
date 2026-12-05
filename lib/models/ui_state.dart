import 'package:flutter/foundation.dart';

/// Onglet affiché dans le menu latéral (mis à jour par l'écran principal).
/// Permet à un écran d'arrêter un travail coûteux quand il n'est plus visible.
final ValueNotifier<int> currentTabIndex = ValueNotifier<int>(0);
