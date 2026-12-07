import 'package:flutter/material.dart';

import '../props.dart';
import 'paper_tokens.dart';

Widget paperPanel(BuildContext context, TgPanelProps p) {
  final c = KColors.of(context);
  return Container(
    clipBehavior: Clip.antiAlias,
    decoration: BoxDecoration(
      color: c.surface,
      borderRadius: BorderRadius.circular(KRadius.md),
      boxShadow: KShadow.panel,
    ),
    child: p.child,
  );
}
