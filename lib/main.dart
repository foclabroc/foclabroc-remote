import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';
import 'package:wakelock_plus/wakelock_plus.dart';
import 'models/app_state.dart';
import 'screens/home_screen.dart';
import 'theme/app_theme.dart';
import 'services/ui_prefs.dart';

void main() async {
  WidgetsFlutterBinding.ensureInitialized();
  // Forcer le mode portrait uniquement
  await SystemChrome.setPreferredOrientations([
    DeviceOrientation.portraitUp,
    DeviceOrientation.portraitDown,
  ]);
  // Empêche la mise en veille tant que l'app est ouverte
  await WakelockPlus.enable();
  await UiPrefs.load();
  AppColors.accent = Color(UiPrefs.accent.value);
  runApp(
    ChangeNotifierProvider(
      create: (_) => AppState(),
      child: const BatoceraRemoteApp(),
    ),
  );
}

class BatoceraRemoteApp extends StatelessWidget {
  const BatoceraRemoteApp({super.key});

  @override
  Widget build(BuildContext context) {
    // Couleur d'accent changée dans Paramètres : thème refait + tout l'écran redessiné
    return ValueListenableBuilder<int>(
      valueListenable: UiPrefs.accent,
      builder: (context, argb, _) {
        AppColors.accent = Color(argb);
        WidgetsBinding.instance.addPostFrameCallback((_) => _rebuildAll(context));
        return MaterialApp(
          title: 'Foclabroc Remote',
          debugShowCheckedModeBanner: false,
          theme: AppTheme.dark(),
          home: const SplashScreen(),
        );
      },
    );
  }
}

/// Redessine tous les éléments (ceux qui lisent AppColors.accent directement).
void _rebuildAll(BuildContext context) {
  void mark(Element e) {
    e.markNeedsBuild();
    e.visitChildren(mark);
  }
  if (context.mounted) (context as Element).visitChildren(mark);
}

class SplashScreen extends StatefulWidget {
  const SplashScreen({super.key});

  @override
  State<SplashScreen> createState() => _SplashScreenState();
}

class _SplashScreenState extends State<SplashScreen> with SingleTickerProviderStateMixin {
  late AnimationController _ctrl;
  late Animation<double> _logoScale;
  late Animation<double> _logoOpacity;
  late Animation<double> _textOpacity;
  late Animation<Offset> _textSlide;
  late Animation<double> _glowOpacity;

