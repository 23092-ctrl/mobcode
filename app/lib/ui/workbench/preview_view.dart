import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:webview_flutter/webview_flutter.dart';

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
    if (old.url != widget.url) _web.loadRequest(widget.url);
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
                          tr('The server is not answering yet on $display', 'Le serveur ne répond pas encore sur $display'),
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
