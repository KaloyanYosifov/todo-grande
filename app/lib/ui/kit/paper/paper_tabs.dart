import 'package:flutter/material.dart';

import '../props.dart';
import 'paper_tokens.dart';

Widget paperTabs(BuildContext context, TgTabsProps p) {
  final c = KColors.of(context);
  return Semantics(
    container: true,
    label: p.label,
    child: Container(
      decoration: BoxDecoration(
        border: Border.all(color: c.border),
        borderRadius: BorderRadius.circular(KRadius.sm),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          for (var i = 0; i < p.tabs.length; i++)
            Semantics(
              container: true,
              label: p.tabs[i],
              button: true,
              selected: i == p.selected,
              excludeSemantics: true,
              child: InkWell(
                onTap: () => p.onSelect(i),
                child: Container(
                  color: i == p.selected ? c.primary : null,
                  padding: const EdgeInsets.symmetric(
                    horizontal: KSpace.s3,
                    vertical: KSpace.s1,
                  ),
                  child: Text(
                    p.tabs[i],
                    style: TextStyle(
                      fontSize: KTextSize.sm,
                      color: i == p.selected ? c.primaryText : c.text,
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    ),
  );
}
