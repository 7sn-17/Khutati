import 'dart:convert';
import 'dart:math' as math;

/// Port of the Professor MedX study-plan builder
/// (studyplan.medx-application.com): the embedded SUBJECTS catalog plus
/// `buildPlan(state)` / `timeline(day)`, translated line-for-line so a plan
/// imported by link rebuilds with the same days, tasks and clock times the
/// site shows. Pure Dart: no Flutter, no Drift, no network.
const int _examMinutes = 60;
const int _maxDays = 730;
const String _lastFullStart = '2026-11-19';
const int _maxLateSubjects = 5;

const Map<String, List<String>> _chapterOrder = <String, List<String>>{
  'chem': <String>[
    'الفصل الأول',
    'الفصل الثاني',
    'الفصل الثالث',
    'الفصل الرابع',
    'الفصل الخامس',
    'الفصل السابع',
    'الفصل التاسع عشر',
    'الفصل الثاني عشر',
    'الفصل الثالث عشر',
    'الفصل الرابع عشر',
    'الفصل الخامس عشر',
    'الفصل السادس عشر',
    'الفصل الحادي والعشرون',
    'الفصل الثاني والعشرون',
    'الفصل الثامن',
    'الفصل السابع عشر',
    'الفصل التاسع',
    'الفصل الثامن عشر',
    'الفصل العاشر',
  ],
  'bio': <String>[
    'الفصل الثاني',
    'الفصل الرابع',
    'الفصل الخامس',
    'الفصل السادس',
    'الفصل السابع',
    'الفصل الثامن',
    'الفصل التاسع',
    'الفصل العاشر',
    'الفصل الثالث',
    'الفصل الحادي عشر',
    'الفصل الثاني عشر',
  ],
};

class MedxException implements Exception {
  const MedxException(this.message);
  final String message;
  @override
  String toString() => 'MedxException: $message';
}

class MedxChapter {
  const MedxChapter(this.name, this.videos);
  final String name;
  final List<(String, int)> videos;
}

class MedxSubject {
  const MedxSubject({
    required this.id,
    required this.group,
    required this.name,
    required this.teacher,
    required this.chapters,
  });
  final String id;
  final String group;
  final String name;
  final String teacher;
  final List<MedxChapter> chapters;
}

List<MedxChapter> _parseChapters(Object? raw) => <MedxChapter>[
      if (raw is List)
        for (final Object? c in raw)
          if (c is Map<String, dynamic>)
            MedxChapter(c['name'] as String, <(String, int)>[
              for (final Object? v in c['videos'] as List<Object?>)
                if (v is List<Object?>) (v[0] as String, (v[1] as num).toInt()),
            ]),
    ];

/// Alternate physics chapters (PHYS_AQBIQ on the site).
List<MedxChapter> parseMedxPhysAqbiq(String jsonText) =>
    _parseChapters(jsonDecode(jsonText));

List<MedxSubject> parseMedxCatalog(String jsonText) {
  final Object? root = jsonDecode(jsonText);
  if (root is! List) throw const MedxException('catalog must be a list');
  return <MedxSubject>[
    for (final Object? raw in root)
      if (raw is Map<String, dynamic>)
        MedxSubject(
          id: raw['id'] as String,
          group: raw['group'] as String,
          name: raw['name'] as String,
          teacher: raw['teacher'] as String? ?? '',
          chapters: _parseChapters(raw['chapters']),
        ),
  ];
}

/// Settings carried by a MedX plan link (`GET /api/plan/<id>` → `data`).
class MedxPlanSettings {
  const MedxPlanSettings({
    required this.subjects,
    required this.weekSessions,
    required this.exceptions,
    required this.sameEveryDay,
    required this.allSessions,
    required this.start,
    required this.end,
    required this.labWeekdays,
    required this.ownerName,
    required this.ticks,
  });

