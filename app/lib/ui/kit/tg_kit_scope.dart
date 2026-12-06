import 'package:flutter/widgets.dart';

import 'tg_kit.dart';

/// Gives the active kit to the generic components below it. The app root
/// picks the kit.
class TgKitScope extends InheritedWidget {
  const TgKitScope({super.key, required this.kit, required super.child});

  final TgKit kit;

  @override
  bool updateShouldNotify(TgKitScope oldWidget) =>
      !identical(kit, oldWidget.kit);
}
