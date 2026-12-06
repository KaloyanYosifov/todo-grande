import 'package:flutter/widgets.dart';

import '../kit/props.dart';
import '../kit/tg_kit.dart';

/// The generic summaryBoard component. The active kit draws it.
class TgSummaryBoard extends StatelessWidget {
  const TgSummaryBoard(this.props, {super.key});

  final TgSummaryBoardProps props;

  @override
  Widget build(BuildContext context) =>
      TgKit.of(context).summaryBoard(context, props);
}
