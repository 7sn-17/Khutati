import 'package:flutter/services.dart' show rootBundle;

import '../core/app_assets.dart';
import '../data/database/app_database.dart';
import '../data/database/database_provider.dart';
import '../data/import/plan_importer.dart';
import '../data/repositories/medx_import_repository.dart';

/// Opens the database and guarantees the 68-day template is present.
///
/// Runs before the first frame: the plan is bundled with the APK, so onboarding
/// can land on Today immediately with no download and no loading screen.
Future<AppDatabase> bootstrapDatabase() async {
  final AppDatabase database = openAppDatabase();
  try {
    // An imported personal plan stays active across launches; its dataset
    // is stored locally, so this never touches the network.
    final bool imported =
        await MedxImportRepository(database).ensureActiveImported();
    if (!imported) {
      final String json = await rootBundle.loadString(kPlanAsset);
      await PlanImporter(database).ensureImported(json);
    }
    return database;
  } catch (_) {
    await database.close();
    rethrow;
  }
}
