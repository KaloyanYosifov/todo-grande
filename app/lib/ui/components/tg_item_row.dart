import 'package:flutter/widgets.dart';

import '../kit/props.dart';
import '../kit/tg_kit.dart';

/// The generic itemRow component. The active kit draws it.
class TgItemRow extends StatelessWidget {
  const TgItemRow(this.props, {super.key});

  final TgItemRowProps props;

  @override
  Widget build(BuildContext context) =>
      TgKit.of(context).itemRow(context, props);
}
