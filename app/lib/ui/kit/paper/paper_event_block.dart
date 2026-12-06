import 'package:flutter/material.dart';

import '../props.dart';
import 'paper_tokens.dart';

Widget paperEventBlock(BuildContext context, TgEventBlockProps p) {
  final c = KColors.of(context);
  final color = paperCalendarColor(c, p.colorKey);
  final block = Container(
    clipBehavior: Clip.hardEdge,
    decoration: BoxDecoration(
      color: Color.alphaBlend(color.withValues(alpha: 0.14), c.surfaceRaised),
      borderRadius: BorderRadius.circular(KRadius.sm),
      border: p.dashed ? Border.all(color: color, width: 1) : null,
    ),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Container(width: 3, color: color),
        Expanded(
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: KSpace.s1, vertical: 2),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Flexible(
                  child: Text(
                    p.title,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: KTextSize.xs,
                      color: c.text,
                      fontWeight: KWeight.medium,
                      decoration: p.done ? TextDecoration.lineThrough : null,
                    ),
                  ),
                ),
                if (p.subtitle != null)
                  Flexible(
                    child: Text(
                      p.subtitle!,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontSize: KTextSize.xs, color: c.textMuted),
                    ),
                  ),
              ],
            ),
          ),
        ),
      ],
    ),
  );
  return Semantics(
    container: true,
    label: p.subtitle == null ? p.title : '${p.title}, ${p.subtitle}',
    button: p.onTap != null,
    excludeSemantics: true,
    child: GestureDetector(onTap: p.onTap, child: block),
  );
}
