import 'dart:convert';

import 'package:drift/drift.dart';
import 'package:flutter/services.dart' show rootBundle;
import 'package:http/http.dart' as http;

import '../../core/app_assets.dart';
import '../../domain/plan/medx_plan.dart';
import '../../domain/plan/plan_dataset.dart';
import '../../domain/plan/step_progress.dart';
import '../database/app_database.dart';
import '../database/tables.dart';
import '../import/plan_importer.dart';
import 'sync_queue_repository.dart';

/// Owns personal plans imported by link from the MedX study-plan site.
///
/// The template tables hold exactly one active plan at a time. Activating an
/// imported plan writes its stored dataset into the template tables through
/// [PlanImporter] (one transaction); user progress rows are keyed by prefixed
/// task ids, so switching plans never loses progress. The full dataset is
/// kept in `imported_plans`, so an imported plan works offline and survives
/// the site disappearing.
class MedxImportRepository {
  MedxImportRepository(this._db, {http.Client? client}) : _client = client;

  final AppDatabase _db;
  final http.Client? _client;
  http.Client get _http => _client ?? http.Client();

  static const String activePlanKey = 'plan.active_source_v1';
  static const String builtinSource = 'builtin';
  static const String siteUrl = kMedxSiteUrl;
  static const String altSiteUrl = kMedxAltSiteUrl;

  Future<String> activeSource() async {
    final SettingRow? row = await (_db.select(_db.appSettings)
          ..where((AppSettings t) => t.key.equals(activePlanKey)))
        .getSingleOrNull();
    return row?.value ?? builtinSource;
  }

  Stream<String> watchActiveSource() {
    final query = _db.select(_db.appSettings)
      ..where((AppSettings t) => t.key.equals(activePlanKey));
    return query.watchSingleOrNull().map(
          (SettingRow? row) => row?.value ?? builtinSource,
        );
  }

  Future<List<ImportedPlanRow>> importedPlans() {
    final query = _db.select(_db.importedPlans)
      ..orderBy(<OrderingTerm Function($ImportedPlansTable)>[
        ($ImportedPlansTable t) => OrderingTerm.desc(t.updatedAt),
      ]);
    return query.get();
  }

  Stream<List<ImportedPlanRow>> watchImportedPlans() {
    final query = _db.select(_db.importedPlans)
      ..orderBy(<OrderingTerm Function($ImportedPlansTable)>[
        ($ImportedPlansTable t) => OrderingTerm.desc(t.updatedAt),
      ]);
    return query.watch();
  }

  /// Fetches a plan by link/id and rebuilds it locally. Writes nothing;
  /// the caller shows the preview and confirms with [saveAndActivate].
  Future<MedxPreview> fetchPreview(String linkOrId) async {
    final MedxPlanLink? link = medxPlanLinkFromInput(linkOrId);
    if (link == null) {
      throw const MedxException('badLink');
    }
    // Fetch from the link's own site. A bare id has no site, so if the
    // main site does not know it, try the second site before giving up.
    final bool bareId = !linkOrId.contains('/');
    final List<String> origins = bareId ? kMedxSiteUrls : <String>[link.origin];
    http.Response? found;
    String origin = link.origin;
    for (final String candidate in origins) {
      final http.Response response;
      try {
        response = await _http.get(
          Uri.parse('$candidate/api/plan/${link.id}'),
          headers: const <String, String>{'cache-control': 'no-store'},
        ).timeout(const Duration(seconds: 20));
      } catch (_) {
        throw const MedxException('network');
      }
      if (response.statusCode == 404) continue;
      found = response;
      origin = candidate;
      break;
    }
    if (found == null) throw const MedxException('notFound');
    final http.Response response = found;
    final String id = link.id;
    if (response.statusCode != 200) throw const MedxException('network');
    // A changed site structure must surface as a friendly "badData", never
    // as an uncaught FormatException/TypeError.
    final Map<String, dynamic> data;
    try {
      final Object? root = jsonDecode(utf8.decode(response.bodyBytes));
      if (root is! Map<String, dynamic> || root['data'] is! Map) {
        throw const MedxException('badData');
      }
      data = (root['data'] as Map).cast<String, dynamic>();
    } on MedxException {
      rethrow;
    } catch (_) {
      throw const MedxException('badData');
    }
    try {
      return await buildPreview(id, data, origin: origin);
    } on MedxException {
      rethrow;
    } catch (_) {
      throw const MedxException('badData');
    }
  }

