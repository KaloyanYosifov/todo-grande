import 'package:flutter/widgets.dart';

import '../kit/props.dart';
import '../kit/tg_kit.dart';

/// The generic question component. The active kit draws it.
class TgQuestion extends StatelessWidget {
  const TgQuestion(this.props, {super.key});

  final TgQuestionProps props;

  @override
  Widget build(BuildContext context) =>
      TgKit.of(context).question(context, props);
}
