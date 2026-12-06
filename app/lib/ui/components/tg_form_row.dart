import 'package:flutter/widgets.dart';

import '../kit/props.dart';
import '../kit/tg_kit.dart';

/// The generic formRow component. The active kit draws it.
class TgFormRow extends StatelessWidget {
  const TgFormRow(this.props, {super.key});

  final TgFormRowProps props;

  @override
  Widget build(BuildContext context) =>
      TgKit.of(context).formRow(context, props);
}
