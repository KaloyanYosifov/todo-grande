import 'package:flutter/widgets.dart';

import '../kit/props.dart';
import '../kit/tg_kit.dart';

/// The generic empty component. The active kit draws it.
class TgEmpty extends StatelessWidget {
  const TgEmpty(this.props, {super.key});

  final TgEmptyProps props;

  @override
  Widget build(BuildContext context) => TgKit.of(context).empty(context, props);
}
