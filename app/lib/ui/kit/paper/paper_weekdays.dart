import 'package:flutter/material.dart';

import '../props.dart';
import 'paper_tokens.dart';

const _names = [
  'Monday',
  'Tuesday',
  'Wednesday',
  'Thursday',
  'Friday',
  'Saturday',
  'Sunday',
];

Widget paperWeekdays(BuildContext context, TgWeekdaysProps p) {
  final c = KColors.of(context);
  Widget day(int weekday) {
    final selected = p.selected.contains(weekday);
    final name = _names[weekday - 1];
    void toggle() {
      if (selected && p.selected.length == 1) return;
      p.onChanged(
        selected
            ? ({...p.selected}..remove(weekday))
            : {...p.selected, weekday},
      );
    }

    return Semantics(
      container: true,
      label: name,
      button: true,
      selected: selected,
      excludeSemantics: true,
      onTap: toggle,
      child: InkWell(
        onTap: toggle,
        customBorder: const CircleBorder(),
        child: Container(
          height: 44,
          padding: const EdgeInsets.all(3),
          alignment: Alignment.center,
          child: Container(
            constraints: const BoxConstraints(maxWidth: 38),
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: selected ? c.primary : c.fill,
              shape: BoxShape.circle,
            ),
            child: Text(
              name.substring(0, 2),
              style: TextStyle(
                fontSize: KTextSize.sm,
                color: selected ? c.primaryText : c.text,
              ),
            ),
          ),
        ),
      ),
    );
  }

  return Row(
    children: [
      for (var i = 0; i < 7; i++) ...[
        if (i > 0) const SizedBox(width: KSpace.s1),
        Expanded(child: day((p.weekStart - 1 + i) % 7 + 1)),
      ],
    ],
  );
}
