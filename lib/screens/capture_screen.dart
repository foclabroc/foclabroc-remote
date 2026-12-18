import 'dart:async';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../models/app_state.dart';
import '../theme/app_theme.dart';
import 'screenshot_gallery_screen.dart';
import 'file_manager_screen.dart';
import '../widgets/ui_kit.dart';

class CaptureScreen extends StatefulWidget {
  const CaptureScreen({super.key});

  @override
  State<CaptureScreen> createState() => _CaptureScreenState();
}

class _CaptureScreenState extends State<CaptureScreen> {
  bool _recording = false;
  int _seconds = 0;
  Timer? _timer;
  bool _loadingScreenshot = false;
  bool _loadingRecord = false;
  bool _auto30 = false;
  int _shotToken = 0; // recharge l'aperçu des screenshots
  int? _recCount; // nombre de vidéos dans /userdata/recordings

  // Options vidéo
  String _quality = 'high';
  String _audio = 'auto';

  static const _qualities = [
    ('ultra', 'Ultra (60fps)'),
    ('high', 'High (60fps)'),
    ('mid', 'Mid (30fps)'),
    ('low', 'Low (30fps)'),
  ];

  static const _audios = [
    ('auto', 'Système'),
    ('mic', 'Micro'),
    ('none', 'Aucun'),
  ];

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _loadCurrentSettings();
      _loadRecCount();
    });
  }

  Future<void> _loadCurrentSettings() async {
    try {
      final state = context.read<AppState>();
      if (!state.isConnected) return;
      final q = await state.ssh.execute('batocera-record get-quality');
      final a = await state.ssh.execute('batocera-record get-audio');
      if (mounted) {
        setState(() {
          if (q.isNotEmpty) _quality = q.trim();
          if (a.isNotEmpty) _audio = a.trim();
        });
      }
    } catch (_) {}
  }

  Future<void> _setQuality(AppState state, String q) async {
    setState(() => _quality = q);
    try {
      await state.ssh.execute('batocera-record set-quality $q');
    } catch (_) {}
  }

  Future<void> _setAudio(AppState state, String a) async {
    setState(() => _audio = a);
    try {
      await state.ssh.execute('batocera-record set-audio $a');
    } catch (_) {}
  }

  void _startTimer() {
    _seconds = 0;
    _timer = Timer.periodic(const Duration(seconds: 1), (_) {
      setState(() => _seconds++);
    });
  }

  void _stopTimer() {
    _timer?.cancel();
    _timer = null;
  }

  String get _timerLabel {
    final m = _seconds ~/ 60;
    final s = _seconds % 60;
    return '${m.toString().padLeft(2, '0')}:${s.toString().padLeft(2, '0')}';
  }

  Future<void> _takeScreenshot(AppState state) async {
    setState(() => _loadingScreenshot = true);
    try {
      await state.ssh.screenshot();
      if (mounted) setState(() => _shotToken++);
      if (mounted) _showSuccess('Screenshot enregistré dans : /userdata/screenshots', onView: _openGallery);
    } catch (e) {
      if (mounted) _showError('Erreur : $e');
    } finally {
      if (mounted) setState(() => _loadingScreenshot = false);
    }
  }

  Future<void> _startRecording(AppState state) async {
    setState(() => _loadingRecord = true);
    try {
      await state.ssh.startRecord();
      setState(() { _recording = true; _loadingRecord = false; });
      _startTimer();
      if (_auto30) {
        Future.delayed(const Duration(seconds: 30), () async {
          if (_recording && mounted) await _stopRecording(state);
        });
      }
    } catch (e) {
      if (mounted) _showError('Erreur : ${e.toString().replaceFirst('Exception: ', '')}');
      setState(() => _loadingRecord = false);
    }
  }

  Future<void> _stopRecording(AppState state) async {
    // Arrêt UI immédiat : compteur figé, état "non enregistré"
    _stopTimer();
    final duration = _timerLabel;
    setState(() { _recording = false; _seconds = 0; _loadingRecord = true; });
    try {
      await state.ssh.stopRecord();
      _loadRecCount();
      if (mounted) _showSuccess('Capture enregistrée dans : /userdata/recordings - Durée : $duration');
    } catch (e) {
      if (mounted) _showError('Erreur : $e');
    } finally {
      if (mounted) setState(() => _loadingRecord = false);
    }
  }

  Future<void> _loadRecCount() async {
    try {
      final state = context.read<AppState>();
      if (!state.isConnected) return;
      final r = await state.ssh.execute('ls -1 /userdata/recordings 2>/dev/null | wc -l');
      final n = int.tryParse(r.trim());
      if (mounted && n != null) setState(() => _recCount = n);
    } catch (_) {}
  }

  Future<void> _openRecordings() async {
    await Navigator.of(context).push(MaterialPageRoute(
      builder: (_) => const FileManagerScreen(initialPath: '/userdata/recordings'),
    ));
    _loadRecCount();
  }

  void _openGallery() {
    Navigator.of(context).push(MaterialPageRoute(
      builder: (_) => const ScreenshotGalleryScreen(),
    ));
  }

  void _showSuccess(String msg, {VoidCallback? onView}) {
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      persist: false,
      duration: const Duration(seconds: 4),
      action: onView == null
          ? null
          : SnackBarAction(label: 'Voir', textColor: AppColors.accent, onPressed: onView),
      content: Row(children: [
        const Icon(Icons.check_circle_rounded, color: AppColors.success, size: 18),
        const SizedBox(width: 10),
        Expanded(child: Text(msg, style: const TextStyle(color: Colors.white))),
      ]),
      backgroundColor: AppColors.surface,
      behavior: SnackBarBehavior.floating,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
    ));
  }

  void _showError(String msg) {
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      content: Text(msg),
      backgroundColor: AppColors.danger.withValues(alpha: 0.85),
      behavior: SnackBarBehavior.floating,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
    ));
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final state = context.watch<AppState>();
    final connected = state.isConnected;
    final remaining = 30 - _seconds;
    const label = TextStyle(color: AppColors.textMuted, fontSize: 11.5);

    return Scaffold(
      body: SafeArea(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const TabHeader(title: 'Capture', subtitle: 'Screenshots et vidéos de Batocera'),
            Expanded(
              child: SingleChildScrollView(
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    // ── Screenshot ────────────────────────────────────────
                    SectionLabel('Screenshot',
                        icon: Icons.photo_camera_rounded,
                        padding: const EdgeInsets.fromLTRB(2, 4, 2, 10),
                        trailing: SectionAction('Galerie', onTap: connected ? _openGallery : null)),
                    UiCard(
                      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                        if (connected) ...[
                          RecentScreenshotsStrip(onOpenGallery: _openGallery, refreshToken: _shotToken),
                          const SizedBox(height: 12),
                        ],
                        Row(children: [
                          Expanded(
                            child: SizedBox(
                              height: 48,
                              child: ElevatedButton.icon(
                                onPressed: _loadingScreenshot || !connected ? null : () => _takeScreenshot(state),
                                style: ElevatedButton.styleFrom(
                                  backgroundColor: UiColors.info,
                                  foregroundColor: const Color(0xFF02172E),
                                ),
                                icon: _loadingScreenshot
                                    ? const SizedBox(width: 18, height: 18,
                                        child: CircularProgressIndicator(strokeWidth: 2, color: Color(0xFF02172E)))
                                    : const Icon(Icons.photo_camera_rounded),
                                label: Text(_loadingScreenshot ? 'Capture en cours...' : 'Prendre un screenshot'),
                              ),
                            ),
                          ),
                          const SizedBox(width: 8),
                          SizedBox(
                            width: 48,
                            height: 48,
                            child: OutlinedButton(
                              onPressed: connected ? _openGallery : null,
                              style: OutlinedButton.styleFrom(
                                padding: EdgeInsets.zero,
                                side: const BorderSide(color: AppColors.borderStrong),
                                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
                              ),
                              child: const Icon(Icons.photo_library_rounded, color: AppColors.textSecondary),
                            ),
                          ),
                        ]),
                      ]),
                    ),

                    // ── Capture vidéo ─────────────────
                    const SectionLabel('Vidéo', icon: Icons.videocam_rounded),
                    UiCard(
                      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                        const Text('Qualité', style: label),
                        const SizedBox(height: 6),
                        SegmentedPills<String>(
                          deep: true,
                          options: [
                            for (final q in _qualities) (q.$1, q.$1[0].toUpperCase() + q.$1.substring(1), null),
                          ],
                          selected: _quality,
                          onChanged: _recording || !connected ? null : (v) => _setQuality(state, v),
                        ),
                        const SizedBox(height: 12),
                        const Text('Audio', style: label),
                        const SizedBox(height: 6),
                        SegmentedPills<String>(
                          deep: true,
                          options: [
                            for (final a in _audios)
                              (a.$1, a.$2, a.$1 == 'mic' ? Icons.mic_rounded : a.$1 == 'none' ? Icons.volume_off_rounded : Icons.volume_up_rounded),
                          ],
                          selected: _audio,
                          onChanged: _recording || !connected ? null : (v) => _setAudio(state, v),
                        ),
                        const SizedBox(height: 6),
                        UiSwitchRow(
                          label: 'Arrêt automatique après 30 s',
                          value: _auto30,
                          onChanged: _recording ? null : (v) => setState(() => _auto30 = v),
                        ),
                        const Divider(height: 24, color: AppColors.border),
                        Row(children: [
                          _RecordButton(
                            recording: _recording,
                            busy: _loadingRecord,
                            onTap: !connected || _loadingRecord
                                ? null
                                : () => _recording ? _stopRecording(state) : _startRecording(state),
                          ),
                          const SizedBox(width: 14),
                          Expanded(
                            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                              Row(children: [
                                if (_recording) ...[_PulsingDot(), const SizedBox(width: 8)],
                                Text(
                                  _recording ? _timerLabel : '00:00',
                                  style: TextStyle(
                                    fontFamily: 'monospace',
                                    fontSize: 34,
                                    height: 1.1,
                                    fontWeight: FontWeight.w700,
                                    color: _recording ? AppColors.danger : Colors.white.withValues(alpha: 0.25),
                                    fontFeatures: const [FontFeature.tabularFigures()],
                                  ),
                                ),
                              ]),
                              const SizedBox(height: 4),
                              Text(
                                _recording
                                    ? _auto30
                                        ? 'Arrêt auto dans $remaining s'
                                        : 'Enregistrement… appuie pour arrêter'
                                    : 'Appuie pour enregistrer · /userdata/recordings',
                                style: TextStyle(
                                  fontSize: 11.5,
                                  color: _recording ? AppColors.danger.withValues(alpha: 0.8) : AppColors.textMuted,
                                ),
                              ),
                            ]),
                          ),
                        ]),
                        const SizedBox(height: 14),
                        SizedBox(
                          height: 42,
                          child: OutlinedButton(
                            onPressed: connected ? _openRecordings : null,
                            style: OutlinedButton.styleFrom(
                              side: const BorderSide(color: AppColors.borderStrong),
                              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                            ),
                            child: Row(mainAxisAlignment: MainAxisAlignment.center, children: [
                              const Icon(Icons.video_library_rounded, size: 18, color: AppColors.text),
                              const SizedBox(width: 8),
                              const Flexible(
                                child: Text('Voir le dossier des captures',
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(color: AppColors.text, fontSize: 13, fontWeight: FontWeight.w700)),
                              ),
                              if (_recCount != null) ...[
                                const SizedBox(width: 8),
                                Container(
                                  padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                                  decoration: BoxDecoration(
                                    color: Colors.white.withValues(alpha: 0.07),
                                    borderRadius: BorderRadius.circular(8),
                                  ),
                                  child: Text('$_recCount',
                                      style: const TextStyle(color: AppColors.textSecondary, fontSize: 11, fontWeight: FontWeight.w700)),
                                ),
                              ],
                            ]),
                          ),
                        ),
                      ]),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Gros bouton rond d'enregistrement (rond = démarrer, carré = arrêter).
