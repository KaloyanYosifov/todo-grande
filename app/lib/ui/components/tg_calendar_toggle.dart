import 'package:flutter/widgets.dart';

import '../kit/props.dart';
import '../kit/tg_kit.dart';

/// The generic calendarToggle component. The active kit draws it.
class TgCalendarToggle extends StatelessWidget {
  const TgCalendarToggle(this.props, {super.key});

  final TgCalendarToggleProps props;

  @override
  Widget build(BuildContext context) =>
      TgKit.of(context).calendarToggle(context, props);
}
