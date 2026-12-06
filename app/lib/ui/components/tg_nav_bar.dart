import 'package:flutter/widgets.dart';

import '../kit/props.dart';
import '../kit/tg_kit.dart';

/// The generic navBar component. The active kit draws it.
class TgNavBar extends StatelessWidget {
  const TgNavBar(this.props, {super.key});

  final TgNavBarProps props;

  @override
  Widget build(BuildContext context) =>
      TgKit.of(context).navBar(context, props);
}
