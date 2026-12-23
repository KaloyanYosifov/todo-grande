import 'package:flutter/material.dart';

import '../props.dart';
import 'paper_tokens.dart';

Widget paperCheckbox(BuildContext context, TgCheckboxProps p) {
  final c = KColors.of(context);
  return Semantics(
    container: true,
    label: p.label,
    checked: p.value,
    excludeSemantics: true,
    onTap: p.onChanged == null ? null : () => p.onChanged!(!p.value),
    child: Transform.scale(
      scale: p.round ? 1.3 : 1,
      child: Checkbox(
        value: p.value,
        shape: p.round ? const CircleBorder() : null,
        visualDensity: p.round ? VisualDensity.standard : null,
        materialTapTargetSize: p.round ? MaterialTapTargetSize.padded : null,
        activeColor: c.primary,
        side: BorderSide(color: c.textMuted),
        onChanged: p.onChanged == null ? null : (v) => p.onChanged!(v ?? false),
      ),
    ),
  );
}
