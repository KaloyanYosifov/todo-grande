import 'package:flutter/material.dart';

import '../props.dart';
import 'paper_tokens.dart';

Widget paperFormRow(BuildContext context, TgFormRowProps p) {
  final c = KColors.of(context);
  final row = Container(
    decoration: BoxDecoration(
      border: Border(bottom: BorderSide(color: c.border)),
    ),
    constraints: const BoxConstraints(minHeight: KSpace.s8),
    padding: const EdgeInsets.symmetric(horizontal: KSpace.s4, vertical: 2),
    child: Row(
      children: [
        SizedBox(
          width: 112,
          child: Text(
            p.label,
            style: TextStyle(color: c.textMuted, fontSize: KTextSize.sm),
          ),
        ),
        Expanded(
          child: DefaultTextStyle.merge(
            style: TextStyle(fontSize: KTextSize.lg, color: c.text),
            child: p.child,
          ),
        ),
        if (p.onTap != null)
          Icon(Icons.chevron_right, size: KTextSize.xl, color: c.textMuted),
      ],
    ),
  );
  if (p.onTap == null) return row;
  return Semantics(
    container: true,
    button: true,
    label: p.semanticsLabel ?? p.label,
    excludeSemantics: true,
    child: InkWell(onTap: p.onTap, child: row),
  );
}
