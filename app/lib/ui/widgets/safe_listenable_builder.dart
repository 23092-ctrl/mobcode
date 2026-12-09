import 'package:flutter/scheduler.dart';
import 'package:flutter/widgets.dart';

/// Like [ListenableBuilder], but tolerates notifications fired while the tree
/// is building (re_editor's controller notifies during the editor's first
/// build): the rebuild is then deferred to after the frame instead of
/// asserting "setState() called during build".
class SafeListenableBuilder extends StatefulWidget {
  final Listenable listenable;
  final WidgetBuilder builder;
  const SafeListenableBuilder({super.key, required this.listenable, required this.builder});

  @override
  State<SafeListenableBuilder> createState() => _SafeListenableBuilderState();
}

class _SafeListenableBuilderState extends State<SafeListenableBuilder> {
  bool _pending = false;

  @override
  void initState() {
    super.initState();
    widget.listenable.addListener(_changed);
  }

  @override
  void didUpdateWidget(SafeListenableBuilder old) {
    super.didUpdateWidget(old);
    if (old.listenable != widget.listenable) {
      old.listenable.removeListener(_changed);
      widget.listenable.addListener(_changed);
    }
  }

  @override
  void dispose() {
    widget.listenable.removeListener(_changed);
    super.dispose();
  }

  void _changed() {
    if (!mounted || _pending) return;
    if (SchedulerBinding.instance.schedulerPhase == SchedulerPhase.persistentCallbacks) {
      _pending = true;
      SchedulerBinding.instance.addPostFrameCallback((_) {
        _pending = false;
        if (mounted) setState(() {});
      });
    } else {
      setState(() {});
    }
  }

  @override
  Widget build(BuildContext context) => widget.builder(context);
}
