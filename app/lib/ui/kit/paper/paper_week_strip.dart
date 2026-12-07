import 'package:flutter/material.dart';

import '../props.dart';
import 'paper_tokens.dart';

Widget paperWeekStrip(BuildContext context, TgWeekStripProps p) {
  final c = KColors.of(context);
  Widget day(int i) {
    final selected = i == p.selected;
    return Semantics(
      container: true,
      label: p.semanticsLabels[i],
      button: true,
      selected: selected,
      excludeSemantics: true,
      child: InkWell(
        onTap: () => p.onSelect(i),
        customBorder: const CircleBorder(),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              p.letters[i],
              style: TextStyle(fontSize: KTextSize.xs, color: c.textMuted),
            ),
            Container(
              width: 32,
              height: 32,
              alignment: Alignment.center,
              decoration: selected
                  ? BoxDecoration(color: c.primary, shape: BoxShape.circle)
                  : null,
              child: Text(
                p.days[i],
                style: TextStyle(
                  fontSize: KTextSize.lg,
                  color: selected ? c.primaryText : c.text,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  return Row(
    children: [for (var i = 0; i < p.days.length; i++) Expanded(child: day(i))],
  );
}
