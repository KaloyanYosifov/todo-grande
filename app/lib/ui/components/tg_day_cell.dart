import 'package:flutter/widgets.dart';

import '../kit/props.dart';
import '../kit/tg_kit.dart';

/// The generic dayCell component. The active kit draws it.
class TgDayCell extends StatelessWidget {
  const TgDayCell(this.props, {super.key});

  final TgDayCellProps props;

  @override
  Widget build(BuildContext context) =>
      TgKit.of(context).dayCell(context, props);
}
