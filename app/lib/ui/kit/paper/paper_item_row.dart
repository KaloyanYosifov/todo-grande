import 'package:flutter/material.dart';

import '../props.dart';
import 'paper_tokens.dart';

Widget paperItemRow(BuildContext context, TgItemRowProps p) {
  final c = KColors.of(context);
  final trailingColor = p.trailingTone == TgTone.neutral
      ? c.text
      : paperToneColor(c, p.trailingTone);
  final row = Container(
    decoration: BoxDecoration(
      color: p.selected ? c.hover : null,
      border: Border(bottom: BorderSide(color: c.border)),
    ),
    padding: const EdgeInsets.symmetric(
      horizontal: KSpace.s4,
      vertical: KSpace.s2 + 2,
    ),
    constraints: const BoxConstraints(minHeight: KSpace.s8),
    child: Row(
      children: [
        if (p.leading != null) ...[
          p.leading!,
          const SizedBox(width: KSpace.s3),
        ],
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                p.title,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: KTextSize.lg,
                  color: p.done ? c.textMuted : c.text,
                  decoration: p.done ? TextDecoration.lineThrough : null,
                ),
              ),
              if (p.subtitle != null)
                Text(
                  p.subtitle!,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: KTextSize.xs, color: c.textMuted),
                ),
            ],
          ),
        ),
        if (p.trailing != null) ...[
          const SizedBox(width: KSpace.s2),
          Text(
            p.trailing!,
            style: TextStyle(fontSize: KTextSize.lg, color: trailingColor),
          ),
        ],
        if (p.trailingIcon != null) ...[
          const SizedBox(width: KSpace.s2),
          Icon(p.trailingIcon, size: KTextSize.xl, color: trailingColor),
        ],
        ...p.actions,
      ],
    ),
  );
  if (p.onTap == null) return row;
  return Semantics(
    container: true,
    label: p.semanticsLabel ?? p.title,
    button: true,
    selected: p.selected,
    excludeSemantics: p.actions.isEmpty && p.leading == null,
    child: InkWell(onTap: p.onTap, child: row),
  );
}
