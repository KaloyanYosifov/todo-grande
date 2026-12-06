import 'package:flutter/widgets.dart';

import '../kit/props.dart';
import '../kit/tg_kit.dart';

/// The generic eventBlock component. The active kit draws it.
class TgEventBlock extends StatelessWidget {
  const TgEventBlock(this.props, {super.key});

  final TgEventBlockProps props;

  @override
  Widget build(BuildContext context) =>
      TgKit.of(context).eventBlock(context, props);
}
