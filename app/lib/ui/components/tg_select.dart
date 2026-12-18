import 'package:flutter/widgets.dart';

import '../kit/props.dart';
import '../kit/tg_kit.dart';

/// The generic select component. The active kit draws it.
class TgSelect extends StatelessWidget {
  const TgSelect(this.props, {super.key});

  final TgSelectProps props;

  @override
  Widget build(BuildContext context) =>
      TgKit.of(context).select(context, props);
}