  factory MedxPlanSettings.fromJson(Map<String, dynamic> o) {
    if (o['v'] != 1) throw const MedxException('unsupported plan version');
    final Map<String, dynamic> s = o['s'] is Map
        ? (o['s'] as Map).cast<String, dynamic>()
        : <String, dynamic>{};
    final Map<String, dynamic> sc = o['sc'] is Map
        ? (o['sc'] as Map).cast<String, dynamic>()
        : <String, dynamic>{};
    List<({String from, String to})> sessions(Object? raw) =>
        <({String from, String to})>[
          if (raw is List)
            for (final Object? e in raw)
              if (e is Map<String, dynamic>)
                (from: '${e['from']}', to: '${e['to']}'),
        ];
    // The site sends week sessions as a 7-entry list (Sunday first); accept
    // a weekday-keyed map too so older saved settings keep working.
    final Object? rawWeek = sc['w'];
    Object? weekAt(int wd) => rawWeek is List
        ? (wd < rawWeek.length ? rawWeek[wd] : null)
        : (rawWeek is Map ? rawWeek['$wd'] : null);
    final Map<String, dynamic> me = o['me'] is Map
        ? (o['me'] as Map).cast<String, dynamic>()
        : <String, dynamic>{};
    // Ticks arrive as a map, or as an empty list when nothing is ticked.
    final Map<String, dynamic> t = o['t'] is Map
        ? (o['t'] as Map).cast<String, dynamic>()
        : <String, dynamic>{};
    return MedxPlanSettings(
      subjects: <String,
          ({bool on, bool part, List<String> done, String teacher})>{
        for (final MapEntry<String, dynamic> e in s.entries)
          if (e.value is List && (e.value as List).length >= 3)
            e.key: (
              on: (e.value as List)[0] == 1 || (e.value as List)[0] == true,
              part: (e.value as List)[1] == 1 || (e.value as List)[1] == true,
              done: <String>[
                for (final Object? d in (e.value as List)[2] as List) '$d',
              ],
              teacher:
                  (e.value as List).length > 3 ? '${(e.value as List)[3]}' : '',
            ),
      },
      weekSessions: <int, List<({String from, String to})>>{
        for (int wd = 0; wd < 7; wd++) wd: sessions(weekAt(wd)),
      },
      exceptions: <({String date, List<({String from, String to})> sessions})>[
        if (sc['x'] is List)
          for (final Object? e in sc['x'] as List)
            if (e is Map<String, dynamic>)
              (date: '${e['date']}', sessions: sessions(e['sessions'])),
      ],
      sameEveryDay: sc['sm'] == true,
      allSessions: sessions(sc['a']),
      start: '${o['start']}',
      end: '${o['end']}',
      // labDays is a weekday-keyed flag map on the site ({0:1} = Sunday,
      // JS getDay numbering). The server compacts sequential numeric keys
      // into a JSON list, so {0:1} arrives as [1] — the LIST INDEX is the
      // weekday and the value is the flag, never the other way round.
      // Non-sequential keys arrive as a map ({"1":1} = Monday). Reading
      // [1] as "weekday 1" shifted Hassan's Sunday lab onto Monday.
      labWeekdays: _labWeekdays(o['labDays']),
      ownerName: '${me['n'] ?? ''}'.trim(),
      // The site stores ticks as 1 (state.ticks[id] = 1), not true.
      ticks: <String, bool>{
        for (final MapEntry<String, dynamic> e in t.entries)
          e.key: e.value == true || (e.value is num && e.value != 0),
      },
    );
  }

  final Map<String, ({bool on, bool part, List<String> done, String teacher})>
      subjects;
  final Map<int, List<({String from, String to})>> weekSessions;
  final List<({String date, List<({String from, String to})> sessions})>
      exceptions;
  final bool sameEveryDay;
  final List<({String from, String to})> allSessions;
  final String start;
  final String end;
  final List<int> labWeekdays;
  final String ownerName;
  final Map<String, bool> ticks;
}

/// Weekdays (JS getDay: Sunday=0 … Saturday=6) flagged practical in a raw
/// `labDays` value, in either wire shape: a compacted list whose index is
/// the weekday ([1] = Sunday, [null, 1] / [0, 1] = Monday) or a
/// weekday-keyed map ({"0": 1} = Sunday, {"1": 1} = Monday).
List<int> _labWeekdays(Object? raw) {
  bool flagged(Object? v) => v == true || (v is num && v != 0);
  if (raw is List) {
    return <int>[
      for (int wd = 0; wd < raw.length && wd < 7; wd++)
        if (flagged(raw[wd])) wd,
    ];
  }
  if (raw is Map) {
    return <int>[
      for (final MapEntry<dynamic, dynamic> e in raw.entries)
        if (flagged(e.value) &&
            int.tryParse('${e.key}') != null &&
            int.parse('${e.key}') >= 0 &&
            int.parse('${e.key}') < 7)
          int.parse('${e.key}'),
    ]..sort();
  }
  return const <int>[];
}

