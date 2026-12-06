import 'package:flutter/widgets.dart';

import '../kit/props.dart';
import '../kit/tg_kit.dart';

/// The generic badge component. The active kit draws it.
class TgBadge extends StatelessWidget {
  const TgBadge(this.props, {super.key});

  final TgBadgeProps props;

  @override
  Widget build(BuildContext context) => TgKit.of(context).badge(context, props);
}
