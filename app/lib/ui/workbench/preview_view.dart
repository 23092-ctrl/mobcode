import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:qr_flutter/qr_flutter.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:webview_flutter/webview_flutter.dart';

import '../../run/lan_share.dart';
import '../theme/ide_theme.dart';
import '../../l10n.dart';

/// In-app browser for the running dev server.
class PreviewView extends StatefulWidget {
  /// URL reachable from the phone (127.0.0.1, possibly SSH-forwarded).
  final Uri url;

  /// URL as printed by the server (shown to the user).
  final Uri displayUrl;
  const PreviewView({super.key, required this.url, required this.displayUrl});

  @override
  State<PreviewView> createState() => _PreviewViewState();
}

class _PreviewViewState extends State<PreviewView> {
  late final WebViewController _web;
  int _progress = 0;
  String? _error;
  bool _desktop = false;
  LanShare? _share;
  String? _shareUrl;

  @override
  void initState() {
    super.initState();
    _web = WebViewController()
      ..setJavaScriptMode(JavaScriptMode.unrestricted)
      ..setBackgroundColor(Colors.white)
      ..setNavigationDelegate(
        NavigationDelegate(
          onProgress: (p) => mounted ? setState(() => _progress = p) : null,
          onPageStarted: (_) => mounted ? setState(() => _error = null) : null,
          onWebResourceError: (e) {
            if (e.isForMainFrame ?? true) setState(() => _error = e.description);
          },
        ),
      )
      ..loadRequest(widget.url);
  }

  @override
  void didUpdateWidget(PreviewView old) {
    super.didUpdateWidget(old);
    if (old.url != widget.url) {
      _web.loadRequest(widget.url);
      _stopSharing();
    }
  }

  @override
  void dispose() {
    _share?.close();
    super.dispose();
  }

  void _stopSharing() {
    _share?.close();
    if (mounted) {
      setState(() {
        _share = null;
        _shareUrl = null;
      });
    }
  }

