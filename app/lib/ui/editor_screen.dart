import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:re_editor/re_editor.dart';

import '../app_services.dart';
import '../linuxenv/linux_env.dart';
import '../lsp/lsp_client.dart';
import '../lsp/lsp_manager.dart';
import '../plugins/plugin.dart';
import '../plugins/registry.dart';
import '../run/apk_install.dart';
import '../run/lan_share.dart';
import '../run/preview.dart';
import '../run/static_server.dart';
import '../run/http_client.dart';
import '../run/problem_matcher.dart';
import '../run/task_launcher.dart';
import '../run/terminal_session.dart';
import '../run/test_results.dart';
import '../settings/editor_settings.dart';
import '../workspace/editorconfig.dart';
import '../workspace/local_history.dart';
import '../workspace/project_fs.dart';
import '../workspace/projects.dart';
import 'editor_widgets.dart';
import 'file_tree.dart';
import 'highlight.dart';
import 'linux_env_screen.dart';
import 'lsp_widgets.dart';
import 'project_settings.dart';
import 'settings_screen.dart';
import 'theme/editor_themes.dart';
import 'theme/ide_theme.dart';
import 'widgets/file_icon.dart';
import 'widgets/safe_listenable_builder.dart';
import 'workbench/bottom_panel.dart';
import '../debug/debug_adapters.dart';
import '../debug/debug_session.dart';
import 'workbench/assist_bar.dart';
import 'workbench/binary_view.dart';
import 'workbench/chrome.dart';
import 'workbench/debug_view.dart';
import 'workbench/doc_preview.dart';
import 'workbench/edit_ops.dart';
import 'workbench/emmet.dart';
import 'workbench/history_view.dart';
import 'workbench/http_view.dart';
import 'workbench/command_palette.dart';
import 'workbench/open_doc.dart';
import 'workbench/side_panel.dart';
import 'workbench/symbols.dart';
import 'workbench/tests_view.dart';
import '../l10n.dart';

export 'workbench/open_doc.dart' show OpenDoc;

/// The IDE workbench: side panel (explorer, search, git, run, extensions),
/// tabbed editors, bottom panel (terminal, problems) and status bar.
class EditorScreen extends StatefulWidget {
  final Project project;

  /// File to open once the project is loaded (e.g. a template's entry point).
  final String? initialFile;
  const EditorScreen({super.key, required this.project, this.initialFile});

  @override
  State<EditorScreen> createState() => _EditorScreenState();
}

class _EditorScreenState extends State<EditorScreen> with WidgetsBindingObserver {
  late Project project = widget.project;
  ProjectFs? fs;
  LspManager? lsp;
  Object? openError;

  final docs = <OpenDoc>[];
  int current = -1;
  final sessions = <TerminalSession>[];
  int currentSession = 0;

  SideView sideView = SideView.explorer;
  bool sideOpenWide = true; // side column visibility on wide layouts
  BottomView bottomView = BottomView.terminal;
  bool panelOpen = false;
  double panelFraction = 0.38;

  String? gitBranch;
  int gitChanges = 0;

  /// Web preview of the last dev server started (URL as printed, URL
  /// reachable from the phone, SSH port forward for remote servers).
  Uri? _previewDisplay;
  StaticServer? _static;
  final _wifiShare = ShareController();
  Uri? _previewUrl;
  PortForward? _forward;

  /// Plugins detected in the project (frameworks first) — store & Run.
  List<String> _detected = const [];

  final _scaffold = GlobalKey<ScaffoldState>();
  final _tree = GlobalKey<FileTreeState>();
  final _git = GlobalKey<GitViewState>();
  final _autoSave = <OpenDoc, Timer>{};

  /// Focus of the terminal view. While the terminal is being typed into, it
  /// takes the screen above the keyboard (the editor steps aside) — hiding
  /// the panel instead would drop focus, close the keyboard and loop.
  final _terminalFocus = FocusNode(debugLabel: 'terminal');
  final _panelKey = GlobalKey(debugLabel: 'bottom-panel');

  EditorSettingsStore get settings => AppServices.instance.settings;
  OpenDoc? get _leftDoc => current >= 0 && current < docs.length ? docs[current] : null;

  /// Split editor: second document on the right (landscape / tablet).
  int? _split;
  bool _rightActive = false;
  OpenDoc? get _rightDoc {
    final i = _split;
    return i != null && i >= 0 && i < docs.length && i != current ? docs[i] : null;
  }

  /// The document commands apply to: the pane touched last.
  OpenDoc? get doc => _rightActive && _rightDoc != null ? _rightDoc : _leftDoc;

  void _toggleSplit() {
    if (_rightDoc != null) {
      setState(() {
        _split = null;
        _rightActive = false;
      });
      return;
    }
    if (docs.length < 2) return _snack(tr('Open a second file to split the editor', 'Ouvrez un second fichier pour diviser l\'éditeur'));
    setState(() {
      _split = (current + 1) % docs.length;
      _rightActive = true;
    });
  }

  Widget _splitEditors(OpenDoc left, OpenDoc right) {
    Widget pane(OpenDoc d, bool isRight) {
      final active = isRight == _rightActive;
      return Expanded(
        child: Listener(
          onPointerDown: (_) {
            if (_rightActive != isRight) setState(() => _rightActive = isRight);
          },
          child: Container(
            decoration: BoxDecoration(
              border: Border(top: BorderSide(color: active ? Ide.accent : Colors.transparent, width: 2)),
            ),
            child: isRight
                ? Column(
                    children: [
                      Container(
                        height: 30,
                        color: Ide.panel,
                        padding: const EdgeInsets.only(left: 10),
                        child: Row(
                          children: [
                            Expanded(
                              child: Text(d.name, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 12.5)),
                            ),
                            IconButton(
                              tooltip: tr('Close split', 'Fermer la division'),
                              iconSize: 16,
                              visualDensity: VisualDensity.compact,
                              onPressed: _toggleSplit,
                              icon: const Icon(Icons.close_rounded),
                            ),
                          ],
                        ),
                      ),
                      Expanded(child: _editor(d)),
                    ],
                  )
                : _editor(d),
          ),
        ),
      );
    }

