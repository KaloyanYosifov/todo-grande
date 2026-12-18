import 'package:flutter/widgets.dart';

import '../kit/props.dart';
import '../kit/tg_kit.dart';

/// The generic app mark. The active kit draws it.
class TgBrand extends StatelessWidget {
  const TgBrand(this.props, {super.key});

  final TgBrandProps props;

  @override
  Widget build(BuildContext context) => TgKit.of(context).brand(context, props);
}
