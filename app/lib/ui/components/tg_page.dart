import 'package:flutter/widgets.dart';

import '../kit/props.dart';
import '../kit/tg_kit.dart';

/// The generic page component. The active kit draws it.
class TgPage extends StatelessWidget {
  const TgPage(this.props, {super.key});

  final TgPageProps props;

  @override
  Widget build(BuildContext context) => TgKit.of(context).page(context, props);
}
