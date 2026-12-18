import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';

/// A [StreamBuilder] that makes its stream once, and again only when
/// [inputs] change. A database watch made in `build` starts its query again
/// on each rebuild.
class Watch<T> extends StatefulWidget {
  const Watch({
    super.key,
    required this.stream,
    required this.builder,
    this.inputs = const [],
  });

  final Stream<T>? Function() stream;
  final AsyncWidgetBuilder<T> builder;

  /// The values that the stream depends on.
  final List<Object?> inputs;

  @override
  State<Watch<T>> createState() => _WatchState<T>();
}

class _WatchState<T> extends State<Watch<T>> {
  late Stream<T>? _stream = widget.stream();

  @override
  void didUpdateWidget(Watch<T> old) {
    super.didUpdateWidget(old);
    if (!listEquals(old.inputs, widget.inputs)) _stream = widget.stream();
  }

  @override
  Widget build(BuildContext context) =>
      StreamBuilder<T>(stream: _stream, builder: widget.builder);
}