    return Row(
      children: [
        pane(left, false),
        const VerticalDivider(width: 1, color: Ide.border),
        pane(right, true),
      ],
    );
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    settings.addListener(_onSettings);
    _terminalFocus.addListener(_onSettings);
    _openFs();
    // Local history is a safety net: no storage → no history, never an error.
    unawaited(() async {
      try {
        _history = await LocalHistory.forProject(project.id);
      } catch (_) {}
    }());
  }

  LocalHistory? _history;
  Future<String?>? _editorConfigText;

  /// `.editorconfig` of the project root (read once per session).
  Future<EditorConfig> _editorConfigFor(String path) async {
    final f = fs!;
    final text = await (_editorConfigText ??= f.read(f.ctx.join(f.root, '.editorconfig')).then<String?>((t) => t, onError: (_) => null));
    return text == null ? EditorConfig.none : resolveEditorConfig(text, f.relative(path));
  }

  Future<void> _showHistory(String path) async {
    final h = _history;
    if (h == null || fs == null) return;
    final rel = fs!.relative(path);
    await Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => LocalHistoryScreen(
          name: fs!.ctx.basename(path),
          relPath: rel,
          history: h,
          current: () async {
            final open = docs.where((x) => x.path == path).firstOrNull;
            if (open != null) return open.controller.text;
            try {
              return await fs!.read(path);
            } catch (_) {
              return ''; // deleted file: everything comes back
            }
          },
          onRestore: (text) async {
            final open = docs.where((x) => x.path == path).firstOrNull;
            if (open != null) {
              setTextMinimal(open.controller, text); // undoable, saved like any edit
            } else {
              await fs!.write(path, text);
              await _tree.currentState?.refresh();
            }
            _snack(tr('Version restored', 'Version restaurée'));
          },
        ),
      ),
    );
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // Leaving the app (home button, incoming call) must never lose work.
    if (state == AppLifecycleState.paused || state == AppLifecycleState.inactive) {
      if (settings.value.autoSave) saveAll(quiet: true);
    }
  }

  void _onSettings() => setState(() {});

  Future<void> _openFs() async {
    try {
      final ProjectFs opened;
      if (project.isRemote) {
        final profile = await AppServices.instance.ssh.get(project.sshProfileId!);
        if (profile == null) throw StateError(tr('SSH profile deleted', 'Profil SSH supprimé'));
        final client = await AppServices.instance.ssh.connect(profile);
        opened = await SftpFs.open(client, project.remotePath!);
      } else {
        opened = LocalFs(project.localPath!);
      }
      await AppServices.instance.projects.save(project.copyWith(lastOpened: DateTime.now()));
      if (mounted) {
        setState(() {
          fs = opened;
          lsp = LspManager(project, opened);
        });
        unawaited(_refreshGitQuiet());
        unawaited(_detectPlugins());
        if (widget.initialFile != null) unawaited(openPath(widget.initialFile!));
      }
    } catch (e) {
      if (mounted) setState(() => openError = e);
    }
  }

  @override
  void dispose() {
    unawaited(_debug?.stop());
    WidgetsBinding.instance.removeObserver(this);
    settings.removeListener(_onSettings);
    _terminalFocus.dispose();
    for (final t in _autoSave.values) {
      t.cancel();
    }
    for (final d in docs) {
      d.dispose();
    }
    for (final s in sessions) {
      s.dispose();
    }
    _forward?.close();
    _static?.close();
    _wifiShare.dispose();
    final f = fs;
    // Language servers first (remote ones share the SSH connection).
    (lsp?.dispose() ?? Future.value()).whenComplete(() => f?.close());
    super.dispose();
  }

  void _snack(String msg) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(msg)));
  }

  bool get _wide => MediaQuery.sizeOf(context).width >= 720;

  void _closeDrawer() {
    if (_scaffold.currentState?.isDrawerOpen ?? false) Navigator.of(context).pop();
  }

  // ------------------------------------------------------------ documents

  Future<void> openPath(String path, {int? line, int? col}) async {
    final existing = docs.indexWhere((d) => d.path == path);
    if (existing >= 0) {
      setState(() => current = existing);
    } else {
      try {
        // Binaries open in the hex viewer, images in the image viewer.
        final head = await fs!.readBytes(path, max: 8192);
        final kind = sniffFile(path, head);
        if (kind != FileKind.text) {
          final bytes = await fs!.readBytes(path);
          final total = await fs!.size(path);
          if (!mounted) return;
          final name = fs!.ctx.basename(path);
          await Navigator.of(context).push(
            MaterialPageRoute(
              builder: (_) => kind == FileKind.image
                  ? ImageViewScreen(name: name, bytes: bytes)
                  : HexViewScreen(
                      name: name,
                      path: path,
                      bytes: bytes,
                      totalSize: total,
                      onRun: (m, t) => runTask(m, t, filePath: path),
                    ),
            ),
          );
          return;
        }
        final text = await fs!.read(path);
        unawaited(_history?.record(fs!.relative(path), text));
        final ec = await _editorConfigFor(path);
        final d = OpenDoc.open(
          editorConfig: ec,
          path: path,
          uri: fileUri(fs!, path),
          name: fs!.ctx.basename(path),
          text: text,
          language: AppServices.instance.registry.languageFor(path),
          defaultIndent: settings.value.tabSize,
        );
        d.controller.addListener(() => _onDocChanged(d));
        d.diagnostics.addListener(_onDiagnostics);
        d.breakpoints.value = {...?_breakpoints[path]};
        // Completion also offers identifiers of the other open files.
        d.prompts.texts = () => [d.controller.text, for (final o in docs) if (o != d) o.controller.text];
        setState(() {
          docs.add(d);
          current = docs.length - 1;
        });
        unawaited(_attachLsp(d));
      } catch (e) {
        _snack('$e');
        return;
      }
    }
    if (line != null) _goTo(line, col ?? 0);
    if (mounted) _closeDrawer();
  }

  void _goTo(int line, int col) {
    final c = doc?.controller;
    if (c == null) return;
    final l = line.clamp(0, c.lineCount - 1);
    final maxCol = c.codeLines[l].text.length;
    c.selection = CodeLineSelection.collapsed(index: l, offset: col.clamp(0, maxCol));
    WidgetsBinding.instance.addPostFrameCallback((_) => c.makeCursorCenterIfInvisible());
  }

  Future<void> _attachLsp(OpenDoc d) async {
    final lang = d.language;
    if (lang?.lsp == null || lsp == null) return;
    if (lang!.id == 'c' || lang.id == 'cpp') await _ensureCompileDb();
    final client = await lsp!.clientFor(lang, d.path);
    if (client == null && mounted) _offerLspInstall(lang);
    if (client == null || !mounted || !docs.contains(d)) return;
    // Commands (organize imports, generate code…) push their edits to us.
    client.onApplyEdit = (edit) => unawaited(_applyWorkspaceEdit(edit));
    d.attachLsp(client);
    setState(() {});
  }

  final _lspOffered = <String>{};

  /// A missing language server is offered once per language and session:
  /// one tap installs it (embedded Linux or SSH host) and restarts it.
  void _offerLspInstall(PluginManifest lang) {
    final st = lsp?.status.value[lang.id];
    if (st == null || !st.notInstalled || lang.lsp?.install == null) return;
    if (!project.isRemote && !LinuxEnv.instance.isReady) return;
    if (!_lspOffered.add(lang.id)) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          duration: const Duration(seconds: 10),
          content: Text(
            tr('${lang.name} code intelligence unavailable: ${lang.lsp!.command} is not installed. Basic completion still works.', 'Intelligence de code ${lang.name} indisponible : ${lang.lsp!.command} n\'est pas installé. '
            'La complétion de base reste active.'),
          ),
          action: SnackBarAction(label: tr('Install', 'Installer'), onPressed: () => _installLsp(lang)),
        ),
      );
  }

  // ------------------------------------------------------------ debugging

  DebugSession? _debug;

  /// Breakpoints of every file (0-based lines), kept when a tab closes.
  final _breakpoints = <String, Set<int>>{};

  void _toggleBreakpoint(OpenDoc d, int line) {
    final set = {...d.breakpoints.value};
    set.contains(line) ? set.remove(line) : set.add(line);
    d.breakpoints.value = set;
    setState(() => _breakpoints[d.path] = set);
    unawaited(_debug?.setBreakpoints(d.path, {for (final l in set) l + 1}));
  }

  Future<void> _restartDebug() async {
    await _debug?.stop();
    await _startDebug();
  }

  /// Builds with debug info, starts the adapter (GDB / debugpy) where the
  /// project lives, and stops on the breakpoints set in the margin.
  Future<void> _startDebug() async {
    final d = doc;
    if (d == null) return _snack(tr('Open the file to debug', 'Ouvrez le fichier à déboguer'));
    final target = debugTargetFor(d.language?.id, d.path);
    if (target == null) {
      return _snack(tr('Visual debugging: C, C++, Rust, Python, JavaScript, TypeScript. For ${d.language?.name ?? 'this file'}, use terminal tasks.', 'Débogage visuel : C, C++, Rust, Python, JavaScript, TypeScript. Pour ${d.language?.name ?? 'ce fichier'}, utilisez les tâches du terminal.'));
    }
    if (!project.isRemote && !LinuxEnv.instance.isReady) return _offerLinux(tr('Debug', 'Déboguer'));
    await _debug?.stop();
    await saveAll(quiet: true);
    if (!mounted) return;
    final f = fs!;
    _snack(tr('Preparing ${target.label}…', 'Préparation de ${target.label}…'));
    final setup = await f.exec(target.setup);
    if (!setup.ok) {
      _snack(tr('Could not install the debugger: ${setup.out.trim().split('\n').last}', 'Installation du débogueur impossible : ${setup.out.trim().split('\n').last}'));
      return;
    }
    var program = d.path;
    if (target.build != null) {
      final file = f.relative(d.path);
      final b = debugTargetFor(d.language?.id, file)!.build!;
      final r = await f.exec(b);
      final p = programFromBuildOutput(r.out);
      if (!r.ok || p == null) {
        // Show the compiler errors (clickable, in Problems) instead of guessing.
        await _runInTerminal(b, tr('Compiling (debug)', 'Compilation (débogage)'));
        return;
      }
      program = p;
    }
    try {
      final DebugSession s;
      if (target.tcpPort case final port?) {
        final (peer, connect, kill) = await startTcpAdapter(f, target.adapter, port);
        s = DebugSession(peer, name: target.label, kill: kill, connectChild: connect);
      } else {
        final (peer, stderr, kill) = await startAdapter(f, target.adapter);
        s = DebugSession(peer, name: target.label, kill: kill);
        stderr.listen((_) {});
      }
      for (final MapEntry(key: path, value: lines) in _breakpoints.entries) {
        if (lines.isNotEmpty) s.breakpoints[path] = {for (final l in lines) l + 1};
      }
      s.addListener(() => _onDebugChanged(s));
      setState(() {
        _debug = s;
        panelOpen = true;
        bottomView = BottomView.debug;
      });
      await s.start(target.launch(program, f.root), adapterId: target.adapterId);
    } catch (e) {
      _snack(tr('Debugging: $e', 'Débogage : $e'));
    }
  }

  String? _shownStop;

  void _onDebugChanged(DebugSession s) {
    if (!mounted || s != _debug) return;
    final top = s.state == DebugState.stopped ? s.topFrame : null;
    for (final x in docs) {
      x.execLine.value = top != null && x.path == top.path ? top.line - 1 : null;
    }
    final key = top == null ? null : '${top.path}:${top.line}:${s.selectedFrame}';
    if (top?.path != null && key != _shownStop) {
      _shownStop = key;
      unawaited(
        openPath(top!.path!, line: top.line - 1).then((_) {
          for (final x in docs) {
            if (x.path == top.path) x.execLine.value = top.line - 1;
          }
        }),
      );
    }
    if (s.state == DebugState.terminated) {
      _shownStop = null;
      setState(() {});
    }
  }

  /// Sends the request under the cursor of a `.http` file and shows the response.
  Future<void> _sendHttp() async {
    final d = doc;
    if (d == null || !isHttpFile(d.path)) return;
    final reqs = parseHttpFile(d.controller.text);
    final r = requestAtLine(reqs, d.controller.selection.extentIndex);
    if (r == null) return _snack(tr('No request (e.g. GET https://api.example.com/users)', 'Aucune requête (ex. GET https://api.example.com/users)'));
    _snack('${r.method} ${r.url}…');
    try {
      final res = await sendHttp(r);
      if (!mounted) return;
      ScaffoldMessenger.of(context).hideCurrentSnackBar();
      await Navigator.of(context).push(
        MaterialPageRoute(
          builder: (ctx) => HttpResponseScreen(
            request: r,
            result: res,
            onResend: () {
              Navigator.pop(ctx);
              _sendHttp();
            },
          ),
        ),
      );
    } catch (e) {
      _snack(tr('Failed: $e', 'Échec : $e'));
    }
  }

  Future<void>? _compileDb;

  /// Runs [command] in a terminal tab and completes when it exits (tests).
  Future<void> _runAndWait(String command, String label) async {
    await _runInTerminal(command, label, keepDrawer: true);
    final s = sessions.last;
    if (s.state == SessionState.exited || s.state == SessionState.failed) return;
    final done = Completer<void>();
    void check() {
      if ((s.state == SessionState.exited || s.state == SessionState.failed) && !done.isCompleted) done.complete();
    }

    s.addListener(check);
    await done.future;
    s.removeListener(check);
  }

  /// Opens a test: its reported file/line, else the first match of its name.
  Future<void> _openTest(TestCase t) async {
    final f = fs!;
    if (t.file != null) {
      final path = f.ctx.isAbsolute(t.file!) ? t.file! : f.ctx.join(f.root, t.file!);
      try {
        await f.size(path);
        return openPath(path, line: (t.line ?? 1) - 1);
      } catch (_) {
        // Only a basename (Go): fall through to a search.
      }
    }
    final name = t.name.split(RegExp(r'[\s\[(]')).first.split('.').last;
    final hits = await f.search(name, caseSensitive: true);
    final best = hits.hits.where((h) => t.file == null || h.path.endsWith(t.file!)).firstOrNull ?? hits.hits.firstOrNull;
    if (best == null) return _snack(tr('“${t.name}” not found in the project', '« ${t.name} » introuvable dans le projet'));
    await openPath(f.ctx.join(f.root, best.path), line: best.line, col: best.col);
  }

  /// Opens the file named in a compiler error, at its line.
  Future<void> _openBuildProblem(TerminalSession s, BuildProblem p) async {
    final ctx = fs!.ctx;
    var path = p.path;
    if (!ctx.isAbsolute(path)) path = ctx.normalize(ctx.join(s.cwd ?? fs!.root, path));
    // A remote run of a local project prints host paths: map them back.
    final remoteRoot = project.remotePath;
    if (!fs!.isRemote && remoteRoot != null && path.startsWith(remoteRoot)) {
      path = ctx.join(fs!.root, path.substring(remoteRoot.length).replaceFirst(RegExp('^/'), ''));
    }
    await openPath(path, line: p.line - 1, col: p.column > 0 ? p.column - 1 : 0);
  }

  /// clangd needs compile_commands.json to know include paths and flags of
  /// a CMake project (otherwise "greeter.hpp not found" in the editor).
  /// Configured once, before the first C/C++ language server starts.
  Future<void> _ensureCompileDb() => _compileDb ??= () async {
    final f = fs!;
    final r = await f.exec(
      '[ -f CMakeLists.txt ] && [ ! -f compile_commands.json ] && command -v cmake >/dev/null && echo NEED',
    );
    if (!r.out.contains('NEED')) return;
    _snack(tr('Configuring CMake for code intelligence…', 'Configuration CMake pour l\'intelligence de code…'));
    final gen = (await f.exec('command -v ninja >/dev/null && echo yes')).out.contains('yes') ? '-G Ninja' : '';
    await f.exec(
      'cmake -S . -B build $gen -DCMAKE_BUILD_TYPE=Debug -DCMAKE_EXPORT_COMPILE_COMMANDS=ON >/dev/null 2>&1 '
      '&& ln -sf build/compile_commands.json compile_commands.json',
    );
  }();

  final _dirtyShown = <OpenDoc, bool>{};
  bool _rebuildScheduled = false;

  /// Controller listener: fires on every keystroke and cursor move, possibly
  /// while re_editor is building. Only the dirty marker needs the workbench
  /// to rebuild (the status bar listens to the controller itself), and the
  /// rebuild is deferred to after the current frame.
  void _onDocChanged(OpenDoc d) {
    final dirty = d.dirty;
    if (_dirtyShown[d] != dirty && !_rebuildScheduled) {
      _rebuildScheduled = true;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        _rebuildScheduled = false;
        if (!mounted) return;
        setState(() {
          for (final x in docs) {
            _dirtyShown[x] = x.dirty;
          }
        });
      });
      WidgetsBinding.instance.scheduleFrame();
    }
    if (dirty && settings.value.autoSave) {
      _autoSave[d]?.cancel();
      _autoSave[d] = Timer(const Duration(milliseconds: 1500), () {
        if (docs.contains(d) && d.dirty) save(d, quiet: true);
      });
    }
  }

  void _onDiagnostics() {
    if (mounted) setState(() {});
  }

  Future<bool> save(OpenDoc d, {bool quiet = false}) async {
    if (settings.value.formatOnSave && !quiet && (d.lsp?.supportsFormatting ?? false)) {
      d.flushLsp();
      try {
        final formatted = await d.lsp!.format(d.uri, d.controller.text, tabSize: d.indentSize);
        if (formatted != null) {
          setTextMinimal(d.controller, formatted);
        }
      } catch (_) {
        // A formatter error never blocks saving.
      }
    }
    // .editorconfig: trailing whitespace, final newline (kept in the editor too).
    final cleaned = applyEditorConfigOnSave(d.controller.text, d.editorConfig);
    if (cleaned != d.controller.text) setTextMinimal(d.controller, cleaned);
    try {
      final text = d.controller.text;
      final lines = d.controller.codeLines;
      await fs!.write(d.path, text);
      unawaited(_history?.record(fs!.relative(d.path), text));
      if (d.name == '.editorconfig') _editorConfigText = null;
      d.saved = lines;
      d.flushLsp();
      d.lsp?.didSave(d.uri, text);
      _static?.changed();
      if (mounted) setState(() {});
      if (sideView == SideView.git) unawaited(_git.currentState?.refresh());
      return true;
    } catch (e) {
      _snack(tr('Could not save ${d.name}: $e', 'Échec de l\'enregistrement de ${d.name} : $e'));
      return false;
    }
  }

  Future<void> saveAll({bool quiet = false}) async {
    for (final d in docs.where((d) => d.dirty).toList()) {
      if (!await save(d, quiet: quiet)) return;
    }
  }

  Future<void> closeDoc(int i) async {
    final d = docs[i];
    if (d.dirty) {
      final choice = await showDialog<String>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: Text(tr('Save “${d.name}”?', 'Enregistrer « ${d.name} » ?')),
          content: Text(tr('Your changes will be lost if you don\'t save them.', 'Vos modifications seront perdues si vous ne les enregistrez pas.')),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, 'discard'), child: Text(tr('Don\'t save', 'Ne pas enregistrer'))),
            TextButton(onPressed: () => Navigator.pop(ctx), child: Text(tr('Cancel', 'Annuler'))),
            FilledButton(onPressed: () => Navigator.pop(ctx, 'save'), child: Text(tr('Save', 'Enregistrer'))),
          ],
        ),
      );
      if (choice == null) return;
      if (choice == 'save' && !await save(d)) return;
    }
    _autoSave.remove(d)?.cancel();
    _dirtyShown.remove(d);
    setState(() {
      docs.removeAt(i);
      if (current >= docs.length) current = docs.length - 1;
      if (i < current) current--;
      if (_split == i) {
        _split = null;
        _rightActive = false;
      } else if (_split != null && i < _split!) {
        _split = _split! - 1;
      }
    });
    d.diagnostics.removeListener(_onDiagnostics);
    d.dispose();
  }

  Future<void> _tabMenu(int i) async {
    final action = await showModalBottomSheet<String>(
      context: context,
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              leading: FileIcon(docs[i].name),
              title: Text(docs[i].name),
              subtitle: Text(fs!.relative(docs[i].path)),
            ),
            const Divider(),
            ListTile(
              leading: const Icon(Icons.close),
              title: Text(tr('Close', 'Fermer')),
              onTap: () => Navigator.pop(ctx, 'close'),
            ),
            ListTile(
              leading: const Icon(Icons.tab_unselected),
              title: Text(tr('Close others', 'Fermer les autres')),
              onTap: () => Navigator.pop(ctx, 'others'),
            ),
            ListTile(
              leading: const Icon(Icons.clear_all),
              title: Text(tr('Close all', 'Tout fermer')),
              onTap: () => Navigator.pop(ctx, 'all'),
            ),
            ListTile(
              leading: const Icon(Icons.content_copy),
              title: Text(tr('Copy relative path', 'Copier le chemin relatif')),
              onTap: () => Navigator.pop(ctx, 'copy'),
            ),
          ],
        ),
      ),
    );
    switch (action) {
      case 'close':
        await closeDoc(i);
      case 'others':
        final keep = docs[i];
        for (final d in [...docs]) {
          if (d != keep) await closeDoc(docs.indexOf(d));
        }
      case 'all':
        for (final d in [...docs].reversed) {
          await closeDoc(docs.indexOf(d));
        }
      case 'copy':
        await Clipboard.setData(ClipboardData(text: fs!.relative(docs[i].path)));
        _snack(tr('Path copied', 'Chemin copié'));
    }
  }

  // ------------------------------------------------------------ tasks

  TaskLauncher get _launcher => TaskLauncher(project, fs!);

  Future<void> _runPicker() async {
    if (_wide) {
      setState(() {
        sideView = SideView.run;
        sideOpenWide = true;
      });
    } else {
      setState(() => sideView = SideView.run);
      _scaffold.currentState?.openDrawer();
    }
  }

  Future<void> runTask(PluginManifest plugin, TaskSpec task, {String? filePath}) async {
    _closeDrawer();
    await saveAll(quiet: true);
    if (!mounted) return;
    if (task.command == 'mobcode:serve') return _instantPreview(filePath ?? doc?.path);
    final place = _launcher.placement(task);
    if (place.error != null) return _snack(place.error!);
    ResolvedTask resolved;
    try {
      resolved = _launcher.resolve(plugin.id, task, filePath ?? doc?.path, remote: place.remote);
    } on ArgumentError catch (e) {
      return _snack('${e.message}');
    }
    // Local runs need the embedded Linux and the plugin's toolchain.
    var missing = const <String>[];
    if (!place.remote) {
      final linux = LinuxEnv.instance;
      if (!linux.isReady && linux.state != LinuxEnvState.unsupported) return _offerLinux(task.label);
      final reg = AppServices.instance.registry;
      final pkgs = {...plugin.packages, for (final e in plugin.extends_) ...?reg[e]?.packages};
      missing = await linux.missingPackages(pkgs.toList());
      if (!mounted) return;
    }
    // Ready-checks (dependencies, build dir…) run inside the command itself.
    final shown = resolved.command;
    final steps = prepareStepsFor(plugin, AppServices.instance.registry);
    final full =
        '${missing.isEmpty ? '' : 'apk add --no-cache ${missing.join(' ')} && '}${withPreparation(shown, steps)}';
    resolved = ResolvedTask(resolved.pluginId, resolved.spec, full, resolved.cwd);
    // Plugins are data: the exact command is always shown before it runs.
    final go = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        scrollable: true,
        icon: Icon(
          plugin.kind == PluginKind.deploy ? Icons.rocket_launch_outlined : Icons.play_arrow_rounded,
          color: plugin.kind == PluginKind.deploy ? Ide.info : Ide.success,
        ),
        title: Text(task.label),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (missing.isNotEmpty) ...[
              Container(
                padding: const EdgeInsets.all(10),
                margin: const EdgeInsets.only(bottom: 10),
                decoration: BoxDecoration(color: Ide.accentSoft, borderRadius: BorderRadius.circular(8)),
                child: Row(
                  children: [
                    const Icon(Icons.download_rounded, size: 18, color: Ide.text),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(tr('Installs first: ${missing.join(', ')}', 'Installe d\'abord : ${missing.join(', ')}'), style: const TextStyle(fontSize: 12.5)),
                    ),
                  ],
                ),
              ),
            ],
            Row(
              children: [
                Icon(place.remote ? Icons.cloud_outlined : Icons.phone_android, size: 15, color: Ide.textMuted),
                const SizedBox(width: 6),
                Expanded(
                  child: Text(
                    place.remote ? tr('Remote host · ${resolved.cwd}', 'Hôte distant · ${resolved.cwd}') : tr('Phone · ${resolved.cwd}', 'Téléphone · ${resolved.cwd}'),
                    style: const TextStyle(fontSize: 12.5, color: Ide.textMuted),
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 10),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(color: Ide.editor, borderRadius: BorderRadius.circular(8)),
              child: SelectableText('\$ $shown', style: Ide.code(size: 12.5)),
            ),
            if (steps.isNotEmpty) ...[
              const SizedBox(height: 10),
              Text(tr('If needed, first:', 'Si nécessaire, d\'abord :'), style: TextStyle(fontSize: 12.5, color: Ide.textMuted)),
              for (final st in steps)
                Padding(
                  padding: const EdgeInsets.only(top: 4),
                  child: Row(
                    children: [
                      const Icon(Icons.auto_fix_high_rounded, size: 15, color: Ide.accent),
                      const SizedBox(width: 6),
                      Expanded(child: Text(st.label, style: const TextStyle(fontSize: 12.5))),
                    ],
                  ),
                ),
            ],
            Theme(
              data: Theme.of(ctx).copyWith(dividerColor: Colors.transparent),
              child: ExpansionTile(
                tilePadding: EdgeInsets.zero,
                dense: true,
                title: Text(tr('Full command', 'Commande complète'), style: TextStyle(fontSize: 12, color: Ide.textFaint)),
                children: [SelectableText(full, style: Ide.code(size: 11, color: Ide.textMuted))],
              ),
            ),
          ],
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(tr('Cancel', 'Annuler'))),
          FilledButton.icon(
            onPressed: () => Navigator.pop(ctx, true),
            icon: const Icon(Icons.play_arrow_rounded, size: 18),
            label: Text(tr('Run', 'Exécuter')),
          ),
        ],
      ),
    );
    if (go != true) return;
    _addSession(await _launcher.start(resolved, remote: place.remote));
  }

  Future<void> _offerLinux(String what) async {
    final go = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        icon: const Icon(Icons.terminal_rounded, color: Ide.accent),
        title: Text(tr('Linux required', 'Linux requis')),
        content: Text(
          tr('“$what” needs tools (Python, Node, compilers…) that Android doesn\'t provide.\n\nInstall the built-in Linux environment (Alpine, 3.8 MB): tools then install automatically on first run.', '« $what » a besoin d\'outils (Python, Node, compilateurs…) qu\'Android ne fournit pas.\n\n'
          'Installez l\'environnement Linux intégré (Alpine, 3,8 Mo) : les outils s\'installent ensuite '
          'automatiquement au premier lancement.'),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(tr('Later', 'Plus tard'))),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: Text(tr('Install Linux', 'Installer Linux'))),
        ],
      ),
    );
    if (go != true || !mounted) return;
    unawaited(LinuxEnv.instance.install());
    await Navigator.of(context).push(MaterialPageRoute(builder: (_) => const LinuxEnvScreen()));
  }

  Future<void> _runInTerminal(String command, String label, {bool keepDrawer = false}) async {
    if (!keepDrawer) _closeDrawer();
    final remote = project.isRemote;
    final t = TaskSpec(id: 'adhoc', label: label, command: command);
    _addSession(
      await _launcher.start(resolveTask('adhoc', t, remote ? project.remotePath! : fs!.root, null), remote: remote),
    );
  }

  void _addSession(TerminalSession s) {
    setState(() {
      sessions.add(s);
      currentSession = sessions.length - 1;
      bottomView = BottomView.terminal;
      panelOpen = true;
    });
    Uri? seen;
    String? seenApk;
    var reported = false;
    s.addListener(() {
      final apk = s.apkPath;
      if (apk != null && apk != seenApk && s.state == SessionState.exited && s.exitCode == 0) {
        seenApk = apk;
        _offerApk(s, apk);
      }
      if (s.state == SessionState.exited && s.title.startsWith('git')) _git.currentState?.refresh();
      if (s.state == SessionState.exited && !reported) {
        reported = true;
        final errors = s.problems.where((p) => p.severity == DiagnosticSeverity.error).length;
        if (errors > 0 && mounted) {
          ScaffoldMessenger.of(context)
            ..hideCurrentSnackBar()
            ..showSnackBar(
              SnackBar(
                content: Text(tr('${s.title}: $errors error${errors > 1 ? 's' : ''}', '${s.title} : $errors erreur${errors > 1 ? 's' : ''}')),
                action: SnackBarAction(
                  label: errors == 1 ? tr('Go to error', 'Aller à l\'erreur') : tr('View', 'Voir'),
                  onPressed: () => errors == 1
                      ? _openBuildProblem(s, s.problems.firstWhere((p) => p.severity == DiagnosticSeverity.error))
                      : setState(() {
                          panelOpen = true;
                          bottomView = BottomView.problems;
                        }),
                ),
              ),
            );
        }
      }
      final url = s.previewUrl;
      if (url != null && url != seen) {
        seen = url;
        _onServerUrl(url, remote: s.where != 'local' && s.where != 'linux');
      }
    });
  }

  /// A build produced an APK: offer to install it on this phone.
  void _offerApk(TerminalSession s, String apk) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          duration: const Duration(seconds: 10),
          content: Text(tr('APK ready: ${apk.split('/').last}', 'APK prêt : ${apk.split('/').last}')),
          action: SnackBarAction(label: tr('INSTALL', 'INSTALLER'), onPressed: () => _installBuiltApk(s, apk)),
        ),
      );
  }

  Future<void> _installBuiltApk(TerminalSession s, String apk) async {
    final remote = s.where != 'local' && s.where != 'linux';
    try {
      ProjectFs target = fs!;
      SftpFs? temp;
      var path = apk;
      if (remote && fs is! SftpFs) {
        // Local project, build ran on the linked host: fetch from there.
        final profile = (await AppServices.instance.ssh.get(project.sshProfileId!))!;
        temp = await SftpFs.open(await AppServices.instance.ssh.connect(profile), project.remotePath ?? '.');
        target = temp;
      }
      if (path.startsWith('~/')) path = path.substring(2);
      if (!target.ctx.isAbsolute(path)) {
        final base = remote ? target.root : (s.cwd ?? target.root);
        path = target.ctx.join(base, path);
      }
      _snack(tr('Preparing ${path.split('/').last}…', 'Préparation de ${path.split('/').last}…'));
      final r = await installApk(target, path);
      await temp?.close();
      if (r == ApkInstallResult.needsPermission) {
        _snack(tr('Allow MobCode to install apps, then start the install again', 'Autorisez MobCode à installer des applications, puis relancez l\'installation'));
      }
    } catch (e) {
      _snack('Installation impossible : $e');
    }
  }

  Future<void> _installApkFile(String path) async {
    try {
      final r = await installApk(fs!, path);
      if (r == ApkInstallResult.needsPermission) {
        _snack(tr('Allow MobCode to install apps, then try again', 'Autorisez MobCode à installer des applications, puis réessayez'));
      }
    } catch (e) {
      _snack('Installation impossible : $e');
    }
  }

  /// Built-in web server for HTML/CSS/JS: works on a fresh phone (no Linux, Node or Python)
  /// and on SSH projects (files read over SFTP). Pages reload on every save.
  Future<void> _instantPreview(String? openFile) async {
    try {
      _static ??= await StaticServer.start(root: fs!.root, read: (path) => fs!.readBytes(path, max: 64 << 20));
    } catch (e) {
      return _snack(tr('Preview unavailable: $e', 'Aperçu indisponible : $e'));
    }
    var page = '/';
    if (openFile != null && RegExp(r'\.html?$').hasMatch(openFile)) {
      final rel = fs!.relative(openFile);
      if (rel != 'index.html') page = '/${rel.split('/').map(Uri.encodeComponent).join('/')}';
    }
    final url = Uri(scheme: 'http', host: '127.0.0.1', port: _static!.port, path: page);
    if (_previewUrl?.port != url.port) unawaited(_wifiShare.stop());
    if (!mounted) return;
    setState(() {
      _previewDisplay = url;
      _previewUrl = url;
      bottomView = BottomView.preview;
      panelOpen = true;
    });
  }

  /// A dev server announced its URL: make it reachable (SSH forward when it
  /// runs on the host) and offer the preview.
  Future<void> _onServerUrl(Uri url, {required bool remote}) async {
    var reachable = url;
    if (remote) {
      try {
        final client = fs is SftpFs
            ? (fs as SftpFs).client
            : await AppServices.instance.ssh.connect((await AppServices.instance.ssh.get(project.sshProfileId!))!);
        await _forward?.close();
        _forward = await PortForward.start(client, url.port);
        reachable = url.replace(port: _forward!.localPort);
      } catch (e) {
        return _snack(tr('Preview unavailable: $e', 'Aperçu indisponible : $e'));
      }
    }
    if (!mounted) return;
    if (_previewUrl?.port != reachable.port) unawaited(_wifiShare.stop());
    setState(() {
      _previewDisplay = url;
      _previewUrl = reachable;
    });
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          duration: const Duration(seconds: 6),
          content: Text(tr('Server started on localhost:${url.port}', 'Serveur démarré sur localhost:${url.port}')),
          action: SnackBarAction(label: tr('PREVIEW', 'APERÇU'), onPressed: () => _togglePanel(BottomView.preview)),
        ),
      );
  }

  Future<void> _newShell() async => _addSession(await _launcher.shell());

  void _closeSession(int i) {
    setState(() {
      sessions.removeAt(i).dispose();
      if (currentSession >= sessions.length) currentSession = (sessions.length - 1).clamp(0, 1 << 30);
    });
  }

  void _togglePanel(BottomView view) {
    setState(() {
      if (panelOpen && bottomView == view) {
        panelOpen = false;
      } else {
        bottomView = view;
        panelOpen = true;
      }
    });
    if (view == BottomView.terminal && sessions.isEmpty && panelOpen) _newShell();
  }

  Future<void> _detectPlugins() async {
    if (fs == null || fs!.isRemote) return;
    final found = await AppServices.instance.registry.detectProject(fs!.root);
    if (mounted) setState(() => _detected = found.map((m) => m.id).toList());
  }

  // ------------------------------------------------------------ git

  Future<void> _refreshGitQuiet() async {
    final r = await fs!.exec('git status --porcelain=v1 -b 2>/dev/null');
    if (!mounted || !r.ok) return;
    final s = parseGitStatus(r.out);
    setState(() {
      gitBranch = s.branch;
      gitChanges = s.changes.length;
    });
  }

  // ------------------------------------------------------------ language server

  Future<void> _goToDefinition() async {
    final d = doc;
    final c = d?.lsp;
    if (d == null || c == null) return _snack(tr('No language server running for this file', 'Aucun serveur de langage actif pour ce fichier'));
    d.flushLsp();
    try {
      final locs = await c.definition(d.uri, d.cursor);
      if (!mounted) return;
      if (locs.isEmpty) return _snack(tr('Definition not found', 'Définition introuvable'));
      final loc = locs.first;
      final path = pathFromUri(fs!, loc.uri);
      if (path == null) return _snack(tr('Unsupported location: ${loc.uri}', 'Emplacement non pris en charge : ${loc.uri}'));
      await openPath(path, line: loc.range.start.line, col: loc.range.start.character);
    } catch (e) {
      _snack('$e');
    }
  }

  Future<void> _hover() async {
    final d = doc;
    final c = d?.lsp;
    if (d == null || c == null) return _snack(tr('No language server running for this file', 'Aucun serveur de langage actif pour ce fichier'));
    d.flushLsp();
    try {
      final text = await c.hover(d.uri, d.cursor);
      if (!mounted) return;
      if (text == null) return _snack(tr('No information here', 'Aucune information à cet endroit'));
      await showModalBottomSheet<void>(
        context: context,
        isScrollControlled: true,
        builder: (ctx) => DraggableScrollableSheet(
          expand: false,
          initialChildSize: 0.4,
          builder: (ctx, scroll) => SingleChildScrollView(
            controller: scroll,
            padding: const EdgeInsets.fromLTRB(18, 0, 18, 24),
            child: SelectableText(text, style: Ide.code(size: 13)),
          ),
        ),
      );
    } catch (e) {
      _snack('$e');
    }
  }

  /// Word under the cursor (default name when renaming).
  String _wordAtCursor(OpenDoc d) {
    final sel = d.controller.selection;
    final text = d.controller.codeLines[sel.extentIndex].text;
    bool w(int c) =>
        (c >= 48 && c <= 57) || (c >= 65 && c <= 90) || (c >= 97 && c <= 122) || c == 95 || c == 36 || c > 127;
    var a = sel.extentOffset.clamp(0, text.length), b = a;
    while (a > 0 && w(text.codeUnitAt(a - 1))) {
      a--;
    }
    while (b < text.length && w(text.codeUnitAt(b))) {
      b++;
    }
    return text.substring(a, b);
  }

  Future<String> _lineOf(String path, int line) async {
    final open = docs.where((d) => d.path == path).firstOrNull;
    if (open != null) {
      return line < open.controller.lineCount ? open.controller.codeLines[line].text : '';
    }
    try {
      final lines = (await fs!.read(path)).split('\n');
      return line < lines.length ? lines[line] : '';
    } catch (_) {
      return '';
    }
  }

  Future<void> _findReferences() async {
    final d = doc;
    final c = d?.lsp;
    if (d == null || c == null || !c.supportsReferences) return _snack(tr('References unavailable for this file', 'Références indisponibles pour ce fichier'));
    d.flushLsp();
    final word = _wordAtCursor(d);
    try {
      final locs = await c.references(d.uri, d.cursor);
      if (!mounted) return;
      if (locs.isEmpty) return _snack(tr('No references to “$word”', 'Aucune référence à « $word »'));
      final hits = <RefHit>[];
      for (final l in locs.take(500)) {
        final path = pathFromUri(fs!, l.uri);
        if (path == null) continue;
        hits.add(RefHit(path, fs!.relative(path), l.range, await _lineOf(path, l.range.start.line)));
      }
      if (!mounted) return;
      final pick = await showReferences(context, word, hits);
      if (pick != null) await openPath(pick.path, line: pick.range.start.line, col: pick.range.start.character);
    } catch (e) {
      _snack('$e');
    }
  }

  Future<void> _renameSymbol() async {
    final d = doc;
    final c = d?.lsp;
    if (d == null || c == null || !c.supportsRename) return _snack(tr('Rename unavailable for this file', 'Renommage indisponible pour ce fichier'));
    d.flushLsp();
    final old = _wordAtCursor(d);
    if (old.isEmpty) return _snack(tr('Place the cursor on a symbol', 'Placez le curseur sur un symbole'));
    final field = TextEditingController(text: old)..selection = TextSelection(baseOffset: 0, extentOffset: old.length);
    final name = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(tr('Rename “$old”', 'Renommer « $old »')),
        content: TextField(
          controller: field,
          autofocus: true,
          style: Ide.code(size: 15),
          onSubmitted: (v) => Navigator.pop(ctx, v),
          decoration: InputDecoration(helperText: tr('Across the whole project (language server)', 'Dans tout le projet (serveur de langage)')),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: Text(tr('Cancel', 'Annuler'))),
          FilledButton(onPressed: () => Navigator.pop(ctx, field.text), child: Text(tr('Rename', 'Renommer'))),
        ],
      ),
    );
    final newName = name?.trim() ?? '';
    if (newName.isEmpty || newName == old) return;
    try {
      final edit = await c.rename(d.uri, d.cursor, newName);
      if (edit.isEmpty) return _snack(tr('Nothing to rename here', 'Rien à renommer ici'));
      final (files, count) = await _applyWorkspaceEdit(edit);
      _snack(
        tr('“$old” → “$newName”: $count change${count > 1 ? 's' : ''} in $files file${files > 1 ? 's' : ''}', '« $old » → « $newName » : $count modification${count > 1 ? 's' : ''} dans $files fichier${files > 1 ? 's' : ''}'),
      );
    } catch (e) {
      _snack('$e');
    }
  }

  /// Applies a language-server edit: open documents change in place (one
  /// undo step each), other files are rewritten on disk (created if needed).
  Future<(int, int)> _applyWorkspaceEdit(WorkspaceEdit edit) async {
    var files = 0, count = 0;
    for (final MapEntry(key: uri, value: edits) in edit.entries) {
      final path = pathFromUri(fs!, uri);
      if (path == null) continue;
      final open = docs.where((x) => x.path == path).firstOrNull;
      if (open != null) {
        applyEditsToController(open.controller, edits);
      } else {
        String text;
        try {
          text = await fs!.read(path);
        } catch (_) {
          text = ''; // file created by the action
        }
        await fs!.write(path, applyTextEdits(text, edits));
      }
      files++;
      count += edits.length;
    }
    return (files, count);
  }

  /// Quick fixes and refactorings for a problem (or the cursor / selection).
  Future<void> _quickFix([Diagnostic? diag]) async {
    final d = doc;
    final c = d?.lsp;
    if (d == null || c == null || !c.supportsCodeActions) {
      return _snack(tr('No quick actions for ${d?.language?.name ?? 'this file'}', 'Aucune action rapide pour ${d?.language?.name ?? 'ce fichier'}'));
    }
    d.flushLsp();
    final sel = d.controller.selection;
    final range =
        diag?.range ??
        LspRange(LspPosition(sel.startIndex, sel.startOffset), LspPosition(sel.endIndex, sel.endOffset));
    final related = diag != null
        ? [diag]
        : [
            for (final x in d.diagnostics.value)
              if (x.range.start.line <= sel.endIndex && x.range.end.line >= sel.startIndex) x,
          ];
    List<CodeAction> actions;
    try {
      actions = await c.codeActions(d.uri, range, related);
    } catch (e) {
      return _snack('$e');
    }
    if (!mounted) return;
    if (actions.isEmpty) return _snack(tr('No fixes suggested here', 'Aucune correction proposée ici'));
    final pick = await showModalBottomSheet<CodeAction>(
      context: context,
      showDragHandle: true,
      builder: (ctx) => SafeArea(
        child: ListView(
          shrinkWrap: true,
          children: [
            if (related.isNotEmpty)
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
                child: Text(related.first.message, maxLines: 3, style: const TextStyle(color: Ide.textMuted)),
              ),
            for (final a in actions)
              ListTile(
                dense: true,
                leading: Icon(
                  a.isQuickFix ? Icons.lightbulb_rounded : Icons.auto_fix_high_rounded,
                  color: a.isPreferred ? Ide.warning : (a.isQuickFix ? Ide.warning.withValues(alpha: 0.7) : Ide.accent),
                  size: 20,
                ),
                title: Text(a.title, style: TextStyle(fontWeight: a.isPreferred ? FontWeight.w600 : null)),
                subtitle: a.kind == null || a.isQuickFix
                    ? null
                    : Text(a.kind!, style: const TextStyle(fontSize: 11, color: Ide.textFaint)),
                onTap: () => Navigator.pop(ctx, a),
              ),
          ],
        ),
      ),
    );
    if (pick == null) return;
    try {
      final a = await c.resolve(pick);
      if (a.edit != null && a.edit!.isNotEmpty) await _applyWorkspaceEdit(a.edit!);
      final cmd = a.command;
      if (cmd != null) await c.executeCommand(cmd['command'] is String ? cmd : {'command': cmd});
    } catch (e) {
      _snack('$e');
    }
  }

  String? get _commentToken => doc?.language?.lineComment;

  void _toggleComment() {
    final d = doc, t = _commentToken;
    if (d == null) return;
    if (t == null) return _snack(tr('No line comment for ${d.language?.name ?? 'this file'}', 'Pas de commentaire de ligne pour ${d.language?.name ?? 'ce fichier'}'));
    toggleCommentAtSelection(d.controller, t);
  }

  Future<void> _goToFileSymbol() async {
    final d = doc;
    final c = d?.lsp;
    if (d == null || c == null || !c.supportsDocumentSymbols) return _snack(tr('Outline unavailable for this file', 'Structure indisponible pour ce fichier'));
    d.flushLsp();
    final pick = await showSymbolPicker(
      context,
      title: tr('Go to symbol in ${d.name}', 'Aller au symbole dans ${d.name}'),
      load: (_) => c.documentSymbols(d.uri),
    );
    if (pick != null) _goTo(pick.range.start.line, pick.range.start.character);
  }

  Future<void> _goToWorkspaceSymbol() async {
    final c = doc?.lsp ?? lsp?.anyLiveClient;
    if (c == null || !c.supportsWorkspaceSymbols) {
      return _snack(tr('Open a file in a language with a running LSP server', 'Ouvrez un fichier d\'un langage avec serveur LSP actif'));
    }
    final pick = await showSymbolPicker(
      context,
      title: tr('Symbol in project', 'Symbole dans le projet'),
      serverFiltered: true,
      load: (q) => q.isEmpty ? Future.value(const []) : c.workspaceSymbols(q),
      subtitle: (s) => fs!.relative(pathFromUri(fs!, s.uri) ?? s.uri),
    );
    if (pick == null) return;
    final path = pathFromUri(fs!, pick.uri);
    if (path != null) await openPath(path, line: pick.range.start.line, col: pick.range.start.character);
  }

  Future<void> _format() async {
    final d = doc;
    final c = d?.lsp;
    if (d == null) return;
    if (c == null || !c.supportsFormatting) {
      return _snack(tr('No formatter for ${d.language?.name ?? 'this file'}', 'Pas de formateur pour ${d.language?.name ?? 'ce fichier'}'));
    }
    d.flushLsp();
    try {
      final text = d.controller.text;
      final formatted = await c.format(d.uri, text, tabSize: d.indentSize);
      if (formatted == null) return _snack(tr('Already formatted', 'Déjà formaté'));
      setTextMinimal(d.controller, formatted);
    } catch (e) {
      _snack('$e');
    }
  }

  Future<void> _lspInfo() async {
    final lang = doc?.language;
    if (lang == null || lsp == null) return;
    final st = lsp!.status.value[lang.id];
    final client = lsp!.liveClient(lang.id);
    await showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(tr('Language server — ${lang.name}', 'Serveur de langage — ${lang.name}')),
        content: SingleChildScrollView(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              if (lang.lsp == null)
                Text(tr('This language has no LSP server yet: highlighting and running only.', 'Ce langage n\'a pas encore de serveur LSP : coloration et exécution seulement.'))
              else ...[
                Text('${lang.lsp!.command} ${lang.lsp!.args.join(' ')}', style: Ide.code(size: 12.5)),
                const SizedBox(height: 4),
                Text(
                  project.isRemote ? tr('Runs on the SSH host.', 'Exécuté sur l\'hôte SSH.') : tr('Runs on the phone.', 'Exécuté sur le téléphone.'),
                  style: const TextStyle(color: Ide.textMuted, fontSize: 12.5),
                ),
              ],
              if (st != null) ...[
                const SizedBox(height: 10),
                Text(st.message, style: TextStyle(color: st.state == LspState.failed ? Ide.error : Ide.success)),
              ],
              if (lang.lsp?.install != null) ...[
                const SizedBox(height: 10),
                Text(tr('Installation', 'Installation'), style: Ide.label),
                const SizedBox(height: 4),
                SelectableText(lang.lsp!.install!, style: Ide.code(size: 12)),
              ],
              if (client != null && client.log.isNotEmpty) ...[
                const SizedBox(height: 10),
                Text(tr('Log', 'Journal'), style: Ide.label),
                const SizedBox(height: 4),
                SelectableText(
                  client.log.reversed.take(15).toList().reversed.join('\n'),
                  style: Ide.code(size: 10.5, color: Ide.textMuted),
                ),
              ],
            ],
          ),
        ),
        actions: [
          if (lang.lsp?.install != null && (project.isRemote || LinuxEnv.instance.isReady))
            TextButton(
              onPressed: () {
                Navigator.pop(ctx);
                _installLsp(lang);
              },
              child: Text(project.isRemote ? tr('Install on host', 'Installer sur l\'hôte') : tr('Install', 'Installer')),
            ),
          if (lang.lsp != null)
            TextButton(
              onPressed: () {
                Navigator.pop(ctx);
                lsp!.retry(lang.id);
                for (final d in docs.where((d) => d.language?.id == lang.id)) {
                  d.detachLsp();
                  unawaited(_attachLsp(d));
                }
              },
              child: Text(tr('Restart', 'Redémarrer')),
            ),
          FilledButton(onPressed: () => Navigator.pop(ctx), child: const Text('OK')),
        ],
      ),
    );
  }

  // ------------------------------------------------------------ palette & misc

  List<IdeCommand> get _commands {
    final d = doc;
    bool hasDoc() => doc != null;
    bool hasLsp() => doc?.lsp != null;
    return [
      IdeCommand(
        'save',
        tr('Save', 'Enregistrer'),
        Icons.save_outlined,
        () => d == null ? null : save(d),
        shortcut: 'Ctrl+S',
        category: tr('File', 'Fichier'),
        enabled: hasDoc,
      ),
      IdeCommand('saveAll', tr('Save all', 'Tout enregistrer'), Icons.save_as_outlined, saveAll, category: tr('File', 'Fichier')),
      IdeCommand(
        'newFile',
        tr('New file', 'Nouveau fichier'),
        Icons.note_add_outlined,
        () => _newFile(folder: false),
        category: tr('File', 'Fichier'),
      ),
      IdeCommand(
        'newFolder',
        tr('New folder', 'Nouveau dossier'),
        Icons.create_new_folder_outlined,
        () => _newFile(folder: true),
        category: tr('File', 'Fichier'),
      ),
      IdeCommand(
        'close',
        tr('Close editor', 'Fermer l\'éditeur'),
        Icons.close,
        () => closeDoc(current),
        category: tr('File', 'Fichier'),
        enabled: hasDoc,
      ),
      IdeCommand(
        'run',
        tr('Run task…', 'Exécuter une tâche…'),
        Icons.play_arrow_rounded,
        _runPicker,
        shortcut: 'F5',
        category: tr('Run', 'Exécuter'),
      ),
      IdeCommand('terminal', tr('New terminal', 'Nouveau terminal'), Icons.terminal_rounded, _newShell, category: 'Terminal'),
      IdeCommand(
        'togglePanel',
        tr('Toggle panel', 'Afficher/masquer le panneau'),
        Icons.vertical_split_outlined,
        () => setState(() => panelOpen = !panelOpen),
        shortcut: 'Ctrl+J',
        category: tr('View', 'Affichage'),
      ),
      IdeCommand(
        'preview',
        tr('Web preview', 'Aperçu web'),
        Icons.preview_outlined,
        () => _togglePanel(BottomView.preview),
        category: tr('View', 'Affichage'),
        enabled: () => _previewUrl != null,
      ),
      IdeCommand(
        'docPreview',
        tr('Document preview (Markdown / HTML)', 'Aperçu du document (Markdown / HTML)'),
        Icons.chrome_reader_mode_outlined,
        () {
          if (d == null) return;
          Navigator.of(context).push(
            MaterialPageRoute(
              builder: (_) => DocPreviewScreen(
                title: d.name,
                path: d.path,
                text: d.controller.text,
                local: !project.isRemote,
              ),
            ),
          );
        },
        shortcut: 'Ctrl+Shift+V',
        category: tr('View', 'Affichage'),
        enabled: () => d != null && (isMarkdownPath(d.path) || isHtmlPath(d.path)),
      ),
      IdeCommand(
        'problems',
        tr('Problems', 'Problèmes'),
        Icons.report_problem_outlined,
        () => _togglePanel(BottomView.problems),
        category: tr('View', 'Affichage'),
      ),
      IdeCommand(
        'undo',
        tr('Cancel', 'Annuler'),
        Icons.undo_rounded,
        () => d?.controller.undo(),
        shortcut: 'Ctrl+Z',
        category: tr('Edit', 'Édition'),
        enabled: () => d?.controller.canUndo ?? false,
      ),
      IdeCommand(
        'redo',
        tr('Redo', 'Rétablir'),
        Icons.redo_rounded,
        () => d?.controller.redo(),
        shortcut: 'Ctrl+Y',
        category: tr('Edit', 'Édition'),
        enabled: () => d?.controller.canRedo ?? false,
      ),
      IdeCommand(
        'httpSend',
        tr('Send HTTP request', 'Envoyer la requête HTTP'),
        Icons.send_rounded,
        _sendHttp,
        shortcut: 'Ctrl+Alt+R',
        category: tr('Run', 'Exécution'),
        enabled: () => d != null && isHttpFile(d.path),
      ),
      IdeCommand(
        'splitEditor',
        tr('Split editor (two files side by side)', 'Diviser l\'éditeur (deux fichiers côte à côte)'),
        Icons.vertical_split_outlined,
        _toggleSplit,
        shortcut: 'Ctrl+\\',
        category: tr('View', 'Affichage'),
        enabled: () => docs.length >= 2 && MediaQuery.sizeOf(context).width >= 600,
      ),
      IdeCommand(
        'debugStart',
        tr('Debug file', 'Déboguer le fichier'),
        Icons.bug_report_outlined,
        _startDebug,
        category: tr('Run', 'Exécution'),
        enabled: () => d != null && debugTargetFor(d.language?.id, d.path) != null,
      ),
      IdeCommand(
        'toggleBreakpoint',
        tr('Toggle breakpoint', 'Point d\'arrêt sur la ligne'),
        Icons.circle_outlined,
        () => d == null ? null : _toggleBreakpoint(d, d.controller.selection.extentIndex),
        shortcut: 'F9',
        category: tr('Run', 'Exécution'),
        enabled: hasDoc,
      ),
      IdeCommand(
        'emmet',
        tr('Expand Emmet abbreviation', 'Développer l\'abréviation Emmet'),
        Icons.bolt_rounded,
        () {
          if (d == null) return;
          if (!expandEmmetAtCursor(d.controller, unit: ' ' * d.indentSize)) {
            _snack(tr('Type an abbreviation (e.g. ul>li.item*3), then Emmet', 'Tapez une abréviation (ex. ul>li.item*3) puis Emmet'));
          }
        },
        shortcut: 'Ctrl+E',
        category: tr('Edit', 'Édition'),
        enabled: () => d != null && emmetApplies(d.language?.id, d.path),
      ),
      IdeCommand(
        'localHistory',
        tr('Local file history', 'Historique local du fichier'),
        Icons.history_rounded,
        () => d == null ? null : _showHistory(d.path),
        category: tr('File', 'Fichier'),
        enabled: hasDoc,
      ),
      IdeCommand(
        'quickFix',
        tr('Quick fixes and refactorings', 'Corrections et refactorisations rapides'),
        Icons.lightbulb_outline_rounded,
        () => _quickFix(),
        shortcut: 'Ctrl+.',
        category: 'Code',
        enabled: () => d?.lsp?.supportsCodeActions ?? false,
      ),
      IdeCommand(
        'toggleComment',
        tr('Toggle comment', 'Commenter / décommenter'),
        Icons.comment_outlined,
        _toggleComment,
        shortcut: 'Ctrl+/',
        category: tr('Edit', 'Édition'),
        enabled: () => d != null && _commentToken != null,
      ),
      IdeCommand(
        'duplicateLine',
        tr('Duplicate line / selection', 'Dupliquer la ligne / la sélection'),
        Icons.control_point_duplicate_rounded,
        () => d == null ? null : duplicateSelectedLines(d.controller),
        shortcut: 'Ctrl+Shift+D',
        category: tr('Edit', 'Édition'),
        enabled: hasDoc,
      ),
      IdeCommand(
        'moveLineUp',
        tr('Move line up', 'Monter la ligne'),
        Icons.arrow_upward_rounded,
        () => d?.controller.moveSelectionLinesUp(),
        shortcut: 'Alt+↑',
        category: tr('Edit', 'Édition'),
        enabled: hasDoc,
      ),
      IdeCommand(
        'moveLineDown',
        tr('Move line down', 'Descendre la ligne'),
        Icons.arrow_downward_rounded,
        () => d?.controller.moveSelectionLinesDown(),
        shortcut: 'Alt+↓',
        category: tr('Edit', 'Édition'),
        enabled: hasDoc,
      ),
      IdeCommand(
        'deleteLine',
        tr('Delete line', 'Supprimer la ligne'),
        Icons.backspace_outlined,
        () => d?.controller.deleteSelectionLines(),
        shortcut: 'Ctrl+Shift+K',
        category: tr('Edit', 'Édition'),
        enabled: hasDoc,
      ),
      IdeCommand(
        'selectAll',
        tr('Select all', 'Tout sélectionner'),
        Icons.select_all_rounded,
        () => d?.controller.selectAll(),
        shortcut: 'Ctrl+A',
        category: tr('Edit', 'Édition'),
        enabled: hasDoc,
      ),
      IdeCommand(
        'copyAll',
        tr('Copy whole file', 'Copier tout le fichier'),
        Icons.copy_all_rounded,
        () async {
          if (d == null) return;
          await Clipboard.setData(ClipboardData(text: d.controller.text));
          _snack(tr('${d.name} copied (${d.controller.lineCount} lines)', '${d.name} copié (${d.controller.lineCount} lignes)'));
        },
        category: tr('Edit', 'Édition'),
        enabled: hasDoc,
      ),
      IdeCommand(
        'find',
        tr('Find in file', 'Rechercher dans le fichier'),
        Icons.find_in_page_outlined,
        () => d?.find.findMode(),
        shortcut: 'Ctrl+F',
        category: tr('Edit', 'Édition'),
        enabled: hasDoc,
      ),
      IdeCommand(
        'replace',
        tr('Replace in file', 'Remplacer dans le fichier'),
        Icons.find_replace_rounded,
        () => d?.find.replaceMode(),
        shortcut: 'Ctrl+H',
        category: tr('Edit', 'Édition'),
        enabled: hasDoc,
      ),
      IdeCommand(
        'searchProject',
        tr('Search in project', 'Rechercher dans le projet'),
        Icons.manage_search_rounded,
        () => _showSide(SideView.search),
        shortcut: 'Ctrl+Maj+F',
        category: tr('Search', 'Rechercher'),
      ),
      IdeCommand(
        'gotoLine',
        tr('Go to line…', 'Aller à la ligne…'),
        Icons.format_list_numbered,
        () => _palette(initial: ':'),
        shortcut: 'Ctrl+G',
        category: 'Navigation',
        enabled: hasDoc,
      ),
      IdeCommand(
        'definition',
        tr('Go to definition', 'Aller à la définition'),
        Icons.subdirectory_arrow_right_rounded,
        _goToDefinition,
        shortcut: 'F12',
        category: 'Code',
        enabled: hasLsp,
      ),
      IdeCommand(
        'references',
        tr('Find references', 'Trouver les références'),
        Icons.manage_search_rounded,
        _findReferences,
        shortcut: 'Maj+F12',
        category: 'Code',
        enabled: hasLsp,
      ),
      IdeCommand(
        'rename',
        tr('Rename symbol', 'Renommer le symbole'),
        Icons.drive_file_rename_outline_rounded,
        _renameSymbol,
        shortcut: 'F2',
        category: 'Code',
        enabled: hasLsp,
      ),
      IdeCommand(
        'fileSymbol',
        tr('Go to symbol in file…', 'Aller au symbole du fichier…'),
        Icons.account_tree_outlined,
        _goToFileSymbol,
        shortcut: 'Ctrl+Maj+O',
        category: 'Navigation',
        enabled: hasLsp,
      ),
      IdeCommand(
        'workspaceSymbol',
        tr('Search symbol in project…', 'Rechercher un symbole dans le projet…'),
        Icons.travel_explore_rounded,
        _goToWorkspaceSymbol,
        shortcut: 'Ctrl+T',
        category: 'Navigation',
      ),
      IdeCommand(
        'hover',
        tr('Symbol documentation', 'Documentation du symbole'),
        Icons.info_outline_rounded,
        _hover,
        category: 'Code',
        enabled: hasLsp,
      ),
      IdeCommand(
        'format',
        tr('Format document', 'Formater le document'),
        Icons.auto_fix_high_outlined,
        _format,
        shortcut: 'Maj+Alt+F',
        category: 'Code',
        enabled: hasLsp,
      ),
      IdeCommand('lsp', tr('Language server status', 'État du serveur de langage'), Icons.bolt_outlined, _lspInfo, category: 'Code', enabled: hasDoc),
      IdeCommand(
        'wrap',
        settings.value.wordWrap ? tr('Disable word wrap', 'Désactiver le retour à la ligne') : tr('Enable word wrap', 'Activer le retour à la ligne'),
        Icons.wrap_text_rounded,
        () => settings.update((s) => s.copyWith(wordWrap: !s.wordWrap)),
        shortcut: 'Alt+Z',
        category: tr('View', 'Affichage'),
      ),
      IdeCommand(
        'zoomIn',
        tr('Bigger text', 'Agrandir le texte'),
        Icons.zoom_in_rounded,
        () => settings.update((s) => s.copyWith(fontSize: s.fontSize + 1)),
        shortcut: 'Ctrl++',
        category: tr('View', 'Affichage'),
      ),
      IdeCommand(
        'zoomOut',
        tr('Smaller text', 'Réduire le texte'),
        Icons.zoom_out_rounded,
        () => settings.update((s) => s.copyWith(fontSize: s.fontSize - 1)),
        shortcut: 'Ctrl+-',
        category: tr('View', 'Affichage'),
      ),
      IdeCommand('git', tr('Source control', 'Contrôle de source'), Icons.call_split_rounded, () => _showSide(SideView.git), category: 'Git'),
      IdeCommand(
        'gitPull',
        'Pull',
        Icons.download_rounded,
        () => _runInTerminal('git pull --rebase', 'git pull'),
        category: 'Git',
      ),
      IdeCommand(
        'gitPush',
        'Push',
        Icons.upload_rounded,
        () => _runInTerminal('git push', 'git push'),
        category: 'Git',
      ),
      IdeCommand(
        'extensions',
        'Extensions',
        Icons.extension_outlined,
        () => _showSide(SideView.extensions),
        category: tr('View', 'Affichage'),
      ),
      IdeCommand('project', tr('Project & remote host', 'Projet & hôte distant'), Icons.dns_outlined, _projectSettings, category: tr('Preferences', 'Préférences')),
      IdeCommand(
        'settings',
        tr('Editor settings', 'Paramètres de l\'éditeur'),
        Icons.settings_outlined,
        _openSettings,
        shortcut: 'Ctrl+,',
        category: tr('Preferences', 'Préférences'),
      ),
    ];
  }

  Future<void> _palette({String initial = ''}) async {
    final r = await showCommandPalette(
      context,
      commands: _commands,
      files: (q) => fs!.quickOpen(q),
      initial: initial,
      goToLine: (line) => _goTo(line, 0),
    );
    switch (r) {
      case RunCommand(:final command):
        await command.run();
      case OpenFile(:final relativePath):
        await openPath(fs!.ctx.join(fs!.root, relativePath));
      case null:
        break;
    }
  }

  void _showSide(SideView v) {
    setState(() {
      sideView = v;
      sideOpenWide = true;
    });
    if (!_wide) _scaffold.currentState?.openDrawer();
  }

  Future<void> _newFile({required bool folder}) async {
    if (!_wide) _scaffold.currentState?.openDrawer();
    setState(() => sideView = SideView.explorer);
    await Future<void>.delayed(const Duration(milliseconds: 250));
    await _tree.currentState?.createIn(fs!.root, folder: folder);
  }

  Future<void> _projectSettings() async {
    final updated = await Navigator.of(
      context,
    ).push<Project>(MaterialPageRoute(builder: (_) => ProjectSettingsScreen(project: project)));
    if (updated != null) setState(() => project = updated);
  }

  Future<void> _openSettings() => Navigator.of(context).push(MaterialPageRoute(builder: (_) => const SettingsScreen()));

  Future<bool> _confirmLeave() async {
    if (settings.value.autoSave) await saveAll(quiet: true);
    if (!docs.any((d) => d.dirty)) return true;
    if (!mounted) return false;
    final r = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(tr('Unsaved changes', 'Modifications non enregistrées')),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, 'discard'), child: Text(tr('Quit without saving', 'Quitter sans enregistrer'))),
          FilledButton(onPressed: () => Navigator.pop(ctx, 'save'), child: Text(tr('Save all', 'Tout enregistrer'))),
        ],
      ),
    );
    if (r == 'save') await saveAll();
    return r == 'discard' || (r == 'save' && !docs.any((d) => d.dirty));
  }

  // ------------------------------------------------------------ build

  double? _pinchStart;
  final _pointers = <int, Offset>{};

  double _pointerSpread() {
    final p = _pointers.values.toList();
    return (p[0] - p[1]).distance;
  }

  /// Two-finger pinch on the editor zooms the code font. A Listener does not
  /// take part in the gesture arena, so scrolling and selection still work.
  Widget _pinchToZoom(Widget child) => Listener(
    onPointerDown: (e) {
      _pointers[e.pointer] = e.position;
      if (_pointers.length == 2) _pinchStart = _pointerSpread();
    },
    onPointerMove: (e) {
      if (!_pointers.containsKey(e.pointer)) return;
      _pointers[e.pointer] = e.position;
      final start = _pinchStart;
      if (_pointers.length == 2 && start != null && start > 0) {
        final ratio = _pointerSpread() / start;
        if ((ratio - 1).abs() > 0.08) {
          final next = (settings.value.fontSize * (ratio > 1 ? 1.06 : 0.94)).roundToDouble();
          if (next != settings.value.fontSize) settings.update((s) => s.copyWith(fontSize: next));
          _pinchStart = _pointerSpread();
        }
      }
    },
    onPointerUp: (e) {
      _pointers.remove(e.pointer);
      _pinchStart = null;
    },
    onPointerCancel: (e) {
      _pointers.remove(e.pointer);
      _pinchStart = null;
    },
    child: child,
  );

  Widget _editor(OpenDoc d) {
    final s = settings.value;
    final et = editorThemeById(s.editorTheme);
    final hl = d.language?.highlight;
    final mode = hl == null ? null : highlightModes[hl];
    final editor = CodeEditor(
      key: ObjectKey(d),
      controller: d.controller,
      findController: d.find,
      wordWrap: s.wordWrap,
      autocompleteSymbols: s.autoCloseBrackets,
      style: CodeEditorStyle(
        fontSize: s.fontSize,
        fontFamily: Ide.codeFont,
        fontFamilyFallback: Ide.codeFallback,
        fontHeight: 1.45,
        textColor: et.text,
        backgroundColor: et.background,
        selectionColor: et.selection,
        highlightColor: const Color(0x553574F0),
        cursorColor: et.cursor,
        cursorLineColor: et.currentLine,
        chunkIndicatorColor: et.lineNumber,
        codeTheme: mode == null
            ? null
            : CodeHighlightTheme(
                languages: {hl!: CodeHighlightThemeMode(mode: mode)},
                theme: et.syntax,
              ),
      ),
      indicatorBuilder: (context, editing, chunk, notifier) => Row(
        children: [
          BreakpointGutter(
            notifier: notifier,
            breakpoints: d.breakpoints,
            execLine: d.execLine,
            onToggle: (line) => _toggleBreakpoint(d, line),
          ),
          DiagnosticGutter(notifier: notifier, diagnostics: d.diagnostics),
          if (s.lineNumbers)
            DefaultCodeLineNumber(
              controller: editing,
              notifier: notifier,
              textStyle: Ide.code(size: s.fontSize * 0.85, color: et.lineNumber),
              focusedTextStyle: Ide.code(size: s.fontSize * 0.85, color: et.lineNumberFocused),
            ),
          DefaultCodeChunkIndicator(width: 16, controller: chunk, notifier: notifier),
        ],
      ),
      findBuilder: (context, controller, readOnly) => FindPanel(controller: controller, readOnly: readOnly),
    );
    return Stack(
      children: [
        Positioned.fill(
          child: _pinchToZoom(
            CodeAutocomplete(
              key: ObjectKey(d.prompts),
              promptsBuilder: d.prompts,
              viewBuilder: (context, notifier, onSelected) =>
                  LspCompletionView(notifier: notifier, onSelected: onSelected, builder: d.prompts),
              child: editor,
            ),
          ),
        ),
        Positioned(left: 0, right: 0, bottom: 0, child: AssistBar(doc: d, onFix: _quickFix)),
        if (isHttpFile(d.path))
          Positioned(
            right: 12,
            bottom: 56,
            child: CodeEditorTapRegion(
              child: FloatingActionButton.extended(
                heroTag: 'http-${d.path}',
                onPressed: _sendHttp,
                icon: const Icon(Icons.send_rounded, size: 18),
                label: Text(tr('Send', 'Envoyer')),
              ),
            ),
          ),
        if (_debug case final dbg?)
          Positioned(top: 8, left: 8, child: DebugToolbar(session: dbg, onRestart: _restartDebug)),
        // Floating actions whenever text is selected: reliable copy/cut on
        // phones, with or without the keyboard (long-press menus are not).
        Positioned(
          top: 8,
          right: 8,
          child: SafeListenableBuilder(
            listenable: d.controller,
            builder: (context) => d.controller.selection.isCollapsed
                ? const SizedBox.shrink()
                : SelectionActionBar(controller: d.controller),
          ),
        ),
      ],
    );
  }

  /// Installs a language server (and its language toolchain when local),
  /// then restarts it for the open files once the install succeeds.
  Future<void> _installLsp(PluginManifest lang) async {
    final pkgs = lang.packages;
    final cmd = !project.isRemote && pkgs.isNotEmpty
        ? 'apk add --no-cache ${pkgs.join(' ')} && ${lang.lsp!.install!}'
        : lang.lsp!.install!;
    await _runInTerminal(cmd, tr('Install ${lang.lsp!.command}', 'Installer ${lang.lsp!.command}'));
    final session = sessions.last;
    void onDone() {
      if (session.state != SessionState.exited) return;
      session.removeListener(onDone);
      if (session.exitCode == 0 && mounted) {
        lsp!.retry(lang.id);
        for (final d in docs.where((d) => d.language?.id == lang.id)) {
          d.detachLsp();
          unawaited(_attachLsp(d));
        }
        _snack(tr('${lang.lsp!.command} installed — code intelligence on', '${lang.lsp!.command} installé — intelligence de code active'));
      }
    }

    session.addListener(onDone);
  }

  Widget _sideContent() {
    final f = fs!;
    return switch (sideView) {
      SideView.explorer => ExplorerView(
        projectName: project.name,
        fs: f,
        treeKey: _tree,
        selectedPath: doc?.path,
        onOpen: (p) => openPath(p),
        onInstallApk: _installApkFile,
        onHistory: _showHistory,
      ),
      SideView.search => SearchView(
        fs: f,
        onReplace: (rel, transform) async {
          final path = f.ctx.join(f.root, rel);
          final open = docs.where((x) => x.path == path).firstOrNull;
          if (open != null) {
            final (text, n) = transform(open.controller.text);
            if (n > 0) setTextMinimal(open.controller, text); // undoable, saved like any edit
            return n;
          }
          final before = await f.read(path);
          final (text, n) = transform(before);
          if (n > 0) {
            unawaited(_history?.record(rel, before));
            await f.write(path, text);
          }
          return n;
        },
        onHit: (rel, line, col) => openPath(f.ctx.join(f.root, rel), line: line, col: col),
      ),
      SideView.git => GitView(
        key: _git,
        fs: f,
        onOpen: (rel) => openPath(f.ctx.join(f.root, rel)),
        runInTerminal: _runInTerminal,
        onStatus: (branch, n) {
          if (mounted) {
            setState(() {
              gitBranch = branch;
              gitChanges = n;
            });
          }
        },
      ),
      SideView.run => RunView(launcher: _launcher, openFile: doc?.path, onRun: runTask),
      SideView.debug => DebugSideView(
        session: _debug,
        breakpoints: _breakpoints,
        relative: f.relative,
        onStart: _startDebug,
        onOpen: (p, line) => openPath(p, line: line),
        onRemoveBreakpoint: (p, line) {
          final open = docs.where((x) => x.path == p).firstOrNull;
          if (open != null) {
            _toggleBreakpoint(open, line);
          } else {
            setState(() => _breakpoints[p]?.remove(line));
            unawaited(_debug?.setBreakpoints(p, {for (final l in _breakpoints[p] ?? <int>{}) l + 1}));
          }
        },
      ),
      SideView.tests => TestsView(fs: f, run: _runAndWait, onOpen: _openTest),
      SideView.extensions => ExtensionsView(detected: _detected),
    };
  }

  Widget _sidePanel() => SidePanel(
    view: sideView,
    gitChanges: gitChanges,
    onView: (v) => setState(() => sideView = v),
    onSettings: _openSettings,
    child: _sideContent(),
  );

  StatusInfo _statusInfo() {
    final d = doc;
    var errors = 0, warnings = 0;
    for (final x in docs) {
      for (final diag in x.diagnostics.value) {
        if (diag.severity == DiagnosticSeverity.error) errors++;
        if (diag.severity == DiagnosticSeverity.warning) warnings++;
      }
    }
    final sel = d?.controller.selection;
    return StatusInfo(
      location: project.isRemote ? (project.remotePath ?? 'SSH') : (LinuxEnv.instance.isReady ? 'linux' : 'local'),
      remote: project.isRemote,
      branch: gitBranch,
      errors: errors,
      warnings: warnings,
      line: sel == null ? null : sel.extentIndex + 1,
      col: sel == null ? null : sel.extentOffset + 1,
      indent: d == null ? null : 'Espaces : ${d.indentSize}',
      eol: d?.lineBreakLabel,
      language: d == null ? null : (d.language?.name ?? 'Texte brut'),
      lsp: d?.language?.lsp == null ? null : lsp?.status.value[d!.language!.id]?.state ?? LspState.starting,
    );
  }

  Widget _welcome() {
    Widget action(IconData icon, String label, String hint, VoidCallback onTap) => InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(8),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
        child: Row(
          children: [
            Icon(icon, size: 19, color: Ide.accent),
            const SizedBox(width: 12),
            Expanded(child: Text(label, style: const TextStyle(fontSize: 14))),
            Text(hint, style: const TextStyle(fontSize: 11.5, color: Ide.textFaint)),
          ],
        ),
      ),
    );
    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(24),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 380),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(project.name, style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w600)),
              const SizedBox(height: 4),
              Text(
                project.isRemote ? tr('Remote project · ${project.remotePath}', 'Projet distant · ${project.remotePath}') : tr('Local project', 'Projet local'),
                style: const TextStyle(color: Ide.textFaint, fontSize: 13),
              ),
              const SizedBox(height: 22),
              Text(tr('START', 'DÉMARRER'), style: Ide.label),
              const SizedBox(height: 6),
              action(Icons.search_rounded, tr('Open file…', 'Ouvrir un fichier…'), 'Ctrl+P', () => _palette()),
              action(Icons.note_add_outlined, tr('New file', 'Nouveau fichier'), '', () => _newFile(folder: false)),
              action(Icons.folder_copy_outlined, tr('Explorer', 'Explorateur'), '', () => _showSide(SideView.explorer)),
              action(Icons.play_circle_outline_rounded, tr('Run / deploy', 'Exécuter / déployer'), 'F5', _runPicker),
              action(Icons.terminal_rounded, 'Terminal', 'Ctrl+J', () => _togglePanel(BottomView.terminal)),
              action(
                Icons.keyboard_command_key_rounded,
                tr('All commands', 'Toutes les commandes'),
                'Ctrl+Maj+P',
                () => _palette(initial: '>'),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _overflowMenu() => PopupMenuButton<String>(
    tooltip: tr('More', 'Plus'),
    icon: const Icon(Icons.more_vert_rounded, size: 21),
    onSelected: (v) => _commands.firstWhere((c) => c.id == v).run(),
    itemBuilder: (_) => [
      for (final id in [
        'saveAll',
        'selectAll',
        'copyAll',
        'docPreview',
        'splitEditor',
        'localHistory',
        'find',
        'definition',
        'references',
        'rename',
        'fileSymbol',
        'format',
        'gotoLine',
        'wrap',
        'project',
        'settings',
      ])
        if (_commands.firstWhere((c) => c.id == id) case final c when c.isEnabled)
          PopupMenuItem(
            value: id,
            child: Row(
              children: [
                Icon(c.icon, size: 18, color: Ide.textMuted),
                const SizedBox(width: 12),
                Expanded(child: Text(c.title)),
                if (c.shortcut != null) Text(c.shortcut!, style: const TextStyle(fontSize: 11, color: Ide.textFaint)),
              ],
            ),
          ),
    ],
  );

  @override
  Widget build(BuildContext context) {
    if (openError != null) {
      return Scaffold(
        appBar: AppBar(title: Text(project.name)),
        body: Center(
          child: Padding(
            padding: const EdgeInsets.all(28),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Icon(Icons.cloud_off_rounded, size: 44, color: Ide.error),
                const SizedBox(height: 14),
                Text(
                  tr('Could not open the project', 'Impossible d\'ouvrir le projet'),
                  style: TextStyle(fontSize: 17, fontWeight: FontWeight.w600),
                ),
                const SizedBox(height: 8),
                Text(
                  '$openError',
                  textAlign: TextAlign.center,
                  style: const TextStyle(color: Ide.textMuted),
                ),
                const SizedBox(height: 18),
                FilledButton.icon(
                  onPressed: () {
                    setState(() => openError = null);
                    _openFs();
                  },
                  icon: const Icon(Icons.refresh_rounded),
                  label: Text(tr('Retry', 'Réessayer')),
                ),
              ],
            ),
          ),
        ),
      );
    }
    if (fs == null) {
      return const Scaffold(body: Center(child: CircularProgressIndicator(strokeWidth: 2)));
    }
    final d = doc;
    final wide = _wide;
    final keyboardOpen = MediaQuery.viewInsetsOf(context).bottom > 0;
    final crumbs = d == null ? <String>[] : fs!.relative(d.path).split(fs!.ctx.separator);

    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) async {
        if (didPop) return;
        if (_scaffold.currentState?.isDrawerOpen ?? false) return Navigator.of(context).pop();
        if (await _confirmLeave() && context.mounted) Navigator.of(context).pop();
      },
      child: CallbackShortcuts(
        bindings: {
          const SingleActivator(LogicalKeyboardKey.keyS, control: true): () => d == null ? null : save(d),
          const SingleActivator(LogicalKeyboardKey.keyP, control: true): () => _palette(),
          const SingleActivator(LogicalKeyboardKey.keyP, control: true, shift: true): () => _palette(initial: '>'),
          const SingleActivator(LogicalKeyboardKey.keyF, control: true, shift: true): () => _showSide(SideView.search),
          const SingleActivator(LogicalKeyboardKey.keyG, control: true): () => _palette(initial: ':'),
          const SingleActivator(LogicalKeyboardKey.keyJ, control: true): () => setState(() => panelOpen = !panelOpen),
          const SingleActivator(LogicalKeyboardKey.keyH, control: true): () => d?.find.replaceMode(),
          const SingleActivator(LogicalKeyboardKey.comma, control: true): _openSettings,
          const SingleActivator(LogicalKeyboardKey.f5): () =>
              _debug?.state == DebugState.stopped ? _debug!.continue_() : _runPicker(),
          const SingleActivator(LogicalKeyboardKey.f5, shift: true): () => _debug?.stop(),
          const SingleActivator(LogicalKeyboardKey.f9): () => doc == null ? null : _toggleBreakpoint(doc!, doc!.controller.selection.extentIndex),
          const SingleActivator(LogicalKeyboardKey.f10): () => _debug?.stepOver(),
          const SingleActivator(LogicalKeyboardKey.f11): () => _debug?.stepIn(),
          const SingleActivator(LogicalKeyboardKey.f11, shift: true): () => _debug?.stepOut(),
          const SingleActivator(LogicalKeyboardKey.f12): _goToDefinition,
          const SingleActivator(LogicalKeyboardKey.f12, shift: true): _findReferences,
          const SingleActivator(LogicalKeyboardKey.f2): _renameSymbol,
          const SingleActivator(LogicalKeyboardKey.keyO, control: true, shift: true): _goToFileSymbol,
          const SingleActivator(LogicalKeyboardKey.keyT, control: true): _goToWorkspaceSymbol,
          const SingleActivator(LogicalKeyboardKey.period, control: true): () => _quickFix(),
          const SingleActivator(LogicalKeyboardKey.backslash, control: true): _toggleSplit,
          const SingleActivator(LogicalKeyboardKey.keyR, control: true, alt: true): _sendHttp,
          const SingleActivator(LogicalKeyboardKey.keyE, control: true): () =>
              _commands.firstWhere((c) => c.id == 'emmet').run(),
          const SingleActivator(LogicalKeyboardKey.slash, control: true): _toggleComment,
          const SingleActivator(LogicalKeyboardKey.keyD, control: true, shift: true): () =>
              doc == null ? null : duplicateSelectedLines(doc!.controller),
          const SingleActivator(LogicalKeyboardKey.keyK, control: true, shift: true): () =>
              doc?.controller.deleteSelectionLines(),
          const SingleActivator(LogicalKeyboardKey.keyV, control: true, shift: true): () =>
              _commands.firstWhere((c) => c.id == 'docPreview').run(),
          const SingleActivator(LogicalKeyboardKey.keyF, shift: true, alt: true): _format,
          const SingleActivator(LogicalKeyboardKey.keyZ, alt: true): () =>
              settings.update((s) => s.copyWith(wordWrap: !s.wordWrap)),
        },
        child: Scaffold(
          key: _scaffold,
          backgroundColor: Ide.editor,
          drawer: wide
              ? null
              : Drawer(
                  width: MediaQuery.sizeOf(context).width * 0.88,
                  child: SafeArea(child: _sidePanel()),
                ),
          body: SafeArea(
            child: Column(
              children: [
                WorkbenchTopBar(
                  projectName: project.name,
                  crumbs: crumbs,
                  onMenu: wide
                      ? () => setState(() => sideOpenWide = !sideOpenWide)
                      : () => _scaffold.currentState?.openDrawer(),
                  onCrumbs: () => _showSide(SideView.explorer),
                  onRun: _runPicker,
                  onPalette: () => _palette(),
                  menu: _overflowMenu(),
                  editing: d?.controller,
                ),
                Expanded(
                  child: Row(
                    children: [
                      if (wide && sideOpenWide) ...[
                        SizedBox(width: 320, child: _sidePanel()),
                        const VerticalDivider(width: 1, color: Ide.border),
                      ],
                      Expanded(
                        child: LayoutBuilder(
                          builder: (context, box) {
                            final terminalTyping = keyboardOpen && _terminalFocus.hasFocus && panelOpen;
                            final showPanel = panelOpen && (!keyboardOpen || terminalTyping);
                            final panelH = !showPanel
                                ? 0.0
                                : terminalTyping
                                ? box.maxHeight
                                : (box.maxHeight * panelFraction).clamp(120.0, box.maxHeight - 120);
                            return Column(
                              children: [
                                if (docs.isNotEmpty && !terminalTyping)
                                  EditorTabStrip(
                                    docs: docs,
                                    current: _rightActive && _rightDoc != null ? _split! : current,
                                    onSelect: (i) => setState(() {
                                      if (_rightActive && _rightDoc != null && i != current) {
                                        _split = i;
                                      } else {
                                        current = i;
                                        if (_split == i) _split = null;
                                        _rightActive = false;
                                      }
                                    }),
                                    onClose: closeDoc,
                                    onMenu: _tabMenu,
                                  ),
                                if (!terminalTyping)
                                  Expanded(
                                    child: _leftDoc == null
                                        ? _welcome()
                                        : (_rightDoc != null && MediaQuery.sizeOf(context).width >= 600)
                                        ? _splitEditors(_leftDoc!, _rightDoc!)
                                        : _editor(_leftDoc!),
                                  ),
                                if (d != null && keyboardOpen && !terminalTyping) CodeKeysBar(
                                    controller: d.controller,
                                    lineComment: d.language?.lineComment,
                                    emmet: emmetApplies(d.language?.id, d.path),
                                  ),
                                if (showPanel) ...[
                                  if (!terminalTyping)
                                    GestureDetector(
                                      behavior: HitTestBehavior.opaque,
                                      onVerticalDragUpdate: (g) => setState(
                                        () => panelFraction = (panelFraction - g.delta.dy / box.maxHeight).clamp(
                                          0.15,
                                          0.85,
                                        ),
                                      ),
                                      child: Container(
                                        height: 12,
                                        color: Ide.panel,
                                        alignment: Alignment.center,
                                        child: Container(
                                          width: 36,
                                          height: 3,
                                          decoration: BoxDecoration(
                                            color: Ide.textFaint,
                                            borderRadius: BorderRadius.circular(2),
                                          ),
                                        ),
                                      ),
                                    ),
                                  SizedBox(
                                    height: terminalTyping ? panelH : panelH - 12,
                                    child: BottomPanel(
                                      key: _panelKey,
                                      terminalFocus: _terminalFocus,
                                      previewUrl: _previewUrl,
                                      previewDisplay: _previewDisplay,
                                      share: _wifiShare,
                                      view: bottomView,
                                      onView: (v) => setState(() => bottomView = v),
                                      onHide: () => setState(() => panelOpen = false),
                                      sessions: sessions,
                                      currentSession: currentSession,
                                      onSelectSession: (i) => setState(() => currentSession = i),
                                      onCloseSession: _closeSession,
                                      onNewShell: _newShell,
                                      docs: docs,
                                      fontSize: settings.value.fontSize,
                                      onProblem: (doc, diag) => openPath(
                                        doc.path,
                                        line: diag.range.start.line,
                                        col: diag.range.start.character,
                                      ),
                                      onBuildProblem: _openBuildProblem,
                                      debug: _debug,
                                    ),
                                  ),
                                ],
                              ],
                            );
                          },
                        ),
                      ),
                    ],
                  ),
                ),
                if (!keyboardOpen)
                  SafeListenableBuilder(
                    listenable: Listenable.merge([if (d != null) d.controller, if (lsp != null) lsp!.status]),
                    builder: (context) => StatusBar(
                      info: _statusInfo(),
                      onLocation: _projectSettings,
                      onBranch: () => _showSide(SideView.git),
                      onProblems: () => _togglePanel(BottomView.problems),
                      onCursor: () => _palette(initial: ':'),
                      onLsp: _lspInfo,
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
