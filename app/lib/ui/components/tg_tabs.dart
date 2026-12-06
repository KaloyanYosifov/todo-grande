import 'package:flutter/widgets.dart';

import '../kit/props.dart';
import '../kit/tg_kit.dart';

/// The generic tabs component. The active kit draws it.
class TgTabs extends StatelessWidget {
  const TgTabs(this.props, {super.key});

  final TgTabsProps props;

  @override
  Widget build(BuildContext context) => TgKit.of(context).tabs(context, props);
}
