import 'package:flutter/widgets.dart';

import '../core/api_client.dart';
import 'widgets.dart';

/// Loads data once, shows a calm spinner, an error with retry, or the
/// content. `reload` lets the content refresh itself after an action.
class AsyncView<T> extends StatefulWidget {
  const AsyncView({super.key, required this.load, required this.builder});
  final Future<T> Function() load;
  final Widget Function(BuildContext context, T data, Future<void> Function() reload) builder;

  @override
  State<AsyncView<T>> createState() => _AsyncViewState<T>();
}

class _AsyncViewState<T> extends State<AsyncView<T>> {
  T? _data;
  Object? _error;
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _reload();
  }

  Future<void> _reload() async {
    setState(() {
      _loading = _data == null;
      _error = null;
    });
    try {
      final d = await widget.load();
      if (!mounted) return;
      setState(() {
        _data = d;
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = e;
        _loading = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final d = _data;
    if (d != null) return widget.builder(context, d, _reload);
    if (_loading) return const EpLoading();
    return EpError(message: describeError(_error), onRetry: _reload);
  }
}

String describeError(Object? e) {
  if (e is ApiException) return e.message;
  if (e is StateError) return e.message;
  return e?.toString() ?? 'Unknown error';
}
