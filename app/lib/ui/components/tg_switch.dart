import 'package:flutter/widgets.dart';

import '../kit/props.dart';
import '../kit/tg_kit.dart';

/// The generic switch component. The active kit draws it.
class TgSwitch extends StatelessWidget {
  const TgSwitch(this.props, {super.key});

  final TgSwitchProps props;

  @override
  Widget build(BuildContext context) =>
      TgKit.of(context).switch_(context, props);
}
