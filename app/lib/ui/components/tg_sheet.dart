import 'package:flutter/widgets.dart';

import '../kit/props.dart';
import '../kit/tg_kit.dart';

/// The generic sheet component. The active kit draws it.
class TgSheet extends StatelessWidget {
  const TgSheet(this.props, {super.key});

  final TgSheetProps props;

  @override
  Widget build(BuildContext context) => TgKit.of(context).sheet(context, props);
}
