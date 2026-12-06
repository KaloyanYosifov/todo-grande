import 'package:flutter/widgets.dart';

import '../kit/props.dart';
import '../kit/tg_kit.dart';

/// The generic button component. The active kit draws it.
class TgButton extends StatelessWidget {
  const TgButton(this.props, {super.key});

  final TgButtonProps props;

  @override
  Widget build(BuildContext context) =>
      TgKit.of(context).button(context, props);
}
