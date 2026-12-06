import 'package:flutter/widgets.dart';

import '../kit/props.dart';
import '../kit/tg_kit.dart';

/// The generic alert component. The active kit draws it.
class TgAlert extends StatelessWidget {
  const TgAlert(this.props, {super.key});

  final TgAlertProps props;

  @override
  Widget build(BuildContext context) => TgKit.of(context).alert(context, props);
}
