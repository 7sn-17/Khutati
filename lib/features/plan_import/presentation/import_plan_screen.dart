import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../../core/design/tokens.dart';
import '../../../core/design/widgets/widgets.dart';
import '../../../core/motion/khutati_motion.dart';
import '../../../core/utils/format.dart';
import '../../../data/database/app_database.dart';
import '../../../data/providers.dart';
import '../../../data/repositories/medx_import_repository.dart';
import '../../../domain/plan/medx_plan.dart';

/// «استيراد خطتي» — bring a personal plan from the MedX study-plan site.
///
/// The student builds their plan on the site, copies its link, and pastes it
/// here. The plan is rebuilt locally and shown in Khutati's own design;
/// afterwards it lives on the device and works fully offline.
class ImportPlanScreen extends ConsumerStatefulWidget {
  const ImportPlanScreen({super.key, this.initialPlanId, this.initialOrigin});

  /// Set when opened from a MedX plan deep link; fetched automatically.
  final String? initialPlanId;

  /// Which MedX site the deep link came from, if known.
  final String? initialOrigin;

  @override
  ConsumerState<ImportPlanScreen> createState() => _ImportPlanScreenState();
}

class _ImportPlanScreenState extends ConsumerState<ImportPlanScreen> {
  final TextEditingController _link = TextEditingController();
  MedxPreview? _preview;
  String? _error;
  bool _busy = false;

  @override
  void dispose() {
    _link.dispose();
    super.dispose();
  }

  MedxImportRepository get _repo => ref.read(medxImportRepositoryProvider);

  @override
  void initState() {
    super.initState();
    final String? id = widget.initialPlanId;
    if (id != null && id.isNotEmpty) {
      _link.text =
          '${widget.initialOrigin ?? MedxImportRepository.siteUrl}/p/$id';
      WidgetsBinding.instance.addPostFrameCallback((_) => _fetch());
    }
  }

  String _errorText(Object error) {
    if (error is MedxException) {
      return switch (error.message) {
        'badLink' =>
          'الرابط غير صحيح. الصق رابط خطتك كاملاً من موقع بروفيسور ميدكس.',
        'notFound' => 'لم نجد خطة بهذا الرابط. تأكد أنك نسخته كاملاً.',
        'network' => 'تعذر الاتصال بالموقع. تحقق من الإنترنت وحاول مجدداً.',
        'empty' => 'هذه الخطة فارغة: لم تختر أي مادة بعد.',
        'tooMany' =>
          'اخترت مواد كثيرة لبداية متأخرة. عدّل خطتك في الموقع ثم حاول مجدداً.',
        'tooLittle' ||
        'noTime' =>
          'أوقات الدراسة في الخطة لا تكفي لإنهاء المنهاج. عدّلها في الموقع ثم حاول مجدداً.',
        _ => 'تعذر قراءة هذه الخطة. تأكد من الرابط وحاول مجدداً.',
      };
    }
    return 'حدث خطأ غير متوقع. حاول مجدداً.';
  }

