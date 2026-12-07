import 'package:flutter/material.dart';

import '../props.dart';
import 'paper_tokens.dart';

Widget paperSwitch(BuildContext context, TgSwitchProps p) {
  final c = KColors.of(context);
  return Semantics(
    container: true,
    label: p.label,
    toggled: p.value,
    excludeSemantics: true,
    onTap: p.onChanged == null ? null : () => p.onChanged!(!p.value),
    child: InkWell(
      onTap: p.onChanged == null ? null : () => p.onChanged!(!p.value),
      child: Container(
        padding: const EdgeInsets.only(left: KSpace.s4, right: KSpace.s2),
        decoration: BoxDecoration(
          border: Border(bottom: BorderSide(color: c.border)),
        ),
        child: Row(
          children: [
            Expanded(
              child: Text(
                p.text ?? p.label,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(color: c.textMuted, fontSize: KTextSize.sm),
              ),
            ),
            Switch(
              value: p.value,
              activeTrackColor: c.primary,
              onChanged: p.onChanged,
            ),
          ],
        ),
      ),
    ),
  );
}
