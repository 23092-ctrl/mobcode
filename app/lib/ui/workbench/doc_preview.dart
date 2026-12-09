import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:markdown/markdown.dart' as md;
import 'package:webview_flutter/webview_flutter.dart';
import '../../l10n.dart';

/// Markdown → standalone HTML page (GitHub flavour: tables, task lists,
/// fenced code, autolinks), styled like a rendered README.
String markdownToHtml(String source, {String title = ''}) {
  final body = md.markdownToHtml(source, extensionSet: md.ExtensionSet.gitHubWeb);
  return '''<!doctype html><html><head><meta charset="utf-8">
<meta name="viewport" content="width=device-width,initial-scale=1">
<title>${const HtmlEscape().convert(title)}</title>
<style>
:root{color-scheme:light dark}
body{font:16px/1.6 -apple-system,Roboto,"Segoe UI",sans-serif;max-width:860px;margin:0 auto;padding:18px;color:#1f2328;background:#fff}
h1,h2{border-bottom:1px solid #d1d9e0;padding-bottom:.3em}
code{font-family:"JetBrains Mono",monospace;font-size:85%;background:#eff1f3;padding:.2em .4em;border-radius:6px}
pre{background:#f6f8fa;padding:14px;border-radius:8px;overflow:auto}pre code{background:none;padding:0}
table{border-collapse:collapse;display:block;overflow:auto}td,th{border:1px solid #d1d9e0;padding:6px 12px}
blockquote{margin:0;padding:0 1em;color:#59636e;border-left:.25em solid #d1d9e0}
img{max-width:100%}a{color:#0969da}
@media (prefers-color-scheme:dark){body{color:#e6edf3;background:#0d1117}code{background:#262c36}pre{background:#151b23}
h1,h2,td,th{border-color:#3d444d}blockquote{color:#9198a1;border-color:#3d444d}a{color:#4493f8}}
</style></head><body>$body</body></html>''';
}

bool isMarkdownPath(String path) {
  final l = path.toLowerCase();
  return l.endsWith('.md') || l.endsWith('.markdown') || l.endsWith('.mdx');
}

bool isHtmlPath(String path) {
  final l = path.toLowerCase();
  return l.endsWith('.html') || l.endsWith('.htm');
}

/// Rendered view of the open document: Markdown, or an HTML file loaded
/// from disk (static pages work without any dev server).
class DocPreviewScreen extends StatefulWidget {
  final String title;
  final String path;
  final String text;
  final bool local; // file readable by the WebView (not an SSH project)
  const DocPreviewScreen({super.key, required this.title, required this.path, required this.text, required this.local});

  @override
  State<DocPreviewScreen> createState() => _DocPreviewScreenState();
}

class _DocPreviewScreenState extends State<DocPreviewScreen> {
  late final WebViewController _web;

  @override
  void initState() {
    super.initState();
    final dir = widget.path.substring(0, widget.path.lastIndexOf('/') + 1);
    _web = WebViewController()..setJavaScriptMode(JavaScriptMode.unrestricted);
    if (isHtmlPath(widget.path) && widget.local) {
      _web.loadFile(widget.path);
    } else {
      final html = isMarkdownPath(widget.path) ? markdownToHtml(widget.text, title: widget.title) : widget.text;
      _web.loadHtmlString(html, baseUrl: widget.local ? 'file://$dir' : null);
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      title: Text(widget.title, overflow: TextOverflow.ellipsis),
      actions: [IconButton(tooltip: tr('Reload', 'Recharger'), onPressed: _web.reload, icon: const Icon(Icons.refresh_rounded))],
    ),
    body: WebViewWidget(controller: _web),
  );
}
