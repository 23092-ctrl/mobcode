import 'dart:async';

import 'package:flutter/foundation.dart';

import 'dap_client.dart';
import '../l10n.dart';

enum DebugState { starting, running, stopped, terminated }

class StackFrame {
  final int id;
  final String name;
  final String? path;
  final int line; // 1-based
  final int column;
  const StackFrame(this.id, this.name, this.path, this.line, this.column);
}

class DebugVariable {
  final String name, value;
  final String? type;
  final int reference; // > 0: has children
  const DebugVariable(this.name, this.value, this.type, this.reference);
}

class ConsoleLine {
  final String text;
  final String category; // stdout | stderr | console | input | result | error
  const ConsoleLine(this.text, this.category);
}

/// One debugging session over DAP: lifecycle, breakpoints, stepping,
/// stack, variables, console. UI listens to it (ChangeNotifier).
class DebugSession extends ChangeNotifier {
  /// Adapter connection in use: the child session once the adapter asked
  /// for one (js-debug's `startDebugging`), else the first connection.
  DapPeer peer;
  final DapPeer _root;
  final String name;
  final void Function() kill;

  /// Opens another connection to the same adapter (multi-session adapters).
  final Future<DapPeer> Function()? connectChild;

  DebugSession(DapPeer peer, {required this.name, required this.kill, this.connectChild}) : peer = peer, _root = peer {
    _sub = peer.events.listen(_onEvent);
    peer.done.then((_) => _terminate());
    peer.onRequest = _onReverseRequest;
  }

  Map<String, dynamic> _initArgs = const {};

  Future<Map<String, dynamic>?> _onReverseRequest(String command, Map<String, dynamic>? args) async {
    if (command != 'startDebugging' || connectChild == null) throw DapError(tr('not supported', 'non pris en charge'));
    final config = (args?['configuration'] as Map<String, dynamic>?) ?? const {};
    unawaited(_startChild(config));
    return const {};
  }

  /// The child connection is where the program really runs: breakpoints,
  /// stops and variables come from it from now on.
  Future<void> _startChild(Map<String, dynamic> config) async {
    try {
      final child = await connectChild!();
      // The parent keeps sending program output (and the final terminated).
      await _sub?.cancel();
      _sub = _root.events.where((e) => e['event'] == 'output' || e['event'] == 'terminated').listen(_onEvent);
      peer = child;
      _childSub = child.events.listen(_onEvent);
      child.onRequest = _onReverseRequest;
      final initialized = child.events.firstWhere((e) => e['event'] == 'initialized');
      await child.request('initialize', _initArgs, const Duration(seconds: 30));
      final launched = child.request(config['request'] == 'attach' ? 'attach' : 'launch', config, const Duration(seconds: 60));
      await initialized.timeout(const Duration(seconds: 30));
      for (final MapEntry(key: path, value: lines) in breakpoints.entries) {
        await _sendBreakpoints(path, lines);
      }
      await child.request('configurationDone', const {}, const Duration(seconds: 30));
      await launched;
      if (state == DebugState.starting) state = DebugState.running;
      notifyListeners();
    } catch (e) {
      _log('Session enfant : $e', 'error');
      notifyListeners();
    }
  }

  StreamSubscription<Map<String, dynamic>>? _sub, _childSub;
  DebugState state = DebugState.starting;
  int? threadId;
  String? stopReason;
  List<StackFrame> frames = const [];
  int selectedFrame = 0;

  /// Scopes of the selected frame: (name, variablesReference).
  List<(String, int)> scopes = const [];
  final _vars = <int, List<DebugVariable>>{};
  final console = <ConsoleLine>[];
  bool supportsTerminate = false;

  /// Breakpoints: path → 1-based lines (verified or not).
  final breakpoints = <String, Set<int>>{};

  StackFrame? get topFrame => frames.isEmpty ? null : frames[selectedFrame.clamp(0, frames.length - 1)];
  List<DebugVariable>? variables(int ref) => _vars[ref];

  void _log(String text, [String category = 'console']) {
    console.add(ConsoleLine(text, category));
    if (console.length > 3000) console.removeRange(0, console.length - 3000);
  }

