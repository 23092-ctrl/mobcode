import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:xterm/xterm.dart';

import 'apk_install.dart';
import 'preview.dart';
import 'problem_matcher.dart';
import 'runner.dart';
import '../l10n.dart';

enum SessionState { starting, running, exited, failed }

/// One terminal tab: an xterm emulator bound to a local or remote process.
class TerminalSession extends ChangeNotifier {
  final String title;
  final terminal = Terminal(maxLines: 20000);

  /// Selection (long-press drag in the view) for copy.
  final controller = TerminalController();

  /// Selected text, or the whole output when nothing is selected
  /// (trailing blank lines trimmed).
  String copyText() {
    final sel = controller.selection;
    final text = sel != null ? terminal.buffer.getText(sel) : terminal.buffer.getText();
    return text.replaceAll(RegExp(r'\s+$'), '');
  }

  RunningProcess? _proc;
  SessionState state = SessionState.starting;
  int? exitCode;

  /// Last dev-server URL printed in this terminal (for the web preview).
  Uri? previewUrl;

  /// Last APK announced by a build in this terminal (relative to [cwd] or absolute).
  String? apkPath;

  /// Working directory of the command (in the namespace where it runs).
  String? cwd;

  /// Compiler / interpreter errors found in the output (file:line…).
  List<BuildProblem> problems = const [];
  final _log = StringBuffer();
  Timer? _problemTimer;

  void _collect(String text) {
    _log.write(text);
    if (_log.length > 400000) {
      final keep = _log.toString().substring(_log.length - 300000);
      _log
        ..clear()
        ..write(keep);
    }
    _problemTimer?.cancel();
    _problemTimer = Timer(const Duration(milliseconds: 400), _parseProblems);
  }

  void _parseProblems() {
    final found = parseProblems(_log.toString());
    if (found.length != problems.length || !listEquals(found, problems)) {
      problems = found;
      notifyListeners();
    }
  }
  String _tail = '';
  StreamSubscription<String>? _sub;

  TerminalSession(this.title);

  String get where => _proc?.where ?? '';

  void attach(RunningProcess proc, {String? banner}) {
    _proc = proc;
    state = SessionState.running;
    if (banner != null) terminal.write('\x1b[90m$banner\x1b[0m\r\n');
    // Chunked UTF-8 decoding: a multi-byte char split across two reads must
    // not turn into replacement characters.
    _sub = proc.output.cast<List<int>>().transform(const Utf8Decoder(allowMalformed: true)).listen((text) {
      terminal.write(text);
      _scanForUrl(text);
      _collect(text);
    });
    terminal.onOutput = proc.write;
    terminal.onResize = (w, h, pw, ph) => proc.resize(w, h);
    proc.resize(terminal.viewWidth, terminal.viewHeight);
    proc.exitCode.then((code) {
      _problemTimer?.cancel();
      _parseProblems();
      exitCode = code;
      state = SessionState.exited;
      final color = code == 0 ? '32' : '31';
      terminal.write(tr('\r\n\x1b[${color}m[finished — code $code]\x1b[0m\r\n', '\r\n\x1b[${color}m[terminé — code $code]\x1b[0m\r\n'));
      notifyListeners();
    });
    notifyListeners();
  }

  /// URLs may be split across reads: scan the end of the previous chunk too.
  void _scanForUrl(String text) {
    final window = _tail + text;
    _tail = window.length > 300 ? window.substring(window.length - 300) : window;
    var changed = false;
    final url = detectLocalUrl(window);
    if (url != null && url != previewUrl) {
      previewUrl = url;
      changed = true;
    }
    final apk = detectApkPath(window);
    if (apk != null && apk != apkPath) {
      apkPath = apk;
      changed = true;
    }
    if (changed) notifyListeners();
  }

  void fail(Object error) {
    state = SessionState.failed;
    terminal.write('\x1b[31m$error\x1b[0m\r\n');
    notifyListeners();
  }

  /// Send text as if typed (used by the extra-keys bar: Ctrl-C, Tab, arrows).
  void send(String data) => _proc?.write(data);

  bool get isAlive => state == SessionState.running;

  void stop() => _proc?.kill();

  @override
  void dispose() {
    controller.dispose();
    _sub?.cancel();
    if (isAlive) _proc?.kill();
    super.dispose();
  }
}
