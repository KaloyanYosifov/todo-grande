import 'package:flutter/material.dart';

import '../props.dart';
import 'paper_tokens.dart';

Widget paperMenuButton(BuildContext context, TgMenuButtonProps p) {
  final c = KColors.of(context);
  return Semantics(
    container: true,
    label: p.semanticsLabel,
    value: p.options[p.selected],
    button: true,
    excludeSemantics: true,
    child: PopupMenuButton<int>(
      tooltip: p.semanticsLabel,
      initialValue: p.selected,
      onSelected: p.onSelect,
      color: c.surfaceRaised,
      itemBuilder: (_) => [
        for (var i = 0; i < p.options.length; i++)
          PopupMenuItem(value: i, child: Text(p.options[i])),
      ],
      child: Container(
        padding: const EdgeInsets.symmetric(
          horizontal: KSpace.s3,
          vertical: KSpace.s1 + 2,
        ),
        decoration: BoxDecoration(
          color: c.surfaceRaised,
          border: Border.all(color: c.border),
          borderRadius: BorderRadius.circular(KRadius.lg),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              p.options[p.selected],
              style: TextStyle(fontSize: KTextSize.sm, color: c.text),
            ),
            Icon(Icons.arrow_drop_down, size: 18, color: c.text),
          ],
        ),
      ),
    ),
  );
}
