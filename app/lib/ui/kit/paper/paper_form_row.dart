import 'package:flutter/material.dart';

import '../props.dart';
import 'paper_sheet.dart';
import 'paper_tokens.dart';

Widget paperFormRow(BuildContext context, TgFormRowProps p) {
  final c = KColors.of(context);
  final sheet = PaperSheetScope.of(context);
  final row = Container(
    decoration: BoxDecoration(
      border: Border(bottom: BorderSide(color: c.border)),
    ),
    constraints: BoxConstraints(minHeight: sheet ? 52 : KSpace.s8),
    padding: const EdgeInsets.symmetric(horizontal: KSpace.s4, vertical: 2),
    child: Row(
      children: [
        if (sheet) ...[
          if (p.icon != null) ...[
            paperIconTile(c, p.icon!),
            const SizedBox(width: KSpace.s3),
          ],
          Text(
            p.label,
            style: TextStyle(color: c.text, fontSize: KTextSize.md),
          ),
          const SizedBox(width: KSpace.s3),
        ] else
          SizedBox(
            width: 112,
            child: Text(
              p.label,
              style: TextStyle(color: c.textMuted, fontSize: KTextSize.sm),
            ),
          ),
        Expanded(
          child: DefaultTextStyle.merge(
            style: sheet
                ? TextStyle(
                    fontSize: KTextSize.md,
                    fontWeight: KWeight.medium,
                    color: c.text,
                  )
                : TextStyle(fontSize: KTextSize.lg, color: c.text),
            textAlign: sheet ? TextAlign.end : null,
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