  Future<void> _fetch() async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _error = null;
      _preview = null;
    });
    try {
      final MedxPreview preview = await _repo.fetchPreview(_link.text);
      if (!mounted) return;
      setState(() => _preview = preview);
      await _showPreviewDialog(preview);
    } catch (error) {
      if (!mounted) return;
      setState(() => _error = _errorText(error));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  /// Preview as a popup: the user sees the plan immediately after fetching,
  /// without scrolling to find it below the fold.
  Future<void> _showPreviewDialog(MedxPreview preview) async {
    bool confirming = false;
    String? dialogError;
    await showKDialog<void>(
      context: context,
      builder: (BuildContext dialogContext) => StatefulBuilder(
        builder: (BuildContext context, StateSetter setDialogState) {
          return KDialog(
            title: 'معاينة خطتك',
            eyebrow: 'تأكد قبل الاعتماد',
            icon: Icons.route_rounded,
            accent: context.palette.ok,
            onClose:
                confirming ? null : () => Navigator.of(dialogContext).pop(),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: <Widget>[
                _PreviewCard(preview: preview, bare: true),
                const SizedBox(height: 10),
                Text(
                  'ستظهر مهامك في «اليوم» و«الخطة» و«التركيز» و«الإنجازات» '
                  'بتصميم خطتي، وتُحفظ كاملة على جهازك وتعمل دون إنترنت '
                  'حتى لو توقف الموقع. تقدمك الحالي لا يضيع، ويمكنك '
                  'التبديل بين خططك متى شئت.',
                  style: TextStyle(
                    fontFamily: KTypography.bodyFamily,
                    fontSize: KTypography.muteSize,
                    height: 1.7,
                    color: context.palette.mute,
                  ),
                ),
                if (dialogError != null) ...<Widget>[
                  const SizedBox(height: 8),
                  Text(
                    dialogError!,
                    style: TextStyle(
                      fontFamily: KTypography.bodyFamily,
                      fontSize: KTypography.muteSize,
                      height: 1.6,
                      color: context.palette.redtx,
                    ),
                  ),
                ],
              ],
            ),
            actions: <KDialogAction>[
              KDialogAction(
                label: 'اعتماد هذه الخطة',
                icon: Icons.check_rounded,
                loading: confirming,
                onPressed: confirming
                    ? null
                    : () async {
                        setDialogState(() {
                          confirming = true;
                          dialogError = null;
                        });
                        try {
                          await _repo.saveAndActivate(preview);
                          if (!mounted) return;
                          Navigator.of(dialogContext).pop();
                          showKToast(context, 'أصبحت خطتك جاهزة. بالتوفيق!');
                          context.go('/today');
                        } catch (error) {
                          setDialogState(() {
                            confirming = false;
                            dialogError = _errorText(error);
                          });
                        }
                      },
              ),
            ],
            secondaryActions: <KDialogAction>[
              KDialogAction(
                label: 'إلغاء',
                variant: KButtonVariant.secondary,
                onPressed:
                    confirming ? null : () => Navigator.of(dialogContext).pop(),
              ),
            ],
          );
        },
      ),
    );
  }

  Future<void> _openSite() async {
    bool opened = false;
    try {
      opened = await launchUrl(
        Uri.parse(MedxImportRepository.siteUrl),
        mode: LaunchMode.externalApplication,
      );
    } catch (_) {
      opened = false;
    }
    if (!opened && mounted) {
      showKToast(context, 'تعذر فتح الموقع. افتحه من متصفحك ثم عد بالرابط.');
    }
  }

  Future<void> _paste() async {
    final ClipboardData? data = await Clipboard.getData(Clipboard.kTextPlain);
    if (data?.text != null && data!.text!.trim().isNotEmpty) {
      setState(() => _link.text = data.text!.trim());
    }
  }

  @override
  Widget build(BuildContext context) {
    final KhutatiPalette palette = context.palette;
    return Scaffold(
      backgroundColor: palette.bg,
      appBar: AppBar(
        backgroundColor: palette.bg,
        surfaceTintColor: Colors.transparent,
        leading: const BackButton(),
        titleSpacing: 0,
        title: Text(
          'استيراد خطتي',
          style: TextStyle(
            fontFamily: KTypography.displayFamily,
            height: 1.5,
            fontSize: 20,
            fontWeight: FontWeight.w700,
            color: palette.tx,
          ),
        ),
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(
          KMetrics.appPaddingX,
          4,
          KMetrics.appPaddingX,
          32,
        ),
        children: <Widget>[
          _HeroCard(onOpenSite: _openSite).khutatiEntrance(context: context),
          const SizedBox(height: 20),
          const _Steps().khutatiEntrance(index: 1, context: context),
          KSectionHeader(title: 'رابط خطتك'),
          KCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: <Widget>[
                Directionality(
                  textDirection: TextDirection.ltr,
                  child: TextField(
                    controller: _link,
                    keyboardType: TextInputType.url,
                    autocorrect: false,
                    enableSuggestions: false,
                    style: TextStyle(
                      fontFamily: KTypography.bodyFamily,
                      fontSize: 14,
                      color: palette.tx,
                    ),
                    decoration: InputDecoration(
                      hintText: 'https://studyplan.medx-application.com/p/…',
                      hintStyle: TextStyle(color: palette.mute, fontSize: 13),
                      filled: true,
                      fillColor: palette.card2,
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(12),
                        borderSide: BorderSide(color: palette.line),
                      ),
                      enabledBorder: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(12),
                        borderSide: BorderSide(color: palette.line),
                      ),
                      focusedBorder: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(12),
                        borderSide: BorderSide(color: palette.gold),
                      ),
                      suffixIcon: IconButton(
                        icon: Icon(Icons.content_paste_rounded,
                            color: palette.mute),
                        tooltip: 'لصق',
                        onPressed: _paste,
                      ),
                    ),
                    onSubmitted: (_) => _fetch(),
                  ),
                ),
                const SizedBox(height: 12),
                KButton(
                  label: 'جلب خطتي',
                  icon: Icons.download_rounded,
                  expand: true,
                  loading: _busy && _preview == null,
                  onPressed: _busy ? null : _fetch,
                ),
                AnimatedSwitcher(
                  duration: KhutatiMotion.reduced(context)
                      ? Duration.zero
                      : KhutatiMotion.fast,
                  child: _error == null
                      ? const SizedBox.shrink()
                      : Padding(
                          padding: const EdgeInsets.only(top: 12),
                          child: Text(
                            _error!,
                            style: TextStyle(
                              fontFamily: KTypography.bodyFamily,
                              fontSize: KTypography.muteSize,
                              height: 1.6,
                              color: palette.redtx,
                            ),
                          ),
                        ),
                ),
              ],
            ),
          ),
          if (_preview != null) ...<Widget>[
            const SizedBox(height: 12),
            KButton(
              label: 'عرض معاينة الخطة',
              icon: Icons.visibility_rounded,
              variant: KButtonVariant.secondary,
              expand: true,
              onPressed: _busy ? null : () => _showPreviewDialog(_preview!),
            ),
          ],
          KSectionHeader(title: 'خططي'),
          const _PlanSwitcher().khutatiEntrance(index: 2, context: context),
        ],
      ),
    );
  }
}

