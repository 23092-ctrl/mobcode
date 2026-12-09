import 'package:flutter/material.dart';

import '../../run/test_results.dart';
import '../../run/test_runners.dart';
import '../../workspace/project_fs.dart';
import '../theme/ide_theme.dart';
import '../../l10n.dart';

/// Testing panel: runs the project's tests, lists every case with its
/// status, jumps to failures, re-runs one test or only the failed ones.
class TestsView extends StatefulWidget {
  final ProjectFs fs;

  /// Runs [command] in a terminal and completes when it exits.
  final Future<void> Function(String command, String label) run;

  /// Opens a test's source (path relative to the project, 1-based line), or
  /// searches for the test name when the report has no location.
  final void Function(TestCase t) onOpen;
  const TestsView({super.key, required this.fs, required this.run, required this.onOpen});

  @override
  State<TestsView> createState() => _TestsViewState();
}

class _TestsViewState extends State<TestsView> {
  List<TestRunner>? runners;
  TestRunner? runner;
  List<TestCase> results = const [];
  bool running = false;
  String? note;
  final _collapsed = <String>{};

  @override
  void initState() {
    super.initState();
    _detect();
  }

  Future<void> _detect() async {
    final r = await detectTestRunners(widget.fs);
    if (!mounted) return;
    setState(() {
      runners = r;
      runner = r.isEmpty ? null : r.first;
    });
    if (runner != null) await _loadReport(quiet: true);
  }

  Future<void> _loadReport({bool quiet = false}) async {
    final r = runner;
    if (r == null) return;
    try {
      final text = await widget.fs.read(widget.fs.ctx.join(widget.fs.root, r.report));
      final parsed = r.parse(text);
      if (!mounted) return;
      setState(() {
        results = parsed;
        note = parsed.isEmpty ? tr('No tests found in the report', 'Aucun test trouvé dans le rapport') : null;
      });
    } catch (_) {
      if (!quiet && mounted) setState(() => note = tr('No report: the command failed before the tests (see the terminal)', 'Pas de rapport : la commande a échoué avant les tests (voir le terminal)'));
    }
  }

  Future<void> _run(String command, String label) async {
    setState(() {
      running = true;
      note = null;
    });
    try {
      await widget.run(command, label);
      await _loadReport();
    } finally {
      if (mounted) setState(() => running = false);
    }
  }

