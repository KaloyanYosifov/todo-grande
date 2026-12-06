import 'package:flutter/material.dart';

import '../props.dart';
import 'paper_tokens.dart';

Widget paperSheet(BuildContext context, TgSheetProps p) {
  final c = KColors.of(context);
  return Container(
    constraints: const BoxConstraints(maxWidth: KLayout.sheetMaxWidth),
    decoration: BoxDecoration(
      color: c.surfaceRaised,
      borderRadius: BorderRadius.circular(KRadius.md),
      boxShadow: KShadow.panel,
    ),
    child: Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.all(KSpace.s4),
          child: Semantics(
            header: true,
            child: Text(
              p.title,
              style: TextStyle(
                fontSize: KTextSize.lg,
                fontWeight: KWeight.medium,
                color: c.text,
              ),
            ),
          ),
        ),
        Flexible(child: SingleChildScrollView(child: p.child)),
        if (p.actions.isNotEmpty)
          Padding(
            padding: const EdgeInsets.all(KSpace.s3),
            child: Wrap(
              alignment: WrapAlignment.end,
              spacing: KSpace.s2,
              runSpacing: KSpace.s2,
              children: p.actions,
            ),
          ),
      ],
    ),
  );
}
