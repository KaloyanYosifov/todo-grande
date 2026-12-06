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
      child: Row(
        children: [
          Expanded(child: Text(p.label, overflow: TextOverflow.ellipsis)),
          Switch(
            value: p.value,
            activeTrackColor: c.primary,
            onChanged: p.onChanged,
          ),
        ],
      ),
    ),
  );
}
