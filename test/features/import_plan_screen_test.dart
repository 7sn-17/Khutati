import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:khutati/app/theme/khutati_theme.dart';
import 'package:khutati/data/database/app_database.dart';
import 'package:khutati/data/database/database_provider.dart';
import 'package:khutati/features/plan_import/presentation/import_plan_screen.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:khutati/data/providers.dart';
import 'package:khutati/data/repositories/medx_import_repository.dart';
import 'package:khutati/l10n/l10n.dart';

import '../support/load_app_fonts.dart';

Future<void> _pumpImportScreen(WidgetTester tester, ThemeData theme,
    {double textScale = 1, MedxImportRepository? repo}) async {
  final AppDatabase db = AppDatabase.memory();
  addTearDown(db.close);
  tester.view.physicalSize = const Size(1170, 2532);
  tester.view.devicePixelRatio = 3;
  addTearDown(() {
    tester.view.resetPhysicalSize();
    tester.view.resetDevicePixelRatio();
  });

  await tester.pumpWidget(
    ProviderScope(
      overrides: <Override>[
        appDatabaseProvider.overrideWithValue(db),
        if (repo != null) medxImportRepositoryProvider.overrideWithValue(repo),
      ],
      child: MaterialApp(
        theme: theme,
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        locale: const Locale('ar'),
        builder: (BuildContext context, Widget? child) => MediaQuery(
          data: MediaQuery.of(context)
              .copyWith(textScaler: TextScaler.linear(textScale)),
          child: Directionality(
            textDirection: TextDirection.rtl,
            child: child!,
          ),
        ),
        home: const ImportPlanScreen(),
      ),
    ),
  );
  await tester.pump();
  for (int i = 0; i < 12; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
}

void main() {
  setUpAll(loadAppFonts);

  testWidgets('import screen explains, links to MedX, accepts a pasted link',
      (WidgetTester tester) async {
    await _pumpImportScreen(tester, KhutatiTheme.dark);

    expect(find.text('استيراد خطتي'), findsOneWidget);
    expect(find.text('أنشئ خطتك في موقع بروفيسور ميدكس'), findsOneWidget);
    expect(find.text('جلب خطتي').first, findsOneWidget);
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(milliseconds: 100));
  });

  testWidgets('large font scale: MedX button text wraps, nothing overflows',
      (WidgetTester tester) async {
    await _pumpImportScreen(tester, KhutatiTheme.dark, textScale: 1.6);
    expect(tester.takeException(), isNull);
    final Finder label = find.text('أنشئ خطتك في موقع بروفيسور ميدكس');
    expect(label, findsOneWidget);
    // Wrapped onto more than one line instead of truncating with an ellipsis.
    expect(tester.getSize(label).height, greaterThan(30));
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(milliseconds: 100));
  });

  testWidgets('fetch shows preview as a popup dialog with confirm/cancel',
      (WidgetTester tester) async {
    final AppDatabase db = AppDatabase.memory();
    addTearDown(db.close);
    final String fixture =
        File('test/fixtures/medx_hassan_plan.json').readAsStringSync();
    final MedxImportRepository repo = MedxImportRepository(
      db,
      client: MockClient(
        (_) async => http.Response(
          jsonEncode(<String, dynamic>{'data': jsonDecode(fixture)}),
          200,
          headers: <String, String>{'content-type': 'application/json'},
        ),
      ),
    );
    await _pumpImportScreen(tester, KhutatiTheme.dark, repo: repo);
    await tester.drag(find.byType(ListView), const Offset(0, -500));
    await tester.pump(const Duration(milliseconds: 400));
    await tester.enterText(
      find.byType(TextField),
      'https://studyplan.medx-application.com/p/7FcQnupe',
    );
    await tester.ensureVisible(find.text('جلب خطتي').first);
    await tester.pump();
    await tester.runAsync(() async {
      await tester.tap(find.text('جلب خطتي').first);
      await Future<void>.delayed(const Duration(seconds: 2));
    });
    // Fetch + catalog load are real async work; let them finish, then settle
    // the dialog entry animation.
    for (int i = 0; i < 20; i++) {
      await tester.pump(const Duration(milliseconds: 200));
      if (find.text('معاينة خطتك').evaluate().isNotEmpty) break;
    }
    expect(find.text('معاينة خطتك'), findsOneWidget);
    expect(find.text('اعتماد هذه الخطة'), findsOneWidget);
    expect(find.text('إلغاء'), findsOneWidget);
    expect(find.textContaining('43'), findsWidgets);
    await tester.tap(find.text('إلغاء'));
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.text('معاينة خطتك'), findsNothing);
    expect(find.text('عرض معاينة الخطة'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(milliseconds: 100));
  });

  testWidgets('import screen golden (dark, large font)',
      (WidgetTester tester) async {
    await _pumpImportScreen(tester, KhutatiTheme.dark, textScale: 1.6);
    await expectLater(
      find.byType(ImportPlanScreen),
      matchesGoldenFile('goldens/import_plan_screen_dark_large.png'),
    );
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(milliseconds: 100));
  },
      skip: !File('test/features/goldens/import_plan_screen_dark_large.png')
          .existsSync());

  // Golden screenshots with the real Arabic fonts loaded (see
  // test/support/load_app_fonts.dart) so the design can be judged visually.
  testWidgets('import screen golden (dark)', (WidgetTester tester) async {
    await _pumpImportScreen(tester, KhutatiTheme.dark);
    await expectLater(
      find.byType(ImportPlanScreen),
      matchesGoldenFile('goldens/import_plan_screen_dark.png'),
    );
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(milliseconds: 100));
  },
      skip: !File('test/features/goldens/import_plan_screen_dark.png')
          .existsSync());

  testWidgets('import screen golden (light)', (WidgetTester tester) async {
    await _pumpImportScreen(tester, KhutatiTheme.light);
    await expectLater(
      find.byType(ImportPlanScreen),
      matchesGoldenFile('goldens/import_plan_screen_light.png'),
    );
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(milliseconds: 100));
  },
      skip: !File('test/features/goldens/import_plan_screen_light.png')
          .existsSync());
}
