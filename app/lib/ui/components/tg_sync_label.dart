import 'package:flutter/widgets.dart';

import '../kit/props.dart';
import '../kit/tg_kit.dart';

/// The generic syncLabel component. The active kit draws it.
class TgSyncLabel extends StatelessWidget {
  const TgSyncLabel(this.props, {super.key});

  final TgSyncLabelProps props;

  @override
  Widget build(BuildContext context) =>
      TgKit.of(context).syncLabel(context, props);
}
