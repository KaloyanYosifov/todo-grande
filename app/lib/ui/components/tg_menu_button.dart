import 'package:flutter/widgets.dart';

import '../kit/props.dart';
import '../kit/tg_kit.dart';

/// The generic menuButton component. The active kit draws it.
class TgMenuButton extends StatelessWidget {
  const TgMenuButton(this.props, {super.key});

  final TgMenuButtonProps props;

  @override
  Widget build(BuildContext context) =>
      TgKit.of(context).menuButton(context, props);
}
