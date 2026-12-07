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
    padding: const EdgeInsets.symmetric(
      horizontal: KSpace.s5,
      vertical: KSpace.s3,
    ),
    decoration: BoxDecoration(
      color: c.chalkBg,
      image: const DecorationImage(
        image: AssetImage(KAssets.chalk),
        fit: BoxFit.cover,
        opacity: 0.25,
      ),
    ),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final line in p.lines)
          Padding(
            padding: EdgeInsets.only(left: line.sub ? KSpace.s4 : 0),
            child: Row(
              children: [
                Text(
                  line.label,
                  style: style.copyWith(
                    fontSize: line.sub ? KTextSize.sm : KTextSize.lg + 2,
                  ),
                ),
                const SizedBox(width: KSpace.s4),
                Expanded(
                  child: Text(
                    line.value,
                    textAlign: TextAlign.right,
                    overflow: TextOverflow.ellipsis,
                    style: style.copyWith(
                      fontSize: line.sub ? KTextSize.sm : KTextSize.lg + 2,
                      color: tone(line.tone),
                    ),
                  ),
                ),
              ],
            ),
          ),
      ],
    ),
  );
}