class _Atom {
  _Atom({
    required this.kind,
    required this.sub,
    required this.ci,
    required this.chapter,
    required this.m,
    this.name = '',
    this.vi = -1,
    this.study = 0,
  }) : cost = kind == 'v' ? m + study : m;
  final String kind;
  final MedxSubject sub;
  final int ci;
  final int vi;
  final String chapter;
  final String name;
  final int m;
  final int study;
  final int cost;
  List<(int, int)> tW = <(int, int)>[];
  List<(int, int)> tS = <(int, int)>[];
  List<(int, int)> t = <(int, int)>[];
  String get tickWatch => '${sub.id}.$ci.$vi.w';
  String get tickStudy => '${sub.id}.$ci.$vi.s';
  String get tickExam => '${sub.id}.$ci.x1of1';
}

class _Slot {
  _Slot(this.sub, this.items, this.total);
  final MedxSubject sub;
  final List<_Atom> items;
  final int total;
}

class _Day {
  _Day(this.n, this.date, this.cap);
  final int n;
  final DateTime date;
  final int cap;
  final List<_Slot> slots = <_Slot>[];
  int load = 0;
  List<(int, int)> ranges = <(int, int)>[];
}

class _Run {
  _Run(this.key, this.sub, this.atoms, this.v, this.dd, this.bb);
  final String key;
  final MedxSubject sub;
  final List<_Atom> atoms;
  final int v;
  final List<_Day> dd;
  final List<double> bb;
  int idx = 0;
  int placed = 0;
  double cumB = 0;
  int at = 0;
}

class MedxBuiltPlan {
  const MedxBuiltPlan({
    required this.datasetJson,
    required this.days,
    required this.tasks,
    required this.totalMinutes,
    required this.startDate,
    required this.endDate,
    required this.subjectNames,
    required this.completedStepIds,
  });
  final String datasetJson;
  final int days;
  final int tasks;
  final int totalMinutes;
  final DateTime startDate;
  final DateTime endDate;
  final List<String> subjectNames;
  final List<String> completedStepIds;
}

int _sum(Iterable<int> a) => a.fold<int>(0, (int x, int y) => x + y);
double _sumD(Iterable<double> a) =>
    a.fold<double>(0, (double x, double y) => x + y);
DateTime? _parseIso(String s) {
  final RegExpMatch? m = RegExp(r'^(\d{4})-(\d{2})-(\d{2})$').firstMatch(s);
  if (m == null) return null;
  return DateTime(int.parse(m[1]!), int.parse(m[2]!), int.parse(m[3]!));
}

String _iso(DateTime d) =>
    '${d.year.toString().padLeft(4, '0')}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';
DateTime _addDays(DateTime d, int n) => DateTime(d.year, d.month, d.day + n);
int? _toMin(String s) {
  final RegExpMatch? m = RegExp(r'^(\d{1,2}):(\d{2})').firstMatch(s);
  return m == null ? null : int.parse(m[1]!) * 60 + int.parse(m[2]!);
}

String _clock(int min) =>
    '${(min ~/ 60).toString().padLeft(2, '0')}:${(min % 60).toString().padLeft(2, '0')}';

List<(int, int)> _normalize(List<({String from, String to})> list) {
  final List<(int, int)> r = <(int, int)>[
    for (final ({String from, String to}) s in list)
      if (_toMin(s.from) != null &&
          _toMin(s.to) != null &&
          _toMin(s.to)! > _toMin(s.from)!)
        (_toMin(s.from)!, _toMin(s.to)!),
  ]..sort(((int, int) a, (int, int) b) => a.$1.compareTo(b.$1));
  final List<(int, int)> out = <(int, int)>[];
  for (final (int, int) x in r) {
    if (out.isNotEmpty && x.$1 <= out.last.$2) {
      out[out.length - 1] = (out.last.$1, math.max(out.last.$2, x.$2));
    } else {
      out.add(x);
    }
  }
  return out;
}

List<(int, int)> _rangesOn(MedxPlanSettings st, DateTime date) {
  final String iso = _iso(date);
  for (final ({String date, List<({String from, String to})> sessions}) ex
      in st.exceptions) {
    if (ex.date == iso) return _normalize(ex.sessions);
  }
  final int wd = date.weekday % 7; // JS getDay: Sunday=0
  return _normalize(
    st.sameEveryDay ? st.allSessions : (st.weekSessions[wd] ?? const []),
  );
}

