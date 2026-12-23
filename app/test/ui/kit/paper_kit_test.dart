import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:todo_grande/ui/components/components.dart';
import 'package:todo_grande/ui/kit/paper/paper_event_block.dart';
import 'package:todo_grande/ui/kit/paper/paper_kit.dart';
import 'package:todo_grande/ui/kit/paper/paper_theme.dart';
import 'package:todo_grande/ui/kit/paper/paper_tokens.dart';
import 'package:todo_grande/ui/kit/tg_kit.dart';
import 'package:todo_grande/ui/kit/tg_kit_scope.dart';

import 'fake_kit.dart';
import 'samples.dart';

Future<void> pumpPaper(
  WidgetTester tester,
  Widget child, {
  double width = 390,
  bool dark = false,
}) async {
  tester.view.physicalSize = Size(width, 900);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    MaterialApp(
      theme: dark ? paperDarkTheme() : paperLightTheme(),
      home: TgKitScope(
        kit: const PaperKit(),
        child: Scaffold(
          body: SingleChildScrollView(
            child: SizedBox(width: width, child: child),
          ),
        ),
      ),
    ),
  );
}

void main() {
  for (final dark in [false, true]) {
    for (final width in [390.0, 1280.0]) {
      for (final sample in samples()) {
        testWidgets(
          '${sample.method} has no overflow (${dark ? 'dark' : 'light'}, $width px)',
          (tester) async {
            // The side bar and the page fill the height, so they get a bounded box.
            final widget = switch (sample.method) {
              'sideBar' ||
              'page' => SizedBox(height: 700, child: sample.widget),
              'eventBlock' => SizedBox(height: 60, child: sample.widget),
              _ => sample.widget,
            };
            await pumpPaper(tester, widget, width: width, dark: dark);
            expect(tester.takeException(), isNull);
          },
        );
      }
    }
  }

  testWidgets('TgItemRow shows the title, the subtitle and the trailing text', (
    tester,
  ) async {
    await pumpPaper(
      tester,
      const TgItemRow(
        TgItemRowProps(title: 'Buy milk', subtitle: 'Inbox', trailing: '18:00'),
      ),
    );
    expect(find.text('Buy milk'), findsOneWidget);
    expect(find.text('Inbox'), findsOneWidget);
    expect(find.text('18:00'), findsOneWidget);
  });

  testWidgets('TgItemRow shows a subtitle icon and a subtitle alert', (
    tester,
  ) async {
    final handle = tester.ensureSemantics();
    await pumpPaper(
      tester,
      TgItemRow(
        TgItemRowProps(
          title: 'Bins',
          subtitle: 'every Saturday · Us',
          subtitleIcon: Icons.repeat,
          subtitleAlert: 'missed 2 times',
          onTap: () {},
        ),
      ),
    );
    final subtitle = find.text('every Saturday · Us');
    final alert = find.text('missed 2 times');
    expect(
      tester.getTopLeft(find.byIcon(Icons.repeat)).dx,
      lessThan(tester.getTopLeft(subtitle).dx),
    );
    expect(
      tester.getTopLeft(alert).dx,
      greaterThan(tester.getTopRight(subtitle).dx - 1),
    );
    expect(
      tester.widget<Text>(alert).style?.color,
      KColors.of(tester.element(alert)).danger,
    );
    expect(find.bySemanticsLabel('Bins'), findsOneWidget);
    handle.dispose();
  });

  testWidgets('TgWeekdays shows seven days from the week start', (
    tester,
  ) async {
    final handle = tester.ensureSemantics();
    var selected = {DateTime.saturday};
    Widget build() => TgWeekdays(
      TgWeekdaysProps(
        selected: selected,
        onChanged: (s) => selected = s,
        weekStart: DateTime.sunday,
      ),
    );
    await pumpPaper(tester, build());
    const names = [
      'Sunday',
      'Monday',
      'Tuesday',
      'Wednesday',
      'Thursday',
      'Friday',
      'Saturday',
    ];
    final xs = [
      for (final n in names) tester.getCenter(find.bySemanticsLabel(n)).dx,
    ];
    expect(xs, [...xs]..sort());
    for (final n in names) {
      expect(
        tester.getSize(find.bySemanticsLabel(n)).height,
        greaterThanOrEqualTo(44),
      );
    }
    expect(
      tester.getSemantics(find.bySemanticsLabel('Saturday')),
      matchesSemantics(
        label: 'Saturday',
        isButton: true,
        hasSelectedState: true,
        isSelected: true,
        hasTapAction: true,
      ),
    );
    expect(
      tester.getSemantics(find.bySemanticsLabel('Monday')),
      matchesSemantics(
        label: 'Monday',
        isButton: true,
        hasSelectedState: true,
        hasTapAction: true,
      ),
    );
    expect(find.text('Su'), findsOneWidget);
    expect(find.text('Mo'), findsOneWidget);

    await tester.tap(find.bySemanticsLabel('Monday'));
    expect(selected, {DateTime.saturday, DateTime.monday});
    await pumpPaper(tester, build());
    await tester.tap(find.bySemanticsLabel('Saturday'));
    expect(selected, {DateTime.monday});

    // A tap on the only selected day does nothing.
    var called = false;
    await pumpPaper(
      tester,
      TgWeekdays(
        TgWeekdaysProps(selected: selected, onChanged: (_) => called = true),
      ),
    );
    await tester.tap(find.bySemanticsLabel('Monday'));
    expect(called, isFalse);
    handle.dispose();
  });

  testWidgets('TgSyncLabel shows the text and a warning dot when offline', (
    tester,
  ) async {
    await pumpPaper(
      tester,
      const TgSyncLabel(
        TgSyncLabelProps(text: 'Offline · 1 pending', kind: TgSyncKind.offline),
      ),
    );
    expect(find.text('Offline · 1 pending'), findsOneWidget);
    final dot = tester.widget<Container>(
      find.byKey(const ValueKey('tg-sync-dot')),
    );
    expect((dot.decoration! as BoxDecoration).color, KColors.light.warning);
  });

  testWidgets('TgEventBlock draws a dashed border only for a moved task', (
    tester,
  ) async {
    final dashed = find.byWidgetPredicate(
      (w) => w is CustomPaint && w.foregroundPainter is PaperDashedBorder,
    );
    await pumpPaper(
      tester,
      const SizedBox(
        height: 40,
        child: TgEventBlock(
          TgEventBlockProps(title: 'Dentist', colorKey: 'task'),
        ),
      ),
    );
    expect(dashed, findsNothing);
    await pumpPaper(
      tester,
      const SizedBox(
        height: 40,
        child: TgEventBlock(
          TgEventBlockProps(title: 'Dentist', colorKey: 'task', dashed: true),
        ),
      ),
    );
    expect(dashed, findsOneWidget);
  });

  testWidgets('TgPage keeps the title below the status bar', (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    tester.view.padding = const FakeViewPadding(top: 47);
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        theme: paperLightTheme(),
        home: const TgKitScope(
          kit: PaperKit(),
          child: TgPage(TgPageProps(title: 'Today', body: SizedBox())),
        ),
      ),
    );
    expect(tester.getTopLeft(find.text('Today')).dy, greaterThanOrEqualTo(47));
  });

  testWidgets('TgSelect shows the choice like a form row value and selects', (
    tester,
  ) async {
    int? picked;
    await pumpPaper(
      tester,
      TgSelect(
        TgSelectProps(
          options: const ['Inbox', 'Us'],
          selected: 0,
          onSelect: (i) => picked = i,
        ),
      ),
    );
    final style = tester.widget<DefaultTextStyle>(
      find
          .ancestor(
            of: find.text('Inbox'),
            matching: find.byType(DefaultTextStyle),
          )
          .first,
    );
    expect(style.style.fontWeight, KWeight.regular);
    expect(style.style.fontSize, KTextSize.lg);
    await tester.tap(find.text('Inbox'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Us').last);
    await tester.pumpAndSettle();
    expect(picked, 1);
  });

  testWidgets('a form row in a sheet has its value at the right end', (
    tester,
  ) async {
    const row = TgFormRow(TgFormRowProps(label: 'Ends', child: Text('Never')));
    await pumpPaper(tester, const SizedBox(width: 400, child: row));
    final plain = tester.getTopLeft(find.text('Never')).dx;
    await pumpPaper(
      tester,
      const SizedBox(
        width: 400,
        child: TgSheet(
          TgSheetProps(
            title: 'Repeat',
            child: TgGroup(TgGroupProps(title: '', children: [row])),
          ),
        ),
      ),
    );
    final text = tester.widget<RichText>(
      find.descendant(of: find.text('Never'), matching: find.byType(RichText)),
    );
    expect(text.textAlign, TextAlign.end);
    expect(tester.getTopRight(find.text('Never')).dx, greaterThan(plain + 100));
  });

  testWidgets('TgQuestion shows the question, the text and the answers', (
    tester,
  ) async {
    var deleted = false;
    await pumpPaper(
      tester,
      TgQuestion(
        TgQuestionProps(
          icon: Icons.delete_outline,
          tone: TgTone.danger,
          question: 'Delete this list?',
          text: 'You cannot undo this.',
          actions: [
            TgButton(
              TgButtonProps(
                label: 'Delete',
                variant: TgButtonVariant.danger,
                onPressed: () => deleted = true,
              ),
            ),
          ],
        ),
      ),
    );
    expect(find.byIcon(Icons.delete_outline), findsOneWidget);
    expect(find.text('Delete this list?'), findsOneWidget);
    expect(find.text('You cannot undo this.'), findsOneWidget);
    await tester.tap(find.text('Delete'));
    expect(deleted, isTrue);
  });

  testWidgets('TgSelect keeps a long choice on one line', (tester) async {
    await pumpPaper(
      tester,
      SizedBox(
        width: 120,
        child: TgSelect(
          TgSelectProps(
            options: const ['You, then somebody with a long name'],
            selected: 0,
            onSelect: (_) {},
          ),
        ),
      ),
    );
    final text = tester.renderObject<RenderParagraph>(
      find.text('You, then somebody with a long name'),
    );
    expect(text.size.height, lessThan(KTextSize.lg * 2));
    expect(text.didExceedMaxLines, isTrue);
  });

  testWidgets('TgButton with onPressed null is disabled', (tester) async {
    await pumpPaper(
      tester,
      const TgButton(TgButtonProps(label: 'Save', onPressed: null)),
    );
    final button = tester.widget<ButtonStyleButton>(
      find.byWidgetPredicate((w) => w is ButtonStyleButton),
    );
    expect(button.enabled, isFalse);
  });

  testWidgets('a text field has its label as its name one time', (
    tester,
  ) async {
    final handle = tester.ensureSemantics();
    await pumpPaper(
      tester,
      const Column(
        children: [
          TgTextField(TgTextFieldProps(label: 'New list')),
          TgTextField(TgTextFieldProps(label: 'Code', hint: 'ABC-123')),
          TgTextField(TgTextFieldProps(label: 'Title', bare: true)),
        ],
      ),
    );
    for (final name in ['New list', 'Code', 'Title']) {
      expect(find.bySemanticsLabel(name), findsOneWidget, reason: name);
    }
    handle.dispose();
  });

  testWidgets(
    'every interactive component has a semantics label from its props',
    (tester) async {
      final handle = tester.ensureSemantics();
      final cases = <(Widget, String)>[
        (
          TgButton(
            TgButtonProps(
              label: 'Save',
              onPressed: () {},
              semanticsLabel: 'Save task',
            ),
          ),
          'Save task',
        ),
        (TgTextField(TgTextFieldProps(label: 'Title')), 'Title'),
        // A field that opens with text keeps its label as its name.
        (
          TgTextField(
            TgTextFieldProps(
              label: 'Title',
              bare: true,
              controller: TextEditingController(text: 'Buy milk'),
            ),
          ),
          'Title',
        ),
        (
          TgTextField(
            TgTextFieldProps(
              label: 'Add a task',
              showLabel: false,
              controller: TextEditingController(text: 'Buy milk'),
            ),
          ),
          'Add a task',
        ),
        (
          TgCheckbox(
            TgCheckboxProps(
              value: false,
              onChanged: (_) {},
              label: 'Done: Buy milk',
            ),
          ),
          'Done: Buy milk',
        ),
        (
          TgSwitch(
            TgSwitchProps(value: true, onChanged: (_) {}, label: 'Show Work'),
          ),
          'Show Work',
        ),
        (
          TgTabs(
            TgTabsProps(
              tabs: const ['Day', 'Week'],
              selected: 0,
              onSelect: (_) {},
              label: 'View',
            ),
          ),
          'Week',
        ),
        (
          TgItemRow(
            TgItemRowProps(
              title: 'Buy milk',
              onTap: () {},
              semanticsLabel: 'Open Buy milk',
            ),
          ),
          'Open Buy milk',
        ),
        (
          SizedBox(
            height: 60,
            child: TgEventBlock(
              TgEventBlockProps(
                title: 'Dentist',
                colorKey: 'task',
                onTap: () {},
              ),
            ),
          ),
          'Dentist',
        ),
        (
          TgEventChip(
            TgEventChipProps(title: 'Standup', colorKey: 'work', onTap: () {}),
          ),
          'Standup',
        ),
        (
          TgDayCell(
            TgDayCellProps(day: 7, semanticsLabel: 'Mon 7 Dec', onTap: () {}),
          ),
          'Mon 7 Dec',
        ),
        (
          TgSyncLabel(
            TgSyncLabelProps(
              text: 'Synced',
              kind: TgSyncKind.synced,
              onTap: () {},
            ),
          ),
          'Synced',
        ),
      ];
      for (final (widget, label) in cases) {
        await pumpPaper(tester, widget);
        expect(
          find.bySemanticsLabel(RegExp(RegExp.escape(label))),
          findsWidgets,
          reason: label,
        );
      }
      final nav = [TgNavItem(label: 'Today', icon: Icons.today, onTap: () {})];
      await pumpPaper(
        tester,
        SizedBox(
          height: 600,
          child: TgSideBar(TgSideBarProps(title: 'Todo Grande', items: nav)),
        ),
      );
      expect(find.bySemanticsLabel(RegExp('Today')), findsWidgets);
      await pumpPaper(tester, TgNavBar(TgNavBarProps(items: nav)));
      expect(find.bySemanticsLabel(RegExp('Today')), findsWidgets);
      handle.dispose();
    },
  );

  testWidgets('a new kit in TgKitScope rebuilds the components with it', (
    tester,
  ) async {
    final fake = FakeKit();
    Widget app(TgKit kit) => MaterialApp(
      theme: paperLightTheme(),
      home: TgKitScope(
        kit: kit,
        child: Material(
          child: TgButton(TgButtonProps(label: 'Save', onPressed: () {})),
        ),
      ),
    );
    await tester.pumpWidget(app(const PaperKit()));
    expect(find.text('Save'), findsOneWidget);
    await tester.pumpWidget(app(fake));
    expect(fake.calls.map((c) => c.$1), ['button']);
    expect(find.text('fake button'), findsOneWidget);
  });
}