  /// Rebuilds a preview from already-fetched settings (also used by tests).
  Future<MedxPreview> buildPreview(
    String id,
    Map<String, dynamic> data, {
    String origin = kMedxSiteUrl,
  }) async {
    final MedxPlanSettings settings = MedxPlanSettings.fromJson(data);
    final List<MedxSubject> catalog = parseMedxCatalog(
      await rootBundle.loadString(kMedxCatalogAsset),
    );
    final List<MedxChapter> physAqbiq = parseMedxPhysAqbiq(
      await rootBundle.loadString(kMedxPhysAqbiqAsset),
    );
    final String name = settings.ownerName.isEmpty
        ? 'خطتي الشخصية'
        : 'خطة ${settings.ownerName} لإنهاء المنهاج';
    final MedxBuiltPlan built = buildMedxPlan(
      catalog: catalog,
      settings: settings,
      sourceId: id,
      planName: name,
      physAqbiqChapters: physAqbiq,
      sourceOrigin: origin,
    );
    // Validate through the same strict parser the template importer uses.
    PlanDataset.parse(built.datasetJson, builtin: false);
    return MedxPreview(
      origin: origin,
      sourceId: id,
      name: name,
      settingsJson: jsonEncode(data),
      built: built,
    );
  }

  /// Stores the plan locally and makes it the active plan.
  Future<void> saveAndActivate(MedxPreview preview) async {
    final DateTime now = DateTime.now();
    await _db.into(_db.importedPlans).insertOnConflictUpdate(
          ImportedPlansCompanion.insert(
            sourceId: preview.sourceId,
            name: preview.name,
            link: preview.link,
            settingsJson: preview.settingsJson,
            datasetJson: preview.built.datasetJson,
            updatedAt: now,
          ),
        );
    await _activateDataset(
      preview.built.datasetJson,
      'medx-${preview.sourceId}',
      preview.sourceId,
    );
    await _seedTicks(preview.built.completedStepIds);
  }

  /// Re-fetches the active imported plan from its link and re-activates it.
  /// Progress rows are untouched, so nothing the user marked is lost.
  Future<MedxPreview> updateFromLink(String sourceId) async {
    final ImportedPlanRow? row = await (_db.select(_db.importedPlans)
          ..where((ImportedPlans t) => t.sourceId.equals(sourceId)))
        .getSingleOrNull();
    final MedxPreview preview = await fetchPreview(row?.link ?? sourceId);
    await saveAndActivate(preview);
    return preview;
  }

  Future<void> activateImported(String sourceId) async {
    final ImportedPlanRow? row = await (_db.select(_db.importedPlans)
          ..where((ImportedPlans t) => t.sourceId.equals(sourceId)))
        .getSingleOrNull();
    if (row == null) throw const MedxException('notFound');
    await _activateDataset(
      await _healedDataset(row),
      'medx-$sourceId',
      sourceId,
    );
  }

