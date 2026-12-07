import 'package:flutter/widgets.dart';

import '../kit/props.dart';
import '../kit/tg_kit.dart';

/// The generic panel component. The active kit draws it.
class TgPanel extends StatelessWidget {
  const TgPanel(this.props, {super.key});

  final TgPanelProps props;

  @override
  Widget build(BuildContext context) => TgKit.of(context).panel(context, props);
}
