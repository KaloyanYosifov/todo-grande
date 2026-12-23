import 'package:flutter/material.dart';

import '../props.dart';
import 'paper_sheet.dart';
import 'paper_tokens.dart';

Widget paperTabs(BuildContext context, TgTabsProps p) {
  final c = KColors.of(context);
  final sheet = PaperSheetScope.of(context);
  Widget tab(int i) => Semantics(
    container: true,
    label: p.semanticsLabels?[i] ?? p.tabs[i],
    button: true,
    selected: i == p.selected,
    excludeSemantics: true,
    child: InkWell(
      onTap: () => p.onSelect(i),
      child: Container(
        decoration: sheet
            ? BoxDecoration(
                color: i == p.selected ? c.surfaceRaised : null,
                borderRadius: BorderRadius.circular(KRadius.md),
              )
            : BoxDecoration(color: i == p.selected ? c.primary : null),
        padding: EdgeInsets.symmetric(
          horizontal: p.expand ? 0 : KSpace.s4,
          vertical: KSpace.s2,
        ),
        alignment: p.expand ? Alignment.center : null,
        child: Text(
          sheet ? p.tabs[i] : p.tabs[i].toUpperCase(),
          maxLines: 1,
          overflow: TextOverflow.clip,
          style: sheet
              ? TextStyle(
                  fontSize: KTextSize.sm,
                  fontWeight: KWeight.bold,
                  color: i == p.selected ? c.text : c.textMuted,
                )
              : TextStyle(
                  fontSize: KTextSize.sm,
                  letterSpacing: 1.5,
                  color: i == p.selected ? c.primaryText : c.textMuted,
                ),
        ),
      ),
    ),
  );
  return Semantics(
    container: true,
    label: p.label,
    child: Container(
      padding: sheet ? const EdgeInsets.all(3) : null,
      decoration: sheet
          ? BoxDecoration(
              color: c.fill,
              borderRadius: BorderRadius.circular(KRadius.button),
            )
          : BoxDecoration(
              border: Border.all(color: c.primary),
              borderRadius: BorderRadius.circular(KRadius.sm),
            ),
      clipBehavior: Clip.antiAlias,
      child: Row(
        mainAxisSize: p.expand ? MainAxisSize.max : MainAxisSize.min,
        children: [
          for (var i = 0; i < p.tabs.length; i++)
            p.expand ? Expanded(child: tab(i)) : tab(i),
        ],
      ),
    ),
  );
}
