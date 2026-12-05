/// RetroAchievements : même règle qu'EmulationStation (FileData::hasCheevos).
///
/// ES n'affiche l'icône que si l'identifiant RetroAchievements du jeu est un
/// nombre > 0. « 0 », vide ou absent = pas de succès, ou jeu pas encore
/// indexé (ES : RetroAchievements > rechercher les jeux).
int cheevosIdOf(Object? raw) => int.tryParse(raw?.toString().trim() ?? '') ?? 0;

bool hasCheevos(Map game) => cheevosIdOf(game['cheevosId']) > 0;