  @override
  void initState() {
    super.initState();
    _ctrl = AnimationController(vsync: this, duration: const Duration(milliseconds: 1800));

    _logoScale = Tween<double>(begin: 0.6, end: 1.0).animate(
      CurvedAnimation(parent: _ctrl, curve: const Interval(0.0, 0.6, curve: Curves.elasticOut)));
    _logoOpacity = Tween<double>(begin: 0.0, end: 1.0).animate(
      CurvedAnimation(parent: _ctrl, curve: const Interval(0.0, 0.4, curve: Curves.easeIn)));
    _textOpacity = Tween<double>(begin: 0.0, end: 1.0).animate(
      CurvedAnimation(parent: _ctrl, curve: const Interval(0.5, 0.9, curve: Curves.easeIn)));
    _textSlide = Tween<Offset>(begin: const Offset(0, 0.3), end: Offset.zero).animate(
      CurvedAnimation(parent: _ctrl, curve: const Interval(0.5, 0.9, curve: Curves.easeOut)));
    _glowOpacity = Tween<double>(begin: 0.0, end: 1.0).animate(
      CurvedAnimation(parent: _ctrl, curve: const Interval(0.6, 1.0, curve: Curves.easeIn)));

    _ctrl.forward();

    // Navigate after animation + short pause
    Future.delayed(const Duration(milliseconds: 2600), () {
      if (mounted) {
        Navigator.of(context).pushReplacement(
          PageRouteBuilder(
            transitionDuration: const Duration(milliseconds: 500),
            pageBuilder: (_, __, ___) => const HomeScreen(),
            transitionsBuilder: (_, anim, __, child) =>
                FadeTransition(opacity: anim, child: child),
          ),
        );
      }
    });
  }

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.bg,
      body: AnimatedBuilder(
        animation: _ctrl,
        builder: (_, __) => Stack(
          fit: StackFit.expand,
          children: [
            // Fond avec particules
            CustomPaint(painter: _BackgroundPainter(_ctrl.value)),

            // Contenu centré
            Center(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  // Logo avec glow
                  Stack(
                    alignment: Alignment.center,
                    children: [
                      // Glow effect
                      Opacity(
                        opacity: _glowOpacity.value,
                        child: Container(
                          width: 220, height: 220,
                          decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            boxShadow: [
                              BoxShadow(
                                color: AppColors.accent.withValues(alpha: 0.3),
                                blurRadius: 80,
                                spreadRadius: 20,
                              ),
                              BoxShadow(
                                color: const Color(0xFF0040FF).withValues(alpha: 0.2),
                                blurRadius: 60,
                                spreadRadius: 10,
                              ),
                            ],
                          ),
                        ),
                      ),
                      // Logo sans fond blanc
                      Opacity(
                        opacity: _logoOpacity.value,
                        child: Transform.scale(
                          scale: _logoScale.value,
                          child: ColorFiltered(
                            colorFilter: const ColorFilter.matrix(<double>[
                              1, 0, 0, 0, 0,
                              0, 1, 0, 0, 0,
                              0, 0, 1, 0, 0,
                              -1, -1, -1, 3, 0, // white → transparent
                            ]),
                            child: Image.asset('assets/icon.png', width: 210, height: 210),
                          ),
                        ),
                      ),
                    ],
                  ),

                  const SizedBox(height: 32),

                  // Texte
                  FadeTransition(
                    opacity: _textOpacity,
                    child: SlideTransition(
                      position: _textSlide,
                      child: Column(children: [
                        const Text('FOCLABROC',
                          style: TextStyle(
                            color: Colors.white,
                            fontSize: 28,
                            fontWeight: FontWeight.w900,
                            letterSpacing: 6,
                          ),
                        ),
                        const SizedBox(height: 4),
                        ShaderMask(
                          shaderCallback: (bounds) => LinearGradient(
                            colors: [AppColors.accent, Color(0xFFFF6060)],
                          ).createShader(bounds),
                          child: const Text('BATOCERA REMOTE',
                            style: TextStyle(
                              color: Colors.white,
                              fontSize: 13,
                              fontWeight: FontWeight.w600,
                              letterSpacing: 4,
                            ),
                          ),
                        ),
                      ]),
                    ),
                  ),
                ],
              ),
            ),

            // Barre de chargement en bas
            Positioned(
              bottom: 60,
              left: 60, right: 60,
              child: FadeTransition(
                opacity: _textOpacity,
                child: Column(children: [
                  ClipRRect(
                    borderRadius: BorderRadius.circular(4),
                    child: LinearProgressIndicator(
                      value: _ctrl.value,
                      backgroundColor: Colors.white12,
                      valueColor: AlwaysStoppedAnimation(AppColors.accent),
                      minHeight: 3,
                    ),
                  ),
                  const SizedBox(height: 12),
                  const Text('by foclabroc',
                    style: TextStyle(color: Colors.white24, fontSize: 11, letterSpacing: 2)),
                ]),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _BackgroundPainter extends CustomPainter {
  final double progress;
  _BackgroundPainter(this.progress);

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..style = PaintingStyle.fill
      ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 70);

    // Gradient background circles
    paint.color = AppColors.accent.withValues(alpha: 0.22 * progress);
    canvas.drawCircle(Offset(size.width * 0.15, size.height * 0.15), 220, paint);

    paint.color = const Color(0xFF0040FF).withValues(alpha: 0.18 * progress);
    canvas.drawCircle(Offset(size.width * 0.85, size.height * 0.85), 280, paint);

    paint.color = AppColors.accent.withValues(alpha: 0.14 * progress);
    canvas.drawCircle(Offset(size.width * 0.88, size.height * 0.12), 160, paint);

    paint.color = const Color(0xFF0040FF).withValues(alpha: 0.10 * progress);
    canvas.drawCircle(Offset(size.width * 0.1, size.height * 0.8), 180, paint);
  }

  @override
  bool shouldRepaint(_BackgroundPainter old) => old.progress != progress;
}