  /// initialize → launch; breakpoints and configurationDone once the
  /// adapter says `initialized` (the order the protocol requires).
  String adapterId = '';

  Future<void> start(Map<String, dynamic> launchArgs, {required String adapterId}) async {
    this.adapterId = adapterId;
    final initialized = Completer<void>();
    final sub = peer.events.where((e) => e['event'] == 'initialized').listen((_) {
      if (!initialized.isCompleted) initialized.complete();
    });
    try {
      _initArgs = {
        'clientID': 'mobcode',
        'clientName': 'MobCode',
        'adapterID': adapterId,
        'linesStartAt1': true,
        'columnsStartAt1': true,
        'pathFormat': 'path',
        'supportsVariableType': true,
        'supportsRunInTerminalRequest': false,
        'supportsStartDebuggingRequest': connectChild != null,
        'locale': 'fr',
      };
      final caps = await peer.request('initialize', _initArgs, const Duration(seconds: 60));
      supportsTerminate = caps['supportsTerminateRequest'] == true;
      final launched = peer.request('launch', launchArgs, const Duration(seconds: 120));
      await initialized.future.timeout(const Duration(seconds: 60));
      for (final MapEntry(key: path, value: lines) in breakpoints.entries) {
        await _sendBreakpoints(path, lines);
      }
      await peer.request('configurationDone', const {}, const Duration(seconds: 30));
      await launched;
      if (state == DebugState.starting) state = DebugState.running;
      notifyListeners();
    } catch (e) {
      _log(tr('Launch failed: $e', 'Échec du lancement : $e'), 'error');
      _terminate();
      rethrow;
    } finally {
      await sub.cancel();
    }
  }

  Future<void> _sendBreakpoints(String path, Set<int> lines) async {
    try {
      final r = await peer.request('setBreakpoints', {
        'source': {'path': path, 'name': path.split('/').last},
        'breakpoints': [
          for (final l in lines.toList()..sort()) {'line': l},
        ],
      }, const Duration(seconds: 20));
      final bad = ((r['breakpoints'] as List?) ?? const []).whereType<Map>().where((b) => b['verified'] == false);
      for (final b in bad) {
        final msg = '${b['message'] ?? ''}';
        if (msg.isNotEmpty && !msg.contains('provisional')) _log(tr('Breakpoint line ${b['line'] ?? '?'}: $msg', 'Point d\'arrêt ligne ${b['line'] ?? '?'} : $msg'), 'console');
      }
    } catch (e) {
      _log(tr('Breakpoints: $e', 'Points d\'arrêt : $e'), 'error');
    }
  }

  /// Updates the adapter when the user toggles a breakpoint mid-session.
  Future<void> setBreakpoints(String path, Set<int> lines) async {
    breakpoints[path] = lines;
    if (state != DebugState.starting && state != DebugState.terminated) await _sendBreakpoints(path, lines);
  }

  Future<void> _onEvent(Map<String, dynamic> e) async {
    final body = (e['body'] as Map<String, dynamic>?) ?? const {};
    switch (e['event']) {
      case 'stopped':
        state = DebugState.stopped;
        threadId = (body['threadId'] as num?)?.toInt() ?? threadId ?? 1;
        stopReason = body['reason'] as String?;
        await _loadStack();
      case 'continued':
        state = DebugState.running;
        frames = const [];
        scopes = const [];
        notifyListeners();
      case 'output':
        final cat = body['category'] as String? ?? 'console';
        if (cat == 'telemetry') return;
        _log('${body['output'] ?? ''}', cat);
        notifyListeners();
      case 'thread':
        if (body['reason'] == 'started') threadId ??= (body['threadId'] as num?)?.toInt();
      case 'exited':
        _log(tr('Program finished (code ${body['exitCode']})', 'Programme terminé (code ${body['exitCode']})'), 'console');
        notifyListeners();
      case 'terminated':
        _terminate();
    }
  }