class _HeroCard extends StatelessWidget {
  const _HeroCard({required this.onOpenSite});
  final VoidCallback onOpenSite;

  @override
  Widget build(BuildContext context) {
    final KhutatiPalette palette = context.palette;
    return KCard(
      accentColor: palette.gold,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Row(
            children: <Widget>[
              Icon(Icons.route_rounded, color: palette.gold, size: 28),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  'خطتك الخاصة، داخل خطتي',
                  style: TextStyle(
                    fontFamily: KTypography.displayFamily,
                    height: 1.5,
                    fontSize: 18,
                    fontWeight: FontWeight.w700,
                    color: palette.tx,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Text(
            'أنشئ خطتك على موقع بروفيسور ميدكس بأوقاتك وموادك، '
            'ثم الصق رابطها هنا لتعيش داخل التطبيق بتصميمه الجميل: '
            'مهام كل يوم، مؤقت التركيز، وإنجازاتك.',
            style: TextStyle(
              fontFamily: KTypography.bodyFamily,
              fontSize: KTypography.muteSize,
              height: 1.8,
              color: palette.mute,
            ),
          ),
          const SizedBox(height: 14),
          KButton(
            label: 'أنشئ خطتك في موقع بروفيسور ميدكس',
            icon: Icons.open_in_new_rounded,
            variant: KButtonVariant.secondary,
            expand: true,
            onPressed: onOpenSite,
          ),
        ],
      ),
    );
  }
}

class _Steps extends StatelessWidget {
  const _Steps();

  @override
  Widget build(BuildContext context) {
    final KhutatiPalette palette = context.palette;
    const List<String> steps = <String>[
      'افتح موقع بروفيسور ميدكس وأنشئ خطتك: موادك وأوقاتك وأيام العملي.',
      'انسخ رابط خطتك من الموقع.',
      'ارجع إلى هنا والصق الرابط، ثم اعتمد الخطة.',
    ];
    return Column(
      children: <Widget>[
        for (int i = 0; i < steps.length; i++)
          Padding(
            padding: const EdgeInsets.only(bottom: 10),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Container(
                  width: 26,
                  height: 26,
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    color: palette.card2,
                    shape: BoxShape.circle,
                    border: Border.all(color: palette.line),
                  ),
                  child: Text(
                    '${i + 1}',
                    style: TextStyle(
                      fontFamily: KTypography.displayFamily,
                      fontWeight: FontWeight.w700,
                      color: palette.gold,
                    ),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    steps[i],
                    style: TextStyle(
                      fontFamily: KTypography.bodyFamily,
                      fontSize: KTypography.muteSize,
                      height: 1.7,
                      color: palette.tx,
                    ),
                  ),
                ),
              ],
            ),
          ),
      ],
    );
  }
}

class _PreviewCard extends StatelessWidget {
  const _PreviewCard({required this.preview, this.bare = false});
  final MedxPreview preview;
  final bool bare;

