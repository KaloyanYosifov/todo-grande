import 'package:flutter/widgets.dart';

import '../kit/props.dart';
import '../kit/tg_kit.dart';

/// The generic sideBar component. The active kit draws it.
class TgSideBar extends StatelessWidget {
  const TgSideBar(this.props, {super.key});

  final TgSideBarProps props;

  @override
  Widget build(BuildContext context) =>
      TgKit.of(context).sideBar(context, props);
}
