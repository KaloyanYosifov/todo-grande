import 'package:flutter/material.dart';

import '../props.dart';
import 'paper_tokens.dart';

Widget paperNavBar(BuildContext context, TgNavBarProps p) {
  final c = KColors.of(context);
  return Material(
    type: MaterialType.transparency,
    child: Container(
      decoration: BoxDecoration(
        color: c.surface,
        border: Border(top: BorderSide(color: c.border)),
      ),
      child: SafeArea(
        top: false,
        child: Row(
          children: [
            for (final item in p.items)
              Expanded(
                child: Semantics(
                  container: true,
                  label: item.label,
                  button: true,
                  selected: item.selected,
                  excludeSemantics: true,
                  child: InkWell(
                    onTap: item.onTap,
                    child: Container(
                      color: item.selected ? c.hover : null,
                      padding: const EdgeInsets.symmetric(vertical: KSpace.s2),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(
                            item.icon,
                            color: item.selected ? c.primary : c.textMuted,
                          ),
                          Text(
                            item.label,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: KTextSize.xs,
                              fontWeight: item.selected ? KWeight.bold : null,
                              color: item.selected ? c.primary : c.textMuted,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    ),
  );
}