  void _details(TestCase t) {
    showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (ctx) => DraggableScrollableSheet(
        expand: false,
        initialChildSize: 0.55,
        builder: (ctx, scroll) => ListView(
          controller: scroll,
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
          children: [
            Row(
              children: [
                _StatusIcon(t.status),
                const SizedBox(width: 8),
                Expanded(child: Text(t.name, style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600))),
              ],
            ),
            const SizedBox(height: 4),
            Text(
              '${t.suite}${t.seconds > 0 ? ' · ${(t.seconds * 1000).round()} ms' : ''}',
              style: const TextStyle(color: Ide.textFaint, fontSize: 12.5),
            ),
            const SizedBox(height: 12),
            Row(
              children: [
                FilledButton.tonalIcon(
                  onPressed: () {
                    Navigator.pop(ctx);
                    widget.onOpen(t);
                  },
                  icon: const Icon(Icons.open_in_new_rounded, size: 18),
                  label: Text(tr('Go to test', 'Aller au test')),
                ),
                const SizedBox(width: 8),
                OutlinedButton.icon(
                  onPressed: running
                      ? null
                      : () {
                          Navigator.pop(ctx);
                          _run(runner!.runOne(t), 'Test : ${t.name}');
                        },
                  icon: const Icon(Icons.replay_rounded, size: 18),
                  label: Text(tr('Rerun', 'Relancer')),
                ),
              ],
            ),
            if (t.message != null) ...[
              const SizedBox(height: 14),
              Container(
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(color: Ide.editor, borderRadius: BorderRadius.circular(8)),
                child: SelectableText(t.message!, style: Ide.code(size: 12, color: const Color(0xFFF5B5BC))),
              ),
            ],
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final rs = runners;
    if (rs == null) return const Center(child: CircularProgressIndicator(strokeWidth: 2));
    if (rs.isEmpty) {
      return Center(
        child: Padding(
          padding: EdgeInsets.all(24),
          child: Text(
            tr('No test framework detected.\npytest, Vitest, Jest, go test, cargo test, PHPUnit, Maven, Gradle.', 'Aucun framework de test détecté.\npytest, Vitest, Jest, go test, cargo test, PHPUnit, Maven, Gradle.'),
            textAlign: TextAlign.center,
            style: TextStyle(color: Ide.textMuted, fontSize: 13),
          ),
        ),
      );
    }
    final r = runner!;
    final passed = results.where((t) => t.status == TestStatus.passed).length;
    final failed = results.where((t) => t.status == TestStatus.failed).toList();
    final skipped = results.where((t) => t.status == TestStatus.skipped).length;
    final bySuite = <String, List<TestCase>>{};
    for (final t in results) {
      bySuite.putIfAbsent(t.suite, () => []).add(t);
    }
    // Suites with failures first, then by name.
    final suites = bySuite.keys.toList()
      ..sort((a, b) {
        final fa = bySuite[a]!.any((t) => t.status == TestStatus.failed) ? 0 : 1;
        final fb = bySuite[b]!.any((t) => t.status == TestStatus.failed) ? 0 : 1;
        return fa != fb ? fa - fb : a.compareTo(b);
      });

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (rs.length > 1)
          SizedBox(
            height: 40,
            child: ListView(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.symmetric(horizontal: 10),
              children: [
                for (final x in rs)
                  Padding(
                    padding: const EdgeInsets.only(right: 6),
                    child: ChoiceChip(
                      label: Text(x.label),
                      selected: x == r,
                      onSelected: (_) {
                        setState(() {
                          runner = x;
                          results = const [];
                        });
                        _loadReport(quiet: true);
                      },
                    ),
                  ),
              ],
            ),
          ),
        Padding(
          padding: const EdgeInsets.fromLTRB(10, 4, 10, 6),
          child: Row(
            children: [
              Expanded(
                child: FilledButton.icon(
                  onPressed: running ? null : () => _run(r.runAll, 'Tests (${r.label})'),
                  icon: running
                      ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2))
                      : const Icon(Icons.play_arrow_rounded),
                  label: Text(running ? tr('Running…', 'En cours…') : tr('Run tests', 'Lancer les tests')),
                ),
              ),
              if (failed.isNotEmpty && !running) ...[
                const SizedBox(width: 6),
                OutlinedButton.icon(
                  style: OutlinedButton.styleFrom(foregroundColor: Ide.error, side: const BorderSide(color: Ide.divider)),
                  onPressed: () async {
                    for (final t in failed) {
                      await _run(r.runOne(t), 'Test : ${t.name}');
                    }
                  },
                  icon: const Icon(Icons.replay_rounded, size: 18),
                  label: Text(tr('Failures (${failed.length})', 'Échecs (${failed.length})')),
                ),
              ],
            ],
          ),
        ),
        if (results.isNotEmpty)
          Padding(
            padding: const EdgeInsets.fromLTRB(14, 0, 14, 6),
            child: Row(
              children: [
                _count(Icons.check_circle_rounded, Ide.success, passed),
                _count(Icons.cancel_rounded, Ide.error, failed.length),
                _count(Icons.remove_circle_outline_rounded, Ide.textFaint, skipped),
                const Spacer(),
                Text(
                  '${results.fold<double>(0, (a, t) => a + t.seconds).toStringAsFixed(2)} s',
                  style: const TextStyle(fontSize: 12, color: Ide.textFaint),
                ),
              ],
            ),
          ),
        if (note != null)
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
            child: Text(note!, style: const TextStyle(fontSize: 12.5, color: Ide.warning)),
          ),
        Expanded(
          child: ListView(
            children: [
              for (final s in suites) ...[
                InkWell(
                  onTap: () => setState(() => _collapsed.contains(s) ? _collapsed.remove(s) : _collapsed.add(s)),
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(8, 8, 12, 4),
                    child: Row(
                      children: [
                        Icon(
                          _collapsed.contains(s) ? Icons.chevron_right_rounded : Icons.expand_more_rounded,
                          size: 18,
                          color: Ide.textMuted,
                        ),
                        _StatusIcon(
                          bySuite[s]!.any((t) => t.status == TestStatus.failed) ? TestStatus.failed : TestStatus.passed,
                        ),
                        const SizedBox(width: 6),
                        Expanded(
                          child: Text(s.isEmpty ? '(racine)' : s, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 13)),
                        ),
                        Text('${bySuite[s]!.length}', style: const TextStyle(fontSize: 11.5, color: Ide.textFaint)),
                      ],
                    ),
                  ),
                ),
                if (!_collapsed.contains(s))
                  for (final t in bySuite[s]!..sort((a, b) => a.status.index == b.status.index ? 0 : (a.status == TestStatus.failed ? -1 : 1)))
                    InkWell(
                      onTap: () => _details(t),
                      child: Padding(
                        padding: const EdgeInsets.fromLTRB(40, 5, 12, 5),
                        child: Row(
                          children: [
                            _StatusIcon(t.status),
                            const SizedBox(width: 8),
                            Expanded(child: Text(t.name, overflow: TextOverflow.ellipsis, style: Ide.code(size: 12.5))),
                            if (t.seconds > 0.05)
                              Text('${t.seconds.toStringAsFixed(2)} s', style: const TextStyle(fontSize: 11, color: Ide.textFaint)),
                          ],
                        ),
                      ),
                    ),
              ],
            ],
          ),
        ),
      ],
    );
  }

  Widget _count(IconData i, Color c, int n) => Padding(
    padding: const EdgeInsets.only(right: 12),
    child: Row(
      children: [
        Icon(i, size: 15, color: c),
        const SizedBox(width: 4),
        Text('$n', style: TextStyle(fontSize: 13, color: c)),
      ],
    ),
  );
}

class _StatusIcon extends StatelessWidget {
  final TestStatus s;
  const _StatusIcon(this.s);
  @override
  Widget build(BuildContext context) => switch (s) {
    TestStatus.passed => const Icon(Icons.check_circle_rounded, size: 16, color: Ide.success),
    TestStatus.failed => const Icon(Icons.cancel_rounded, size: 16, color: Ide.error),
    TestStatus.skipped => const Icon(Icons.remove_circle_outline_rounded, size: 16, color: Ide.textFaint),
  };
}
