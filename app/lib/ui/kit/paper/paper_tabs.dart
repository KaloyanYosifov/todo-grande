import 'package:flutter/material.dart';

import '../props.dart';
import 'paper_tokens.dart';

Widget paperTabs(BuildContext context, TgTabsProps p) {
  final c = KColors.of(context);
  Widget tab(int i) => Semantics(
    container: true,
    label: p.semanticsLabels?[i] ?? p.tabs[i],
    button: true,
    selected: i == p.selected,
    excludeSemantics: true,
    child: InkWell(
      onTap: () => p.onSelect(i),
      child: Container(
        color: i == p.selected ? c.primary : null,
        padding: EdgeInsets.symmetric(
          horizontal: p.expand ? 0 : KSpace.s4,
          vertical: KSpace.s2,
        ),
        alignment: p.expand ? Alignment.center : null,
        child: Text(
          p.tabs[i].toUpperCase(),
          maxLines: 1,
          overflow: TextOverflow.clip,
          style: TextStyle(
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
      decoration: BoxDecoration(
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
