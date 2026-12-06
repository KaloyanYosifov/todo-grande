import 'package:flutter/widgets.dart';

import '../kit/props.dart';
import '../kit/tg_kit.dart';

/// The generic group component. The active kit draws it.
class TgGroup extends StatelessWidget {
  const TgGroup(this.props, {super.key});

  final TgGroupProps props;

  @override
  Widget build(BuildContext context) => TgKit.of(context).group(context, props);
}
