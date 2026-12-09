import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../run/http_client.dart';
import '../theme/ide_theme.dart';
import '../../l10n.dart';

bool isHttpFile(String path) {
  final l = path.toLowerCase();
  return l.endsWith('.http') || l.endsWith('.rest');
}

/// Response of a request from a `.http` file.
class HttpResponseScreen extends StatelessWidget {
  final HttpRequestSpec request;
  final HttpResult result;
  final VoidCallback onResend;
  const HttpResponseScreen({super.key, required this.request, required this.result, required this.onResend});

  @override
  Widget build(BuildContext context) {
    final r = result;
    final color = r.status < 300
        ? Ide.success
        : r.status < 400
        ? Ide.info
        : r.status < 500
        ? Ide.warning
        : Ide.error;
    final size = r.bytes < 1024 ? '${r.bytes} o' : '${(r.bytes / 1024).toStringAsFixed(1)} Ko';
    return DefaultTabController(
      length: 2,
      child: Scaffold(
        appBar: AppBar(
          title: Text(request.name, overflow: TextOverflow.ellipsis),
          actions: [
            IconButton(tooltip: tr('Resend', 'Renvoyer'), onPressed: onResend, icon: const Icon(Icons.replay_rounded)),
            IconButton(
              tooltip: tr('Copy body', 'Copier le corps'),
              onPressed: () => Clipboard.setData(ClipboardData(text: r.prettyBody)),
              icon: const Icon(Icons.copy_rounded),
            ),
          ],
          bottom: PreferredSize(
            preferredSize: const Size.fromHeight(86),
            child: Column(
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 0, 16, 6),
                  child: Row(
                    children: [
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                        decoration: BoxDecoration(color: color.withValues(alpha: 0.18), borderRadius: BorderRadius.circular(6)),
                        child: Text('${r.status} ${r.reason}', style: TextStyle(color: color, fontWeight: FontWeight.w700)),
                      ),
                      const SizedBox(width: 10),
                      Text('${r.time.inMilliseconds} ms · $size', style: const TextStyle(color: Ide.textMuted, fontSize: 13)),
                      const Spacer(),
                      Text(request.method, style: Ide.code(size: 12, color: Ide.textFaint)),
                    ],
                  ),
                ),
                TabBar(tabs: [const Tab(text: 'Corps'), Tab(text: tr('Headers (${r.headers.length})', 'En-têtes (${r.headers.length})'))]),
              ],
            ),
          ),
        ),
        body: TabBarView(
          children: [
            SingleChildScrollView(
              padding: const EdgeInsets.all(12),
              child: SelectableText(r.prettyBody.isEmpty ? tr('(empty body)', '(corps vide)') : r.prettyBody, style: Ide.code(size: 12.5)),
            ),
            ListView(
              padding: const EdgeInsets.all(12),
              children: [
                for (final (k, v) in r.headers)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 6),
                    child: SelectableText.rich(
                      TextSpan(
                        children: [
                          TextSpan(text: '$k: ', style: const TextStyle(color: Ide.accent)),
                          TextSpan(text: v),
                        ],
                      ),
                      style: Ide.code(size: 12.5),
                    ),
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
