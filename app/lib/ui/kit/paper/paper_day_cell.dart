import 'package:flutter/material.dart';

import '../props.dart';
import 'paper_tokens.dart';

Widget paperDayCell(BuildContext context, TgDayCellProps p) {
  final c = KColors.of(context);
  return Semantics(
    container: true,
    label: p.semanticsLabel,
    button: p.onTap != null,
    child: InkWell(
      onTap: p.onTap,
      child: Container(
        decoration: BoxDecoration(
          color: p.inMonth ? null : c.hover,
          border: Border(
            right: BorderSide(color: c.border),
            bottom: BorderSide(color: c.border),
          ),
        ),
        padding: const EdgeInsets.fromLTRB(
          KSpace.s1,
          KSpace.s1,
          KSpace.s1,
          KSpace.s2,
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            Align(
              alignment: Alignment.topLeft,
              child: Container(
                margin: const EdgeInsets.only(bottom: 2),
                padding: EdgeInsets.symmetric(
                  horizontal: p.isToday ? 7 : KSpace.s1,
                  vertical: 2,
                ),
                decoration: p.isToday
                    ? BoxDecoration(
                        color: c.primary,
                        borderRadius: BorderRadius.circular(10),
                      )
                    : null,
                child: Text(
                  p.label ?? '${p.day}',
                  style: TextStyle(
                    fontSize: KTextSize.sm,
                    fontWeight: p.isToday ? KWeight.bold : null,
                    color: p.isToday
                        ? c.primaryText
                        : (p.inMonth ? c.text : c.textMuted),
                  ),
                ),
              ),
            ),
            ...p.chips,
            if (p.moreCount > 0)
              Text(
                '+${p.moreCount} more',
                maxLines: 1,
                style: TextStyle(fontSize: KTextSize.xs, color: c.textMuted),
              ),
          ],
        ),
      ),
    ),
  );
}
