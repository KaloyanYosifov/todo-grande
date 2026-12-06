import 'package:flutter/material.dart';

import '../props.dart';
import 'paper_theme.dart';
import 'paper_tokens.dart';

Widget paperSummaryBoard(BuildContext context, TgSummaryBoardProps p) {
  final c = KColors.of(context);
  final style = chalkTextStyle(c);
  Color tone(TgTone t) => switch (t) {
    TgTone.success => c.chalkGreen,
    TgTone.danger || TgTone.warning => c.chalkRed,
    TgTone.info => c.chalkBlue,
    TgTone.neutral => c.chalkText,
  };
  return Container(
    width: double.infinity,
    padding: const EdgeInsets.all(KSpace.s4),
    decoration: BoxDecoration(
      color: c.chalkBg,
      image: const DecorationImage(
        image: AssetImage(KAssets.chalk),
        fit: BoxFit.cover,
        opacity: 0.25,
      ),
    ),
    child: Wrap(
      spacing: KSpace.s6,
      runSpacing: KSpace.s2,
      children: [
        for (final line in p.lines)
          Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(line.label, style: style.copyWith(fontSize: KTextSize.xs)),
              Text(
                line.value,
                style: style.copyWith(
                  fontSize: KTextSize.lg,
                  color: tone(line.tone),
                ),
              ),
            ],
          ),
      ],
    ),
  );
}
