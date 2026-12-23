import 'package:flutter/material.dart';

import '../props.dart';
import 'paper_tokens.dart';

Widget paperPage(BuildContext context, TgPageProps p) {
  final c = KColors.of(context);
  // The page is a Material, so the text fields and the ink in it work.
  return Material(
    color: c.bg,
    child: DecoratedBox(
      decoration: const BoxDecoration(
        image: DecorationImage(
          image: AssetImage(KAssets.paper),
          repeat: ImageRepeat.repeat,
        ),
      ),
      child: Container(
        color: c.paperTint,
        // The nav bar keeps the bottom inset.
        child: SafeArea(
          bottom: false,
          child: paperMaxWidth(
            p.maxWidth,
            Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (p.title.isNotEmpty ||
                    p.navigation.isNotEmpty ||
                    p.actions.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(
                      KSpace.s4,
                      KSpace.s4,
                      KSpace.s4,
                      KSpace.s2,
                    ),
                    child: Row(
                      children: [
                        Expanded(
                          child: Row(
                            children: [
                              Flexible(
                                child: Semantics(
                                  header: true,
                                  // It has the size of its widest child and
                                  // shows only the first one.
                                  child: IndexedStack(
                                    alignment: AlignmentDirectional.centerStart,
                                    children: [
                                      for (final t in [
                                        p.title,
                                        ...p.titleOptions,
                                      ])
                                        Text(
                                          t,
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: TextStyle(
                                            fontSize: KTextSize.xl,
                                            fontWeight: KWeight.medium,
                                            color: c.text,
                                            fontFeatures: const [
                                              FontFeature.tabularFigures(),
                                            ],
                                          ),
                                        ),
                                    ],
                                  ),
                                ),
                              ),
                              for (final n in p.navigation) ...[
                                const SizedBox(width: KSpace.s2),
                                n,
                              ],
                            ],
                          ),
                        ),
                        ...p.actions,
                      ],
                    ),
                  ),
                if (p.header != null)
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: KSpace.s4),
                    child: p.header,
                  ),
                Expanded(child: p.body),
              ],
            ),
          ),
        ),
      ),
    ),
  );
}

/// Centers [child] in a column of [width], when a width is set.
Widget paperMaxWidth(double? width, Widget child) => width == null
    ? child
    : Center(
        child: ConstrainedBox(
          constraints: BoxConstraints(maxWidth: width),
          child: child,
        ),
      );
