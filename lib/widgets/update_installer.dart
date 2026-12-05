import 'dart:io';
import 'package:flutter/material.dart';
import 'package:open_filex/open_filex.dart';
import 'package:path_provider/path_provider.dart';
import 'package:url_launcher/url_launcher.dart';
import '../services/update_check_service.dart';
import '../theme/app_theme.dart';

/// Télécharge l'APK de la nouvelle version (avec progression) puis ouvre
/// l'installateur Android. La première fois, Android demande d'autoriser
/// l'appli à installer des applications.
Future<void> downloadAndInstallUpdate(BuildContext context, UpdateInfo info) {
  return showDialog<void>(
    context: context,
    barrierDismissible: false,
    builder: (_) => _UpdateInstallDialog(info: info),
  );
}

class _UpdateInstallDialog extends StatefulWidget {
  final UpdateInfo info;
  const _UpdateInstallDialog({required this.info});

  @override
  State<_UpdateInstallDialog> createState() => _UpdateInstallDialogState();
}

class _UpdateInstallDialogState extends State<_UpdateInstallDialog> {
  double? _progress; // null = taille inconnue
  int _received = 0;
  String? _error;
  bool _done = false;
  bool _cancelled = false;
  HttpClient? _client;

  @override
  void initState() {
    super.initState();
    _run();
  }

  @override
  void dispose() {
    _cancelled = true;
    _client?.close(force: true);
    super.dispose();
  }

  Future<void> _run() async {
    setState(() { _error = null; _progress = 0; _received = 0; _done = false; });
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 10);
    _client = client;
    IOSink? sink;
    try {
      final dir = await getTemporaryDirectory();
      final file = File('${dir.path}/foclabroc-remote-update.apk');
      // GitHub redirige vers son stockage : suivi automatique des redirections
      final req = await client.getUrl(Uri.parse(widget.info.apkUrl));
      req.headers.set('User-Agent', 'foclabroc-remote-updater');
      final resp = await req.close();
      if (resp.statusCode != 200) throw Exception('HTTP ${resp.statusCode}');
      final total = resp.contentLength;
      sink = file.openWrite();
      await for (final chunk in resp) {
        if (_cancelled) return;
        sink.add(chunk);
        _received += chunk.length;
        if (mounted) {
          setState(() => _progress = total > 0 ? _received / total : null);
        }
      }
      await sink.flush();
      await sink.close();
      sink = null;
      if (_cancelled || !mounted) return;
      setState(() { _done = true; _progress = 1; });
      final result = await OpenFilex.open(file.path,
          type: 'application/vnd.android.package-archive');
      if (!mounted) return;
      if (result.type != ResultType.done) {
        setState(() => _error = 'Impossible d\'ouvrir l\'installateur (${result.message})');
      } else {
        Navigator.of(context).pop();
      }
    } catch (e) {
      if (mounted && !_cancelled) setState(() => _error = 'Échec du téléchargement.\n$e');
    } finally {
      try { await sink?.close(); } catch (_) {}
      client.close();
    }
  }

  String _mb(int bytes) => (bytes / (1024 * 1024)).toStringAsFixed(1);

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Row(children: [
        Icon(_error != null ? Icons.error_outline_rounded : Icons.system_update_rounded,
            color: _error != null ? AppColors.danger : AppColors.accent),
        const SizedBox(width: 10),
        Expanded(child: Text('Mise à jour ${widget.info.latestVersion}')),
      ]),
      content: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
        if (_error == null) ...[
          Text(_done ? 'Téléchargement terminé. Si Android le demande, autorise l\'installation depuis cette appli.' : 'Téléchargement de la nouvelle version…'),
          const SizedBox(height: 14),
          ClipRRect(
            borderRadius: BorderRadius.circular(6),
            child: LinearProgressIndicator(value: _progress, minHeight: 8),
          ),
          const SizedBox(height: 8),
          Text(
            _progress != null && _progress! > 0
                ? '${(_progress! * 100).round()} % · ${_mb(_received)} Mo'
                : '${_mb(_received)} Mo',
            style: const TextStyle(color: AppColors.textMuted, fontSize: 12),
          ),
        ] else
          Text(_error!, style: const TextStyle(color: AppColors.textSecondary, fontSize: 13)),
      ]),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text(_error != null || _done ? 'Fermer' : 'Annuler'),
        ),
        if (_error != null) ...[
          TextButton(
            onPressed: () => launchUrl(Uri.parse(widget.info.releasePageUrl),
                mode: LaunchMode.externalApplication),
            child: const Text('Page GitHub'),
          ),
          ElevatedButton(onPressed: _run, child: const Text('Réessayer')),
        ],
      ],
    );
  }
}