  Future<void> _loadStack() async {
    _vars.clear();
    try {
      final r = await peer.request('stackTrace', {'threadId': threadId, 'startFrame': 0, 'levels': 50}, const Duration(seconds: 20));
      frames = [
        for (final f in ((r['stackFrames'] as List?) ?? const []).whereType<Map<String, dynamic>>())
          StackFrame(
            (f['id'] as num).toInt(),
            '${f['name']}',
            (f['source'] as Map?)?['path'] as String?,
            (f['line'] as num?)?.toInt() ?? 0,
            (f['column'] as num?)?.toInt() ?? 0,
          ),
      ];
      // Start on the first frame that has source (skip libc internals).
      final i = frames.indexWhere((f) => f.path != null);
      selectedFrame = i < 0 ? 0 : i;
      await selectFrame(selectedFrame);
    } catch (e) {
      _log('Pile : $e', 'error');
      notifyListeners();
    }
  }

  Future<void> selectFrame(int index) async {
    selectedFrame = index;
    scopes = const [];
    notifyListeners();
    final f = topFrame;
    if (f == null) return;
    try {
      final r = await peer.request('scopes', {'frameId': f.id}, const Duration(seconds: 20));
      scopes = [
        for (final s in ((r['scopes'] as List?) ?? const []).whereType<Map<String, dynamic>>())
          ('${s['name']}', (s['variablesReference'] as num).toInt()),
      ];
      // The first scope (locals) is shown expanded right away.
      if (scopes.isNotEmpty) await loadVariables(scopes.first.$2);
    } catch (e) {
      _log(tr('Variables: $e', 'Variables : $e'), 'error');
    }
    notifyListeners();
  }

  Future<List<DebugVariable>> loadVariables(int ref) async {
    final cached = _vars[ref];
    if (cached != null) return cached;
    final r = await peer.request(tr('variables', 'variables'), {'variablesReference': ref}, const Duration(seconds: 20));
    final list = [
      for (final v in ((r[tr('variables', 'variables')] as List?) ?? const []).whereType<Map<String, dynamic>>())
        DebugVariable('${v['name']}', '${v['value']}', v['type'] as String?, (v['variablesReference'] as num?)?.toInt() ?? 0),
    ];
    _vars[ref] = list;
    notifyListeners();
    return list;
  }

  Future<void> _step(String command) async {
    if (state != DebugState.stopped) return;
    state = DebugState.running;
    scopes = const [];
    notifyListeners();
    try {
      await peer.request(command, {'threadId': threadId}, const Duration(seconds: 30));
    } catch (e) {
      _log('$command : $e', 'error');
    }
  }

  Future<void> continue_() => _step('continue');
  Future<void> stepOver() => _step('next');
  Future<void> stepIn() => _step('stepIn');
  Future<void> stepOut() => _step('stepOut');

  Future<void> pause() async {
    if (state != DebugState.running) return;
    try {
      await peer.request('pause', {'threadId': threadId ?? 1}, const Duration(seconds: 10));
    } catch (e) {
      _log('pause : $e', 'error');
    }
  }

  /// Evaluates in the selected frame (debug console / watch).
  Future<void> evaluate(String expression) async {
    _log('› $expression', 'input');
    notifyListeners();
    // Debug console convention (VS Code): an expression by default, a raw
    // debugger command with "-exec " (gdb). Python's REPL runs statements.
    final raw = expression.startsWith('-exec ');
    try {
      final r = await peer.request('evaluate', {
        'expression': raw ? expression.substring(6) : expression,
        'frameId': ?topFrame?.id,
        'context': raw || adapterId == 'debugpy' ? 'repl' : 'watch',
      }, const Duration(seconds: 20));
      _log('${r['result']}', 'result');
    } catch (e) {
      _log('$e', 'error');
    }
    notifyListeners();
  }

  Future<void> stop() async {
    if (!identical(peer, _root)) {
      try {
        await _root.request('disconnect', {'terminateDebuggee': true}, const Duration(seconds: 3));
      } catch (_) {}
    }
    try {
      if (supportsTerminate) {
        await peer.request('terminate', const {}, const Duration(seconds: 5));
      } else {
        await peer.request('disconnect', {'terminateDebuggee': true}, const Duration(seconds: 5));
      }
    } catch (_) {}
    _terminate();
  }

  void _terminate() {
    if (state == DebugState.terminated) return;
    state = DebugState.terminated;
    frames = const [];
    scopes = const [];
    _sub?.cancel();
    _childSub?.cancel();
    kill();
    notifyListeners();
  }
}
