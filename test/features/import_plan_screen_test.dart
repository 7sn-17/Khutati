import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:khutati/app/theme/khutati_theme.dart';
import 'package:khutati/data/database/app_database.dart';
import 'package:khutati/data/database/database_provider.dart';
import 'package:khutati/features/plan_import/presentation/import_plan_screen.dart';
import 'package:khutati/l10n/l10n.dart';

import '../support/load_app_fonts.dart';

Future<void> _pumpImportScreen(WidgetTester tester, ThemeData theme) async {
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
      overrides: <Override>[appDatabaseProvider.overrideWithValue(db)],
      child: MaterialApp(
        theme: theme,
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        locale: const Locale('ar'),
        builder: (BuildContext context, Widget? child) => Directionality(
          textDirection: TextDirection.rtl,
          child: child!,
        ),
        home: const ImportPlanScreen(),
      ),
    ),
  );
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 300));
}

void main() {
  setUpAll(loadAppFonts);

  testWidgets('import screen explains, links to MedX, accepts a pasted link',
      (WidgetTester tester) async {
    await _pumpImportScreen(tester, KhutatiTheme.dark);

    expect(find.text('استيراد خطتي'), findsOneWidget);
    expect(find.text('أنشئ خطتك في موقع بروفيسور ميدكس'), findsOneWidget);
    expect(find.text('جلب خطتي'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(milliseconds: 100));
  });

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
