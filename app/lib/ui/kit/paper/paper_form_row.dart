import 'package:flutter/material.dart';

import '../props.dart';
import 'paper_tokens.dart';

Widget paperFormRow(BuildContext context, TgFormRowProps p) {
  final c = KColors.of(context);
  return Container(
    decoration: BoxDecoration(
      border: Border(bottom: BorderSide(color: c.border)),
    ),
    padding: const EdgeInsets.symmetric(
      horizontal: KSpace.s4,
      vertical: KSpace.s2,
    ),
    child: Row(
      children: [
        SizedBox(
          width: 96,
          child: Text(
            p.label,
            style: TextStyle(color: c.textMuted, fontSize: KTextSize.sm),
          ),
        ),
        Expanded(child: p.child),
      ],
    ),
  );
}
