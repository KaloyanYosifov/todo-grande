import 'package:flutter/material.dart';

import '../props.dart';
import 'paper_tokens.dart';

Widget paperBadge(BuildContext context, TgBadgeProps p) {
  final c = KColors.of(context);
  final color = paperToneColor(c, p.tone);
  return Container(
    padding: const EdgeInsets.symmetric(horizontal: KSpace.s2, vertical: 2),
    decoration: BoxDecoration(
      border: Border.all(color: color),
      borderRadius: BorderRadius.circular(KRadius.sm),
    ),
    child: Text(
      p.text,
      style: TextStyle(fontSize: KTextSize.xs, color: color),
    ),
  );
}