  /// Rebuilds the dataset from the stored raw settings, so plans imported
  /// by an older build self-heal when the conversion logic is fixed (the
  /// lab-weekday mapping shipped wrong in 1.1.0: Sunday's lab landed on
  /// Monday). Falls back to the stored dataset if rebuilding fails.
  Future<String> _healedDataset(ImportedPlanRow row) async {
    try {
      final Object? data = jsonDecode(row.settingsJson);
      if (data is! Map<String, dynamic>) return row.datasetJson;
      final MedxPreview preview = await buildPreview(
        row.sourceId,
        data,
        origin: medxPlanLinkFromInput(row.link)?.origin ?? kMedxSiteUrl,
      );
      if (preview.built.datasetJson == row.datasetJson) {
        return row.datasetJson;
      }
      await (_db.update(_db.importedPlans)
            ..where((ImportedPlans t) => t.sourceId.equals(row.sourceId)))
          .write(
        ImportedPlansCompanion(
          datasetJson: Value<String>(preview.built.datasetJson),
        ),
      );
      return preview.built.datasetJson;
    } catch (_) {
      return row.datasetJson;
    }
  }

  Future<void> activateBuiltin() async {
    final String json = await rootBundle.loadString(kPlanAsset);
    await _activateDataset(json, kPlanId, builtinSource, builtin: true);
  }

  Future<void> _activateDataset(
    String datasetJson,
    String planId,
    String source, {
    bool builtin = false,
  }) async {
    final PlanDataset dataset = PlanDataset.parse(
      datasetJson,
      builtin: builtin,
    );
    await PlanImporter(
      _db,
    ).importDataset(dataset, PlanImporter.versionOf(datasetJson),
        planId: planId);
    await _db.into(_db.appSettings).insertOnConflictUpdate(
          AppSettingsCompanion.insert(key: activePlanKey, value: source),
        );
  }

  /// Marks steps the student already ticked on the MedX site as completed.
  /// Only ever adds completion; existing local progress is never downgraded.
  Future<void> _seedTicks(List<String> stepIds) async {
    if (stepIds.isEmpty) return;
    final SyncQueueRepository queue = SyncQueueRepository(_db);
    final DateTime now = DateTime.now();
    await _db.transaction(() async {
      for (final String stepId in stepIds) {
        final UserStepStateRow? existing = await (_db.select(_db.userStepStates)
              ..where((UserStepStates t) => t.stepId.equals(stepId)))
            .getSingleOrNull();
        if (existing != null &&
            existing.progress == StepProgress.completed.code) {
          continue;
        }
        await _db.into(_db.userStepStates).insertOnConflictUpdate(
              UserStepStatesCompanion.insert(
                stepId: stepId,
                completed: const Value<bool>(true),
                completedAt: Value<DateTime?>(now),
                progress: Value<int>(StepProgress.completed.code),
                updatedAt: Value<DateTime?>(now),
              ),
            );
        await queue.enqueue('step_state', stepId, <String, Object?>{
          'step_id': stepId,
          'completed': true,
          'completed_at': now.toUtc().toIso8601String(),
          'progress': StepProgress.completed.code,
          'updated_at': now.toUtc().toIso8601String(),
        });
      }
    });
  }

  /// Bootstrap guarantee: template tables hold the active plan's dataset.
  /// Returns true when an imported plan is active and present.
  Future<bool> ensureActiveImported() async {
    final String source = await activeSource();
    if (source == builtinSource) return false;
    final ImportedPlanRow? row = await (_db.select(_db.importedPlans)
          ..where((ImportedPlans t) => t.sourceId.equals(source)))
        .getSingleOrNull();
    if (row == null) return false;
    final String datasetJson = await _healedDataset(row);
    final PlanRow? current = await PlanImporter(_db).currentPlan();
    if (current != null &&
        current.id == 'medx-$source' &&
        current.datasetVersion == PlanImporter.versionOf(datasetJson)) {
      return true;
    }
    await _activateDataset(datasetJson, 'medx-$source', source);
    return true;
  }
}

class MedxPreview {
  const MedxPreview({
    this.origin = kMedxSiteUrl,
    required this.sourceId,
    required this.name,
    required this.settingsJson,
    required this.built,
  });

  final String origin;
  final String sourceId;
  final String name;

  String get link => '$origin/p/$sourceId';
  final String settingsJson;
  final MedxBuiltPlan built;
}
