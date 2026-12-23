import 'package:flutter/material.dart';

import '../props.dart';
import 'paper_sheet.dart';
import 'paper_tokens.dart';

Widget paperSelect(BuildContext context, TgSelectProps p) {
  final c = KColors.of(context);
  final sheet = PaperSheetScope.of(context);
  final selected = p.selected;
  Text option(String text) =>
      Text(text, maxLines: 1, overflow: TextOverflow.ellipsis);
  Widget select = DropdownButtonHideUnderline(
    child: DropdownButton<int>(
      isExpanded: p.expand,
      isDense: true,
      value: p.selected,
      // In a sheet the field has the width of its choice, not of the longest
      // option, and stands at the right end.
      selectedItemBuilder: !sheet || selected == null
          ? null
          : (_) => [
              for (var i = 0; i < p.options.length; i++)
                if (p.chip)
                  ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 220),
                    child: option(p.options[selected]),
                  )
                else if (p.expand)
                  Align(
                    alignment: AlignmentDirectional.centerEnd,
                    child: option(p.options[selected]),
                  )
                else
                  option(p.options[selected]),
            ],
      style: Theme.of(context).textTheme.bodyLarge?.copyWith(
        fontSize: p.chip
            ? KTextSize.sm
            : sheet
            ? KTextSize.md
            : KTextSize.lg,
        fontWeight: sheet ? KWeight.medium : KWeight.regular,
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
          DropdownMenuItem(value: i, child: option(p.options[i])),
      ],
      onChanged: (i) => i == null ? null : p.onSelect(i),
    ),
  );
  if (p.chip) {
    select = Container(
      padding: const EdgeInsets.fromLTRB(
        KSpace.s3,
        KSpace.s1,
        KSpace.s1,
        KSpace.s1,
      ),
      decoration: BoxDecoration(
        color: c.fill,
        borderRadius: BorderRadius.circular(KRadius.lg),
      ),
      child: select,
    );
  }
  final label = p.semanticsLabel;
  return label == null ? select : Semantics(label: label, child: select);
}
