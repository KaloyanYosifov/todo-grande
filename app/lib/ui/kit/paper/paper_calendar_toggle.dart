import 'package:flutter/material.dart';

import '../props.dart';
import 'paper_tokens.dart';

Widget paperCalendarToggle(BuildContext context, TgCalendarToggleProps p) {
  final c = KColors.of(context);
  final onTap = p.onChanged == null ? null : () => p.onChanged!(!p.value);
  return Semantics(
    container: true,
    label: p.semanticsLabel,
    checked: p.value,
    excludeSemantics: true,
    onTap: onTap,
    child: InkWell(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.only(left: KSpace.s4, right: KSpace.s1),
        child: Row(
          children: [
            Container(
              width: 10,
              height: 10,
              decoration: BoxDecoration(
                color: paperCalendarColor(c, p.colorKey),
                borderRadius: BorderRadius.circular(3),
              ),
            ),
            const SizedBox(width: KSpace.s2),
            Expanded(
              child: Text(
                p.name,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(color: c.text),
              ),
            ),
            Checkbox(
              value: p.value,
              activeColor: c.primary,
              side: BorderSide(color: c.textMuted),
              onChanged: p.onChanged == null
                  ? null
                  : (v) => p.onChanged!(v ?? false),
            ),
          ],
        ),
      ),
    ),
  );
}
