import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'quiz_screen.dart';
import 'breakout_screen.dart';
import 'jump_screen.dart';
import '../theme/app_theme.dart';
import '../widgets/ui_kit.dart';

/// Onglet « Mini jeux » : regroupe le Quiz Rétro, le Breakout et le Rétro Jump.
/// Chaque jeu s'ouvre dans le Navigator de l'onglet → le bouton retour
/// Android ramène à cette liste.
class MiniGamesScreen extends StatefulWidget {
  const MiniGamesScreen({super.key});

  @override
  State<MiniGamesScreen> createState() => _MiniGamesScreenState();
}

class _MiniGamesScreenState extends State<MiniGamesScreen> {
  // Records enregistrés par chaque jeu (mêmes clés que les jeux)
  int _quizBest = 0;
  int _breakoutBest = 0;
  int _jumpBest = 0;

  @override
  void initState() {
    super.initState();
    _loadBest();
  }

  Future<void> _loadBest() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      if (!mounted) return;
      setState(() {
        _quizBest = prefs.getInt('quiz_screenshot_best_score') ?? 0;
        _breakoutBest = prefs.getInt('breakout_best_score') ?? 0;
        _jumpBest = prefs.getInt('jump_best_score') ?? 0;
      });
    } catch (_) {}
  }

  Future<void> _open(Widget screen) async {
    await Navigator.of(context).push(MaterialPageRoute(builder: (_) => screen));
    _loadBest();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: SafeArea(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const TabHeader(title: 'Mini jeux', subtitle: 'Pour patienter… ou pas'),
            Expanded(
              child: ListView(
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
                children: [
                  _GameCard(
                    icon: Icons.quiz_rounded,
                    colors: const [Color(0xFF7048E8), Color(0xFF2B1666)],
                    title: 'Quiz Rétro',
                    subtitle: '10 questions · 20 s par question',
                    best: _quizBest > 0 ? 'Record $_quizBest pts' : null,
                    onTap: () => _open(const QuizScreen()),
                  ),
                  _GameCard(
                    icon: Icons.grid_view_rounded,
                    colors: const [Color(0xFFE8590C), Color(0xFF5C1D00)],
                    title: 'Breakout',
                    subtitle: 'Casse-briques rétro · jouable hors ligne',
                    best: _breakoutBest > 0 ? 'Record $_breakoutBest pts' : null,
                    onTap: () => _open(const BreakoutScreen()),
                  ),
                  _GameCard(
                    icon: Icons.keyboard_double_arrow_up_rounded,
                    colors: const [Color(0xFF2B8A3E), Color(0xFF0B3318)],
                    title: 'Rétro Jump',
                    subtitle: 'Saute de cartouche en cartouche · hors ligne',
                    best: _jumpBest > 0 ? 'Record $_jumpBest' : null,
                    onTap: () => _open(const JumpScreen()),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _GameCard extends StatelessWidget {
  final IconData icon;
  final List<Color> colors;
  final String title;
  final String subtitle;
  final String? best;
  final VoidCallback onTap;

  const _GameCard({
    required this.icon,
    required this.colors,
    required this.title,
    required this.subtitle,
    required this.onTap,
    this.best,
  });

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Material(
        color: Colors.transparent,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(22),
          side: const BorderSide(color: AppColors.border),
        ),
        clipBehavior: Clip.antiAlias,
        child: Ink(
          height: 168,
          decoration: BoxDecoration(
            gradient: LinearGradient(begin: Alignment.topLeft, end: Alignment.bottomRight, colors: colors),
          ),
          child: InkWell(
            onTap: onTap,
            child: Stack(children: [
              // Grande icône en filigrane
              Positioned(
                right: -18,
                top: -14,
                child: Icon(icon, size: 150, color: Colors.white.withValues(alpha: 0.18)),
              ),
              Positioned.fill(
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      begin: Alignment.topCenter,
                      end: Alignment.bottomCenter,
                      colors: [Colors.transparent, Colors.black.withValues(alpha: 0.65)],
                      stops: const [0.35, 1.0],
                    ),
                  ),
                ),
              ),
              if (best != null)
                Positioned(
                  top: 12,
                  left: 12,
                  child: Container(
                    height: 26,
                    padding: const EdgeInsets.symmetric(horizontal: 10),
                    decoration: BoxDecoration(
                      color: Colors.black.withValues(alpha: 0.35),
                      borderRadius: BorderRadius.circular(13),
                    ),
                    child: Row(mainAxisSize: MainAxisSize.min, children: [
                      const Icon(Icons.emoji_events_rounded, size: 14, color: AppColors.warning),
                      const SizedBox(width: 5),
                      Text(best!, style: const TextStyle(color: Colors.white, fontSize: 11.5, fontWeight: FontWeight.w700)),
                    ]),
                  ),
                ),
              Positioned(
                left: 16,
                right: 80,
                bottom: 14,
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
                  Text(title,
                      style: const TextStyle(color: Colors.white, fontSize: 22, fontWeight: FontWeight.w900, letterSpacing: -0.4)),
                  Text(subtitle,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(color: Colors.white.withValues(alpha: 0.75), fontSize: 12)),
                ]),
              ),
              Positioned(
                right: 14,
                bottom: 14,
                child: Container(
                  width: 50,
                  height: 50,
                  decoration: const BoxDecoration(color: Colors.white, shape: BoxShape.circle),
                  child: const Icon(Icons.play_arrow_rounded, color: Color(0xFF111111), size: 30),
                ),
              ),
            ]),
          ),
        ),
      ),
    );
  }
}
