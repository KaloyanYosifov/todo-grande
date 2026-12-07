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
          clipBehavior: Clip.hardEdge,
          decoration: BoxDecoration(
            color: paperCalendarFill(c, p.colorKey),
            borderRadius: BorderRadius.circular(KRadius.sm),
          ),
          child: Container(
            padding: const EdgeInsets.fromLTRB(6, 2, 6, 2),
            decoration: BoxDecoration(
              border: Border(left: BorderSide(color: color, width: 3)),
            ),
            child: Text.rich(
              TextSpan(
                children: [
                  if (p.time != null) TextSpan(text: '${p.time} '),
                  if (p.task) paperTaskMark(p.done, c.text),
                  TextSpan(
                    text: p.title,
                    style: TextStyle(
                      decoration: p.done ? TextDecoration.lineThrough : null,
                    ),
                  ),
                ],
              ),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(fontSize: KTextSize.xs, color: c.text),
            ),
          ),
        ),
      ),
    ),
  );
}
