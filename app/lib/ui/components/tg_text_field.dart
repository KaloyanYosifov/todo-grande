import 'package:flutter/widgets.dart';

import '../kit/props.dart';
import '../kit/tg_kit.dart';

/// The generic textField component. The active kit draws it.
class TgTextField extends StatelessWidget {
  const TgTextField(this.props, {super.key});

  final TgTextFieldProps props;

  @override
  Widget build(BuildContext context) =>
      TgKit.of(context).textField(context, props);
}
