import 'package:flutter/material.dart';

import '../props.dart';
import 'paper_tokens.dart';

Widget paperItemRow(BuildContext context, TgItemRowProps p) {
  final c = KColors.of(context);
  final trailingColor = p.trailingTone == TgTone.neutral
      ? c.text
      : paperToneColor(c, p.trailingTone);
  final titleStyle = TextStyle(
    fontSize: p.inline ? KTextSize.md + 1 : KTextSize.lg,
    color: p.done ? c.textMuted : c.text,
    decoration: p.done ? TextDecoration.lineThrough : null,
  );
  final subtitleStyle = TextStyle(fontSize: KTextSize.xs, color: c.textMuted);
  final Widget text = p.inline
      ? Text.rich(
          TextSpan(
            children: [
              TextSpan(text: p.title, style: titleStyle),
              if (p.subtitle != null)
                TextSpan(
                  text: '   ${p.subtitle}',
                  style: subtitleStyle.copyWith(fontSize: KTextSize.sm),
                ),
            ],
          ),
        )
      : Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(p.title, overflow: TextOverflow.ellipsis, style: titleStyle),
            if (p.subtitleIcon != null || p.subtitleAlert != null)
              Row(
                children: [
                  if (p.subtitleIcon != null) ...[
                    Icon(
                      p.subtitleIcon,
                      size: KTextSize.sm,
                      color: c.textMuted,
                    ),
                    const SizedBox(width: KSpace.s1),
                  ],
                  if (p.subtitle != null)
                    Flexible(
                      child: Text(
                        p.subtitle!,
                        overflow: TextOverflow.ellipsis,
                        style: subtitleStyle,
                      ),
                    ),
                  if (p.subtitleAlert != null) ...[
                    const SizedBox(width: KSpace.s2),
                    Text(
                      p.subtitleAlert!,
                      style: subtitleStyle.copyWith(color: c.danger),
                    ),
                  ],
                ],
              )
            else if (p.subtitle != null)
              Text(
                p.subtitle!,
                overflow: TextOverflow.ellipsis,
                style: subtitleStyle,
              ),
          ],
        );
  final row = Container(
    decoration: BoxDecoration(
      color: p.selected ? c.hover : null,
      border: p.inline ? null : Border(bottom: BorderSide(color: c.border)),
    ),
    padding: EdgeInsets.symmetric(
      horizontal: p.inline ? 0 : KSpace.s4,
      vertical: p.inline ? 0 : KSpace.s2 + 2,
    ),
    constraints: BoxConstraints(minHeight: p.inline ? 40 : KSpace.s8),
    child: Row(
      children: [
        if (p.leading != null) ...[
          p.leading!,
          const SizedBox(width: KSpace.s3),
        ],
        Expanded(child: text),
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
