import 'package:flutter/widgets.dart';

import '../kit/props.dart';
import '../kit/tg_kit.dart';

/// The generic weekStrip component. The active kit draws it.
class TgWeekStrip extends StatelessWidget {
  const TgWeekStrip(this.props, {super.key});

  final TgWeekStripProps props;

  @override
  Widget build(BuildContext context) =>
      TgKit.of(context).weekStrip(context, props);
}
