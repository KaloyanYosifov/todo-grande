import 'package:flutter/material.dart';

import '../props.dart';
import 'paper_tokens.dart';

Widget paperEventBlock(BuildContext context, TgEventBlockProps p) {
  final c = KColors.of(context);
  final color = paperCalendarColor(c, p.colorKey);
  final block = Container(
    clipBehavior: Clip.hardEdge,
    decoration: BoxDecoration(
      color: paperCalendarFill(c, p.colorKey),
      borderRadius: BorderRadius.circular(KRadius.sm),
    ),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Container(width: 3, color: color),
        Expanded(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(6, 2, KSpace.s1, 2),
            // A block too short for two lines puts the subtitle after the title.
            child: LayoutBuilder(
              builder: (context, box) {
                final titleStyle = TextStyle(
                  fontSize: KTextSize.xs,
                  height: 1.25,
                  color: c.text,
                  fontWeight: KWeight.bold,
                  decoration: p.done ? TextDecoration.lineThrough : null,
                );
                final lineStyle = TextStyle(
                  fontSize: KTextSize.xs,
                  height: 1.25,
                  color: c.text,
                );
                final title = TextSpan(
                  children: [
                    if (p.task) paperTaskMark(p.done, c.text),
                    TextSpan(text: p.title, style: titleStyle),
                  ],
                );
                if (box.maxHeight < 30) {
                  return Text.rich(
                    TextSpan(
                      children: [
                        title,
                        if (p.subtitle != null)
                          TextSpan(text: '  ${p.subtitle}', style: lineStyle),
                      ],
                    ),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  );
                }
                Widget line(InlineSpan text) => Flexible(
                  child: Text.rich(
                    text,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                );
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    line(title),
                    if (p.subtitle != null)
                      line(TextSpan(text: p.subtitle, style: lineStyle)),
                    if (p.detail != null)
                      line(TextSpan(text: p.detail, style: lineStyle)),
                  ],
                );
              },
            ),
          ),
        ),
      ],
    ),
  );
  final framed = p.dashed
      ? CustomPaint(foregroundPainter: PaperDashedBorder(color), child: block)
      : block;
  return Semantics(
    container: true,
    label: p.subtitle == null ? p.title : '${p.title}, ${p.subtitle}',
    button: p.onTap != null,
    excludeSemantics: true,
    child: GestureDetector(
      onTap: p.onTap,
      child: MouseRegion(
        cursor: p.onTap == null ? MouseCursor.defer : SystemMouseCursors.click,
        child: framed,
      ),
    ),
  );
}

/// Paints a dashed rounded border, for a task that Google moved.
class PaperDashedBorder extends CustomPainter {
  const PaperDashedBorder(this.color);

  final Color color;

  static const _dash = 4.0;
  static const _gap = 3.0;

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1;
    final rect = RRect.fromRectAndRadius(
      (Offset.zero & size).deflate(0.5),
      const Radius.circular(KRadius.sm),
    );
    for (final metric in (Path()..addRRect(rect)).computeMetrics()) {
      for (var d = 0.0; d < metric.length; d += _dash + _gap) {
        canvas.drawPath(metric.extractPath(d, d + _dash), paint);
      }
    }
  }

  @override
  bool shouldRepaint(PaperDashedBorder old) => old.color != color;
}
