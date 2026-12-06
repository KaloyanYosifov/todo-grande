import 'package:flutter/widgets.dart';

import '../kit/props.dart';
import '../kit/tg_kit.dart';

/// The generic checkbox component. The active kit draws it.
class TgCheckbox extends StatelessWidget {
  const TgCheckbox(this.props, {super.key});

  final TgCheckboxProps props;

  @override
  Widget build(BuildContext context) =>
      TgKit.of(context).checkbox(context, props);
}
