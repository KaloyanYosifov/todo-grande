import 'package:flutter/widgets.dart';

import '../kit/props.dart';
import '../kit/tg_kit.dart';

/// The generic eventChip component. The active kit draws it.
class TgEventChip extends StatelessWidget {
  const TgEventChip(this.props, {super.key});

  final TgEventChipProps props;

  @override
  Widget build(BuildContext context) =>
      TgKit.of(context).eventChip(context, props);
}