List<(MedxChapter, int)> _orderedChapters(MedxSubject sub) {
  final List<String>? o = _chapterOrder[sub.id];
  final List<(MedxChapter, int)> list = <(MedxChapter, int)>[
    for (int i = 0; i < sub.chapters.length; i++) (sub.chapters[i], i),
  ];
  if (o == null) return list;
  int rank(MedxChapter c) => c.name.contains('تأسيس')
      ? -1
      : (o.indexOf(c.name) < 0 ? 999 : o.indexOf(c.name));
  list.sort(((MedxChapter, int) a, (MedxChapter, int) b) {
    final int r = rank(a.$1).compareTo(rank(b.$1));
    return r != 0 ? r : a.$2.compareTo(b.$2);
  });
  return list;
}

List<_Atom> _atomsOf(
  MedxSubject sub,
  ({bool on, bool part, List<String> done, String teacher})? st,
) {
  if (st == null || !st.on) return <_Atom>[];
  final List<_Atom> atoms = <_Atom>[];
  for (final (MedxChapter c, int ci) in _orderedChapters(sub)) {
    final bool base = c.name.contains('تأسيس');
    bool any = false;
    for (int vi = 0; vi < c.videos.length; vi++) {
      if (st.part && st.done.contains('$ci.$vi')) continue;
      any = true;
      final (String name, int m) = c.videos[vi];
      final int study =
          base ? math.max(1, (m / 2).round()) : math.max(1, m.round());
      atoms.add(_Atom(
        kind: 'v',
        sub: sub,
        ci: ci,
        vi: vi,
        chapter: c.name,
        name: name,
        m: m,
        study: study,
      ));
    }
    if (any && !base) {
      atoms.add(_Atom(
        kind: 'x',
        sub: sub,
        ci: ci,
        chapter: c.name,
        m: _examMinutes,
      ));
    }
  }
  return atoms;
}

List<int> _partition(List<int> items, List<double> bud) {
  final double total = _sumD(bud);
  final int w = _sum(items);
  final List<int> out = <int>[];
  int cum = 0;
  int i = 0;
  for (int idx = 0; idx < items.length; idx++) {
    if (idx == items.length - 1) {
      out.add(bud.length - i);
      break;
    }
    cum += items[idx];
    final double target = cum / w * total;
    final int keep = items.length - idx - 1;
    int j = i + 1;
    double acc = _sumD(bud.sublist(0, j));
    while (j < bud.length - keep && acc + bud[j] / 2 < target) {
      acc += bud[j];
      j++;
    }
    out.add(j - i);
    i = j;
  }
  return out;
}

