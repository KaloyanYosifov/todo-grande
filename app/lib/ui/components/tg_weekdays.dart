import 'package:flutter/widgets.dart';

import '../kit/props.dart';
import '../kit/tg_kit.dart';

/// The generic weekdays component. The active kit draws it.
class TgWeekdays extends StatelessWidget {
  const TgWeekdays(this.props, {super.key});

  final TgWeekdaysProps props;

  @override
  Widget build(BuildContext context) =>
      TgKit.of(context).weekdays(context, props);
}
