import 'package:flutter/material.dart';

import '../props.dart';
import 'paper_sheet.dart';
import 'paper_tokens.dart';

Widget paperGroup(BuildContext context, TgGroupProps p) {
  final c = KColors.of(context);
  if (PaperSheetScope.of(context)) return _box(c, p);
  final title = switch (p.style) {
    TgGroupStyle.band => Container(
      padding: const EdgeInsets.symmetric(
        horizontal: KSpace.s4,
        vertical: KSpace.s2,
      ),
      decoration: BoxDecoration(
        color: c.hover,
        border: Border(bottom: BorderSide(color: c.border)),
      ),
      child: Text(
        p.title,
        style: TextStyle(fontSize: KTextSize.sm, color: c.text),
      ),
    ),
    TgGroupStyle.label => Padding(
      padding: const EdgeInsets.fromLTRB(
        KSpace.s5,
        KSpace.s3,
        KSpace.s4,
        KSpace.s1,
      ),
      child: Text(
        p.title,
        style: TextStyle(fontSize: KTextSize.sm, color: c.textMuted),
      ),
    ),
  };
  return Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    mainAxisSize: MainAxisSize.min,
    children: [
      Semantics(header: true, child: title),
      ...p.children,
    ],
  );
}

/// A group in a sheet: a rounded box, with a small title above it if it has
/// one.
Widget _box(KColors c, TgGroupProps p) {
  final radius = BorderRadius.circular(KRadius.box);
  return Padding(
    padding: const EdgeInsets.fromLTRB(KSpace.s5, 0, KSpace.s5, KSpace.s3),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        if (p.title.isNotEmpty)
          Padding(
            padding: const EdgeInsets.fromLTRB(
              KSpace.s1,
              KSpace.s1,
              KSpace.s1,
              KSpace.s2,
            ),
            child: Semantics(
              header: true,
              child: Text(
                p.title,
                style: TextStyle(fontSize: KTextSize.sm, color: c.textMuted),
              ),
            ),
          ),
        Container(
          clipBehavior: Clip.antiAlias,
          decoration: BoxDecoration(color: c.surface, borderRadius: radius),
          // The border lies on the line under the last row.
          foregroundDecoration: BoxDecoration(
            border: Border.all(color: c.border),
            borderRadius: radius,
          ),
          child: Material(
            type: MaterialType.transparency,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: p.children,
            ),
          ),
        ),
      ],
    ),
  );
}