/// Builds the plan and converts it to Khutati's dataset JSON schema, so the
/// existing template importer and every screen work on it unchanged.
MedxBuiltPlan buildMedxPlan({
  required List<MedxSubject> catalog,
  required MedxPlanSettings settings,
  required String sourceId,
  required String planName,
  List<MedxChapter>? physAqbiqChapters,
  String sourceOrigin = kMedxSiteUrl,
}) {
  // Medical physics has two teachers on the site with different video
  // catalogs; the plan's teacher choice decides which one rebuilds.
  if (physAqbiqChapters != null &&
      settings.subjects['phys']?.teacher == 'aqbiq') {
    catalog = <MedxSubject>[
      for (final MedxSubject s in catalog)
        if (s.id == 'phys')
          MedxSubject(
            id: s.id,
            group: s.group,
            name: s.name,
            teacher: 'أ. عبد الرحمن أق بيق',
            chapters: physAqbiqChapters,
          )
        else
          s,
    ];
  }
  ({MedxSubject sub, List<_Atom> atoms, int v})? track(MedxSubject s) {
    final List<_Atom> atoms = _atomsOf(s, settings.subjects[s.id]);
    if (atoms.isEmpty) return null;
    return (sub: s, atoms: atoms, v: _sum(atoms.map((_Atom a) => a.cost)));
  }

  final List<({MedxSubject sub, List<_Atom> atoms, int v})> a =
      <({MedxSubject sub, List<_Atom> atoms, int v})>[
    for (final MedxSubject s
        in catalog.where((MedxSubject s) => s.group == 'A'))
      if (track(s) != null) track(s)!,
  ];
  final List<({MedxSubject sub, List<_Atom> atoms, int v})> bs =
      <({MedxSubject sub, List<_Atom> atoms, int v})>[
    for (final MedxSubject s
        in catalog.where((MedxSubject s) => s.group == 'B'))
      if (track(s) != null) track(s)!,
  ];
  final ({MedxSubject sub, List<_Atom> atoms, int v})? bio =
      bs.where((t) => t.sub.id == 'bio').firstOrNull;
  List<({MedxSubject sub, List<_Atom> atoms, int v})> first = List.of(a);
  List<({MedxSubject sub, List<_Atom> atoms, int v})> second =
      bs.where((t) => t != bio).toList();
  if (first.isEmpty && second.isEmpty && bio == null) {
    throw const MedxException('empty');
  }
  final DateTime? start = _parseIso(settings.start);
  final DateTime? endDate = _parseIso(settings.end);
  if (start == null || endDate == null) throw const MedxException('badDate');
  if (start.isAfter(_parseIso(_lastFullStart)!) &&
      a.length + bs.length > _maxLateSubjects) {
    throw const MedxException('tooMany');
  }
  if (endDate.isBefore(start)) throw const MedxException('badRange');
  final int target = endDate.difference(start).inDays + 1;
  int capAt(int i) => _sum(_rangesOn(settings, _addDays(start, i))
      .map(((int, int) x) => x.$2 - x.$1));
  bool anyCap = false;
  for (int wd = 0; wd < 7; wd++) {
    final List<(int, int)> r = _normalize(
      settings.sameEveryDay
          ? settings.allSessions
          : (settings.weekSessions[wd] ?? const []),
    );
    if (_sum(r.map(((int, int) x) => x.$2 - x.$1)) > 0) anyCap = true;
  }
  if (!anyCap &&
      !List<int>.generate(target, (int i) => i).any((int i) => capAt(i) > 0)) {
    throw const MedxException('noTime');
  }
  if (first.isEmpty && second.length == 2) {
    first = <({MedxSubject sub, List<_Atom> atoms, int v})>[second[0]];
    second = <({MedxSubject sub, List<_Atom> atoms, int v})>[second[1]];
  } else if (first.isEmpty && second.length == 1) {
    first = second;
    second = <({MedxSubject sub, List<_Atom> atoms, int v})>[];
  }
  if (bio == null && second.isEmpty && first.length == 2) {
    second = <({MedxSubject sub, List<_Atom> atoms, int v})>[first[1]];
    first = <({MedxSubject sub, List<_Atom> atoms, int v})>[first[0]];
  }
  int vOf(List<({MedxSubject sub, List<_Atom> atoms, int v})> l) =>
      _sum(l.map((t) => t.v));
  final int vF = vOf(first);
  final int vS = vOf(second);
  final int vB = bio?.v ?? 0;
  final int need = vF + vS + vB;

  ({
    List<_Day> list,
    List<_Day> act,
    List<_Run> runs,
    bool fits,
    int over,
    bool canShift
  }) layoutWith(int n, int boost, int shift) {
    final List<_Day> list = <_Day>[
      for (int i = 0; i < n; i++)
        _Day(i + 1, _addDays(start, i), capAt(i) > 0 ? capAt(i) + boost : 0),
    ];
    final List<_Day> act = list.where((_Day d) => d.cap > 0).toList();
    final int capTotal = _sum(act.map((_Day d) => d.cap));
    final List<double> bud = <double>[
      for (final _Day d in act) d.cap * need / capTotal,
    ];
    final List<_Run> runs = <_Run>[];
    void place(
      String key,
      List<({MedxSubject sub, List<_Atom> atoms, int v})> items,
      List<_Day> days,
      List<double> b,
    ) {
      final List<int> counts = _partition(items.map((t) => t.v).toList(), b);
      int i = 0;
      for (int idx = 0; idx < items.length; idx++) {
        final int k = counts[idx];
        runs.add(_Run(key, items[idx].sub, items[idx].atoms, items[idx].v,
            days.sublist(i, i + k), b.sublist(i, i + k)));
        i += k;
      }
    }

    int split = act.length;
    if (first.isNotEmpty && second.isNotEmpty) {
      if (bio != null) {
        final int tgt = vF + vS;
        double acc = 0;
        int k = 0;
        while (k < act.length && acc + bud[k] / 2 < tgt) {
          acc += bud[k];
          k++;
        }
        split = math.min(
          act.length - 1,
          math.max(math.max(first.length, second.length), k + shift),
        );
      }
      place('A', first, act.sublist(0, split), bud.sublist(0, split));
      place('B', second, act.sublist(0, split), bud.sublist(0, split));
      if (bio != null) {
        place('B', <({MedxSubject sub, List<_Atom> atoms, int v})>[bio],
            act.sublist(split), bud.sublist(split));
      }
    } else if (first.isNotEmpty && bio != null) {
      final double all = _sumD(bud);
      int nA = act.length;
      if (all / 4 >= vF) {
        double acc = 0;
        int k = 0;
        while (k < act.length && acc / 4 < vF) {
          acc += bud[k];
          k++;
        }
        nA = k;
      }
      nA = math.max(first.length, nA);
      final double x = vF / _sumD(bud.sublist(0, nA));
      place('A', first, act.sublist(0, nA), bud.sublist(0, nA));
      place(
          'B',
          <({MedxSubject sub, List<_Atom> atoms, int v})>[bio],
          act,
          <double>[
            for (int i = 0; i < bud.length; i++)
              i < nA ? bud[i] * (1 - x) : bud[i]
          ]);
      split = nA;
    } else {
      place(
          'A',
          <({MedxSubject sub, List<_Atom> atoms, int v})>[
            first.isNotEmpty ? first[0] : bio!
          ],
          act,
          bud);
    }

    for (final _Day day in act) {
      for (final _Run r in runs) {
        if (r.at >= r.dd.length || r.dd[r.at] != day) continue;
        r.cumB += r.bb[r.at];
        final double allB = _sumD(r.bb);
        final double t = r.v * r.cumB / allB;
        final bool last = r.at == r.dd.length - 1;
        final List<_Atom> items = <_Atom>[];
        int total = 0;
        final double later = _sumD(r.bb.sublist(r.at + 1)) *
            (r.v / allB) /
            math.min(1.0, need / capTotal);
        final double dayGoal = day.cap * need / capTotal;
        while (r.idx < r.atoms.length) {
          final _Atom atom = r.atoms[r.idx];
          final bool room = day.load + atom.cost <= day.cap;
          final int left = r.v - r.placed;
          final bool must = left - atom.cost >= later;
          final bool spare =
              r.atoms.length - r.idx - 1 >= r.dd.length - r.at - 1;
          final bool due = spare &&
              r.placed + atom.cost / 2 <= t &&
              day.load + atom.cost / 2 <= dayGoal + 30;
          final bool topUp = spare &&
              r.placed + atom.cost / 2 <= t + 75 &&
              day.load + atom.cost / 2 <= dayGoal;
          if (last || (room && (due || topUp || must || items.isEmpty))) {
            items.add(atom);
            r.idx++;
            r.placed += atom.cost;
            day.load += atom.cost;
            total += atom.cost;
          } else {
            break;
          }
        }
        if (items.isNotEmpty) day.slots.add(_Slot(r.sub, items, total));
        r.at++;
      }
    }
    final bool fits = act.every((_Day d) => d.load <= d.cap + 2) &&
        runs.every((_Run r) => r.idx >= r.atoms.length);
    return (
      list: list,
      act: act,
      runs: runs,
      fits: fits,
      over: _sum(act.map((_Day d) => math.max(0, d.load - d.cap))),
      canShift: bio != null && first.isNotEmpty && second.isNotEmpty,
    );
  }

  ({
    List<_Day> list,
    List<_Day> act,
    List<_Run> runs,
    bool fits,
    int over,
    bool canShift
  }) layout(int n, int boost) {
    ({
      List<_Day> list,
      List<_Day> act,
      List<_Run> runs,
      bool fits,
      int over,
      bool canShift
    })? best;
    for (final int shift in <int>[0, -1, 1, -2, 2]) {
      final l = layoutWith(n, boost, shift);
      if (l.fits) return l;
      if (best == null || l.over < best.over) best = l;
      if (!l.canShift) break;
    }
    return best!;
  }

  int n = target;
  int capTotal = 0;
  for (int i = 0; i < n; i++) {
    capTotal += capAt(i);
  }
  while (capTotal < need && n < _maxDays) {
    capTotal += capAt(n);
    n++;
  }
  if (capTotal < need) throw const MedxException('tooLittle');
  var lay = layout(n, 0);
  while (!lay.fits && n < _maxDays) {
    n++;
    lay = layout(n, 0);
  }
  if (!lay.fits) throw const MedxException('tooLittle');

  for (final _Day d in lay.list) {
    d.ranges = _rangesOn(settings, d.date);
    _timeline(d);
  }
  return _toDataset(
    catalog: catalog,
    settings: settings,
    days: lay.list,
    sourceId: sourceId,
    planName: planName,
    need: need,
    sourceOrigin: sourceOrigin,
  );
}

