import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shift_study/data/preferences_repository.dart';
import 'package:shift_study/presentation/app_theme.dart';
import 'package:shift_study/presentation/widgets/settings_list.dart';

double _contrast(Color a, Color b) {
  final first = a.computeLuminance() + .05;
  final second = b.computeLuminance() + .05;
  return first > second ? first / second : second / first;
}

void main() {
  testWidgets(
    'field guidance and dialog instructions follow the reading scale',
    (tester) async {
      for (final theme in [AppTheme.light(), AppTheme.dark()]) {
        await tester.pumpWidget(
          MaterialApp(
            theme: theme,
            home: const Scaffold(
              body: Column(
                children: [
                  TextField(
                    decoration: InputDecoration(helperText: 'Guidance'),
                  ),
                  TextField(
                    decoration: InputDecoration(errorText: 'Correction'),
                  ),
                  AlertDialog(content: Text('Instructions')),
                ],
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        final scheme = theme.colorScheme;
        for (final (message, size, foreground) in [
          ('Guidance', 14.0, scheme.onSurfaceVariant),
          ('Correction', 14.0, scheme.error),
          ('Instructions', 16.0, scheme.onSurface),
        ]) {
          final paragraph = tester.renderObject<RenderParagraph>(
            find.descendant(
              of: find.text(message),
              matching: find.byType(RichText),
            ),
          );
          final style = paragraph.text.style!;
          expect(style.fontSize, size, reason: message);
          expect(style.color, foreground, reason: message);
          expect(
            _contrast(style.color!, scheme.surfaceContainerLow),
            greaterThanOrEqualTo(4.5),
            reason: message,
          );
        }
      }
    },
  );

  test('rail and chips preserve selection contrast in every accent', () {
    for (final accent in AccentTheme.values) {
      for (final theme in [
        AppTheme.light(accentTheme: accent),
        AppTheme.dark(accentTheme: accent),
      ]) {
        final rail = theme.navigationRailTheme;
        final bar = theme.navigationBarTheme;
        final colors = theme.colorScheme;
        expect(rail.useIndicator, isTrue);
        expect(rail.indicatorColor, bar.indicatorColor);
        expect(rail.backgroundColor, isNot(colors.surface));
        expect(
          _contrast(
            rail.selectedIconTheme!.color!,
            Color.alphaBlend(rail.indicatorColor!, rail.backgroundColor!),
          ),
          greaterThanOrEqualTo(3),
        );
        expect(
          _contrast(rail.selectedLabelTextStyle!.color!, rail.backgroundColor!),
          greaterThanOrEqualTo(4.5),
        );

        final chips = theme.chipTheme;
        expect(chips.shape, isA<StadiumBorder>());
        expect(chips.selectedColor, colors.primary);
        expect(
          _contrast(chips.checkmarkColor!, chips.selectedColor!),
          greaterThanOrEqualTo(3),
        );
        for (final selected in [true, false]) {
          final states = {if (selected) WidgetState.selected};
          final text = WidgetStateProperty.resolveAs<Color?>(
            chips.labelStyle!.color,
            states,
          );
          final fill = selected ? chips.selectedColor! : chips.backgroundColor!;
          expect(_contrast(text!, fill), greaterThanOrEqualTo(4.5));
          final side = WidgetStateProperty.resolveAs<BorderSide?>(
            chips.side,
            states,
          );
          expect(_contrast(side!.color, colors.surface), greaterThanOrEqualTo(3));
        }
      }
    }
  });

  testWidgets('flat settings groups separate sections without boxing rows', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.dark(),
        home: const Scaffold(
          body: SettingsList(
            children: [
              Text('Heading'),
              SettingsSection(
                title: 'First group',
                dividers: false,
                children: [Text('One'), Text('Two')],
              ),
              SettingsSection(
                title: 'Next group',
                dividers: false,
                children: [Text('Three')],
              ),
            ],
          ),
        ),
      ),
    );
    expect(find.byType(Divider), findsOneWidget);
    expect(find.byType(Card), findsNothing);
    expect(
      tester.getTopLeft(find.byType(Divider)).dy,
      greaterThan(tester.getBottomLeft(find.text('Two')).dy),
    );
    expect(
      tester.getBottomLeft(find.byType(Divider)).dy,
      lessThan(tester.getTopLeft(find.text('Next group')).dy),
    );
  });

  test('interactive outlines stay distinct from dividers in every accent', () {
    for (final accent in AccentTheme.values) {
      for (final theme in [
        AppTheme.light(accentTheme: accent),
        AppTheme.dark(accentTheme: accent),
      ]) {
        final colors = theme.colorScheme;
        final field = theme.inputDecorationTheme;
        for (final surface in [
          colors.surface,
          colors.surfaceContainerLow,
          colors.surfaceContainerHighest,
        ]) {
          expect(
            _contrast(colors.outline, surface),
            greaterThanOrEqualTo(3),
            reason: '$accent ${theme.brightness} on $surface',
          );
        }
        expect(colors.outline, isNot(colors.outlineVariant));
        expect(
          _contrast(field.enabledBorder!.borderSide.color, field.fillColor!),
          greaterThanOrEqualTo(3),
        );
        expect(
          _contrast(colors.error, colors.surface),
          greaterThanOrEqualTo(4.5),
        );
        expect(
          _contrast(colors.primary, field.fillColor!),
          greaterThanOrEqualTo(4.5),
        );
      }
    }
  });

  group('compact forms', () {
    setUpAll(() async {
      final inter = FontLoader('Inter')
        ..addFont(rootBundle.load('assets/fonts/Inter.ttf'));
      await inter.load();
    });
    for (final theme in [AppTheme.light(), AppTheme.dark()]) {
      testWidgets('feedback wraps at 320dp and 200% in ${theme.brightness}', (
        tester,
      ) async {
        tester.view.physicalSize = const Size(320, 750);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        const helper = 'Choose the type of work for this shift.';
        const validation = 'Enter a title before saving this shift.';
        String? selected;
        await tester.pumpWidget(
          MaterialApp(
            theme: theme,
            builder: (context, child) => MediaQuery(
              data: MediaQuery.of(context)
                  .copyWith(textScaler: const TextScaler.linear(2)),
              child: child!,
            ),
            home: Scaffold(
              body: SingleChildScrollView(
                padding: const EdgeInsets.all(16),
                child: Column(
                  children: [
                    TextFormField(
                      decoration: const InputDecoration(labelText: 'Title'),
                      autovalidateMode: AutovalidateMode.always,
                      validator: (value) =>
                          value == null || value.isEmpty ? validation : null,
                    ),
                    const SizedBox(height: 16),
                    DropdownButtonFormField<String>(
                      initialValue: 'Shift',
                      isExpanded: true,
                      decoration: const InputDecoration(
                        labelText: 'Work',
                        helperText: helper,
                      ),
                      items: [
                        for (final value in ['Shift', 'Training'])
                          DropdownMenuItem(value: value, child: Text(value)),
                      ],
                      onChanged: (value) => selected = value,
                    ),
                    const SizedBox(height: 16),
                    OutlinedButton(
                      onPressed: () {},
                      child: const Text('Cancel'),
                    ),
                  ],
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        for (final message in [validation, helper]) {
          final paragraph = tester.renderObject<RenderParagraph>(
            find.descendant(
              of: find.text(message),
              matching: find.byType(RichText),
            ),
          );
          expect(paragraph.didExceedMaxLines, isFalse, reason: message);
        }
        await tester.enterText(find.byType(TextFormField), 'Training');
        await tester.pumpAndSettle();
        expect(find.text(validation), findsNothing);
        await tester.tap(find.text('Shift'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Training').last);
        await tester.pumpAndSettle();
        expect(selected, 'Training');
        expect(
          tester.getSize(find.byType(OutlinedButton)).height,
          greaterThanOrEqualTo(48),
        );
        expect(tester.takeException(), isNull);
      });
    }
  });
  test('offline typography and selected tab contrast across appearances', () {
    for (final accent in AccentTheme.values) {
      for (final theme in [
        AppTheme.light(accentTheme: accent),
        AppTheme.dark(accentTheme: accent),
      ]) {
        expect(theme.textTheme.bodyLarge!.fontFamily, 'Inter');
        expect(theme.textTheme.headlineMedium!.fontFamily, 'Inter');
        final nav = theme.navigationBarTheme;
        final indicator = Color.alphaBlend(
          nav.indicatorColor!,
          nav.backgroundColor!,
        );
        expect(indicator, isNot(nav.backgroundColor));
        final icon = nav.iconTheme!.resolve({WidgetState.selected})!.color!;
        final l1 = icon.computeLuminance() + .05;
        final l2 = indicator.computeLuminance() + .05;
        expect(l1 > l2 ? l1 / l2 : l2 / l1, greaterThanOrEqualTo(3));
      }
    }
  });

  test(
    'accent options adapt while preserving separate light and dark surfaces',
    () {
      final tealLight = AppTheme.light(accentTheme: AccentTheme.teal);
      final tealDark = AppTheme.dark(accentTheme: AccentTheme.teal);
      expect(tealLight.colorScheme.primary, const Color(0xFF00796B));
      expect(tealDark.colorScheme.primary, const Color(0xFF80CBC4));
      expect(tealLight.colorScheme.brightness, Brightness.light);
      expect(tealDark.colorScheme.brightness, Brightness.dark);
      expect(
        tealLight.colorScheme.surfaceContainer,
        isNot(AppTheme.light().colorScheme.surfaceContainer),
      );
      expect(
        tealDark.extension<SchedulePalette>()!.featuredStart,
        isNot(AppTheme.dark().extension<SchedulePalette>()!.featuredStart),
      );
    },
  );

  test('light appearance follows the StudyShift blue palette', () {
    final theme = AppTheme.light();
    final palette = theme.extension<SchedulePalette>()!;

    expect(theme.colorScheme.brightness, Brightness.light);
    expect(theme.scaffoldBackgroundColor, const Color(0xFFF7F9FE));
    expect(theme.colorScheme.surface, const Color(0xFFF7F9FE));
    expect(theme.colorScheme.primary, const Color(0xFF0D47E1));
    expect(theme.colorScheme.secondary, const Color(0xFF2563EB));
    expect(palette.work, const Color(0xFF2563EB));
    expect(palette.school, const Color(0xFF7C3AED));
    expect(theme.textTheme.headlineLarge?.fontSize, 28);
    expect(theme.textTheme.titleMedium?.fontSize, 16);
    expect(theme.navigationBarTheme.height, 80);
    // The active destination now has a tonal indicator in addition to
    // its filled icon. All five accents must keep their own selection tint.
    expect(
      theme.navigationBarTheme.indicatorColor,
      theme.colorScheme.primary.withValues(alpha: .12),
    );
  });

  test('system bar icons keep contrast in light and dark appearance', () {
    final light = AppTheme.light().appBarTheme.systemOverlayStyle!;
    final dark = AppTheme.dark().appBarTheme.systemOverlayStyle!;

    expect(light.statusBarIconBrightness, Brightness.dark);
    expect(light.systemNavigationBarIconBrightness, Brightness.dark);
    expect(dark.statusBarIconBrightness, Brightness.light);
    expect(dark.systemNavigationBarIconBrightness, Brightness.light);
  });

  test('dark appearance uses black surfaces with clear categories', () {
    final theme = AppTheme.dark();
    final palette = theme.extension<SchedulePalette>()!;

    expect(theme.colorScheme.brightness, Brightness.dark);
    expect(theme.scaffoldBackgroundColor, Colors.black);
    expect(theme.colorScheme.surface, Colors.black);
    expect(theme.colorScheme.surfaceContainerLow, isNot(Colors.black));
    expect(theme.colorScheme.surfaceContainer, isNot(Colors.black));
    expect(theme.colorScheme.primary, const Color(0xFF7DB4FF));
    expect(palette.work, isNot(palette.school));
    expect(palette.personal, isNot(palette.work));
  });

  test('dark surface stays black when a different accent is selected', () {
    final theme = AppTheme.dark(accentTheme: AccentTheme.teal);

    expect(theme.colorScheme.surface, Colors.black);
    expect(theme.colorScheme.surfaceContainerLow, isNot(Colors.black));
    expect(theme.colorScheme.primary, const Color(0xFF80CBC4));
  });

  test('red theme has matching light and dark accents', () {
    final light = AppTheme.light(accentTheme: AccentTheme.red);
    final dark = AppTheme.dark(accentTheme: AccentTheme.red);

    expect(light.colorScheme.primary, const Color(0xFFE11D2E));
    expect(dark.colorScheme.primary, const Color(0xFFFF7581));
    expect(dark.colorScheme.surface, Colors.black);
    expect(
      dark.extension<SchedulePalette>()!.featuredStart,
      const Color(0xFF54121D),
    );
  });

  test('calendar colors can be customized independently from app theme', () {
    const preferences = AppPreferences(
      accentTheme: AccentTheme.violet,
      workColor: 0xFFE91E63,
      trainingColor: 0xFFFF9800,
      schoolColor: 0xFF2196F3,
    );
    final theme = AppTheme.light(
      accentTheme: AccentTheme.violet,
      preferences: preferences,
    );
    final palette = theme.extension<SchedulePalette>()!;

    expect(theme.colorScheme.primary, const Color(0xFF6D28D9));
    expect(palette.work, const Color(0xFFE91E63));
    expect(palette.training, const Color(0xFFFF9800));
    expect(palette.school, const Color(0xFF2196F3));
  });
}
