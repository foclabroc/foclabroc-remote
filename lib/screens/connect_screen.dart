import 'dart:async';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../models/app_state.dart';
import '../widgets/ui_kit.dart';
import 'home_screen.dart' show kAppVersion;
import '../theme/app_theme.dart';
import '../widgets/quick_access.dart';
import '../services/lan_discovery.dart';

class ConnectScreen extends StatefulWidget {
  const ConnectScreen({super.key});

  @override
  State<ConnectScreen> createState() => _ConnectScreenState();
}

class _ConnectScreenState extends State<ConnectScreen> {
  final _nameCtrl = TextEditingController();
  final _ipCtrl = TextEditingController();
  final _portCtrl = TextEditingController(text: '22');
  final _userCtrl = TextEditingController(text: 'root');
  final _passCtrl = TextEditingController(text: 'linux');
  bool _obscurePass = true;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final state = context.read<AppState>();
      _ipCtrl.text = state.host;
      _portCtrl.text = state.port.toString();
      _userCtrl.text = state.username;
      _passCtrl.text = state.password;
    });
  }

  @override
  void dispose() {
    _nameCtrl.dispose();
    _ipCtrl.dispose();
    _portCtrl.dispose();
    _userCtrl.dispose();
    _passCtrl.dispose();
    super.dispose();
  }

  void _showEntryOptions(BuildContext context, AppState state, String entry) {
    final ip = state.recentHostIp(entry);
    final name = state.recentHostName(entry);
    final nameCtrl = TextEditingController(text: name);
    showModalBottomSheet(
      context: context,
      backgroundColor: AppColors.surface,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(20))),
      builder: (ctx) => Padding(
        padding: EdgeInsets.fromLTRB(20, 20, 20, MediaQuery.of(ctx).viewInsets.bottom + 20),
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(ip, style: const TextStyle(color: Colors.white54, fontSize: 12)),
          const SizedBox(height: 12),
          TextField(
            controller: nameCtrl,
            autofocus: true,
            style: const TextStyle(color: Colors.white),
            decoration: InputDecoration(
              hintText: 'Nom (ex: Salon, Bureau...)',
              hintStyle: const TextStyle(color: Colors.white38),
              filled: true,
              fillColor: Colors.white.withValues(alpha: 0.06),
              border: OutlineInputBorder(borderRadius: BorderRadius.circular(12), borderSide: BorderSide.none),
            ),
          ),
          const SizedBox(height: 12),
          Row(children: [
            Expanded(
              child: OutlinedButton.icon(
                onPressed: () {
                  state.removeRecentHost(entry);
                  Navigator.pop(ctx);
                },
                icon: const Icon(Icons.delete_outline_rounded, color: AppColors.danger, size: 18),
                label: const Text('Supprimer', style: TextStyle(color: AppColors.danger)),
                style: OutlinedButton.styleFrom(side: const BorderSide(color: AppColors.danger)),
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: ElevatedButton(
                onPressed: () {
                  state.renameRecentHost(entry, nameCtrl.text);
                  Navigator.pop(ctx);
                },
                child: const Text('Sauvegarder'),
              ),
            ),
          ]),
        ]),
      ),
    );
  }

  Future<void> _connect(AppState state) async {
    final ip = _ipCtrl.text.trim();
    if (ip.isEmpty) return;
    final port = int.tryParse(_portCtrl.text.trim()) ?? 22;
    await state.connect(
      host: ip,
      name: _nameCtrl.text.trim(),
      port: port,
      username: _userCtrl.text.trim(),
      password: _passCtrl.text,
    );
  }

  @override
  Widget build(BuildContext context) {
    final state = context.watch<AppState>();
    final isConnected = state.isConnected;
    final isConnecting = state.status == ConnectionStatus.connecting;
    final bottomInset = MediaQuery.of(context).viewInsets.bottom;
    return Scaffold(
      resizeToAvoidBottomInset: false,
      body: SafeArea(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            TabHeader(
              title: 'Batocera Remote',
              subtitle: 'by foclabroc · v${kAppVersion.split('-').first}',
              leading: ClipRRect(
                borderRadius: BorderRadius.circular(13),
                child: Image.asset('assets/icon.png', width: 44, height: 44),
              ),
            ),
            Expanded(
              child: SingleChildScrollView(
                padding: EdgeInsets.fromLTRB(16, 4, 16, 24 + bottomInset),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    _statusCard(state, isConnected, isConnecting),
                    if (state.errorMessage.isNotEmpty)
                      Padding(
                        padding: const EdgeInsets.only(top: 8, left: 4),
                        child: Text(state.errorMessage,
                            style: const TextStyle(color: AppColors.danger, fontSize: 12)),
                      ),

                    // Jeux épinglés (lancement en un geste)
                    if (isConnected) const PinnedGamesSection(),

                    // Récents
                    if (state.recentHosts.isNotEmpty) ...[
                      SectionLabel('Récents',
                          icon: Icons.history_rounded,
                          trailing: SectionAction('Vider', onTap: () => state.clearRecentHosts())),
                      SizedBox(
                        height: 60,
                        child: ListView.separated(
                          scrollDirection: Axis.horizontal,
                          itemCount: state.recentHosts.length,
                          separatorBuilder: (_, __) => const SizedBox(width: 8),
                          itemBuilder: (_, i) => _recentCard(state, state.recentHosts[i]),
                        ),
                      ),
                    ],

                    // Informations système de la Batocera (comme avant la v3.30)
                    if (isConnected && state.systemInfo.trim().isNotEmpty) ...[
                      const SectionLabel('Informations système', icon: Icons.info_outline_rounded),
                      UiCard(child: _systemInfoRows(state.systemInfo)),
                    ],

                    if (!isConnected && state.recentHosts.isEmpty) ...[
                      const SizedBox(height: 12),
                      GroupCard(children: [
                        RowTile(
                        icon: Icons.radar_rounded,
                        color: AppColors.success,
                        iconSize: 40,
                        title: 'Trouver ma Batocera automatiquement',
                        subtitle: 'Recherche sur le Wi-Fi, sans taper d\'adresse',
                        onTap: () => _discover(state),
                        ),
                      ]),
                    ],

                    // Formulaire SSH — masqué si connecté
                    if (!isConnected) ...[
                      SectionLabel('Paramètres SSH',
                          icon: Icons.key_rounded,
                          trailing: SectionAction('Rechercher', onTap: () => _discover(state))),
                      UiCard(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            _FieldBox(
                              controller: _nameCtrl,
                              label: 'Nom (optionnel)',
                              icon: Icons.label_outline_rounded,
                              onSubmitted: (_) => FocusScope.of(context).nextFocus(),
                            ),
                            const SizedBox(height: 10),
                            Row(children: [
                              Expanded(
                                child: _FieldBox(
                                  controller: _ipCtrl,
                                  label: 'Adresse IP',
                                  icon: Icons.lan_outlined,
                                  keyboardType: TextInputType.number,
                                  onSubmitted: (_) => _connect(state),
                                ),
                              ),
                              const SizedBox(width: 10),
                              SizedBox(
                                width: 84,
                                child: _FieldBox(
                                  controller: _portCtrl,
                                  label: 'Port',
                                  keyboardType: TextInputType.number,
                                  onSubmitted: (_) => _connect(state),
                                ),
                              ),
                            ]),
                            const SizedBox(height: 10),
                            Row(children: [
                              Expanded(
                                child: _FieldBox(
                                  controller: _userCtrl,
                                  label: 'Utilisateur',
                                  icon: Icons.person_outline_rounded,
                                  onSubmitted: (_) => _connect(state),
                                ),
                              ),
                              const SizedBox(width: 10),
                              Expanded(
                                child: _FieldBox(
                                  controller: _passCtrl,
                                  label: 'Mot de passe',
                                  icon: Icons.lock_outline_rounded,
                                  obscureText: _obscurePass,
                                  onSubmitted: (_) => _connect(state),
                                  suffix: IconButton(
                                    icon: Icon(
                                      _obscurePass ? Icons.visibility_rounded : Icons.visibility_off_rounded,
                                      color: Colors.white38, size: 18,
                                    ),
                                    onPressed: () => setState(() => _obscurePass = !_obscurePass),
                                  ),
                                ),
                              ),
                            ]),
                            const SizedBox(height: 14),
                            SizedBox(
                              height: 50,
                              child: ElevatedButton.icon(
                                onPressed: isConnecting ? null : () => _connect(state),
                                icon: isConnecting
                                    ? const SizedBox(
                                        width: 18, height: 18,
                                        child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white),
                                      )
                                    : const Icon(Icons.link_rounded),
                                label: Text(isConnecting ? 'Connexion...' : 'Se connecter'),
                              ),
                            ),
                            const SizedBox(height: 10),
                            const Text(
                              'Batocera : SSH activé par défaut · User root / linux',
                              textAlign: TextAlign.center,
                              style: TextStyle(color: AppColors.textMuted, fontSize: 11),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  /// Infos « Clé: valeur » renvoyées par getSystemInfo().
  Map<String, String> _parseInfo(String raw) {
    final out = <String, String>{};
    for (final line in raw.split('\n')) {
      final i = line.indexOf(':');
      if (i > 0) out[line.substring(0, i).trim()] = line.substring(i + 1).trim();
    }
    return out;
  }

  static const _infoLabels = {'Hostname': 'Nom', 'IP': 'Adresse IP', 'Uptime': 'Allumée depuis', 'Batocera': 'Batocera', 'Temp': 'Température CPU', 'Disk': 'Disque /userdata'};

  Widget _systemInfoRows(String raw) {
    final lines = raw.split('\n').map((l) => l.trim()).where((l) => l.isNotEmpty).toList();
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      for (final l in lines)
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 4),
          child: Builder(builder: (_) {
            final i = l.indexOf(':');
            if (i <= 0) {
              return Text(l, style: const TextStyle(color: AppColors.textSecondary, fontFamily: 'monospace', fontSize: 12));
            }
            final k = l.substring(0, i).trim();
            var v = l.substring(i + 1).trim();
            if (k == 'Uptime') v = v.replaceFirst(RegExp(r'^up\s+'), '');
            return Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              SizedBox(
                width: 130,
                child: Text(_infoLabels[k] ?? k, style: const TextStyle(color: AppColors.textMuted, fontSize: 12.5)),
              ),
              Expanded(
                child: SelectableText(v,
                    style: const TextStyle(color: AppColors.text, fontFamily: 'monospace', fontSize: 12.5, height: 1.4)),
              ),
            ]);
          }),
        ),
    ]);
  }

  String _currentName(AppState state) {
    for (final e in state.recentHosts) {
      if (state.recentHostIp(e) == state.host) return state.recentHostName(e);
    }
    return '';
  }

  Widget _statusCard(AppState state, bool connected, bool connecting) {
    final error = state.status == ConnectionStatus.error;
    final color = connected
        ? AppColors.success
        : connecting
            ? AppColors.warning
            : error
                ? AppColors.danger
                : AppColors.textMuted;
    final label = connected
        ? 'CONNECTÉ'
        : connecting
            ? 'CONNEXION…'
            : error
                ? 'ERREUR'
                : 'DÉCONNECTÉ';
    final name = _currentName(state);
    final info = _parseInfo(state.systemInfo);
    final version = (info['Batocera'] ?? '').split(' ').first;
    final temp = info['Temp'] ?? '';
    final disk = info['Disk'] ?? '';
    return UiCard(
      tint: connected ? AppColors.success : null,
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Row(children: [
          Stack(clipBehavior: Clip.none, children: [
            IconTile(connected ? Icons.router_rounded : Icons.wifi_off_rounded, color, size: 48, radius: 15, iconSize: 24),
            Positioned(
              right: -2,
              top: -2,
              child: Container(
                width: 11,
                height: 11,
                decoration: BoxDecoration(
                  color: color,
                  shape: BoxShape.circle,
                  border: Border.all(color: AppColors.surface, width: 2),
                  boxShadow: connected ? [BoxShadow(color: color.withValues(alpha: 0.7), blurRadius: 8)] : null,
                ),
              ),
            ),
          ]),
          const SizedBox(width: 12),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(label, style: TextStyle(color: color, fontSize: 11, fontWeight: FontWeight.w700, letterSpacing: 0.8)),
              Text(name.isNotEmpty ? name : (state.host.isNotEmpty ? state.host : 'Batocera'),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(color: AppColors.text, fontSize: 17, fontWeight: FontWeight.w700)),
              if (state.host.isNotEmpty)
                Text('${state.host} · ${state.username}',
                    style: const TextStyle(color: AppColors.textSecondary, fontSize: 11.5, fontFamily: 'monospace')),
            ]),
          ),
          if (connected)
            HeaderIconButton(
              icon: Icons.link_off_rounded,
              color: AppColors.danger,
              tooltip: 'Déconnecter',
              onTap: () => state.disconnect(),
            ),
        ]),
        if (connected && (version.isNotEmpty || temp.isNotEmpty || disk.isNotEmpty)) ...[
          const SizedBox(height: 14),
          Row(children: [
            Expanded(child: MiniStat(dark: true, label: 'Version', value: version.isEmpty ? '—' : 'v$version')),
            const SizedBox(width: 8),
            Expanded(child: MiniStat(dark: true, label: 'CPU', value: temp.isEmpty ? '—' : temp)),
            const SizedBox(width: 8),
            Expanded(child: MiniStat(dark: true, label: 'Disque', value: disk.isEmpty ? '—' : disk)),
          ]),
        ],
      ]),
    );
  }

  // ── Recherche automatique des Batocera sur le Wi-Fi ──
  Future<void> _discover(AppState state) async {
    FocusScope.of(context).unfocus();
    final hosts = <LanHost>[];
    var done = 0, total = 0;
    var finished = false;
    var noNetwork = false;
    var cancelled = false;
    void Function(void Function())? refresh;
    final scan = LanDiscovery.localAddress().then((me) async {
      if (me == null) {
        noNetwork = true;
        return;
      }
      await LanDiscovery.scan(
        cancelled: () => cancelled,
        onProgress: (d, t) {
          done = d;
          total = t;
          refresh?.call(() {});
        },
        onFound: (h) {
          hosts.add(h);
          hosts.sort((a, b) => a.batocera == b.batocera ? 0 : (a.batocera ? -1 : 1));
          refresh?.call(() {});
        },
      );
    }).whenComplete(() {
      finished = true;
      refresh?.call(() {});
    });

    final picked = await showModalBottomSheet<LanHost>(
      context: context,
      useRootNavigator: true,
      backgroundColor: AppColors.surface,
      isScrollControlled: true,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(20))),
      builder: (ctx) => StatefulBuilder(builder: (ctx, setS) {
        refresh = (fn) {
          if (ctx.mounted) setS(fn);
        };
        final bat = hosts.where((h) => h.batocera).length;
        return SafeArea(
          child: ConstrainedBox(
            constraints: BoxConstraints(maxHeight: MediaQuery.of(ctx).size.height * 0.7),
            child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 18, 20, 4),
                child: Row(children: [
                  const Icon(Icons.radar_rounded, color: AppColors.success, size: 20),
                  const SizedBox(width: 8),
                  const Expanded(
                    child: Text('Batocera sur le réseau',
                        style: TextStyle(color: AppColors.text, fontSize: 17, fontWeight: FontWeight.w800)),
                  ),
                  if (bat > 0)
                    StatusPill(label: '{n} trouvée(s)'.replaceAll('{n}', '$bat'), color: AppColors.success),
                ]),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 6, 20, 8),
                child: noNetwork
                    ? const Text('Pas de réseau Wi-Fi local détecté.', style: TextStyle(color: AppColors.textMuted, fontSize: 12.5))
                    : finished
                        ? Text(hosts.isEmpty ? 'Aucune machine trouvée. Vérifie que le téléphone est sur le même Wi-Fi que Batocera.' : 'Touche une machine pour t\'y connecter.',
                            style: const TextStyle(color: AppColors.textMuted, fontSize: 12.5))
                        : Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                            const Text('Recherche sur le Wi-Fi…', style: TextStyle(color: AppColors.textMuted, fontSize: 12.5)),
                            const SizedBox(height: 8),
                            ClipRRect(
                              borderRadius: BorderRadius.circular(4),
                              child: LinearProgressIndicator(
                                value: total == 0 ? null : done / total,
                                minHeight: 5,
                                color: AppColors.success,
                                backgroundColor: Colors.white.withValues(alpha: 0.06),
                              ),
                            ),
                          ]),
              ),
              Flexible(
                child: ListView(shrinkWrap: true, padding: const EdgeInsets.fromLTRB(12, 4, 12, 16), children: [
                  for (final h in hosts)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 8),
                      child: Material(
                        color: h.batocera ? AppColors.success.withValues(alpha: 0.10) : Colors.white.withValues(alpha: 0.04),
                        borderRadius: BorderRadius.circular(14),
                        child: InkWell(
                          borderRadius: BorderRadius.circular(14),
                          onTap: () => Navigator.of(ctx).pop(h),
                          child: Padding(
                            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                            child: Row(children: [
                              Icon(h.batocera ? Icons.sports_esports_rounded : Icons.computer_rounded,
                                  color: h.batocera ? AppColors.success : AppColors.textMuted, size: 22),
                              const SizedBox(width: 12),
                              Expanded(
                                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                                  Text(h.name.isNotEmpty ? h.name : (h.batocera ? 'Batocera' : 'Autre appareil SSH'),
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: const TextStyle(color: AppColors.text, fontSize: 14.5, fontWeight: FontWeight.w700)),
                                  Text(h.batocera ? 'Batocera · ${h.ip}' : 'Autre appareil SSH · ${h.ip}',
                                      style: const TextStyle(color: AppColors.textMuted, fontSize: 12, fontFamily: 'monospace')),
                                ]),
                              ),
                              const Icon(Icons.chevron_right_rounded, color: AppColors.textMuted),
                            ]),
                          ),
                        ),
                      ),
                    ),
                  if (!finished && hosts.isEmpty) const SkeletonList(count: 2, leading: true, padding: EdgeInsets.zero),
                ]),
              ),
            ]),
          ),
        );
      }),
    );
    cancelled = true;
    refresh = null;
    unawaited(scan);
    if (picked == null || !mounted) return;
    _ipCtrl.text = picked.ip;
    if (_nameCtrl.text.trim().isEmpty && picked.name.isNotEmpty) _nameCtrl.text = picked.name;
    _connect(state);
  }

  Widget _recentCard(AppState state, String entry) {
    final ip = state.recentHostIp(entry);
    final name = state.recentHostName(entry);
    final current = state.isConnected && ip == state.host;
    return GestureDetector(
      onTap: () {
        _ipCtrl.text = ip;
        _connect(state);
      },
      onLongPress: () => _showEntryOptions(context, state, entry),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
        decoration: BoxDecoration(
          color: AppColors.surface,
          borderRadius: BorderRadius.circular(16),
          border: Border.all(color: current ? AppColors.accent.withValues(alpha: 0.45) : AppColors.border),
        ),
        child: Row(mainAxisSize: MainAxisSize.min, children: [
          Icon(current ? Icons.tv_rounded : Icons.history_rounded,
              color: current ? AppColors.accent : AppColors.textSecondary, size: 18),
          const SizedBox(width: 8),
          Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisAlignment: MainAxisAlignment.center, children: [
            if (name.isNotEmpty)
              Text(name, style: const TextStyle(color: AppColors.text, fontSize: 13, fontWeight: FontWeight.w700)),
            Text(ip,
                style: TextStyle(
                    color: name.isNotEmpty ? AppColors.textMuted : AppColors.text,
                    fontSize: name.isNotEmpty ? 11 : 13,
                    fontWeight: name.isNotEmpty ? FontWeight.w400 : FontWeight.w600,
                    fontFamily: 'monospace')),
          ]),
        ]),
      ),
    );
  }
}

class _FieldBox extends StatelessWidget {
  final TextEditingController controller;
  final String label;
  final IconData? icon;
  final TextInputType? keyboardType;
  final bool obscureText;
  final void Function(String)? onSubmitted;
  final Widget? suffix;

  const _FieldBox({
    required this.controller,
    required this.label,
    this.icon,
    this.keyboardType,
    this.obscureText = false,
    this.onSubmitted,
    this.suffix,
  });

  @override
  Widget build(BuildContext context) {
    // Style (fond, bordure, focus accentué) fourni par le thème global
    return TextField(
      controller: controller,
      keyboardType: keyboardType,
      obscureText: obscureText,
      onSubmitted: onSubmitted,
      style: const TextStyle(color: AppColors.text, fontSize: 15),
      decoration: InputDecoration(
        labelText: label,
        prefixIcon: icon != null ? Icon(icon, size: 18) : null,
        suffixIcon: suffix,
      ),
    );
  }
}