void _timeline(_Day day) {
  final List<(int, int)> ranges = day.ranges;
  if (ranges.isEmpty) return;
  int si = 0;
  int t = ranges[0].$1;
  List<(int, int)> take(int mins) {
    final List<(int, int)> out = <(int, int)>[];
    int left = mins;
    while (left > 0) {
      while (si < ranges.length - 1 && t >= ranges[si].$2) {
        si++;
        t = ranges[si].$1;
      }
      final int room = math.min(left, ranges[si].$2 - t);
      if (room <= 0) break;
      out.add((t, t + room));
      t += room;
      left -= room;
    }
    return out;
  }

  for (final _Slot sl in day.slots) {
    for (final _Atom atom in sl.items) {
      if (atom.kind == 'v') {
        atom.tW = take(atom.m);
        atom.tS = take(atom.study);
      } else {
        atom.t = take(atom.m);
      }
    }
  }
}

MedxBuiltPlan _toDataset({
  required List<MedxSubject> catalog,
  required MedxPlanSettings settings,
  required List<_Day> days,
  required String sourceId,
  required String planName,
  required int need,
  String sourceOrigin = kMedxSiteUrl,
}) {
  String itemId(_Atom a) => a.kind == 'v'
      ? 'medx-$sourceId-${a.sub.id}-${a.ci}-${a.vi}'
      : 'medx-$sourceId-${a.sub.id}-${a.ci}-x';
  Map<String, Object?> span(List<(int, int)> segs, int minutes) =>
      <String, Object?>{
        'start': segs.isEmpty ? '00:00' : _clock(segs.first.$1),
        'end': segs.isEmpty ? '00:00' : _clock(segs.last.$2),
        'minutes': minutes,
      };

  final Map<String, List<int>> totals = <String, List<int>>{};
  int taskCount = 0;
  final List<String> completedSteps = <String>[];
  final List<Map<String, Object?>> outDays = <Map<String, Object?>>[];
  final List<int> restDays = <int>[];
  final List<int> practicalDays = <int>[];

  for (final _Day day in days) {
    final bool rest = day.slots.isEmpty;
    final bool practical =
        !rest && settings.labWeekdays.contains(day.date.weekday % 7);
    if (rest) restDays.add(day.n);
    if (practical) practicalDays.add(day.n);
    int period = 0;
    final List<Map<String, Object?>> sections = <Map<String, Object?>>[];
    for (final _Slot slot in day.slots) {
      period++;
      final List<Map<String, Object?>> items = <Map<String, Object?>>[];
      for (final _Atom a in slot.items) {
        taskCount++;
        final List<int> tot =
            totals.putIfAbsent(a.sub.id, () => <int>[0, 0, 0]);
        if (a.kind == 'v') {
          tot[0] += a.m;
          tot[1] += a.study;
          if (settings.ticks[a.tickWatch] == true) {
            completedSteps.add('${itemId(a)}-attend');
          }
          if (settings.ticks[a.tickStudy] == true) {
            completedSteps.add('${itemId(a)}-study');
          }
          items.add(<String, Object?>{
            'id': itemId(a),
            'type': 'video',
            'group': a.chapter,
            'title': a.name,
            'attendance': span(a.tW, a.m),
            'study': span(a.tS, a.study),
          });
        } else {
          tot[2] += a.m;
          if (settings.ticks[a.tickExam] == true) {
            completedSteps.add('${itemId(a)}-questions');
          }
          items.add(<String, Object?>{
            'id': itemId(a),
            'type': 'course_questions',
            'group': a.chapter,
            'title': 'حل أسئلة دورات: ${a.chapter}',
            'study': span(a.t, a.m),
          });
        }
      }
      sections.add(<String, Object?>{
        'subject': slot.sub.name,
        'subjectKey': slot.sub.id,
        'rangeText': slot.sub.name,
        'periods': <Map<String, Object?>>[
          <String, Object?>{
            'index': period,
            'start': day.ranges.isEmpty ? '00:00' : _clock(day.ranges.first.$1),
            'end': day.ranges.isEmpty ? '00:00' : _clock(day.ranges.last.$2),
            'items': items,
          },
        ],
      });
    }
    outDays.add(<String, Object?>{
      'id': 'medx-$sourceId-d${day.n.toString().padLeft(3, '0')}',
      'day': day.n,
      'date': _iso(day.date),
      'week': ((day.n - 1) ~/ 7) + 1,
      'type': rest ? 'rest' : (practical ? 'practical' : 'normal'),
      'headerTitle': rest
          ? 'يوم راحة'
          : day.slots.map((_Slot s) => s.sub.name).toSet().join(' + '),
      'statedStudyMinutes': day.load,
      'start': day.ranges.isEmpty ? null : _clock(day.ranges.first.$1),
      'end': day.ranges.isEmpty ? null : _clock(day.ranges.last.$2),
      'computed': <String, Object?>{'totalMinutes': day.load},
      'sections': sections,
      'interludes': <Map<String, Object?>>[
        for (int i = 0; i + 1 < day.ranges.length; i++)
          <String, Object?>{
            'type': 'break',
            'afterPeriod': 1,
            'start': _clock(day.ranges[i].$2),
            'end': _clock(day.ranges[i + 1].$1),
            'minutes': day.ranges[i + 1].$1 - day.ranges[i].$2,
            'label': 'استراحة',
          },
      ],
    });
  }

  final List<MedxSubject> used =
      catalog.where((MedxSubject s) => totals.containsKey(s.id)).toList();
  String dur(int m) =>
      m % 60 == 0 ? '${m ~/ 60} س' : '${m ~/ 60} س ${m % 60} د';
  int totAt(int i) => _sum(totals.values.map((List<int> t) => t[i]));
  final Map<String, Object?> dataset = <String, Object?>{
    'meta': <String, Object?>{
      'name': planName,
      'source': '$sourceOrigin/p/$sourceId',
      'startDate': _iso(days.first.date),
      'endDate': _iso(days.last.date),
      'totalDays': days.length,
      'studyDays': days.where((_Day d) => d.slots.isNotEmpty).length,
      'restDays': restDays,
      'practicalDays': practicalDays,
      'statedTotals': <String, Object?>{
        'attendance': dur(totAt(0)),
        'study': dur(totAt(1)),
        'courses': dur(totAt(2)),
        'all': dur(need),
      },
      'subjects': <Map<String, Object?>>[
        for (final MedxSubject s in used)
          <String, Object?>{
            'key': s.id,
            'name': s.name,
            'instructor': s.teacher,
            'attendance': dur(totals[s.id]![0]),
            'study': dur(totals[s.id]![1]),
            'courses': dur(totals[s.id]![2]),
            'total': dur(_sum(totals[s.id]!)),
          },
      ],
    },
    'days': outDays,
  };
  return MedxBuiltPlan(
    datasetJson: jsonEncode(dataset),
    days: days.length,
    tasks: taskCount,
    totalMinutes: need,
    startDate: days.first.date,
    endDate: days.last.date,
    subjectNames: used.map((MedxSubject s) => s.name).toList(),
    completedStepIds: completedSteps,
  );
}