class _RecordButton extends StatelessWidget {
  final bool recording;
  final bool busy;
  final VoidCallback? onTap;
  const _RecordButton({required this.recording, required this.busy, this.onTap});

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      behavior: HitTestBehavior.opaque,
      child: Opacity(
        opacity: onTap == null && !busy ? 0.5 : 1,
        child: Container(
          width: 64,
          height: 64,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            border: Border.all(color: AppColors.accent.withValues(alpha: 0.5), width: 3),
          ),
          alignment: Alignment.center,
          child: busy
              ? SizedBox(width: 22, height: 22, child: CircularProgressIndicator(strokeWidth: 2.5, color: AppColors.accent))
              : AnimatedContainer(
                  duration: const Duration(milliseconds: 200),
                  width: recording ? 24 : 46,
                  height: recording ? 24 : 46,
                  decoration: BoxDecoration(
                    color: AppColors.accent,
                    borderRadius: BorderRadius.circular(recording ? 6 : 23),
                    boxShadow: [BoxShadow(color: AppColors.accent.withValues(alpha: 0.5), blurRadius: 18)],
                  ),
                ),
        ),
      ),
    );
  }
}

class _PulsingDot extends StatefulWidget {
  @override
  State<_PulsingDot> createState() => _PulsingDotState();
}

class _PulsingDotState extends State<_PulsingDot> with SingleTickerProviderStateMixin {
  late AnimationController _ctrl;
  late Animation<double> _anim;

  @override
  void initState() {
    super.initState();
    _ctrl = AnimationController(vsync: this, duration: const Duration(milliseconds: 800))
      ..repeat(reverse: true);
    _anim = Tween(begin: 0.3, end: 1.0).animate(_ctrl);
  }

  @override
  void dispose() { _ctrl.dispose(); super.dispose(); }

  @override
  Widget build(BuildContext context) {
    return FadeTransition(
      opacity: _anim,
      child: Container(width: 10, height: 10,
        decoration: const BoxDecoration(color: AppColors.danger, shape: BoxShape.circle)),
    );
  }
}