  /// Opens the running app to phones on the same Wi-Fi (or this phone's hotspot) and shows
  /// a QR code they can scan.
  Future<void> _shareOnWifi() async {
    if (_share == null) {
      final addrs = await LanShare.lanAddresses();
      if (!mounted) return;
      if (addrs.isEmpty) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              tr(
                'Connect to Wi-Fi or turn on the hotspot to share with nearby phones',
                'Connectez-vous au Wi-Fi ou activez le partage de connexion pour partager',
              ),
            ),
          ),
        );
        return;
      }
      final share = await LanShare.start(widget.url.port);
      if (!mounted) {
        await share.close();
        return;
      }
      setState(() {
        _share = share;
        _shareUrl = 'http://${addrs.first}:${share.port}${widget.url.path}';
      });
    }
    if (!mounted) return;
    await showModalBottomSheet<void>(
      context: context,
      backgroundColor: Ide.panel,
      builder: (ctx) => _ShareSheet(
        url: _shareUrl!,
        onStop: () {
          Navigator.pop(ctx);
          _stopSharing();
        },
      ),
    );
  }

  Future<void> _toggleDesktop() async {
    setState(() => _desktop = !_desktop);
    await _web.setUserAgent(
      _desktop
          ? 'Mozilla/5.0 (X11; Linux x86_64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/130.0 Safari/537.36'
          : null,
    );
    await _web.reload();
  }

  @override
  Widget build(BuildContext context) {
    Widget btn(IconData icon, String tip, VoidCallback onTap, {bool on = false}) => IconButton(
      tooltip: tip,
      iconSize: 19,
      visualDensity: VisualDensity.compact,
      onPressed: onTap,
      icon: Icon(icon, color: on ? Ide.accent : Ide.textMuted),
    );
    final display = '${widget.displayUrl.host}:${widget.displayUrl.port}${widget.displayUrl.path}';
    return Column(
      children: [
        Container(
          height: 40,
          color: Ide.panel,
          child: Row(
            children: [
              btn(Icons.arrow_back_rounded, tr('Back', 'Précédent'), () => _web.goBack()),
              btn(Icons.refresh_rounded, tr('Reload', 'Recharger'), () => _web.reload()),
              Expanded(
                child: Container(
                  height: 28,
                  padding: const EdgeInsets.symmetric(horizontal: 10),
                  alignment: Alignment.centerLeft,
                  decoration: BoxDecoration(color: Ide.editor, borderRadius: BorderRadius.circular(14)),
                  child: Row(
                    children: [
                      const Icon(Icons.lock_open_rounded, size: 13, color: Ide.textFaint),
                      const SizedBox(width: 6),
                      Expanded(
                        child: Text(
                          display,
                          overflow: TextOverflow.ellipsis,
                          style: Ide.code(size: 12, color: Ide.textMuted),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              btn(Icons.desktop_windows_outlined, tr('Desktop view', 'Vue bureau'), _toggleDesktop, on: _desktop),
              btn(Icons.qr_code_2_rounded, tr('Share on Wi-Fi', 'Partager en Wi-Fi'), _shareOnWifi, on: _share != null),
              btn(
                Icons.open_in_new_rounded,
                tr('Open in browser', 'Ouvrir dans le navigateur'),
                () => launchUrl(widget.url, mode: LaunchMode.externalApplication),
              ),
            ],
          ),
        ),
        if (_progress < 100) LinearProgressIndicator(value: _progress / 100, minHeight: 2),
        Expanded(
          child: _error == null
              ? WebViewWidget(controller: _web)
              : Center(
                  child: Padding(
                    padding: const EdgeInsets.all(24),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const Icon(Icons.wifi_off_rounded, color: Ide.textFaint, size: 32),
                        const SizedBox(height: 10),
                        Text(
                          tr(
                            'The server is not answering yet on $display',
                            'Le serveur ne répond pas encore sur $display',
                          ),
                          textAlign: TextAlign.center,
                          style: const TextStyle(color: Ide.textMuted),
                        ),
                        const SizedBox(height: 4),
                        Text(_error!, style: const TextStyle(color: Ide.textFaint, fontSize: 12)),
                        const SizedBox(height: 12),
                        OutlinedButton(onPressed: () => _web.reload(), child: Text(tr('Retry', 'Réessayer'))),
                      ],
                    ),
                  ),
                ),
        ),
      ],
    );
  }
}

class _ShareSheet extends StatelessWidget {
  final String url;
  final VoidCallback onStop;
  const _ShareSheet({required this.url, required this.onStop});

  @override
  Widget build(BuildContext context) => SafeArea(
    child: Padding(
      padding: const EdgeInsets.fromLTRB(24, 20, 24, 16),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            tr('Scan to open it on another phone', 'Scannez pour l\'ouvrir sur un autre téléphone'),
            style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600),
          ),
          const SizedBox(height: 16),
          Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(12)),
            child: QrImageView(data: url, size: 200, backgroundColor: Colors.white),
          ),
          const SizedBox(height: 14),
          Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Flexible(child: SelectableText(url, style: Ide.code(size: 14))),
              IconButton(
                tooltip: tr('Copy', 'Copier'),
                icon: const Icon(Icons.copy_rounded, size: 18),
                onPressed: () => Clipboard.setData(ClipboardData(text: url)),
              ),
            ],
          ),
          const SizedBox(height: 6),
          Text(
            tr(
              'Anyone on the same Wi-Fi (or on this phone\'s hotspot) can open it while the preview is open. '
                  'With the instant preview, their page reloads each time you save.',
              'Toute personne sur le même Wi-Fi (ou sur le partage de connexion de ce téléphone) peut l\'ouvrir '
                  'tant que l\'aperçu est ouvert. Avec l\'aperçu instantané, sa page se recharge à chaque enregistrement.',
            ),
            textAlign: TextAlign.center,
            style: const TextStyle(color: Ide.textMuted, fontSize: 12.5),
          ),
          const SizedBox(height: 12),
          OutlinedButton.icon(
            onPressed: onStop,
            icon: const Icon(Icons.stop_circle_outlined, size: 18),
            label: Text(tr('Stop sharing', 'Arrêter le partage')),
          ),
        ],
      ),
    ),
  );
}