/// The two official MedX plan sites. Both serve the same plan API shape;
/// a plan must be fetched from the origin its link came from.
const String kMedxSiteUrl = 'https://studyplan.medx-application.com';
const String kMedxAltSiteUrl = 'https://medex-plan.netlify.app';
const List<String> kMedxSiteUrls = <String>[kMedxSiteUrl, kMedxAltSiteUrl];

/// A parsed MedX plan link: which site it came from, and the plan id.
class MedxPlanLink {
  const MedxPlanLink({required this.origin, required this.id});

  final String origin;
  final String id;

  String get url => '$origin/p/$id';
}

/// Parses a pasted MedX link from either site (or a bare id, which
/// defaults to the main site).
MedxPlanLink? medxPlanLinkFromInput(String input) {
  final String text = input.trim();
  final RegExpMatch? m = RegExp(
    r'(studyplan\.medx-application\.com|medex-plan\.netlify\.app)/p/([A-Za-z0-9]{6,12})',
  ).firstMatch(text);
  if (m != null) {
    return MedxPlanLink(origin: 'https://${m[1]}', id: m[2]!);
  }
  if (RegExp(r'^[A-Za-z0-9]{6,12}$').hasMatch(text)) {
    return MedxPlanLink(origin: kMedxSiteUrl, id: text);
  }
  return null;
}

/// Extracts the plan id from a pasted MedX link (or a bare id).
String? medxPlanIdFromLink(String input) => medxPlanLinkFromInput(input)?.id;
