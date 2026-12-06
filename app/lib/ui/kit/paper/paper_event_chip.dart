import 'package:flutter/material.dart';

import '../props.dart';
import 'paper_tokens.dart';

Widget paperEventChip(BuildContext context, TgEventChipProps p) {
  final c = KColors.of(context);
  final color = paperCalendarColor(c, p.colorKey);
  return Semantics(
    container: true,
    label: p.title,
    button: p.onTap != null,
    excludeSemantics: true,
    child: GestureDetector(
      onTap: p.onTap,
      child: MouseRegion(
        cursor: p.onTap == null ? MouseCursor.defer : SystemMouseCursors.click,
        child: Container(
          margin: const EdgeInsets.only(bottom: 2),
          padding: const EdgeInsets.symmetric(horizontal: KSpace.s1),
          decoration: BoxDecoration(
            color: Color.alphaBlend(
              color.withValues(alpha: 0.14),
              c.surfaceRaised,
            ),
            border: Border(left: BorderSide(color: color, width: 3)),
          ),
          child: Text(
            p.title,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(fontSize: KTextSize.xs, color: c.text),
          ),
        ),
      ),
    ),
  );
}
