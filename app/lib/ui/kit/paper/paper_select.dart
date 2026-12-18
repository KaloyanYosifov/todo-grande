import 'package:flutter/material.dart';

import '../props.dart';
import 'paper_tokens.dart';

Widget paperSelect(BuildContext context, TgSelectProps p) {
  final c = KColors.of(context);
  final select = DropdownButtonHideUnderline(
    child: DropdownButton<int>(
      isExpanded: p.expand,
      isDense: true,
      value: p.selected,
      style: TextStyle(
        fontSize: KTextSize.lg,
        fontWeight: KWeight.regular,
        color: c.text,
      ),
      dropdownColor: c.surfaceRaised,
      borderRadius: BorderRadius.circular(KRadius.md),
      icon: Icon(
        p.expand ? Icons.chevron_right : Icons.arrow_drop_down,
        size: KTextSize.xl,
        color: c.textMuted,
      ),
      items: [
        for (var i = 0; i < p.options.length; i++)
          DropdownMenuItem(value: i, child: Text(p.options[i])),
      ],
      onChanged: (i) => i == null ? null : p.onSelect(i),
    ),
  );
  final label = p.semanticsLabel;
  return label == null ? select : Semantics(label: label, child: select);
}