  @override
  Widget build(BuildContext context) {
    final KhutatiPalette palette = context.palette;
    final MedxBuiltPlan built = preview.built;
    final int hours = built.totalMinutes ~/ 60;
    final Widget content = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        Text(
          preview.name,
          style: TextStyle(
            fontFamily: KTypography.displayFamily,
            height: 1.5,
            fontSize: 17,
            fontWeight: FontWeight.w700,
            color: palette.tx,
          ),
        ),
        const SizedBox(height: 6),
        Text(
          'من ${KhutatiFormat.planDate(built.startDate)} '
          'إلى ${KhutatiFormat.planDate(built.endDate)}',
          style: TextStyle(
            fontFamily: KTypography.bodyFamily,
            fontSize: KTypography.muteSize,
            color: palette.mute,
          ),
        ),
        const SizedBox(height: 14),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: <Widget>[
            KPill(label: 'الأيام', value: '${built.days}'),
            KPill(label: 'المهام', value: '${built.tasks}'),
            KPill(label: 'ساعات الدراسة', value: '$hours'),
          ],
        ),
        const SizedBox(height: 12),
        Text(
          built.subjectNames.join(' · '),
          style: TextStyle(
            fontFamily: KTypography.bodyFamily,
            fontSize: KTypography.muteSize,
            height: 1.7,
            color: palette.tx,
          ),
        ),
      ],
    );
    if (bare) return content;
    return KCard(accentColor: palette.ok, child: content);
  }
}

/// Switch between the built-in 68-day plan and imported personal plans,
/// and refresh an imported plan from its link.
class _PlanSwitcher extends ConsumerWidget {
  const _PlanSwitcher();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final KhutatiPalette palette = context.palette;
    final MedxImportRepository repo = ref.watch(medxImportRepositoryProvider);
    return StreamBuilder<String>(
      stream: repo.watchActiveSource(),
      builder: (BuildContext context, AsyncSnapshot<String> activeSnap) {
        final String active =
            activeSnap.data ?? MedxImportRepository.builtinSource;
        return StreamBuilder<List<ImportedPlanRow>>(
          stream: repo.watchImportedPlans(),
          builder: (
            BuildContext context,
            AsyncSnapshot<List<ImportedPlanRow>> snap,
          ) {
            final List<ImportedPlanRow> plans =
                snap.data ?? const <ImportedPlanRow>[];
            return Column(
              children: <Widget>[
                _PlanRow(
                  title: 'خطة بروفيسور ميدكس — 68 يوماً',
                  subtitle: 'الخطة المدمجة في التطبيق',
                  active: active == MedxImportRepository.builtinSource,
                  onTap: () async {
                    await repo.activateBuiltin();
                    if (context.mounted) {
                      showKToast(context, 'عدت إلى خطة الـ68 يوماً.');
                    }
                  },
                ),
                for (final ImportedPlanRow plan in plans) ...<Widget>[
                  const SizedBox(height: KMetrics.cardGap),
                  _PlanRow(
                    title: plan.name,
                    subtitle: plan.link,
                    active: active == plan.sourceId,
                    onTap: () async {
                      await repo.activateImported(plan.sourceId);
                      if (context.mounted) {
                        showKToast(
                            context, 'أصبحت «${plan.name}» خطتك الحالية.');
                      }
                    },
                    trailing: IconButton(
                      icon: Icon(Icons.refresh_rounded, color: palette.mute),
                      tooltip: 'تحديث من الرابط',
                      onPressed: () async {
                        try {
                          await repo.updateFromLink(plan.sourceId);
                          if (context.mounted) {
                            showKToast(context, 'تم تحديث خطتك من الموقع.');
                          }
                        } catch (_) {
                          if (context.mounted) {
                            showKToast(
                              context,
                              'تعذر التحديث. تحقق من الإنترنت.',
                              kind: KToastKind.error,
                            );
                          }
                        }
                      },
                    ),
                  ),
                ],
              ],
            );
          },
        );
      },
    );
  }
}

class _PlanRow extends StatelessWidget {
  const _PlanRow({
    required this.title,
    required this.subtitle,
    required this.active,
    required this.onTap,
    this.trailing,
  });

  final String title;
  final String subtitle;
  final bool active;
  final VoidCallback onTap;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    final KhutatiPalette palette = context.palette;
    return KCard(
      onTap: active ? null : onTap,
      accentColor: active ? palette.ok : null,
      child: Row(
        children: <Widget>[
          Icon(
            active
                ? Icons.check_circle_rounded
                : Icons.radio_button_unchecked_rounded,
            color: active ? palette.ok : palette.mute,
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Text(
                  title,
                  style: TextStyle(
                    fontFamily: KTypography.displayFamily,
                    height: 1.5,
                    fontWeight: FontWeight.w700,
                    color: palette.tx,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  subtitle,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontFamily: KTypography.bodyFamily,
                    fontSize: KTypography.muteSize,
                    color: palette.mute,
                  ),
                ),
              ],
            ),
          ),
          if (trailing != null) trailing!,
        ],
      ),
    );
  }
}
