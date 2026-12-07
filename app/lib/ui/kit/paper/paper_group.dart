import 'package:flutter/material.dart';

import '../props.dart';
import 'paper_tokens.dart';

Widget paperGroup(BuildContext context, TgGroupProps p) {
  final c = KColors.of(context);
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
