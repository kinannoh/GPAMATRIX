import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:cryptography/cryptography.dart' as cg;
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as pth;
import 'package:path_provider/path_provider.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:sqlite3/sqlite3.dart' as sql;

void main() => runApp(const App());

// مقررات ثابتة تُضاف دائمًا كمتبقية لطلاب اختصاص IT
class ExtraCourse {
  final String code, name;
  final int cr;
  const ExtraCourse(this.code, this.name, this.cr);
}

const List<ExtraCourse> itExtraCourses = [
  ExtraCourse('ENIT5521', 'الحقائق الافتراضية', 3),
  ExtraCourse('ENIT5515', 'الويب الدلالي', 3),
  ExtraCourse('ENIT5516', 'التنقيب في المعطيات', 3),
  ExtraCourse('ENIT5517', 'نظم استرجاع المعطيات', 3),
  ExtraCourse('ENIT5522', 'تمييز أنماط وصور', 3),
  ExtraCourse('ENIT5523', 'الرؤية الحاسوبية', 3),
  ExtraCourse('ENIT5524', 'المنطق العائم', 3),
  ExtraCourse('ENIT5525', 'النظم الخبيرة وقواعد المعرفة', 3),
  ExtraCourse('ENIT5526', 'الشبكات العصبونية', 3),
  ExtraCourse('ENIT5527', 'التعلم التلقائي', 3),
  ExtraCourse('ENRQ0203', 'إنكليزي مختصتين', 2),
  ExtraCourse('ENRQ0201', 'مهارات تواصل', 2),
];

// مقررات عامة تُضاف كمتبقية لكل الطلاب مهما كان اختصاصهم (تظهر بالأزرق)
// الاسم والساعات من الملف إن وُجدت فيه، وإلا فهذه القيم
const List<ExtraCourse> universalCourses = [
  ExtraCourse('PSYU1001', 'علم النفس', 2),
  ExtraCourse('CONU1001', 'قضايا معاصرة', 2),
  ExtraCourse('ECOU1002', 'البيئة و الاستدامة', 2),
  ExtraCourse('MNGB1001', 'مبادئ الإدارة', 2),
  ExtraCourse('SHIU1001', 'سوريا الطبيعية', 2),
];
final Set<String> universalCodes = {for (final e in universalCourses) e.code};
// طلاب ليس لديهم ساعات مسجلة (0) يظهرون بلون مختلف
const Color zeroRegColor = Color(0xFF8E24AA);
Color? regColor(Student s) => s.reg == 0 ? zeroRegColor : null;
const Color universalColor = Color(0xFF1E88E5);
Color? courseColor(String c) =>
    universalCodes.contains(c) ? universalColor : (itExtraCodes.contains(c) ? extraColor : null);

final Set<String> itExtraCodes = {for (final e in itExtraCourses) e.code};
const Color extraColor = Color(0xFFE67E22);
bool isExtra(String c) => itExtraCodes.contains(c);

bool isItMajor(String m) => RegExp(r'\bIT\b').hasMatch(m);

// تضيف المقررات الثابتة لكل طالب IT وتعرّفها في قائمة المقررات.
// prev: آخر قيم وضعها الموظف لهذه المقررات (طالب -> مقرر -> متبقٍ؟) فتُحفظ كما هي.
void addItExtras(Map<String, Student> st, Map<String, Course> cr,
    [Map<String, Map<String, bool>>? prev]) {
  for (final e in itExtraCourses) {
    cr.putIfAbsent(e.code, () => Course(e.name, e.cr));
  }
  // المقررات العامة: الاسم كما حددته، والساعات من الملف إن وُجدت
  for (final e in universalCourses) {
    cr[e.code] = Course(e.name, cr[e.code]?.cr ?? e.cr);
  }
  for (final x in st.values) {
    for (final e in universalCourses) {
      final was = prev?[x.id]?[e.code];
      if (was == false) {
        x.rem.remove(e.code);
      } else {
        x.rem.add(e.code);
      }
    }
    if (!isItMajor(x.major)) continue;
    for (final e in itExtraCourses) {
      final was = prev?[x.id]?[e.code];
      if (was == false) {
        x.rem.remove(e.code);
      } else {
        x.rem.add(e.code);
      }
    }
  }
}


const statusAr = <String, String>{
  'Admission Operation': 'مستمر',
  'Re-Activate': 'إعادة تفعيل',
  'Freeze': 'تجميد',
  'Postpone of Study': 'تأجيل دراسة',
};
String statusLabel(String s) => s.isEmpty ? '—' : (statusAr[s] ?? s);

class Student {
  String id, name, status, major;
  int year, pass, reg;
  double gpa;
  final Set<String> rem;
  Student({
    required this.id,
    required this.name,
    required this.year,
    required this.pass,
    required this.reg,
    required this.gpa,
    required this.status,
    required this.major,
    Set<String>? rem,
  }) : rem = rem ?? <String>{};
}

// ================= البرنامج الدراسي وتوزيع الأوقات =================

const List<String> kDays = ['السبت', 'الأحد', 'الإثنين', 'الثلاثاء', 'الأربعاء', 'الخميس', 'الجمعة'];

int dayIndex(String raw) {
  final d = raw
      .trim()
      .replaceAll('أ', 'ا')
      .replaceAll('إ', 'ا')
      .replaceAll('ى', 'ي');
  const keys = ['السبت', 'الاحد', 'الاثنين', 'الثلاثاء', 'الاربعاء', 'الخميس', 'الجمعة'];
  return keys.indexOf(d);
}

String fmtHour(double v) => v == v.roundToDouble() ? v.toInt().toString() : v.toString();

class ProgRow {
  final String code, name, day, hall, teacher;
  final int? cat, grp, cap;
  final double from, to;
  const ProgRow(this.code, this.name, this.cat, this.grp, this.cap, this.day, this.from,
      this.to, this.hall, this.teacher);
  Map<String, dynamic> toJson() => {
        'code': code, 'name': name, 'cat': cat, 'grp': grp, 'cap': cap, 'day': day,
        'from': from, 'to': to, 'hall': hall, 'teacher': teacher,
      };
  static ProgRow fromJson(Map<String, dynamic> m) => ProgRow(
        m['code'] as String,
        (m['name'] ?? '') as String,
        (m['cat'] as num?)?.toInt(),
        (m['grp'] as num?)?.toInt(),
        (m['cap'] as num?)?.toInt(),
        m['day'] as String,
        (m['from'] as num).toDouble(),
        (m['to'] as num).toDouble(),
        (m['hall'] ?? '') as String,
        (m['teacher'] ?? '') as String,
      );
}

class Sess {
  final int day;
  final double from, to;
  const Sess(this.day, this.from, this.to);
  String get dayName => kDays[day];
  String get time => '${fmtHour(from)} - ${fmtHour(to)}';
  bool clashes(Sess o) => day == o.day && from < o.to && o.from < to;
}

class Section {
  final String code, name, kind, teacher, hall; // kind: C = فئة (نظري)، G = زمرة (عملي)
  final int num, cap;
  final List<Sess> sessions;
  const Section(this.code, this.name, this.kind, this.num, this.cap, this.sessions,
      this.teacher, this.hall);
  String get key => '$code|$kind|$num';
}

class Pick {
  final String kind;
  final int num;
  const Pick(this.kind, this.num);
}

class Program {
  final Map<String, List<Section>> byCode;
  final int catLimit, grpLimit;
  Program(this.byCode, this.catLimit, this.grpLimit);
  bool get isEmpty => byCode.isEmpty;
  int get sectionCount => byCode.values.fold(0, (a, l) => a + l.length);

  Section? find(String code, String kind, int num) {
    for (final x in byCode[code] ?? const <Section>[]) {
      if (x.kind == kind && x.num == num) return x;
    }
    return null;
  }

  int limitOf(Section x) {
    final d = x.kind == 'C' ? catLimit : grpLimit;
    return (x.cap > 0 && x.cap < d) ? x.cap : d;
  }

  static Program build(List<ProgRow> rows, int cl, int gl) {
    final groups = <String, List<ProgRow>>{};
    final unnum = <String, int>{};
    for (final r in rows) {
      if (dayIndex(r.day) < 0) continue;
      String kind;
      int num;
      if (r.cat != null) {
        kind = 'C';
        num = r.cat!;
      } else if (r.grp != null) {
        kind = 'G';
        num = r.grp!;
      } else {
        kind = 'G';
        final n = (unnum[r.code] ?? 0) + 1;
        unnum[r.code] = n;
        num = -n;
      }
      (groups['${r.code}|$kind|$num'] ??= <ProgRow>[]).add(r);
    }
    final by = <String, List<Section>>{};
    groups.forEach((key, list) {
      final parts = key.split('|');
      final f = list.first;
      final ss = list.map((r) => Sess(dayIndex(r.day), r.from, r.to)).toList()
        ..sort((a, b) => a.day != b.day ? a.day - b.day : a.from.compareTo(b.from));
      final merged = <Sess>[];
      for (final x in ss) {
        if (merged.isNotEmpty && merged.last.day == x.day && merged.last.to == x.from) {
          merged[merged.length - 1] = Sess(x.day, merged.last.from, x.to);
        } else {
          merged.add(x);
        }
      }
      var cap = 0;
      for (final r in list) {
        if ((r.cap ?? 0) > cap) cap = r.cap!;
      }
      (by[f.code] ??= <Section>[]).add(Section(f.code, f.name, parts[1],
          int.parse(parts[2]), cap, merged, f.teacher, f.hall));
    });
    for (final l in by.values) {
      l.sort((a, b) {
        if (a.kind != b.kind) return a.kind.compareTo(b.kind);
        return a.num.abs().compareTo(b.num.abs());
      });
    }
    return Program(by, cl, gl);
  }
}

class AssignResult {
  final Map<String, List<Pick>> picks;
  final List<String> warnings;
  AssignResult(this.picks, this.warnings);
}

// يوزّع مقررات طالب على فئات وزمر دون تعارض زمني وبدون تجاوز السعة
// counts: عدد المسجلين حاليًا في كل فئة/زمرة (دون هذا الطالب)
AssignResult assignStudent(Program prog, List<String> codes, Map<String, int> counts,
    {int rot = 0}) {
  final warnings = <String>[];
  final vars = <List<Section>>[];
  for (final code in codes) {
    final secs = prog.byCode[code];
    if (secs == null || secs.isEmpty) {
      warnings.add('$code غير موجود في البرنامج الدراسي');
      continue;
    }
    for (final kind in const ['C', 'G']) {
      final opts = secs.where((x) => x.kind == kind).toList();
      if (opts.isNotEmpty) vars.add(opts);
    }
  }
  final idx = List<int>.generate(vars.length, (i) => i)
    ..sort((a, b) {
      final c = vars[a].length.compareTo(vars[b].length);
      return c != 0 ? c : a.compareTo(b);
    });
  final chosen = List<Section?>.filled(vars.length, null);
  var nodes = 0;
  bool isFree(Section x) => (counts[x.key] ?? 0) < prog.limitOf(x);
  bool noClash(Section x) {
    for (final c in chosen) {
      if (c == null) continue;
      for (final a in x.sessions) {
        for (final b in c.sessions) {
          if (a.clashes(b)) return false;
        }
      }
    }
    return true;
  }

  bool dfs(int k) {
    if (k == idx.length) return true;
    if (++nodes > 200000) return false;
    final v = idx[k];
    final opts = vars[v];
    for (var j = 0; j < opts.length; j++) {
      final x = opts[(j + rot) % opts.length];
      if (!isFree(x) || !noClash(x)) continue;
      chosen[v] = x;
      if (dfs(k + 1)) return true;
      chosen[v] = null;
    }
    return false;
  }

  if (!dfs(0)) {
    for (var i = 0; i < chosen.length; i++) {
      chosen[i] = null;
    }
    for (final v in idx) {
      Section? pick;
      var anyFree = false;
      for (var j = 0; j < vars[v].length; j++) {
        final x = vars[v][(j + rot) % vars[v].length];
        if (!isFree(x)) continue;
        anyFree = true;
        if (noClash(x)) {
          pick = x;
          break;
        }
      }
      chosen[v] = pick;
      if (pick == null) {
        final f = vars[v].first;
        final what = f.kind == 'C' ? 'الفئة' : 'الزمرة';
        warnings.add(anyFree
            ? '${f.code}: تعذر اختيار $what بسبب تعارض زمني'
            : '${f.code}: اكتملت كل ${f.kind == 'C' ? 'الفئات' : 'الزمر'}');
      }
    }
  }
  final picks = <String, List<Pick>>{};
  for (var i = 0; i < vars.length; i++) {
    final x = chosen[i];
    if (x == null) continue;
    (picks[x.code] ??= <Pick>[]).add(Pick(x.kind, x.num));
  }
  return AssignResult(picks, warnings);
}

class SchedRow {
  final String code, name, cat, grp, day, time;
  const SchedRow(this.code, this.name, this.cat, this.grp, this.day, this.time);
}

List<SchedRow> scheduleRows(Program prog, List<Pick>? picks, String code, String name) {
  final out = <SchedRow>[];
  if (picks != null) {
    final ps = List<Pick>.of(picks)..sort((a, b) => a.kind.compareTo(b.kind));
    for (final p in ps) {
      final sec = prog.find(code, p.kind, p.num);
      if (sec == null) continue;
      for (final x in sec.sessions) {
        out.add(SchedRow(code, name, p.kind == 'C' ? '${p.num}' : '',
            (p.kind == 'G' && p.num > 0) ? '${p.num}' : '', x.dayName, x.time));
      }
    }
  }
  if (out.isEmpty) out.add(SchedRow(code, name, '', '', '', ''));
  return out;
}

String? scheduleProblem(Program prog, List<Pick>? picks, String code) {
  if (prog.isEmpty) return null;
  final secs = prog.byCode[code];
  if (secs == null) return 'غير موجود في البرنامج الدراسي';
  final kinds = secs.map((e) => e.kind).toSet();
  final got = (picks ?? const <Pick>[]).map((e) => e.kind).toSet();
  final miss = kinds.difference(got);
  if (miss.isEmpty) return null;
  final what = miss.length == 2 ? 'الفئة والزمرة' : (miss.contains('C') ? 'الفئة' : 'الزمرة');
  return 'تعذر تحديد $what (تعارض في الوقت أو اكتمال العدد)';
}

List<ProgRow> parseProgram(List<int> bytes) {
  int hdr(List<List<String>> r) => r.indexWhere((x) =>
      x.any((c) => c.trim() == 'رمز المقرر') && x.any((c) => c.trim() == 'اليوم'));
  List<List<String>>? rows;
  try {
    rows = readXlsx(bytes, sheetName: 'prog');
  } catch (_) {}
  if (rows == null || hdr(rows) < 0) {
    rows = null;
    for (final n in xlsxSheetNames(bytes)) {
      try {
        final r = readXlsx(bytes, sheetName: n);
        if (hdr(r) >= 0) {
          rows = r;
          break;
        }
      } catch (_) {}
    }
  }
  if (rows == null) {
    throw 'لم أجد جدول البرنامج الدراسي (الأعمدة: رمز المقرر، اليوم، وقت من، وقت الى).';
  }
  final hi = hdr(rows);
  final h = rows[hi].map((e) => e.trim()).toList();
  int? col(String k) {
    final i = h.indexOf(k);
    return i < 0 ? null : i;
  }

  final cCode = col('رمز المقرر'), cName = col('اسم المقرر'), cCat = col('الفئة');
  final cGrp = col('الزمرة'), cCap = col('السعة'), cDay = col('اليوم');
  final cFrom = col('وقت من'), cTo = col('وقت الى') ?? col('وقت إلى');
  final cHall = col('القاعة'), cTeach = col('المدرسين');
  if (cCode == null || cDay == null || cFrom == null || cTo == null) {
    throw 'أعمدة البرنامج الدراسي غير مكتملة (رمز المقرر، اليوم، وقت من، وقت الى).';
  }
  String g(List<String> r, int? c) => (c == null || c >= r.length) ? '' : r[c].trim();
  int? iv(String v) {
    final d = double.tryParse(v);
    return d == null ? null : d.round();
  }

  final out = <ProgRow>[];
  for (var i = hi + 1; i < rows.length; i++) {
    final r = rows[i];
    final code = g(r, cCode);
    if (code.isEmpty || code.startsWith('#')) continue;
    final day = g(r, cDay);
    final f = double.tryParse(g(r, cFrom)), t = double.tryParse(g(r, cTo));
    if (day.isEmpty || f == null || t == null || dayIndex(day) < 0) continue;
    out.add(ProgRow(code, g(r, cName), iv(g(r, cCat)), iv(g(r, cGrp)), iv(g(r, cCap)), day,
        f, t, g(r, cHall), g(r, cTeach)));
  }
  if (out.isEmpty) throw 'لم أجد أي حصة صالحة في البرنامج الدراسي.';
  return out;
}

// ================= المتطلبات السابقة =================
class Prereq {
  final String code, name, type;
  final List<String> reqs;
  final double? hours;
  const Prereq(this.code, this.name, this.type, this.reqs, this.hours);
  Map<String, dynamic> toJson() =>
      {'code': code, 'name': name, 'type': type, 'reqs': reqs, 'hours': hours};
  static Prereq fromJson(Map<String, dynamic> m) => Prereq(
        m['code'] as String,
        (m['name'] ?? '') as String,
        (m['type'] ?? '') as String,
        [for (final x in (m['reqs'] as List)) x as String],
        (m['hours'] as num?)?.toDouble(),
      );
}

// يعيد سبب عدم إمكان أخذ المقرر الآن، أو null إذا كان متاحًا.
// المقرر السابق «منجز» إذا لم يكن ضمن متبقيات الطالب.
// الساعات = الساعات المنجزة + الساعات المسجلة.
String? prereqBlock(Map<String, Prereq> all, Student s, String code, Map<String, Course> courses) {
  final p = all[code];
  if (p == null) return null;
  final miss = [for (final r in p.reqs) if (s.rem.contains(r)) r];
  final total = s.pass + s.reg;
  final parts = <String>[];
  if (miss.isNotEmpty) {
    parts.add('لم ينجز المتطلب السابق: ' +
        miss.map((c) => (courses[c]?.name ?? '').isNotEmpty ? courses[c]!.name : c).join('، '));
  }
  if (p.hours != null && total < p.hours!) {
    parts.add('يحتاج ${fmtHour(p.hours!)} ساعة وعند الطالب $total');
  }
  return parts.isEmpty ? null : parts.join(' • ');
}

List<Prereq> parsePrereqs(List<int> bytes) {
  int hdr(List<List<String>> r) => r.indexWhere((x) =>
      x.any((c) => c.trim() == 'رمز المقرر') && x.any((c) => c.trim() == 'نوع المتطلب'));
  List<List<String>>? rows;
  for (final n in xlsxSheetNames(bytes)) {
    try {
      final r = readXlsx(bytes, sheetName: n);
      if (hdr(r) >= 0) {
        rows = r;
        break;
      }
    } catch (_) {}
  }
  if (rows == null) {
    throw 'لم أجد جدول المتطلبات (الأعمدة: رمز المقرر، نوع المتطلب، رموز المقررات السابقة، الحد الأدنى للساعات).';
  }
  final hi = hdr(rows);
  final h = rows[hi].map((e) => e.trim()).toList();
  int? col(String k) {
    final i = h.indexOf(k);
    return i < 0 ? null : i;
  }

  final cCode = col('رمز المقرر'), cName = col('اسم المقرر'), cType = col('نوع المتطلب');
  final cReq = col('رموز المقررات السابقة'), cHrs = col('الحد الأدنى للساعات');
  String g(List<String> r, int? c) => (c == null || c >= r.length) ? '' : r[c].trim();
  final out = <Prereq>[];
  for (var i = hi + 1; i < rows.length; i++) {
    final r = rows[i];
    final code = g(r, cCode);
    if (code.isEmpty || code.startsWith('#')) continue;
    final reqs = g(r, cReq)
        .split(RegExp(r'[،,;]+'))
        .map((e) => e.replaceAll(RegExp(r'\s+'), ''))
        .where((e) => e.isNotEmpty && e != '—' && e != '-')
        .toList();
    final hv = double.tryParse(g(r, cHrs));
    final nm = g(r, cName);
    out.add(Prereq(code, nm == '—' ? '' : nm, g(r, cType), reqs, hv));
  }
  if (out.isEmpty) throw 'لم أجد أي مقرر في جدول المتطلبات.';
  return out;
}

class Course {
  String name;
  int cr;
  Course(this.name, this.cr);
}

class App extends StatelessWidget {
  const App({super.key});
  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'برنامج طلابي',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        useMaterial3: true,
        colorScheme: ColorScheme.fromSeed(seedColor: const Color(0xFF0E6B5B)),
      ),
      darkTheme: ThemeData(
        useMaterial3: true,
        colorScheme: ColorScheme.fromSeed(
            seedColor: const Color(0xFF0E6B5B), brightness: Brightness.dark),
      ),
      builder: (context, child) =>
          Directionality(textDirection: TextDirection.rtl, child: child!),
      home: const Home(),
    );
  }
}

class Home extends StatefulWidget {
  const Home({super.key});
  @override
  State<Home> createState() => _HomeState();
}

class _HomeState extends State<Home> with WidgetsBindingObserver {
  final Map<String, Student> students = {};
  final Map<String, Course> courses = {};
  final Map<String, String> custom = {}; // مقررات مضافة يدويًا: الرمز -> التخصص
  String major = '';
  int? yearF;
  String q = '';
  String sort = 'name';
  String fileName = '';
  bool loaded = false;
  String? error;
  bool busy = false;
  Store? store;
  List<ArchiveFile> files = [];
  int? activeId;
  Timer? saveT;
  String? dbError;
  bool matrixReady = false;
  Set<String>? matrixIds;
  final Map<String, List<String>> confirmedAll = {};
  // ثلاث خطط توزيع كاملة (الخيار الأول/الثاني/الثالث)
  final List<Map<String, Map<String, List<Pick>>>> plans = [{}, {}, {}];
  Map<String, Map<String, List<Pick>>> get assignAll => plans[0];
  List<ProgRow> progRows = [];
  String programName = '';
  int catLimit = 40, grpLimit = 20;
  Program program = Program({}, 40, 20);
  bool progBusy = false;
  Map<String, Prereq> prereqs = {};
  String prereqName = '';
  String? prereqError;
  String? progError;
  final TextEditingController idsC = TextEditingController();
  bool ocrBusy = false;
  DateTime? unlockedUntil;
  Timer? lockT;
  Timer? tickT;
  String? ocrMsg;

  final ScrollController vA = ScrollController();
  final ScrollController vB = ScrollController();
  final ScrollController hC = ScrollController();
  bool syncing = false;

  static const double nameW = 230, rowH = 32, headH = 170, hoursH = 24, ccW = 34;
  static const List<double> infoW = [100, 56, 62, 66, 66, 84, 66];
  static const List<String> infoH = [
    'الرقم الجامعي', 'السنة', 'المعدل', 'المنجزة', 'المسجلة', 'الحالة', 'المتبقي'
  ];

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    vA.addListener(() => _sync(vA, vB));
    vB.addListener(() => _sync(vB, vA));
    initStore();
  }

  void _sync(ScrollController a, ScrollController b) {
    if (syncing || !a.hasClients || !b.hasClients) return;
    if ((b.offset - a.offset).abs() < 0.5) return;
    syncing = true;
    b.jumpTo(a.offset.clamp(0.0, b.position.maxScrollExtent));
    syncing = false;
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.resumed && saveT != null) flush();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    if (saveT != null) flush();
    lockT?.cancel();
    tickT?.cancel();
    idsC.dispose();
    vA.dispose();
    vB.dispose();
    hC.dispose();
    super.dispose();
  }

  // ---------- قراءة الملف ----------
  int yearNum(String s) {
    final m = RegExp(r'\d+').firstMatch(s);
    return m == null ? 1 : int.parse(m.group(0)!);
  }

  Future<void> pickFile() async {
    if (!await requestUnlock()) return;
    final res = await FilePicker.platform.pickFiles(
      type: FileType.custom,
      allowedExtensions: ['xlsx'],
      withData: true,
    );
    if (res == null || res.files.isEmpty) return;
    final f = res.files.first;
    setState(() {
      busy = true;
      error = null;
    });
    await Future<void>.delayed(const Duration(milliseconds: 50));
    try {
      final bytes = f.bytes ?? await File(f.path!).readAsBytes();
      await loadBytes(bytes, f.name);
    } catch (e) {
      setState(() {
        error = 'تعذرت قراءة الملف: $e';
        busy = false;
      });
    }
  }

  Future<void> loadBytes(List<int> bytes, String name) async {
    final rows = readXlsx(bytes);
    if (rows.isEmpty) throw 'الملف فارغ.';
    final idx = <String, int>{};
    for (var i = 0; i < rows.first.length; i++) {
      idx[rows.first[i].trim().toLowerCase()] = i;
    }
    int? col(String k) => idx[k];
    final cId = col('id'), cCode = col('course num'), cName = col('الاسم');
    if (cId == null || cCode == null || cName == null) {
      throw 'لم أجد الأعمدة المطلوبة (ID وCourse Num والاسم) في الصف الأول.';
    }
    final cCn = col('المساق'), cYear = col('class rank'), cCr = col('cr');
    final cReg = col('sem reg crd'), cPass = col('cum pass crd');
    final cGpa = col('cum gpa'), cSt = col('last app oper'), cMj = col('last_major');
    String g(List<String> r, int? c) =>
        (c == null || c >= r.length) ? '' : r[c].trim();

    final st = <String, Student>{};
    final cr = <String, Course>{};
    for (var i = 1; i < rows.length; i++) {
      final r = rows[i];
      final id = g(r, cId);
      if (id.isEmpty) continue;
      final s = st.putIfAbsent(
        id,
        () => Student(
          id: id,
          name: g(r, cName),
          year: yearNum(g(r, cYear)),
          reg: double.tryParse(g(r, cReg))?.round() ?? 0,
          pass: double.tryParse(g(r, cPass))?.round() ?? 0,
          gpa: double.tryParse(g(r, cGpa)) ?? 0,
          status: g(r, cSt),
          major: g(r, cMj).isEmpty ? 'غير محدد' : g(r, cMj),
        ),
      );
      final code = g(r, cCode);
      if (code.isNotEmpty) {
        s.rem.add(code);
        cr.putIfAbsent(
            code, () => Course(g(r, cCn), double.tryParse(g(r, cCr))?.round() ?? 0));
      }
    }
    if (st.isEmpty) throw 'لم أجد أي طالب في الملف.';
    await addToArchive(name, st, cr);
  }

  void applyData(Map<String, Student> st, Map<String, Course> cr,
      Map<String, String> cust, String name,
      {Set<String>? sel,
      Map<String, List<String>>? conf,
      List<Map<String, Map<String, List<Pick>>>>? assign}) {
    final selOk = sel == null ? <String>{} : sel.where(st.containsKey).toSet();
    final cnt = <String, int>{};
    for (final s in st.values) {
      cnt[s.major] = (cnt[s.major] ?? 0) + 1;
    }
    final majors = cnt.keys.toList()..sort((a, b) => cnt[b]!.compareTo(cnt[a]!));
    final it = majors.where((m) => RegExp(r'\bIT\b').hasMatch(m));
    setState(() {
      students
        ..clear()
        ..addAll(st);
      courses
        ..clear()
        ..addAll(cr);
      custom
        ..clear()
        ..addAll(cust);
      major = majors.isEmpty ? '' : (it.isNotEmpty ? it.first : majors.first);
      yearF = null;
      q = '';
      fileName = name;
      loaded = true;
      busy = false;
      error = null;
      matrixReady = selOk.isNotEmpty;
      matrixIds = selOk.isEmpty ? null : selOk;
      confirmedAll
        ..clear()
        ..addAll(conf ?? const <String, List<String>>{});
      for (var o = 0; o < 3; o++) {
        plans[o]
          ..clear()
          ..addAll(assign != null && assign.length > o
              ? assign[o]
              : const <String, Map<String, List<Pick>>>{});
      }
      ocrMsg = null;
      idsC.text = selOk.join('\n');
    });
  }

  // ---------- حفظ الاختيار والتأكيدات وسجل العمليات ----------
  void logOp(String action, String details) {
    try {
      String? n;
      if (activeId != null) {
        for (final f in files) {
          if (f.id == activeId) n = f.name;
        }
      }
      store?.log(activeId, n, action, details);
    } catch (_) {}
  }

  void saveSel() {
    if (store == null || activeId == null || matrixIds == null) return;
    try {
      store!.saveSelection(activeId!, matrixIds!);
    } catch (e) {
      toast('تعذر حفظ الطلاب المختارين: $e');
    }
  }

  void saveConf() {
    if (store == null || activeId == null) return;
    try {
      store!.saveConfirmed(activeId!, confirmedAll);
    } catch (e) {
      toast('تعذر حفظ المواد المؤكدة: $e');
    }
  }

  // ---------- توزيع الأوقات ----------
  List<String> computeAssign(String sid) {
    for (final pl in plans) {
      pl.remove(sid);
    }
    final codes = confirmedAll[sid];
    if (codes == null || codes.isEmpty || program.isEmpty || !students.containsKey(sid)) {
      return [];
    }
    var warnings = <String>[];
    for (var o = 0; o < 3; o++) {
      final counts = <String, int>{};
      for (final e in plans[o].values) {
        for (final c in e.entries) {
          for (final k in c.value) {
            final key = '${c.key}|${k.kind}|${k.num}';
            counts[key] = (counts[key] ?? 0) + 1;
          }
        }
      }
      final r = assignStudent(program, codes, counts, rot: o);
      if (r.picks.isNotEmpty) plans[o][sid] = r.picks;
      if (o == 0) warnings = r.warnings;
    }
    return warnings;
  }

  void assignAndSave(String sid, {bool announce = true}) {
    final w = computeAssign(sid);
    try {
      if (store != null && activeId != null) {
        store!.saveAssignStudent(activeId!, sid, plans);
      }
    } catch (e) {
      toast('تعذر حفظ توزيع الأوقات: $e');
    }
    setState(() {});
    final st = students[sid];
    if (confirmedAll[sid] != null && !program.isEmpty) {
      logOp('توزيع أوقات طالب', '$sid ${st?.name ?? ''}${w.isEmpty ? '' : ' | ${w.join('، ')}'}');
    }
    if (announce && w.isNotEmpty) toast(w.join(' • '));
  }

  void assignMany(List<String> ids) {
    var warn = 0;
    for (final sid in ids) {
      warn += computeAssign(sid).length;
      try {
        if (store != null && activeId != null) store!.saveAssignStudent(activeId!, sid, plans);
      } catch (_) {}
    }
    setState(() {});
    if (!program.isEmpty) {
      logOp('توزيع أوقات جماعي', '${ids.length} طالب${warn == 0 ? '' : ' | تنبيهات: $warn'}');
      if (warn > 0) toast('تم التوزيع مع $warn تنبيه (تعارض أو اكتمال) — راجع كل طالب');
    }
  }

  void rebuildAssignments() {
    for (final pl in plans) {
      pl.clear();
    }
    for (final sid in confirmedAll.keys.toList()) {
      computeAssign(sid);
    }
    try {
      if (store != null && activeId != null) store!.saveAssignAll(activeId!, plans);
    } catch (_) {}
    setState(() {});
  }

  void fillMissingAssign() {
    if (program.isEmpty) return;
    var changed = false;
    for (final sid in confirmedAll.keys.toList()) {
      if (plans[0][sid] == null) {
        computeAssign(sid);
        if (plans[0][sid] != null) {
          changed = true;
          try {
            if (store != null && activeId != null) {
              store!.saveAssignStudent(activeId!, sid, plans);
            }
          } catch (_) {}
        }
      }
    }
    if (changed) setState(() {});
  }

  Future<void> pickProgram() async {
    final res = await FilePicker.platform.pickFiles(
      type: FileType.custom,
      allowedExtensions: ['xlsx'],
      withData: true,
    );
    if (res == null || res.files.isEmpty) return;
    setState(() {
      progBusy = true;
      progError = null;
    });
    await Future<void>.delayed(const Duration(milliseconds: 50));
    try {
      final f = res.files.first;
      final bytes = f.bytes ?? await File(f.path!).readAsBytes();
      final rows = parseProgram(bytes);
      store?.saveProgram(rows, f.name);
      progRows = rows;
      programName = f.name;
      program = Program.build(rows, catLimit, grpLimit);
      progBusy = false;
      rebuildAssignments();
      logOp('رفع البرنامج الدراسي',
          '${f.name}: ${program.byCode.length} مقرر، ${program.sectionCount} فئة/زمرة');
      toast('تم تحميل البرنامج الدراسي وإعادة توزيع أوقات الطلاب المؤكدين');
    } catch (e) {
      setState(() {
        progBusy = false;
        progError = 'تعذرت قراءة البرنامج الدراسي: $e';
      });
    }
  }

  Future<void> pickPrereqs() async {
    final res = await FilePicker.platform.pickFiles(
      type: FileType.custom,
      allowedExtensions: ['xlsx'],
      withData: true,
    );
    if (res == null || res.files.isEmpty) return;
    setState(() {
      progBusy = true;
      prereqError = null;
    });
    await Future<void>.delayed(const Duration(milliseconds: 50));
    try {
      final f = res.files.first;
      final bytes = f.bytes ?? await File(f.path!).readAsBytes();
      final list = parsePrereqs(bytes);
      store?.savePrereqs(list, f.name);
      setState(() {
        prereqs = {for (final x in list) x.code: x};
        prereqName = f.name;
        progBusy = false;
      });
      logOp('رفع المتطلبات السابقة', '${f.name}: ${list.length} مقرر');
      toast('تم تحميل المتطلبات السابقة (${list.length} مقرر)');
    } catch (e) {
      setState(() {
        progBusy = false;
        prereqError = 'تعذرت قراءة المتطلبات: $e';
      });
    }
  }

  void setLimits(int cat, int grp) {
    catLimit = cat;
    grpLimit = grp;
    try {
      store?.setSetting('limits', jsonEncode({'cat': cat, 'grp': grp}));
    } catch (_) {}
    program = Program.build(progRows, cat, grp);
    rebuildAssignments();
    logOp('تعديل حدود التسجيل', 'الفئة $cat | الزمرة $grp');
    toast('تم حفظ الحدود وإعادة توزيع الأوقات');
  }

  Future<void> showLog() async {
    final s = store;
    if (s == null) return;
    final rows = s.recentLog();
    await showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('سجل العمليات (${rows.length})'),
        content: SizedBox(
          width: 720,
          height: 460,
          child: rows.isEmpty
              ? const Center(child: Text('لا توجد عمليات مسجلة بعد.'))
              : ListView.separated(
                  itemCount: rows.length,
                  separatorBuilder: (_, __) => const Divider(height: 1),
                  itemBuilder: (_, i) {
                    final r = rows[i];
                    final ts = r['ts']!;
                    final when = ts.length >= 19 ? ts.substring(0, 19).replaceFirst('T', ' ') : ts;
                    return ListTile(
                      dense: true,
                      title: Text(r['action']!),
                      subtitle: Text(
                          '${r['details']!}${r['file']!.isEmpty ? '' : '\nالملف: ${r['file']}'}'),
                      trailing: Text(when, style: const TextStyle(fontSize: 11)),
                    );
                  },
                ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('إغلاق')),
        ],
      ),
    );
  }

  // ---------- الأرشيف (SQLite) ----------
  Future<void> initStore() async {
    try {
      final st = await Store.open();
      store = st;
      try {
        final g = st.getSetting('grad');
        if (g != null) {
          final m = jsonDecode(g) as Map<String, dynamic>;
          gradDefault = (m['default'] as num?)?.toInt() ?? 151;
          gradByMajor = {
            for (final e in ((m['byMajor'] ?? {}) as Map<String, dynamic>).entries)
              e.key: (e.value as num).toInt()
          };
        }
      } catch (_) {}
      try {
        progRows = st.loadProgram();
        programName = st.getSetting('program_name') ?? '';
        final lm = st.getSetting('limits');
        if (lm != null) {
          final m = jsonDecode(lm) as Map<String, dynamic>;
          catLimit = (m['cat'] as num?)?.toInt() ?? 40;
          grpLimit = (m['grp'] as num?)?.toInt() ?? 20;
        }
        program = Program.build(progRows, catLimit, grpLimit);
        prereqs = {for (final x in st.loadPrereqs()) x.code: x};
        prereqName = st.getSetting('prereq_name') ?? '';
      } catch (_) {}
      files = st.listFiles();
      final a = st.activeId();
      if (a != null) {
        activateFile(a, log: false);
      } else {
        setState(() {});
      }
    } catch (e) {
      setState(() => dbError = 'تعذر فتح قاعدة البيانات: $e');
    }
  }

  void dirty() {
    if (store == null || activeId == null) return;
    saveT?.cancel();
    saveT = Timer(const Duration(milliseconds: 400), flush);
  }

  void flush() {
    saveT?.cancel();
    saveT = null;
    if (store == null || activeId == null) return;
    try {
      store!.saveData(activeId!, students, courses, custom);
    } catch (e) {
      toast('تعذر حفظ التعديلات: $e');
    }
  }

  Future<void> addToArchive(
      String name, Map<String, Student> st, Map<String, Course> cr) async {
    if (store == null) {
      addItExtras(st, cr);
      applyData(st, cr, {}, name);
      toast('تعذر الحفظ في الأرشيف، الملف في الذاكرة فقط.');
      return;
    }
    if (saveT != null) flush();
    final prevSel = matrixIds == null ? null : Set<String>.of(matrixIds!);
    final prevConf = <String, List<String>>{
      for (final e in confirmedAll.entries) e.key: List<String>.of(e.value)
    };
    final id = store!.insertFile(name);
    addItExtras(st, cr, store!.loadExtraState());
    store!.setSetting('extras3_$id', '1');
    store!.saveData(id, st, cr, {});
    store!.setActive(id);
    if (prevSel != null && prevSel.isNotEmpty) {
      store!.saveSelection(id, prevSel);
      store!.saveConfirmed(id, prevConf);
    }
    activeId = id;
    files = store!.listFiles();
    applyData(st, cr, {}, name, sel: prevSel, conf: prevConf);
    rebuildAssignments();
    logOp('إضافة ملف إلى الأرشيف', '$name (${st.length} طالب)');
    if (prevSel != null && prevSel.isNotEmpty) {
      final kept = prevSel.where(st.containsKey).length;
      logOp('تحديث المصفوفة تلقائيًا', 'أُبقيت قائمة الطلاب المحفوظة: $kept من ${prevSel.length}');
      toast('أضيف الملف وتم تحديث المصفوفة تلقائيًا بنفس الطلاب المحفوظين ($kept من ${prevSel.length} موجودون في الملف الجديد)');
    } else {
      toast('أضيف الملف إلى الأرشيف وتم تنشيطه');
    }
  }

  void activateFile(int id, {bool log = true}) {
    final s = store;
    if (s == null) return;
    if (saveT != null) flush();
    final d = s.loadData(id);
    if (s.getSetting('extras3_$id') == null) {
      addItExtras(d.students, d.courses, s.loadExtraState());
      s.setSetting('extras3_$id', '1');
      s.saveData(id, d.students, d.courses, d.custom);
    }
    s.setActive(id);
    activeId = id;
    files = s.listFiles();
    final f = files.firstWhere((x) => x.id == id);
    applyData(d.students, d.courses, d.custom, f.name,
        sel: s.loadSelection(id), conf: s.loadConfirmed(id), assign: s.loadAssign(id));
    fillMissingAssign();
    if (log) logOp('تنشيط ملف', f.name);
  }

  void deleteFile(int id) {
    final s = store;
    if (s == null) return;
    if (id == activeId) {
      saveT?.cancel();
      saveT = null;
    }
    final delName = files.where((x) => x.id == id).map((x) => x.name).join();
    try {
      s.log(id, delName, 'حذف ملف من الأرشيف', delName);
    } catch (_) {}
    s.deleteFile(id);
    files = s.listFiles();
    setState(() {
      if (id == activeId) {
        activeId = null;
        students.clear();
        courses.clear();
        custom.clear();
        confirmedAll.clear();
        for (final pl in plans) {
          pl.clear();
        }
        matrixIds = null;
        matrixReady = false;
        loaded = false;
        fileName = '';
      }
    });
    toast('تم حذف الملف من الأرشيف');
  }

  // ---------- بيانات مشتقة ----------
  List<Student> inMajor() => matrixIds != null
      ? students.values.where((s) => matrixIds!.contains(s.id)).toList()
      : students.values.where((s) => s.major == major).toList();

  List<String> courseCodes(List<Student> list) {
    final set = <String>{};
    for (final s in list) {
      set.addAll(s.rem);
    }
    custom.forEach((c, m) {
      if (m == major || matrixIds != null) set.add(c);
    });
    return set.toList()..sort();
  }

  List<Student> visible(List<Student> list) {
    final qq = q.trim().toLowerCase();
    final v = list
        .where((s) =>
            (yearF == null || s.year == yearF) &&
            (qq.isEmpty || s.name.toLowerCase().contains(qq) || s.id.contains(qq)))
        .toList();
    int Function(Student, Student) cmp;
    switch (sort) {
      case 'id':
        cmp = (a, b) => a.id.compareTo(b.id);
        break;
      case 'year':
        cmp = (a, b) => a.year != b.year ? a.year - b.year : a.name.compareTo(b.name);
        break;
      case 'gpa':
        cmp = (a, b) => b.gpa.compareTo(a.gpa);
        break;
      case 'rem':
        cmp = (a, b) => b.rem.length - a.rem.length;
        break;
      default:
        cmp = (a, b) => a.name.compareTo(b.name);
    }
    v.sort(cmp);
    return v;
  }

  void toast(String m) {
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(m), duration: const Duration(seconds: 3)));
  }

  void toggle(Student s, String code) {
    setState(() {
      if (!s.rem.remove(code)) s.rem.add(code);
    });
    dirty();
    logOp('تبديل خانة في المصفوفة',
        '${s.id} ${s.name} | $code → ${s.rem.contains(code) ? 'متبقٍ (*)' : 'منتهٍ (1)'}');
  }

  // ---------- نافذة تعديل الطالب ----------
  Future<void> editStudent(Student? s) async {
    final isNew = s == null;
    final name = TextEditingController(text: s?.name ?? '');
    final id = TextEditingController(text: s?.id ?? '');
    final gpa = TextEditingController(text: (s?.gpa ?? 0).toStringAsFixed(2));
    final pass = TextEditingController(text: '${s?.pass ?? 0}');
    final reg = TextEditingController(text: '${s?.reg ?? 0}');
    int year = s?.year ?? 1;
    String status = s?.status ?? 'Admission Operation';
    String mj = s?.major ?? major;
    String? err;
    bool delArmed = false;
    final statuses = <String>{
      ...statusAr.keys,
      ...students.values.map((e) => e.status).where((e) => e.isNotEmpty),
      status,
    }.toList();
    final majors = students.values.map((e) => e.major).toSet().toList();
    if (!majors.contains(mj)) majors.add(mj);
    final years = {1, 2, 3, 4, 5, 6, year}.toList()..sort();

    await showDialog<void>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setS) => AlertDialog(
          title: Text(isNew ? 'إضافة طالب' : 'بيانات الطالب'),
          content: SizedBox(
            width: 480,
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const SizedBox(height: 6),
                  TextField(
                      controller: name,
                      decoration: const InputDecoration(
                          labelText: 'الاسم', border: OutlineInputBorder())),
                  const SizedBox(height: 12),
                  Row(children: [
                    Expanded(
                        child: TextField(
                            controller: id,
                            decoration: const InputDecoration(
                                labelText: 'الرقم الجامعي',
                                border: OutlineInputBorder()))),
                    const SizedBox(width: 12),
                    Expanded(
                        child: DropdownButtonFormField<int>(
                      value: year,
                      decoration: const InputDecoration(
                          labelText: 'السنة الدراسية', border: OutlineInputBorder()),
                      items: [
                        for (final y in years)
                          DropdownMenuItem(value: y, child: Text('السنة $y'))
                      ],
                      onChanged: (v) => setS(() => year = v ?? year),
                    )),
                  ]),
                  const SizedBox(height: 12),
                  Row(children: [
                    Expanded(
                        child: TextField(
                            controller: gpa,
                            decoration: const InputDecoration(
                                labelText: 'المعدل التراكمي',
                                border: OutlineInputBorder()))),
                    const SizedBox(width: 12),
                    Expanded(
                        child: DropdownButtonFormField<String>(
                      value: status,
                      isExpanded: true,
                      decoration: const InputDecoration(
                          labelText: 'الحالة', border: OutlineInputBorder()),
                      items: [
                        for (final x in statuses)
                          DropdownMenuItem(value: x, child: Text(statusLabel(x)))
                      ],
                      onChanged: (v) => setS(() => status = v ?? status),
                    )),
                  ]),
                  const SizedBox(height: 12),
                  Row(children: [
                    Expanded(
                        child: TextField(
                            controller: pass,
                            keyboardType: TextInputType.number,
                            decoration: const InputDecoration(
                                labelText: 'الساعات المنجزة',
                                border: OutlineInputBorder()))),
                    const SizedBox(width: 12),
                    Expanded(
                        child: TextField(
                            controller: reg,
                            keyboardType: TextInputType.number,
                            decoration: const InputDecoration(
                                labelText: 'الساعات المسجلة',
                                border: OutlineInputBorder()))),
                  ]),
                  const SizedBox(height: 12),
                  DropdownButtonFormField<String>(
                    value: mj,
                    isExpanded: true,
                    decoration: const InputDecoration(
                        labelText: 'التخصص', border: OutlineInputBorder()),
                    items: [
                      for (final x in majors) DropdownMenuItem(value: x, child: Text(x))
                    ],
                    onChanged: (v) => setS(() => mj = v ?? mj),
                  ),
                  const SizedBox(height: 10),
                  Align(
                    alignment: AlignmentDirectional.centerStart,
                    child: Text(
                      isNew
                          ? 'الطالب الجديد منتهٍ من كل المقررات (1). حدد المتبقي له من المصفوفة بعد الحفظ.'
                          : 'عدد المقررات المتبقية: ${s!.rem.length}. تُعدَّل المقررات من المصفوفة نفسها.',
                      style: Theme.of(ctx).textTheme.bodySmall,
                    ),
                  ),
                  if (err != null)
                    Align(
                      alignment: AlignmentDirectional.centerStart,
                      child: Padding(
                        padding: const EdgeInsets.only(top: 8),
                        child: Text(err!,
                            style: TextStyle(color: Theme.of(ctx).colorScheme.error)),
                      ),
                    ),
                ],
              ),
            ),
          ),
          actions: [
            if (!isNew)
              TextButton(
                style: TextButton.styleFrom(
                    foregroundColor: Theme.of(ctx).colorScheme.error),
                onPressed: () {
                  if (!delArmed) {
                    setS(() => delArmed = true);
                    return;
                  }
                  final delId = s!.id, delNm = s.name;
                  setState(() {
                    students.remove(delId);
                    matrixIds?.remove(delId);
                    confirmedAll.remove(delId);
                  });
                  dirty();
                  saveSel();
                  saveConf();
                  assignAndSave(delId, announce: false);
                  logOp('حذف طالب', '$delId $delNm');
                  Navigator.pop(ctx);
                  toast('تم حذف الطالب');
                },
                child: Text(delArmed ? 'اضغط مرة أخرى للتأكيد' : 'حذف الطالب'),
              ),
            TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('إلغاء')),
            FilledButton(
              onPressed: () {
                final nm = name.text.trim(), nid = id.text.trim();
                if (nm.isEmpty || nid.isEmpty) {
                  setS(() => err = 'الاسم والرقم الجامعي مطلوبان.');
                  return;
                }
                if (nid != s?.id && students.containsKey(nid)) {
                  setS(() => err = 'الرقم الجامعي مستخدم لطالب آخر.');
                  return;
                }
                final g = double.tryParse(gpa.text.trim().replaceAll(',', '.'));
                if (g == null) {
                  setS(() => err = 'المعدل يجب أن يكون رقمًا.');
                  return;
                }
                final p = int.tryParse(pass.text.trim()) ?? 0;
                final r = int.tryParse(reg.text.trim()) ?? 0;
                final oldId = s?.id;
                setState(() {
                  Student t;
                  if (isNew) {
                    t = Student(
                        id: nid, name: nm, year: year, pass: p, reg: r, gpa: g,
                        status: status, major: mj);
                    if (isItMajor(mj)) {
                      for (final e in itExtraCourses) {
                        t.rem.add(e.code);
                        courses.putIfAbsent(e.code, () => Course(e.name, e.cr));
                      }
                    }
                  } else {
                    t = s!;
                    students.remove(s.id);
                    t
                      ..id = nid
                      ..name = nm
                      ..year = year
                      ..pass = p
                      ..reg = r
                      ..gpa = g
                      ..status = status
                      ..major = mj;
                  }
                  students[nid] = t;
                  major = t.major;
                  if (oldId != null && oldId != nid) {
                    if (matrixIds?.remove(oldId) == true) matrixIds!.add(nid);
                    final cf = confirmedAll.remove(oldId);
                    if (cf != null) confirmedAll[nid] = cf;
                  }
                  if (isNew) matrixIds?.add(nid);
                });
                dirty();
                saveSel();
                saveConf();
                if (oldId != null && oldId != nid) {
                  assignAndSave(oldId, announce: false);
                  assignAndSave(nid, announce: false);
                }
                logOp(isNew ? 'إضافة طالب' : 'تعديل بيانات طالب',
                    '$nid $nm | معدل ${g.toStringAsFixed(2)} | منجزة $p | مسجلة $r | سنة $year | $mj');
                Navigator.pop(ctx);
                toast('تم حفظ بيانات الطالب');
              },
              child: const Text('حفظ'),
            ),
          ],
        ),
      ),
    );
  }

  // ---------- نافذة إضافة مقرر ----------
  Future<void> addCourse() async {
    final code = TextEditingController();
    final name = TextEditingController();
    final cr = TextEditingController(text: '3');
    String? err;
    await showDialog<void>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setS) => AlertDialog(
          title: const Text('إضافة مقرر'),
          content: SizedBox(
            width: 420,
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              const SizedBox(height: 6),
              Row(children: [
                Expanded(
                    child: TextField(
                        controller: code,
                        decoration: const InputDecoration(
                            labelText: 'رمز المقرر', border: OutlineInputBorder()))),
                const SizedBox(width: 12),
                SizedBox(
                    width: 110,
                    child: TextField(
                        controller: cr,
                        keyboardType: TextInputType.number,
                        decoration: const InputDecoration(
                            labelText: 'الساعات', border: OutlineInputBorder()))),
              ]),
              const SizedBox(height: 12),
              TextField(
                  controller: name,
                  decoration: const InputDecoration(
                      labelText: 'اسم المقرر', border: OutlineInputBorder())),
              const SizedBox(height: 10),
              Align(
                alignment: AlignmentDirectional.centerStart,
                child: Text(
                    'يكون المقرر الجديد منتهيًا (1) لدى جميع الطلاب حتى تحدد من هو متبقٍ لديه.',
                    style: Theme.of(ctx).textTheme.bodySmall),
              ),
              if (err != null)
                Align(
                  alignment: AlignmentDirectional.centerStart,
                  child: Text(err!,
                      style: TextStyle(color: Theme.of(ctx).colorScheme.error)),
                ),
            ]),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('إلغاء')),
            FilledButton(
              onPressed: () {
                final c = code.text.trim().toUpperCase(), n = name.text.trim();
                if (c.isEmpty || n.isEmpty) {
                  setS(() => err = 'رمز المقرر واسمه مطلوبان.');
                  return;
                }
                if (courseCodes(inMajor()).contains(c)) {
                  setS(() => err = 'هذا الرمز موجود في المصفوفة.');
                  return;
                }
                setState(() {
                  courses[c] = Course(n, int.tryParse(cr.text.trim()) ?? 0);
                  custom[c] = major;
                });
                dirty();
                logOp('إضافة مقرر', '$c - $n (${int.tryParse(cr.text.trim()) ?? 0} ساعات) إلى $major');
                Navigator.pop(ctx);
                toast('أضيف المقرر $c');
              },
              child: const Text('إضافة'),
            ),
          ],
        ),
      ),
    );
  }

  // ---------- التصدير والنسخ ----------
  Future<void> exportXlsx() async {
    final all = inMajor();
    final codes = courseCodes(all);
    final rows = visible(all);
    String nm(String c) {
      final n = courses[c]?.name ?? '';
      return n.isEmpty ? c : n;
    }

    final m = <List<Object?>>[
      [
        'الرقم الجامعي', 'الاسم', 'السنة', 'المعدل', 'الساعات المنجزة',
        'الساعات المسجلة', 'الحالة', 'عدد المتبقي',
        for (final c in codes) nm(c),
      ],
    ];
    for (final s in rows) {
      m.add([
        s.id, s.name, s.year, s.gpa, s.pass, s.reg, statusLabel(s.status), s.rem.length,
        for (final c in codes) s.rem.contains(c) ? '*' : 1,
      ]);
    }
    final o = <List<Object?>>[
      [
        'ID', 'المساق', 'Course Num', 'الاسم', 'Class Rank', 'Cr', 'Sem Reg Crd',
        'Cum Pass Crd', 'Cum Gpa', 'LAST APP OPER', 'LAST_MAJOR'
      ],
    ];
    for (final s in all) {
      for (final c in (s.rem.toList()..sort())) {
        final k = courses[c] ?? Course('', 0);
        o.add([s.id, k.name, c, s.name, 'Year ${s.year}', k.cr, s.reg, s.pass, s.gpa, s.status, s.major]);
      }
    }
    final cc = <List<Object?>>[
      ['رمز المقرر', 'اسم المقرر', 'الساعات'],
    ];
    for (final c in codes) {
      final k = courses[c] ?? Course('', 0);
      cc.add([c, k.name, k.cr]);
    }
    final bytes = buildXlsx({'المصفوفة': m, 'المتبقي': o, 'المقررات': cc});
    final path = await FilePicker.platform.saveFile(
      dialogTitle: 'حفظ المصفوفة',
      fileName: 'remaining-matrix.xlsx',
      type: FileType.custom,
      allowedExtensions: ['xlsx'],
    );
    if (path == null) return;
    final out = path.toLowerCase().endsWith('.xlsx') ? path : '$path.xlsx';
    try {
      await File(out).writeAsBytes(bytes);
      logOp('تصدير المصفوفة Excel', out);
      toast('تم حفظ الملف: $out');
    } catch (e) {
      toast('تعذر حفظ الملف: $e');
    }
  }

  Future<void> copyMatrix() async {
    final all = inMajor();
    final codes = courseCodes(all);
    final b = StringBuffer();
    b.writeln(['الرقم الجامعي', 'الاسم', 'السنة', 'المعدل', 'المنجزة', 'المسجلة', 'المتبقي', ...codes.map((c) => courses[c]?.name ?? c)].join('\t'));
    for (final s in visible(all)) {
      b.writeln([
        s.id, s.name, s.year, s.gpa.toStringAsFixed(2), s.pass, s.reg, s.rem.length,
        ...codes.map((c) => s.rem.contains(c) ? '*' : '1'),
      ].join('\t'));
    }
    await Clipboard.setData(ClipboardData(text: b.toString()));
    toast('تم نسخ المصفوفة. الصقها في Excel.');
  }

  // ---------- الواجهة ----------
  @override
  Widget build(BuildContext context) {
    return DefaultTabController(
      length: 5,
      child: Scaffold(
        appBar: AppBar(
          title: const Text('برنامج طلابي'),
          actions: [
            if (unlocked)
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 6),
                child: ActionChip(
                  tooltip: 'اضغط للقفل الآن',
                  avatar: const Icon(Icons.lock_open, size: 18),
                  label: Text('مفتوح  $countdown',
                      style: const TextStyle(fontFeatures: [FontFeature.tabularFigures()])),
                  onPressed: lockNow,
                ),
              ),
            IconButton(
                tooltip: 'ساعات التخرج',
                icon: const Icon(Icons.school_outlined),
                onPressed: gradSettings),
            if (loaded)
              TextButton.icon(
                  onPressed: busy ? null : pickFile,
                  icon: const Icon(Icons.upload_file),
                  label: const Text('إضافة ملف جديد')),
            const SizedBox(width: 12),
          ],
          bottom: const TabBar(tabs: [
            Tab(text: 'المصفوفة'),
            Tab(text: 'حساب المعدل'),
            Tab(text: 'تجهيز جدول جديد للطالب'),
            Tab(text: 'البرنامج الدراسي'),
            Tab(text: 'الأرشيف'),
          ]),
        ),
        body: TabBarView(
          physics: const NeverScrollableScrollPhysics(),
          children: [
            !loaded ? welcome() : (matrixReady ? content() : selectView()),
            GpaPage(
                key: ValueKey('g$activeId-${identityHashCode(matrixIds)}'),
                students: scoped,
                courses: courses,
                ready: loaded && matrixIds != null,
                universe: universeFor),
            PickPage(
                key: ValueKey('p$activeId-${identityHashCode(matrixIds)}'),
                students: scoped,
                courses: courses,
                ready: loaded && matrixIds != null,
                confirmed: confirmedAll,
                onChanged: saveConf,
                onLog: logOp,
                program: program,
                plans: plans,
                onAssign: assignAndSave,
                onAssignMany: assignMany,
                universe: universeFor,
                prereqs: prereqs),
            ProgramPage(
                program: program,
                fileName: programName,
                busy: progBusy,
                error: progError,
                onUpload: pickProgram,
                catLimit: catLimit,
                grpLimit: grpLimit,
                onLimits: setLimits,
                prereqCount: prereqs.length,
                prereqName: prereqName,
                prereqError: prereqError,
                onUploadPrereq: pickPrereqs),
            !unlocked
                ? lockView()
                : ArchivePage(
                unlockedUntil: unlockedUntil,
                onLock: lockNow,
                files: files,
                activeId: activeId,
                error: dbError,
                onAdd: pickFile,
                onActivate: activateFile,
                onShowLog: showLog,
                onExport: exportEncrypted,
                onExportAll: exportAllEncrypted,
                onImport: importEncrypted,
                onDelete: guardedDelete),
          ],
        ),
      ),
    );
  }

  // الطلاب الذين رُفعت صورتهم فقط
  Map<String, Student> get scoped => matrixIds == null
      ? <String, Student>{}
      : {
          for (final id in matrixIds!)
            if (students.containsKey(id)) id: students[id]!
        };

  List<String> universeFor(String mj) {
    final set = <String>{};
    for (final s in students.values) {
      if (s.major == mj) set.addAll(s.rem);
    }
    custom.forEach((c, m) {
      if (m == mj) set.add(c);
    });
    return set.toList()..sort();
  }

  // ---------- قفل رفع الملف والأرشيف (دقيقتان بعد إدخال كلمة المرور) ----------
  static const Duration unlockFor = Duration(minutes: 2);

  bool get unlocked => unlockedUntil != null && DateTime.now().isBefore(unlockedUntil!);

  Future<bool> requestUnlock() async {
    if (unlocked) return true;
    final ok = await askPassword();
    if (ok && mounted) {
      lockT?.cancel();
      setState(() => unlockedUntil = DateTime.now().add(unlockFor));
      lockT = Timer(unlockFor, lockNow);
      tickT?.cancel();
      tickT = Timer.periodic(const Duration(seconds: 1), (_) {
        if (!mounted) return;
        if (!unlocked) {
          lockNow();
        } else {
          setState(() {});
        }
      });
    }
    return ok;
  }

  Map<String, dynamic> packFile(Store st, int id, String name) {
    final d = st.loadData(id);
    return {
      'v': 1,
      'name': name,
      'students': [
        for (final x in d.students.values)
          {
            'id': x.id, 'name': x.name, 'year': x.year, 'pass': x.pass, 'reg': x.reg,
            'gpa': x.gpa, 'status': x.status, 'major': x.major, 'rem': x.rem.toList(),
          }
      ],
      'courses': {
        for (final e in d.courses.entries) e.key: {'name': e.value.name, 'cr': e.value.cr}
      },
      'custom': d.custom,
      'sel': (st.loadSelection(id) ?? <String>{}).toList(),
      'conf': st.loadConfirmed(id),
    };
  }

  // يُدخل ملفًا من نسخة مشفّرة إلى الأرشيف كملف جديد ويعيد رقمه
  int unpackFile(Store st, Map<String, dynamic> m, String fallbackName) {
    final stu = <String, Student>{};
    for (final e in (m['students'] as List)) {
      final r = e as Map<String, dynamic>;
      stu[r['id'] as String] = Student(
        id: r['id'] as String,
        name: (r['name'] ?? '') as String,
        year: (r['year'] as num).toInt(),
        pass: (r['pass'] as num).toInt(),
        reg: (r['reg'] as num).toInt(),
        gpa: (r['gpa'] as num).toDouble(),
        status: (r['status'] ?? '') as String,
        major: (r['major'] ?? '') as String,
        rem: <String>{for (final c in (r['rem'] as List)) c as String},
      );
    }
    final cr = <String, Course>{
      for (final e in (m['courses'] as Map<String, dynamic>).entries)
        e.key: Course((e.value['name'] ?? '') as String, (e.value['cr'] as num).toInt())
    };
    final cust = <String, String>{
      for (final e in (m['custom'] as Map<String, dynamic>).entries) e.key: e.value as String
    };
    final sel = <String>{for (final x in (m['sel'] as List)) x as String};
    final conf = <String, List<String>>{
      for (final e in (m['conf'] as Map<String, dynamic>).entries)
        e.key: [for (final c in (e.value as List)) c as String]
    };
    final name = (m['name'] ?? fallbackName) as String;
    final id = st.insertFile(name);
    st.setSetting('extras3_$id', '1');
    st.saveData(id, stu, cr, cust);
    if (sel.isNotEmpty) st.saveSelection(id, sel);
    st.saveConfirmed(id, conf);
    return id;
  }

  Future<void> exportAllEncrypted() async {
    final st = store;
    if (st == null) return;
    if (files.isEmpty) {
      toast('لا توجد ملفات في الأرشيف لتصديرها.');
      return;
    }
    if (!await askPassword(note: 'تصدير نسخة كاملة من الأرشيف يتطلب كلمة المرور في كل مرة.')) return;
    try {
      if (saveT != null) flush();
      final map = {
        'v': 2,
        'active': activeId,
        'files': [
          for (final f in files.reversed) {'oldId': f.id, ...packFile(st, f.id, f.name)}
        ],
        'settings': {
          for (final k in ['grad']) if (st.getSetting(k) != null) k: st.getSetting(k),
        },
        'log': st.recentLog(limit: 5000),
        'prereqs': {
          'name': prereqName,
          'rows': [for (final x in prereqs.values) x.toJson()],
        },
        'program': {
          'name': programName,
          'cat': catLimit,
          'grp': grpLimit,
          'rows': [for (final r in progRows) r.toJson()],
        },
      };
      final enc = await encryptBytes(utf8.encode(jsonEncode(map)), _uploadPassword);
      final d = DateTime.now();
      final stamp =
          '${d.year}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';
      final path = await FilePicker.platform.saveFile(
        dialogTitle: 'حفظ نسخة كاملة مشفّرة من الأرشيف',
        fileName: 'archive-$stamp.rmx',
        type: FileType.custom,
        allowedExtensions: ['rmx'],
      );
      if (path == null) return;
      final out = path.toLowerCase().endsWith('.rmx') ? path : '$path.rmx';
      await File(out).writeAsBytes(enc);
      logOp('تصدير نسخة كاملة مشفّرة', '${files.length} ملف → $out');
      toast('تم حفظ النسخة الكاملة المشفّرة: $out');
    } catch (e) {
      toast('تعذر التصدير: $e');
    }
  }

  Future<void> exportEncrypted(int id) async {
    final st = store;
    if (st == null) return;
    if (!await askPassword(note: 'تصدير نسخة مشفّرة يتطلب كلمة المرور في كل مرة.')) return;
    try {
      if (id == activeId && saveT != null) flush();
      final d = st.loadData(id);
      final name = files.firstWhere((x) => x.id == id).name;
      final map = packFile(st, id, name);
      final enc = await encryptBytes(utf8.encode(jsonEncode(map)), _uploadPassword);
      final base = name.replaceAll(RegExp(r'\.xlsx$', caseSensitive: false), '');
      final path = await FilePicker.platform.saveFile(
        dialogTitle: 'حفظ نسخة مشفّرة',
        fileName: '$base.rmx',
        type: FileType.custom,
        allowedExtensions: ['rmx'],
      );
      if (path == null) return;
      final out = path.toLowerCase().endsWith('.rmx') ? path : '$path.rmx';
      await File(out).writeAsBytes(enc);
      logOp('تصدير نسخة مشفّرة', '$name → $out');
      toast('تم حفظ النسخة المشفّرة: $out');
    } catch (e) {
      toast('تعذر التصدير: $e');
    }
  }

  Future<void> importEncrypted() async {
    final st = store;
    if (st == null) return;
    if (!await askPassword(note: 'استيراد نسخة مشفّرة يتطلب كلمة المرور في كل مرة.')) return;
    final res = await FilePicker.platform.pickFiles(
      type: FileType.custom,
      allowedExtensions: ['rmx'],
      withData: true,
    );
    if (res == null || res.files.isEmpty) return;
    try {
      final f = res.files.first;
      final bytes = f.bytes ?? await File(f.path!).readAsBytes();
      final plain = await decryptBytes(bytes, _uploadPassword);
      final m = jsonDecode(utf8.decode(plain)) as Map<String, dynamic>;
      if (saveT != null) flush();
      if (m['files'] is List) {
        // نسخة كاملة من الأرشيف
        final oldActive = (m['active'] as num?)?.toInt();
        int? newActive, last;
        var n = 0;
        for (final e in (m['files'] as List)) {
          final fm = e as Map<String, dynamic>;
          final id = unpackFile(st, fm, f.name);
          last = id;
          n++;
          if (oldActive != null && (fm['oldId'] as num?)?.toInt() == oldActive) newActive = id;
        }
        final sets = (m['settings'] as Map<String, dynamic>?) ?? {};
        if (sets['grad'] is String && st.getSetting('grad') == null) {
          st.setSetting('grad', sets['grad'] as String);
        }
        final pq = m['prereqs'];
        if (pq is Map<String, dynamic> && (pq['rows'] as List).isNotEmpty) {
          final list = [
            for (final r in (pq['rows'] as List)) Prereq.fromJson(r as Map<String, dynamic>)
          ];
          prereqs = {for (final x in list) x.code: x};
          prereqName = (pq['name'] ?? '') as String;
          st.savePrereqs(list, prereqName);
        }
        final pg = m['program'];
        if (pg is Map<String, dynamic> && (pg['rows'] as List).isNotEmpty) {
          final rows = [
            for (final r in (pg['rows'] as List)) ProgRow.fromJson(r as Map<String, dynamic>)
          ];
          progRows = rows;
          programName = (pg['name'] ?? '') as String;
          catLimit = (pg['cat'] as num?)?.toInt() ?? 40;
          grpLimit = (pg['grp'] as num?)?.toInt() ?? 20;
          program = Program.build(rows, catLimit, grpLimit);
          st.saveProgram(rows, programName);
          st.setSetting('limits', jsonEncode({'cat': catLimit, 'grp': grpLimit}));
        }
        for (final r in ((m['log'] as List?) ?? const []).reversed) {
          final x = r as Map<String, dynamic>;
          st.db.execute(
              'INSERT INTO oplog(ts, file_id, file_name, action, details) VALUES (?,?,NULL,?,?)',
              [x['ts'], x['action'], '${x['details']}${(x['file'] ?? '') == '' ? '' : ' | ${x['file']}'}']);
        }
        files = st.listFiles();
        final target = newActive ?? last;
        if (target != null) activateFile(target, log: false);
        logOp('استيراد نسخة كاملة مشفّرة', '$n ملف');
        toast('تم استيراد $n ملف إلى الأرشيف');
        return;
      }
      final id = unpackFile(st, m, f.name);
      final d = st.loadData(id);
      final name = (m['name'] ?? f.name) as String;
      st.setActive(id);
      activeId = id;
      files = st.listFiles();
      applyData(d.students, d.courses, d.custom, name,
          sel: st.loadSelection(id), conf: st.loadConfirmed(id));
      logOp('استيراد نسخة مشفّرة', '$name (${d.students.length} طالب)');
      toast('تم استيراد الملف إلى الأرشيف وتنشيطه');
    } catch (e) {
      toast('تعذر الاستيراد: كلمة المرور غير صحيحة أو الملف تالف.');
    }
  }

  Future<void> guardedDelete(int id) async {
    if (!await askPassword(note: 'حذف ملف من الأرشيف يتطلب كلمة المرور في كل مرة.')) return;
    deleteFile(id);
  }

  String get countdown {
    final r = unlockedUntil == null ? Duration.zero : unlockedUntil!.difference(DateTime.now());
    final sec = r.isNegative ? 0 : r.inSeconds;
    return '${(sec ~/ 60).toString().padLeft(2, '0')}:${(sec % 60).toString().padLeft(2, '0')}';
  }

  void lockNow() {
    lockT?.cancel();
    tickT?.cancel();
    if (mounted) setState(() => unlockedUntil = null);
  }

  Widget lockView() {
    final t = Theme.of(context);
    return Center(
      child: Column(mainAxisSize: MainAxisSize.min, children: [
        Icon(Icons.lock_outline, size: 48, color: t.colorScheme.outline),
        const SizedBox(height: 12),
        const Text('الأرشيف مقفول'),
        const SizedBox(height: 12),
        FilledButton.icon(
            onPressed: requestUnlock,
            icon: const Icon(Icons.lock_open),
            label: const Text('فتح بكلمة المرور')),
        const SizedBox(height: 8),
        Text('يبقى الفتح دقيقتين ثم يُقفل تلقائيًا.',
            style: t.textTheme.bodySmall?.copyWith(color: t.colorScheme.outline)),
      ]),
    );
  }

  static const String _uploadPassword = '09385935111994';

  Future<bool> askPassword(
      {String note = 'أدخل كلمة المرور. يبقى الفتح دقيقتين ثم يُقفل تلقائيًا.'}) async {
    final c = TextEditingController();
    String? err;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setS) {
          void submit() {
            if (c.text.trim() == _uploadPassword) {
              Navigator.pop(ctx, true);
            } else {
              setS(() => err = 'كلمة المرور غير صحيحة');
            }
          }

          return AlertDialog(
            title: const Text('مقفول بكلمة مرور'),
            content: SizedBox(
              width: 340,
              child: Column(mainAxisSize: MainAxisSize.min, children: [
                Text(note),
                const SizedBox(height: 12),
                TextField(
                  controller: c,
                  obscureText: true,
                  autofocus: true,
                  decoration: InputDecoration(
                      labelText: 'كلمة المرور',
                      border: const OutlineInputBorder(),
                      errorText: err),
                  onSubmitted: (_) => submit(),
                ),
              ]),
            ),
            actions: [
              TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('إلغاء')),
              FilledButton(onPressed: submit, child: const Text('فتح')),
            ],
          );
        },
      ),
    );
    return ok == true;
  }

  // ---------- ساعات التخرج ----------
  Future<void> gradSettings() async {
    final majors = <String>{
      ...students.values.map((e) => e.major),
      ...gradByMajor.keys,
    }.toList()
      ..sort();
    final defC = TextEditingController(text: '$gradDefault');
    final ctrls = {
      for (final m in majors)
        m: TextEditingController(text: gradByMajor.containsKey(m) ? '${gradByMajor[m]}' : '')
    };
    String? err;
    await showDialog<void>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setS) => AlertDialog(
          title: const Text('ساعات التخرج'),
          content: SizedBox(
            width: 460,
            child: SingleChildScrollView(
              child: Column(mainAxisSize: MainAxisSize.min, children: [
                const Align(
                  alignment: AlignmentDirectional.centerStart,
                  child: Text(
                      'يُعدّ الطالب خريجًا إذا بلغ مجموع (المنجزة + المسجلة) هذه القيمة أو تجاوزها. '
                      'اترك خانة التخصص فارغة ليستعمل القيمة الافتراضية.'),
                ),
                const SizedBox(height: 14),
                TextField(
                  controller: defC,
                  keyboardType: TextInputType.number,
                  decoration: const InputDecoration(
                      labelText: 'القيمة الافتراضية', border: OutlineInputBorder()),
                ),
                for (final m in majors) ...[
                  const SizedBox(height: 10),
                  TextField(
                    controller: ctrls[m],
                    keyboardType: TextInputType.number,
                    decoration: InputDecoration(
                        labelText: m,
                        hintText: 'الافتراضي',
                        border: const OutlineInputBorder()),
                  ),
                ],
                if (err != null)
                  Padding(
                    padding: const EdgeInsets.only(top: 10),
                    child: Text(err!, style: TextStyle(color: Theme.of(ctx).colorScheme.error)),
                  ),
              ]),
            ),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('إلغاء')),
            FilledButton(
              onPressed: () {
                final d = int.tryParse(defC.text.trim());
                if (d == null || d <= 0) {
                  setS(() => err = 'أدخل رقمًا صحيحًا للقيمة الافتراضية.');
                  return;
                }
                final by = <String, int>{};
                for (final m in majors) {
                  final t = ctrls[m]!.text.trim();
                  if (t.isEmpty) continue;
                  final v = int.tryParse(t);
                  if (v == null || v <= 0) {
                    setS(() => err = 'قيمة غير صالحة للتخصص: $m');
                    return;
                  }
                  by[m] = v;
                }
                setState(() {
                  gradDefault = d;
                  gradByMajor = by;
                });
                try {
                  store?.setSetting(
                      'grad', jsonEncode({'default': gradDefault, 'byMajor': gradByMajor}));
                } catch (e) {
                  toast('تعذر حفظ الإعداد: $e');
                }
                logOp('تعديل ساعات التخرج',
                    'الافتراضي $gradDefault' +
                        (gradByMajor.isEmpty
                            ? ''
                            : ' | ${gradByMajor.entries.map((e) => '${e.key}=${e.value}').join('، ')}'));
                Navigator.pop(ctx);
                toast('تم حفظ ساعات التخرج');
              },
              child: const Text('حفظ'),
            ),
          ],
        ),
      ),
    );
  }

  // ---------- اختيار الطلاب من صورة ----------
  String normDigits(String s) {
    const a = '٠١٢٣٤٥٦٧٨٩', b = '۰۱۲۳۴۵۶۷۸۹';
    final sb = StringBuffer();
    for (final r in s.runes) {
      final ch = String.fromCharCode(r);
      final i = a.indexOf(ch), j = b.indexOf(ch);
      sb.write(i >= 0 ? '$i' : (j >= 0 ? '$j' : ch));
    }
    return sb.toString();
  }

  Future<String> runOcr(String imagePath) async {
    if (!Platform.isWindows) throw 'قراءة الصور مدعومة على ويندوز فقط.';
    final dir = await getTemporaryDirectory();
    final tmpImg = File(pth.join(dir.path, 'ocr_input${pth.extension(imagePath)}'));
    await File(imagePath).copy(tmpImg.path);
    final script = File(pth.join(dir.path, 'ocr_remaining_matrix.ps1'));
    await script.writeAsString(ocrScript);
    final r = await Process.run(
      'powershell',
      ['-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', script.path, tmpImg.path],
      stdoutEncoding: utf8,
      stderrEncoding: utf8,
    );
    if (r.exitCode != 0) {
      final e = r.stderr.toString().trim();
      throw e.isEmpty ? 'فشل برنامج قراءة الصور' : e;
    }
    return r.stdout.toString();
  }

  Future<void> pickImage() async {
    final res = await FilePicker.platform.pickFiles(type: FileType.image);
    if (res == null || res.files.isEmpty || res.files.first.path == null) return;
    setState(() {
      ocrBusy = true;
      ocrMsg = null;
    });
    try {
      final text = await runOcr(res.files.first.path!);
      final ids = <String>[];
      for (final m in RegExp(r'\d{6,12}').allMatches(normDigits(text))) {
        final v = m.group(0)!;
        if (!ids.contains(v)) ids.add(v);
      }
      final known = ids.where((e) => students.containsKey(e)).toList();
      final unknown = ids.where((e) => !students.containsKey(e)).toList();
      idsC.text = known.join('\n');
      setState(() {
        ocrBusy = false;
        ocrMsg = 'تم التعرف على ${known.length} طالب من الصورة'
            '${unknown.isEmpty ? '' : '، وأرقام غير موجودة في الملف: ${unknown.join('، ')}'}. '
            'راجع القائمة وعدّلها إن لزم ثم اضغط «توليد المصفوفة».';
      });
    } catch (e) {
      setState(() {
        ocrBusy = false;
        ocrMsg = 'تعذرت قراءة الصورة تلقائيًا: $e\nيمكنك كتابة الأرقام الجامعية يدويًا في الخانة أدناه.';
      });
    }
  }

  Future<void> generateFromText() async {
    final ids = RegExp(r'[0-9]+')
        .allMatches(normDigits(idsC.text))
        .map((m) => m.group(0)!)
        .toSet();
    final known = ids.where((e) => students.containsKey(e)).toSet();
    if (known.isEmpty) {
      setState(() => ocrMsg = 'لا توجد أرقام جامعية صالحة موجودة في الملف.');
      return;
    }
    final unknown = ids.length - known.length;
    var result = known;
    var how = 'اختيار الطلاب';
    final old = matrixIds;
    if (old != null && old.isNotEmpty && !(old.length == known.length && old.containsAll(known))) {
      final fresh = known.difference(old).length;
      final choice = await showDialog<String>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('توجد قائمة طلاب محفوظة'),
          content: Text(
              'القائمة الحالية فيها ${old.length} طالب، والقائمة الجديدة فيها ${known.length} طالب ($fresh منهم غير موجودين في القائمة الحالية).\n\nماذا تريد أن تفعل؟'),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('إلغاء')),
            TextButton(
                style: TextButton.styleFrom(foregroundColor: Theme.of(ctx).colorScheme.error),
                onPressed: () => Navigator.pop(ctx, 'replace'),
                child: const Text('حذف القائمة القديمة واعتماد الجديدة')),
            FilledButton(
                onPressed: () => Navigator.pop(ctx, 'merge'),
                child: const Text('إضافة الجدد إلى القدامى')),
          ],
        ),
      );
      if (choice == null) return;
      if (choice == 'merge') {
        result = {...old, ...known};
        how = 'إضافة طلاب إلى القائمة';
      } else {
        how = 'استبدال قائمة الطلاب';
      }
    }
    setState(() {
      matrixIds = result;
      matrixReady = true;
      yearF = null;
      q = '';
      idsC.text = result.join('\n');
    });
    saveSel();
    logOp(how, '${known.length} طالب في القائمة المرفوعة، والمجموع الآن ${result.length}');
    if (unknown > 0) toast('تجاهلت $unknown رقمًا غير موجود في الملف');
  }

  Widget selectView() {
    final t = Theme.of(context);
    return Align(
      alignment: Alignment.topCenter,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 700),
        child: ListView(padding: const EdgeInsets.all(24), children: [
          Card(
            child: Padding(
              padding: const EdgeInsets.all(22),
              child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                Text('تم تحميل الملف: $fileName (${students.length} طالب)',
                    style: t.textTheme.titleMedium),
                const SizedBox(height: 8),
                const Text(
                    'لتوليد المصفوفة، ارفع صورة فيها أسماء الطلاب وأرقامهم الجامعية. سأقرأ الأرقام من الصورة وأولّد المصفوفة لهؤلاء الطلاب فقط.'),
                const SizedBox(height: 16),
                Align(
                  alignment: AlignmentDirectional.centerStart,
                  child: FilledButton.icon(
                    onPressed: ocrBusy ? null : pickImage,
                    icon: ocrBusy
                        ? const SizedBox(
                            width: 18,
                            height: 18,
                            child: CircularProgressIndicator(strokeWidth: 2))
                        : const Icon(Icons.image_search),
                    label: const Text('رفع صورة الطلاب'),
                  ),
                ),
                if (ocrMsg != null)
                  Padding(padding: const EdgeInsets.only(top: 12), child: Text(ocrMsg!)),
                const SizedBox(height: 16),
                TextField(
                  controller: idsC,
                  minLines: 4,
                  maxLines: 10,
                  decoration: const InputDecoration(
                    labelText: 'الأرقام الجامعية (رقم في كل سطر) - يمكنك التعديل أو اللصق',
                    alignLabelWithHint: true,
                    border: OutlineInputBorder(),
                  ),
                ),
                const SizedBox(height: 12),
                Wrap(spacing: 12, runSpacing: 8, children: [
                  FilledButton.icon(
                      onPressed: generateFromText,
                      icon: const Icon(Icons.grid_on),
                      label: const Text('توليد المصفوفة')),
                ]),
                const SizedBox(height: 8),
                Text(
                    'قراءة الصور تعتمد على خاصية التعرف على النص المدمجة في ويندوز. إن لم تنجح، الصق الأرقام في الخانة أعلاه.',
                    style: t.textTheme.bodySmall?.copyWith(color: t.colorScheme.outline)),
              ]),
            ),
          ),
        ]),
      ),
    );
  }

  Widget welcome() {
    final t = Theme.of(context);
    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 560),
        child: Card(
          margin: const EdgeInsets.all(24),
          child: Padding(
            padding: const EdgeInsets.all(28),
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              Text('ارفع ملف الإكسل', style: t.textTheme.titleLarge),
              const SizedBox(height: 10),
              Text(
                'الأعمدة المطلوبة: ID، المساق، Course Num، الاسم، Class Rank، Cr، Sem Reg Crd، Cum Pass Crd، Cum Gpa، LAST APP OPER، LAST_MAJOR. كل سطر في الملف يمثل مقررًا متبقيًا لدى الطالب.',
                textAlign: TextAlign.center,
                style: t.textTheme.bodyMedium,
              ),
              const SizedBox(height: 18),
              if (busy)
                const CircularProgressIndicator()
              else
                FilledButton.icon(
                    onPressed: pickFile,
                    icon: const Icon(Icons.upload_file),
                    label: const Text('اختيار ملف xlsx')),
              if (error != null) ...[
                const SizedBox(height: 14),
                Text(error!, style: TextStyle(color: t.colorScheme.error)),
              ],
            ]),
          ),
        ),
      ),
    );
  }

  Widget content() {
    final all = inMajor();
    final codes = courseCodes(all);
    final rows = visible(all);
    final majors = students.values.map((e) => e.major).toSet().toList()..sort();
    final years = all.map((e) => e.year).toSet().toList()..sort();
    if (yearF != null && !years.contains(yearF)) yearF = null;
    final grads = all.where(isGrad).length;
    var stars = 0;
    for (final s in rows) {
      stars += s.rem.length;
    }
    final cs = Theme.of(context).colorScheme;

    Widget box(double w, Widget child) => SizedBox(width: w, child: child);

    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Wrap(spacing: 10, runSpacing: 10, crossAxisAlignment: WrapCrossAlignment.center, children: [
          OutlinedButton.icon(
              onPressed: () => setState(() => matrixReady = false),
              icon: const Icon(Icons.group_outlined),
              label: Text(matrixIds == null
                  ? 'رفع صورة الطلاب'
                  : 'تغيير الطلاب (${matrixIds!.length})')),
          if (matrixIds == null)
            box(
              300,
              DropdownButtonFormField<String>(
                value: major,
                isExpanded: true,
                decoration: const InputDecoration(
                    labelText: 'التخصص', isDense: true, border: OutlineInputBorder()),
                items: [
                  for (final m in majors) DropdownMenuItem(value: m, child: Text(m))
                ],
                onChanged: (v) => setState(() {
                  major = v ?? major;
                  yearF = null;
                }),
              )),
          box(
              140,
              DropdownButtonFormField<int?>(
                value: yearF,
                decoration: const InputDecoration(
                    labelText: 'السنة', isDense: true, border: OutlineInputBorder()),
                items: [
                  const DropdownMenuItem<int?>(value: null, child: Text('كل السنوات')),
                  for (final y in years)
                    DropdownMenuItem<int?>(value: y, child: Text('السنة $y'))
                ],
                onChanged: (v) => setState(() => yearF = v),
              )),
          box(
              190,
              DropdownButtonFormField<String>(
                value: sort,
                decoration: const InputDecoration(
                    labelText: 'الترتيب', isDense: true, border: OutlineInputBorder()),
                items: const [
                  DropdownMenuItem(value: 'name', child: Text('الاسم')),
                  DropdownMenuItem(value: 'id', child: Text('الرقم الجامعي')),
                  DropdownMenuItem(value: 'year', child: Text('السنة')),
                  DropdownMenuItem(value: 'gpa', child: Text('المعدل (الأعلى أولًا)')),
                  DropdownMenuItem(value: 'rem', child: Text('عدد المتبقي')),
                ],
                onChanged: (v) => setState(() => sort = v ?? sort),
              )),
          box(
              260,
              TextField(
                decoration: const InputDecoration(
                    labelText: 'بحث بالاسم أو الرقم',
                    isDense: true,
                    prefixIcon: Icon(Icons.search),
                    border: OutlineInputBorder()),
                onChanged: (v) => setState(() => q = v),
              )),
          OutlinedButton.icon(
              onPressed: () => editStudent(null),
              icon: const Icon(Icons.person_add_alt),
              label: const Text('إضافة طالب')),
          OutlinedButton.icon(
              onPressed: addCourse,
              icon: const Icon(Icons.library_add_outlined),
              label: const Text('إضافة مقرر')),
          OutlinedButton.icon(
              onPressed: copyMatrix,
              icon: const Icon(Icons.copy),
              label: const Text('نسخ المصفوفة')),
          FilledButton.icon(
              onPressed: exportXlsx,
              icon: const Icon(Icons.download),
              label: const Text('تصدير إلى Excel')),
        ]),
        const SizedBox(height: 10),
        Wrap(spacing: 18, runSpacing: 4, crossAxisAlignment: WrapCrossAlignment.center, children: [
          legendKey('*', cs.primaryContainer, cs.onPrimaryContainer),
          const Text('مقرر متبقٍ لدى الطالب'),
          legendKey('1', null, cs.outline),
          const Text('مقرر منتهٍ (غير موجود لدى الطالب)'),
          Text('اضغط على خانة لتبديلها، وعلى اسم الطالب لتعديل بياناته.',
              style: TextStyle(color: cs.outline)),
        ]),
        const SizedBox(height: 6),
        Text.rich(
          TextSpan(style: TextStyle(color: cs.outline), children: [
            TextSpan(
                text: 'عدد الطلاب الكلي: ${all.length}',
                style: TextStyle(color: cs.onSurface, fontWeight: FontWeight.w700)),
            const TextSpan(text: '   •   '),
            TextSpan(
                text: 'الخريجون: $grads',
                style: const TextStyle(color: Colors.red, fontWeight: FontWeight.w700)),
            TextSpan(
                text:
                    '   •   المعروضون: ${rows.length}   •   المقررات: ${codes.length}   •   مجموع خانات (*): $stars   •   الملف: $fileName'),
          ]),
        ),
        const SizedBox(height: 8),
        Expanded(
          child: rows.isEmpty
              ? const Center(child: Text('لا يوجد طلاب مطابقون للتصفية الحالية.'))
              : Container(
                  decoration: BoxDecoration(
                      border: Border.all(color: cs.outlineVariant),
                      borderRadius: BorderRadius.circular(8)),
                  clipBehavior: Clip.antiAlias,
                  child: grid(rows, codes),
                ),
        ),
      ]),
    );
  }

  Widget legendKey(String t, Color? bg, Color fg) => Container(
        width: 24,
        height: 24,
        alignment: Alignment.center,
        decoration: BoxDecoration(
            color: bg,
            border: bg == null ? Border.all(color: fg.withOpacity(.4)) : null,
            borderRadius: BorderRadius.circular(4)),
        child: Text(t, style: TextStyle(color: fg, fontWeight: FontWeight.w700)),
      );

  Widget grid(List<Student> rows, List<String> codes) {
    final cs = Theme.of(context).colorScheme;
    final infoTotal = infoW.reduce((a, b) => a + b);
    final totalW = infoTotal + codes.length * ccW;
    final line = BorderSide(color: cs.outlineVariant.withOpacity(.6));
    final headBg = cs.surfaceContainerHighest;
    final noBars = ScrollConfiguration.of(context).copyWith(scrollbars: false);

    Widget headCell(String t, double w) => Container(
          width: w,
          height: headH + hoursH,
          alignment: Alignment.center,
          decoration: BoxDecoration(color: headBg, border: Border(left: line, bottom: line)),
          child: Text(t, style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 12)),
        );

    final headerRow = Row(children: [
      for (var i = 0; i < infoH.length; i++) headCell(infoH[i], infoW[i]),
      for (final c in codes)
        Tooltip(
          message: '$c — ${courses[c]?.name ?? ''} (${courses[c]?.cr ?? 0} ساعات)',
          child: Container(
            width: ccW,
            height: headH + hoursH,
            decoration: BoxDecoration(color: headBg, border: Border(left: line, bottom: line)),
            child: Column(children: [
              Expanded(
                child: RotatedBox(
                  quarterTurns: 3,
                  child: Align(
                    alignment: AlignmentDirectional.centerEnd,
                    child: Padding(
                      padding: const EdgeInsets.symmetric(vertical: 6),
                      child: Text((courses[c]?.name ?? '').isEmpty ? c : courses[c]!.name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                              fontSize: 11,
                              color: courseColor(c),
                              fontWeight: courseColor(c) != null ? FontWeight.w600 : null)),
                    ),
                  ),
                ),
              ),
              Container(
                height: hoursH,
                alignment: Alignment.center,
                child: Text('${courses[c]?.cr ?? ''}',
                    style: TextStyle(fontSize: 11, color: cs.outline)),
              ),
            ]),
          ),
        ),
    ]);

    Color? zebra(int i) => i.isOdd ? cs.surfaceContainerLow : null;

    return Row(children: [
      // عمود الطالب الثابت
      SizedBox(
        width: nameW,
        child: Column(children: [
          Container(
            height: headH + hoursH,
            alignment: AlignmentDirectional.centerStart,
            padding: const EdgeInsets.symmetric(horizontal: 12),
            decoration: BoxDecoration(color: headBg, border: Border(left: line, bottom: line)),
            child: const Text('الطالب', style: TextStyle(fontWeight: FontWeight.w600)),
          ),
          Expanded(
            child: ScrollConfiguration(
              behavior: noBars,
              child: ListView.builder(
                controller: vA,
                itemExtent: rowH,
                itemCount: rows.length,
                itemBuilder: (ctx, i) {
                  final s = rows[i];
                  return InkWell(
                    onTap: () => editStudent(s),
                    child: Container(
                      alignment: AlignmentDirectional.centerStart,
                      padding: const EdgeInsets.symmetric(horizontal: 12),
                      decoration:
                          BoxDecoration(color: zebra(i), border: Border(left: line, bottom: line)),
                      child: Tooltip(
                        message: 'تعديل بيانات الطالب',
                        child: Row(children: [
                          Expanded(
                            child: Text(s.name.isEmpty ? '(بدون اسم)' : s.name,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                    fontWeight: s.reg == 0 ? FontWeight.w700 : FontWeight.w500,
                                    color: regColor(s))),
                          ),
                          if (s.reg == 0) const Tooltip(message: '0 ساعة مسجلة', child: Icon(Icons.hourglass_empty, size: 16, color: zeroRegColor)),
                          if (isGrad(s)) gradBadge(),
                        ]),
                      ),
                    ),
                  );
                },
              ),
            ),
          ),
        ]),
      ),
      // باقي الأعمدة
      Expanded(
        child: Scrollbar(
          controller: hC,
          thumbVisibility: true,
          child: SingleChildScrollView(
            controller: hC,
            scrollDirection: Axis.horizontal,
            child: SizedBox(
              width: totalW,
              child: Column(children: [
                headerRow,
                Expanded(
                  child: ListView.builder(
                    controller: vB,
                    itemExtent: rowH,
                    itemCount: rows.length,
                    itemBuilder: (ctx, i) {
                      final s = rows[i];
                      Widget info(String t, double w) => Container(
                            width: w,
                            height: rowH,
                            alignment: Alignment.center,
                            decoration: BoxDecoration(
                                color: zebra(i), border: Border(left: line, bottom: line)),
                            child: Text(t, style: const TextStyle(fontSize: 12)),
                          );
                      return Row(children: [
                        info(s.id, infoW[0]),
                        info('${s.year}', infoW[1]),
                        info(s.gpa.toStringAsFixed(2), infoW[2]),
                        info('${s.pass}', infoW[3]),
                        info('${s.reg}', infoW[4]),
                        info(statusLabel(s.status), infoW[5]),
                        info('${s.rem.length}', infoW[6]),
                        for (final c in codes)
                          GestureDetector(
                            onTap: () => toggle(s, c),
                            child: MouseRegion(
                              cursor: SystemMouseCursors.click,
                              child: Container(
                                width: ccW,
                                height: rowH,
                                alignment: Alignment.center,
                                decoration: BoxDecoration(
                                  color: s.rem.contains(c) ? cs.primaryContainer : zebra(i),
                                  border: Border(left: line, bottom: line),
                                ),
                                child: Text(
                                  s.rem.contains(c) ? '*' : '1',
                                  style: s.rem.contains(c)
                                      ? TextStyle(
                                          color: cs.onPrimaryContainer,
                                          fontWeight: FontWeight.w700,
                                          fontSize: 16)
                                      : TextStyle(color: cs.outline, fontSize: 12),
                                ),
                              ),
                            ),
                          ),
                      ]);
                    },
                  ),
                ),
              ]),
            ),
          ),
        ),
      ),
    ]);
  }
}

// ================= صفحة حساب المعدل =================

class Grade {
  final String letter;
  final double points;
  final double min;
  final String range;
  const Grade(this.letter, this.points, this.min, this.range);
}

// جدول العلامات والحروف (من ملف المستخدم). ما دون 50 يعدّ راسبًا بنقاط صفر.
const List<Grade> grades = [
  Grade('A+', 4.0, 98, '98-100'),
  Grade('A', 3.75, 95, '95-97'),
  Grade('A-', 3.5, 90, '90-94'),
  Grade('B+', 3.25, 85, '85-89'),
  Grade('B', 3.0, 80, '80-84'),
  Grade('B-', 2.75, 75, '75-79'),
  Grade('C+', 2.5, 70, '70-74'),
  Grade('C', 2.25, 65, '65-69'),
  Grade('C-', 2.0, 60, '60-64'),
  Grade('D+', 1.75, 55, '55-59'),
  Grade('D', 1.5, 50, '50-54'),
];
const Grade failGrade = Grade('F', 0.0, 0, 'أقل من 50');

Grade gradeFor(double mark) {
  for (final g in grades) {
    if (mark >= g.min) return g;
  }
  return failGrade;
}

// ---------- قاعدة البيانات (SQLite) ----------

class ArchiveFile {
  final int id;
  final String name;
  final String addedAt;
  final int count;
  final bool active;
  ArchiveFile(this.id, this.name, this.addedAt, this.count, this.active);
}

class LoadedData {
  final Map<String, Student> students;
  final Map<String, Course> courses;
  final Map<String, String> custom;
  LoadedData(this.students, this.courses, this.custom);
}

class Store {
  final sql.Database db;
  Store._(this.db);

  static Future<Store> open() async {
    final dir = await getApplicationSupportDirectory();
    await dir.create(recursive: true);
    final db = sql.sqlite3.open(pth.join(dir.path, 'remaining_matrix.db'));
    db.execute('''CREATE TABLE IF NOT EXISTS files(
      id INTEGER PRIMARY KEY AUTOINCREMENT,
      name TEXT NOT NULL,
      added_at TEXT NOT NULL,
      active INTEGER NOT NULL DEFAULT 0)''');
    db.execute('''CREATE TABLE IF NOT EXISTS students(
      file_id INTEGER NOT NULL, id TEXT NOT NULL, name TEXT, year INTEGER,
      reg INTEGER, pass INTEGER, gpa REAL, status TEXT, major TEXT,
      PRIMARY KEY(file_id, id))''');
    db.execute('''CREATE TABLE IF NOT EXISTS courses(
      file_id INTEGER NOT NULL, code TEXT NOT NULL, name TEXT, cr INTEGER,
      custom_major TEXT, PRIMARY KEY(file_id, code))''');
    db.execute('''CREATE TABLE IF NOT EXISTS remaining(
      file_id INTEGER NOT NULL, student_id TEXT NOT NULL, code TEXT NOT NULL,
      PRIMARY KEY(file_id, student_id, code))''');
    db.execute(
        'CREATE TABLE IF NOT EXISTS settings(key TEXT PRIMARY KEY, value TEXT)');
    db.execute('''CREATE TABLE IF NOT EXISTS selection(
      file_id INTEGER NOT NULL, student_id TEXT NOT NULL,
      PRIMARY KEY(file_id, student_id))''');
    db.execute('''CREATE TABLE IF NOT EXISTS confirmed(
      file_id INTEGER NOT NULL, student_id TEXT NOT NULL, ord INTEGER NOT NULL,
      code TEXT NOT NULL, PRIMARY KEY(file_id, student_id, ord))''');
    db.execute('''CREATE TABLE IF NOT EXISTS extra_state(
      student_id TEXT NOT NULL, code TEXT NOT NULL, rem INTEGER NOT NULL,
      PRIMARY KEY(student_id, code))''');
    db.execute('''CREATE TABLE IF NOT EXISTS schedule(
      id INTEGER PRIMARY KEY AUTOINCREMENT, code TEXT NOT NULL, name TEXT, cat INTEGER,
      grp INTEGER, cap INTEGER, day TEXT, t_from REAL, t_to REAL, hall TEXT, teacher TEXT)''');
    db.execute('''CREATE TABLE IF NOT EXISTS prereq(
      code TEXT PRIMARY KEY, name TEXT, type TEXT, reqs TEXT, hours REAL)''');
    db.execute('''CREATE TABLE IF NOT EXISTS assign2(
      file_id INTEGER NOT NULL, student_id TEXT NOT NULL, opt INTEGER NOT NULL,
      code TEXT NOT NULL, kind TEXT NOT NULL, num INTEGER NOT NULL,
      PRIMARY KEY(file_id, student_id, opt, code, kind))''');
    db.execute('''CREATE TABLE IF NOT EXISTS assign(
      file_id INTEGER NOT NULL, student_id TEXT NOT NULL, code TEXT NOT NULL,
      kind TEXT NOT NULL, num INTEGER NOT NULL,
      PRIMARY KEY(file_id, student_id, code, kind))''');
    db.execute('''CREATE TABLE IF NOT EXISTS oplog(
      id INTEGER PRIMARY KEY AUTOINCREMENT, ts TEXT NOT NULL, file_id INTEGER,
      file_name TEXT, action TEXT NOT NULL, details TEXT)''');
    return Store._(db);
  }

  String? getSetting(String key) {
    final rs = db.select('SELECT value FROM settings WHERE key = ?', [key]);
    return rs.isEmpty ? null : rs.first['value'] as String?;
  }

  void setSetting(String key, String value) {
    db.execute('INSERT OR REPLACE INTO settings(key, value) VALUES (?, ?)', [key, value]);
  }

  List<ArchiveFile> listFiles() {
    final rs = db.select(
        'SELECT f.id, f.name, f.added_at, f.active, '
        '(SELECT COUNT(*) FROM students s WHERE s.file_id = f.id) AS n '
        'FROM files f ORDER BY f.id DESC');
    return [
      for (final r in rs)
        ArchiveFile(r['id'] as int, r['name'] as String, r['added_at'] as String,
            r['n'] as int, (r['active'] as int) == 1)
    ];
  }

  int? activeId() {
    final rs = db.select('SELECT id FROM files WHERE active = 1 LIMIT 1');
    return rs.isEmpty ? null : rs.first['id'] as int;
  }

  void setActive(int id) {
    db.execute('UPDATE files SET active = 0');
    db.execute('UPDATE files SET active = 1 WHERE id = ?', [id]);
  }

  int insertFile(String name) {
    db.execute('INSERT INTO files(name, added_at, active) VALUES (?, ?, 0)',
        [name, DateTime.now().toIso8601String()]);
    return db.lastInsertRowId;
  }

  Map<String, Map<String, bool>> loadExtraState() {
    final out = <String, Map<String, bool>>{};
    for (final r in db.select('SELECT student_id, code, rem FROM extra_state')) {
      (out[r['student_id'] as String] ??= {})[r['code'] as String] = (r['rem'] as int) == 1;
    }
    return out;
  }

  void saveProgram(List<ProgRow> rows, String name) {
    db.execute('BEGIN');
    try {
      db.execute('DELETE FROM schedule');
      final p = db.prepare(
          'INSERT INTO schedule(code,name,cat,grp,cap,day,t_from,t_to,hall,teacher) VALUES (?,?,?,?,?,?,?,?,?,?)');
      for (final r in rows) {
        p.execute([r.code, r.name, r.cat, r.grp, r.cap, r.day, r.from, r.to, r.hall, r.teacher]);
      }
      p.dispose();
      db.execute('COMMIT');
    } catch (e) {
      db.execute('ROLLBACK');
      rethrow;
    }
    setSetting('program_name', name);
  }

  void savePrereqs(List<Prereq> list, String name) {
    db.execute('BEGIN');
    try {
      db.execute('DELETE FROM prereq');
      final p = db.prepare(
          'INSERT OR REPLACE INTO prereq(code, name, type, reqs, hours) VALUES (?,?,?,?,?)');
      for (final x in list) {
        p.execute([x.code, x.name, x.type, x.reqs.join(','), x.hours]);
      }
      p.dispose();
      db.execute('COMMIT');
    } catch (e) {
      db.execute('ROLLBACK');
      rethrow;
    }
    setSetting('prereq_name', name);
  }

  List<Prereq> loadPrereqs() {
    return [
      for (final r in db.select('SELECT * FROM prereq'))
        Prereq(
          r['code'] as String,
          (r['name'] ?? '') as String,
          (r['type'] ?? '') as String,
          ((r['reqs'] ?? '') as String).split(',').where((e) => e.isNotEmpty).toList(),
          (r['hours'] as num?)?.toDouble(),
        )
    ];
  }

  List<ProgRow> loadProgram() {
    return [
      for (final r in db.select('SELECT * FROM schedule ORDER BY id'))
        ProgRow(
          r['code'] as String,
          (r['name'] ?? '') as String,
          r['cat'] as int?,
          r['grp'] as int?,
          r['cap'] as int?,
          (r['day'] ?? '') as String,
          ((r['t_from'] ?? 0) as num).toDouble(),
          ((r['t_to'] ?? 0) as num).toDouble(),
          (r['hall'] ?? '') as String,
          (r['teacher'] ?? '') as String,
        )
    ];
  }

  void saveAssignStudent(
      int fileId, String sid, List<Map<String, Map<String, List<Pick>>>> plans) {
    db.execute('DELETE FROM assign2 WHERE file_id = ? AND student_id = ?', [fileId, sid]);
    final p = db.prepare(
        'INSERT OR REPLACE INTO assign2(file_id, student_id, opt, code, kind, num) VALUES (?,?,?,?,?,?)');
    for (var o = 0; o < plans.length; o++) {
      final a = plans[o][sid];
      if (a == null) continue;
      for (final e in a.entries) {
        for (final k in e.value) {
          p.execute([fileId, sid, o, e.key, k.kind, k.num]);
        }
      }
    }
    p.dispose();
  }

  void saveAssignAll(int fileId, List<Map<String, Map<String, List<Pick>>>> plans) {
    db.execute('BEGIN');
    try {
      db.execute('DELETE FROM assign2 WHERE file_id = ?', [fileId]);
      final p = db.prepare(
          'INSERT OR REPLACE INTO assign2(file_id, student_id, opt, code, kind, num) VALUES (?,?,?,?,?,?)');
      for (var o = 0; o < plans.length; o++) {
        for (final s in plans[o].entries) {
          for (final e in s.value.entries) {
            for (final k in e.value) {
              p.execute([fileId, s.key, o, e.key, k.kind, k.num]);
            }
          }
        }
      }
      p.dispose();
      db.execute('COMMIT');
    } catch (e) {
      db.execute('ROLLBACK');
      rethrow;
    }
  }

  List<Map<String, Map<String, List<Pick>>>> loadAssign(int fileId) {
    final out = List<Map<String, Map<String, List<Pick>>>>.generate(3, (_) => {});
    for (final r in db.select(
        'SELECT student_id, opt, code, kind, num FROM assign2 WHERE file_id = ?', [fileId])) {
      final o = r['opt'] as int;
      if (o < 0 || o > 2) continue;
      ((out[o][r['student_id'] as String] ??= {})[r['code'] as String] ??= <Pick>[])
          .add(Pick(r['kind'] as String, r['num'] as int));
    }
    return out;
  }

  void saveSelection(int fileId, Set<String> ids) {
    db.execute('BEGIN');
    try {
      db.execute('DELETE FROM selection WHERE file_id = ?', [fileId]);
      final p = db.prepare('INSERT INTO selection(file_id, student_id) VALUES (?, ?)');
      for (final id in ids) {
        p.execute([fileId, id]);
      }
      p.dispose();
      db.execute('COMMIT');
    } catch (e) {
      db.execute('ROLLBACK');
      rethrow;
    }
  }

  Set<String>? loadSelection(int fileId) {
    final rs = db.select('SELECT student_id FROM selection WHERE file_id = ?', [fileId]);
    if (rs.isEmpty) return null;
    return {for (final r in rs) r['student_id'] as String};
  }

  void saveConfirmed(int fileId, Map<String, List<String>> conf) {
    db.execute('BEGIN');
    try {
      db.execute('DELETE FROM confirmed WHERE file_id = ?', [fileId]);
      final p = db.prepare(
          'INSERT INTO confirmed(file_id, student_id, ord, code) VALUES (?, ?, ?, ?)');
      for (final e in conf.entries) {
        for (var i = 0; i < e.value.length; i++) {
          p.execute([fileId, e.key, i, e.value[i]]);
        }
      }
      p.dispose();
      db.execute('COMMIT');
    } catch (e) {
      db.execute('ROLLBACK');
      rethrow;
    }
  }

  Map<String, List<String>> loadConfirmed(int fileId) {
    final out = <String, List<String>>{};
    for (final r in db.select(
        'SELECT student_id, code FROM confirmed WHERE file_id = ? ORDER BY student_id, ord',
        [fileId])) {
      (out[r['student_id'] as String] ??= <String>[]).add(r['code'] as String);
    }
    return out;
  }

  void log(int? fileId, String? fileName, String action, String details) {
    db.execute(
        'INSERT INTO oplog(ts, file_id, file_name, action, details) VALUES (?,?,?,?,?)',
        [DateTime.now().toIso8601String(), fileId, fileName, action, details]);
  }

  List<Map<String, String>> recentLog({int limit = 500}) {
    final rs = db.select(
        'SELECT ts, file_name, action, details FROM oplog ORDER BY id DESC LIMIT ?',
        [limit]);
    return [
      for (final r in rs)
        {
          'ts': (r['ts'] ?? '') as String,
          'file': (r['file_name'] ?? '') as String,
          'action': (r['action'] ?? '') as String,
          'details': (r['details'] ?? '') as String,
        }
    ];
  }

  void deleteFile(int id) {
    for (final t in ['remaining', 'students', 'courses', 'selection', 'confirmed', 'assign', 'assign2']) {
      db.execute('DELETE FROM $t WHERE file_id = ?', [id]);
    }
    db.execute('DELETE FROM files WHERE id = ?', [id]);
  }

  void saveData(int fileId, Map<String, Student> st, Map<String, Course> cr,
      Map<String, String> custom) {
    db.execute('BEGIN');
    try {
      for (final t in ['remaining', 'students', 'courses']) {
        db.execute('DELETE FROM $t WHERE file_id = ?', [fileId]);
      }
      final ps = db.prepare(
          'INSERT INTO students(file_id,id,name,year,reg,pass,gpa,status,major) VALUES (?,?,?,?,?,?,?,?,?)');
      final pr = db.prepare(
          'INSERT INTO remaining(file_id,student_id,code) VALUES (?,?,?)');
      final pc = db.prepare(
          'INSERT INTO courses(file_id,code,name,cr,custom_major) VALUES (?,?,?,?,?)');
      final pe = db.prepare(
          'INSERT OR REPLACE INTO extra_state(student_id, code, rem) VALUES (?,?,?)');
      for (final s in st.values) {
        for (final e in universalCourses) {
          pe.execute([s.id, e.code, s.rem.contains(e.code) ? 1 : 0]);
        }
        if (isItMajor(s.major)) {
          for (final e in itExtraCourses) {
            pe.execute([s.id, e.code, s.rem.contains(e.code) ? 1 : 0]);
          }
        }
        ps.execute([fileId, s.id, s.name, s.year, s.reg, s.pass, s.gpa, s.status, s.major]);
        for (final c in s.rem) {
          pr.execute([fileId, s.id, c]);
        }
      }
      for (final e in cr.entries) {
        pc.execute([fileId, e.key, e.value.name, e.value.cr, custom[e.key]]);
      }
      ps.dispose();
      pr.dispose();
      pc.dispose();
      pe.dispose();
      db.execute('COMMIT');
    } catch (e) {
      db.execute('ROLLBACK');
      rethrow;
    }
  }

  LoadedData loadData(int fileId) {
    final st = <String, Student>{};
    for (final r in db.select('SELECT * FROM students WHERE file_id = ?', [fileId])) {
      final id = r['id'] as String;
      st[id] = Student(
        id: id,
        name: (r['name'] ?? '') as String,
        year: (r['year'] ?? 1) as int,
        reg: (r['reg'] ?? 0) as int,
        pass: (r['pass'] ?? 0) as int,
        gpa: ((r['gpa'] ?? 0) as num).toDouble(),
        status: (r['status'] ?? '') as String,
        major: (r['major'] ?? '') as String,
      );
    }
    for (final r in db.select(
        'SELECT student_id, code FROM remaining WHERE file_id = ?', [fileId])) {
      st[r['student_id'] as String]?.rem.add(r['code'] as String);
    }
    final cr = <String, Course>{};
    final custom = <String, String>{};
    for (final r in db.select('SELECT * FROM courses WHERE file_id = ?', [fileId])) {
      final code = r['code'] as String;
      cr[code] = Course((r['name'] ?? '') as String, (r['cr'] ?? 0) as int);
      final cm = r['custom_major'];
      if (cm != null) custom[code] = cm as String;
    }
    return LoadedData(st, cr, custom);
  }
}

// ---------- قراءة وكتابة xlsx بدون مكتبات خارجية ----------

int _u16(Uint8List d, int o) => d[o] | (d[o + 1] << 8);
int _u32(Uint8List d, int o) =>
    d[o] | (d[o + 1] << 8) | (d[o + 2] << 16) | (d[o + 3] << 24);

Map<String, Uint8List> unzip(List<int> input) {
  final d = input is Uint8List ? input : Uint8List.fromList(input);
  var e = -1;
  for (var i = d.length - 22; i >= 0 && i >= d.length - 22 - 65535; i--) {
    if (_u32(d, i) == 0x06054b50) {
      e = i;
      break;
    }
  }
  if (e < 0) throw 'الملف ليس بصيغة xlsx صحيحة.';
  final count = _u16(d, e + 10);
  var p = _u32(d, e + 16);
  final out = <String, Uint8List>{};
  for (var n = 0; n < count; n++) {
    if (_u32(d, p) != 0x02014b50) break;
    final method = _u16(d, p + 10);
    final csize = _u32(d, p + 20);
    final nlen = _u16(d, p + 28), xlen = _u16(d, p + 30), clen = _u16(d, p + 32);
    final lho = _u32(d, p + 42);
    final name = utf8.decode(d.sublist(p + 46, p + 46 + nlen), allowMalformed: true);
    p += 46 + nlen + xlen + clen;
    if (name.endsWith('/')) continue;
    final lnlen = _u16(d, lho + 26), lxlen = _u16(d, lho + 28);
    final start = lho + 30 + lnlen + lxlen;
    final raw = d.sublist(start, start + csize);
    if (method == 0) {
      out[name] = raw;
    } else if (method == 8) {
      out[name] = Uint8List.fromList(ZLibCodec(raw: true).decode(raw));
    }
  }
  return out;
}

String _unxml(String s) => s.replaceAllMapped(
      RegExp(r'&(#x[0-9a-fA-F]+|#[0-9]+|amp|lt|gt|quot|apos);'),
      (m) {
        final g = m.group(1)!;
        switch (g) {
          case 'amp':
            return '&';
          case 'lt':
            return '<';
          case 'gt':
            return '>';
          case 'quot':
            return '"';
          case 'apos':
            return "'";
        }
        if (g.startsWith('#x')) return String.fromCharCode(int.parse(g.substring(2), radix: 16));
        return String.fromCharCode(int.parse(g.substring(1)));
      },
    );

/// يقرأ أول ورقة في ملف xlsx ويعيدها كصفوف من النصوص.
List<String> xlsxSheetNames(List<int> bytes) {
  final files = unzip(bytes);
  final wb = files['xl/workbook.xml'];
  if (wb == null) return [];
  final wx = utf8.decode(wb, allowMalformed: true);
  return [
    for (final sm in RegExp(r'<sheet\b[^>]*?/?>').allMatches(wx))
      _unxml(RegExp(r'\bname="([^"]*)"').firstMatch(sm.group(0)!)?.group(1) ?? '')
  ];
}

List<List<String>> readXlsx(List<int> bytes, {String? sheetName}) {
  final files = unzip(bytes);
  final shared = <String>[];
  final ss = files['xl/sharedStrings.xml'];
  if (ss != null) {
    final x = utf8.decode(ss, allowMalformed: true);
    final tRe = RegExp(r'<t\b[^>]*>(.*?)</t>', dotAll: true);
    final phRe = RegExp(r'<rPh\b.*?</rPh>', dotAll: true);
    for (final m in RegExp(r'<si(?:\s[^>]*)?>(.*?)</si>', dotAll: true).allMatches(x)) {
      final sb = StringBuffer();
      for (final t in tRe.allMatches(m.group(1)!.replaceAll(phRe, ''))) {
        sb.write(_unxml(t.group(1)!));
      }
      shared.add(sb.toString());
    }
  }
  String? sheetPath;
  final wb = files['xl/workbook.xml'], rel = files['xl/_rels/workbook.xml.rels'];
  if (wb != null && rel != null) {
    final wx = utf8.decode(wb, allowMalformed: true);
    String? rid;
    for (final sm in RegExp(r'<sheet\b[^>]*?/?>').allMatches(wx)) {
      final tag = sm.group(0)!;
      final nm = _unxml(RegExp(r'\bname="([^"]*)"').firstMatch(tag)?.group(1) ?? '');
      final id = RegExp(r'r:id="([^"]+)"').firstMatch(tag)?.group(1);
      if (id == null) continue;
      if (sheetName == null || nm.trim() == sheetName.trim()) {
        rid = id;
        break;
      }
    }
    if (rid == null && sheetName != null) throw 'لم أجد الورقة $sheetName';
    if (rid != null) {
      final rx = utf8.decode(rel, allowMalformed: true);
      for (final r in RegExp(r'<Relationship\b[^>]*>').allMatches(rx)) {
        final tag = r.group(0)!;
        if (tag.contains('Id="$rid"')) {
          final t = RegExp(r'Target="([^"]+)"').firstMatch(tag)?.group(1);
          if (t != null) sheetPath = t.startsWith('/') ? t.substring(1) : 'xl/$t';
        }
      }
    }
  }
  if (sheetName != null && (sheetPath == null || !files.containsKey(sheetPath))) {
    throw 'لم أجد الورقة $sheetName';
  }
  if (sheetPath == null || !files.containsKey(sheetPath)) {
    final names = files.keys
        .where((k) => RegExp(r'^xl/worksheets/sheet\d+\.xml$').hasMatch(k))
        .toList()
      ..sort();
    if (names.isEmpty) throw 'الملف لا يحتوي أي ورقة.';
    sheetPath = names.first;
  }
  final x = utf8.decode(files[sheetPath]!, allowMalformed: true);
  final rows = <List<String>>[];
  final cellRe = RegExp(r'<c\b([^>]*?)(?:/>|>(.*?)</c>)', dotAll: true);
  final isRe = RegExp(r'<t\b[^>]*>(.*?)</t>', dotAll: true);
  final vRe = RegExp(r'<v>(.*?)</v>', dotAll: true);
  final refRe = RegExp(r'\br="([A-Z]+)\d+"');
  final typeRe = RegExp(r'\bt="([^"]+)"');
  for (final rm in RegExp(r'<row\b[^>]*?(?:/>|>(.*?)</row>)', dotAll: true).allMatches(x)) {
    final body = rm.group(1);
    final row = <String>[];
    if (body != null) {
      for (final cm in cellRe.allMatches(body)) {
        final attrs = cm.group(1)!;
        final inner = cm.group(2) ?? '';
        var col = row.length;
        final ref = refRe.firstMatch(attrs)?.group(1);
        if (ref != null) {
          col = 0;
          for (final u in ref.codeUnits) {
            col = col * 26 + (u - 64);
          }
          col -= 1;
        }
        final type = typeRe.firstMatch(attrs)?.group(1);
        var v = '';
        if (type == 'inlineStr') {
          v = isRe.allMatches(inner).map((t) => _unxml(t.group(1)!)).join();
        } else {
          final vm = vRe.firstMatch(inner);
          if (vm != null) {
            v = _unxml(vm.group(1)!);
            if (type == 's') {
              final i = int.tryParse(v);
              v = (i != null && i >= 0 && i < shared.length) ? shared[i] : '';
            } else if (type == null || type == 'n') {
              final dv = double.tryParse(v);
              if (dv != null && v.contains(RegExp(r'[eE]'))) {
                v = dv == dv.roundToDouble() ? dv.toInt().toString() : dv.toString();
              }
            }
          }
        }
        while (row.length <= col) {
          row.add('');
        }
        row[col] = v;
      }
    }
    rows.add(row);
  }
  return rows;
}

final List<int> _crcTable = () {
  final t = List<int>.filled(256, 0);
  for (var n = 0; n < 256; n++) {
    var c = n;
    for (var k = 0; k < 8; k++) {
      c = (c & 1) != 0 ? (0xEDB88320 ^ (c >> 1)) : (c >> 1);
    }
    t[n] = c;
  }
  return t;
}();

int crc32(List<int> data) {
  var c = 0xFFFFFFFF;
  for (final b in data) {
    c = _crcTable[(c ^ b) & 255] ^ (c >> 8);
  }
  return c ^ 0xFFFFFFFF;
}

Uint8List zipStore(Map<String, List<int>> files) {
  final out = BytesBuilder();
  final central = BytesBuilder();
  var offset = 0;
  void w16(BytesBuilder b, int v) => b.add([v & 255, (v >> 8) & 255]);
  void w32(BytesBuilder b, int v) =>
      b.add([v & 255, (v >> 8) & 255, (v >> 16) & 255, (v >> 24) & 255]);
  files.forEach((name, data) {
    final nb = utf8.encode(name);
    final crc = crc32(data);
    w32(out, 0x04034b50);
    w16(out, 20);
    w16(out, 0x0800);
    w16(out, 0);
    w16(out, 0);
    w16(out, 0x21);
    w32(out, crc);
    w32(out, data.length);
    w32(out, data.length);
    w16(out, nb.length);
    w16(out, 0);
    out.add(nb);
    out.add(data);
    w32(central, 0x02014b50);
    w16(central, 20);
    w16(central, 20);
    w16(central, 0x0800);
    w16(central, 0);
    w16(central, 0);
    w16(central, 0x21);
    w32(central, crc);
    w32(central, data.length);
    w32(central, data.length);
    w16(central, nb.length);
    w16(central, 0);
    w16(central, 0);
    w16(central, 0);
    w16(central, 0);
    w32(central, 0);
    w32(central, offset);
    central.add(nb);
    offset += 30 + nb.length + data.length;
  });
  final cd = central.toBytes();
  out.add(cd);
  w32(out, 0x06054b50);
  w16(out, 0);
  w16(out, 0);
  w16(out, files.length);
  w16(out, files.length);
  w32(out, cd.length);
  w32(out, offset);
  w16(out, 0);
  return out.toBytes();
}

String _colName(int i) {
  var s = '';
  var n = i + 1;
  while (n > 0) {
    final r = (n - 1) % 26;
    s = String.fromCharCode(65 + r) + s;
    n = (n - 1) ~/ 26;
  }
  return s;
}

// ---------- تشفير النسخ (AES-256-GCM + PBKDF2) ----------
const List<int> _rmxMagic = [0x52, 0x4D, 0x58, 0x31]; // RMX1

Future<cg.SecretKey> _rmxKey(String pw, List<int> salt) => cg.Pbkdf2(
      macAlgorithm: cg.Hmac.sha256(),
      iterations: 100000,
      bits: 256,
    ).deriveKeyFromPassword(password: pw, nonce: salt);

Future<Uint8List> encryptBytes(List<int> plain, String pw) async {
  final rnd = math.Random.secure();
  final salt = List<int>.generate(16, (_) => rnd.nextInt(256));
  final box = await cg.AesGcm.with256bits()
      .encrypt(plain, secretKey: await _rmxKey(pw, salt));
  return Uint8List.fromList([..._rmxMagic, ...salt, ...box.concatenation()]);
}

Future<List<int>> decryptBytes(List<int> data, String pw) async {
  if (data.length < 4 + 16 + 12 + 16 ||
      !(data[0] == _rmxMagic[0] && data[1] == _rmxMagic[1] &&
          data[2] == _rmxMagic[2] && data[3] == _rmxMagic[3])) {
    throw 'ملف غير صالح';
  }
  final salt = data.sublist(4, 20);
  final box = cg.SecretBox.fromConcatenation(data.sublist(20), nonceLength: 12, macLength: 16);
  return cg.AesGcm.with256bits().decrypt(box, secretKey: await _rmxKey(pw, salt));
}

// ---------- ملف Word (docx) ----------
String _wRun(String text, {bool bold = false, int sz = 22}) =>
    '<w:r><w:rPr><w:rFonts w:ascii="Arial" w:hAnsi="Arial" w:cs="Arial"/>'
    '${bold ? '<w:b/><w:bCs/>' : ''}<w:sz w:val="$sz"/><w:szCs w:val="$sz"/><w:rtl/></w:rPr>'
    '<w:t xml:space="preserve">${_esc(text)}</w:t></w:r>';

String _wPar(String text, {bool bold = false, int sz = 22}) =>
    '<w:p><w:pPr><w:bidi/><w:spacing w:before="60" w:after="60"/><w:jc w:val="center"/></w:pPr>'
    '${text.isEmpty ? '' : _wRun(text, bold: bold, sz: sz)}</w:p>';

String _wCell(int w, List<String> pars, {int span = 1, String? fill}) =>
    '<w:tc><w:tcPr><w:tcW w:w="$w" w:type="dxa"/>'
    '${span > 1 ? '<w:gridSpan w:val="$span"/>' : ''}'
    '${fill != null ? '<w:shd w:val="clear" w:color="auto" w:fill="$fill"/>' : ''}'
    '<w:vAlign w:val="center"/></w:tcPr>${pars.join()}</w:tc>';

String _wRow(List<String> cells) =>
    '<w:tr><w:trPr><w:cantSplit/><w:trHeight w:val="420" w:hRule="atLeast"/></w:trPr>${cells.join()}</w:tr>';

Uint8List buildDocx(List<MapEntry<Student, List<String>>> items, Map<String, Course> courses,
    List<SchedRow> Function(Student, String) rowsFor) {
  const w = [1440, 3300, 750, 750, 2110, 2110];
  const total = 10460;
  const bd = '<w:{n} w:val="single" w:sz="6" w:space="0" w:color="000000"/>';
  final borders = ['top', 'left', 'bottom', 'right', 'insideH', 'insideV']
      .map((n) => bd.replaceAll('{n}', n))
      .join();
  final body = StringBuffer();
  for (final e in items) {
    final s = e.key;
    final rows = StringBuffer();
    rows.write(_wRow([
      _wCell(w[0] + w[1] + w[2], [_wPar(s.name, bold: true), _wPar(s.id, bold: true)],
          span: 3, fill: 'EDEDED'),
      _wCell(w[3] + w[4] + w[5], [_wPar('المرشد الأكاديمي:', bold: true)],
          span: 3, fill: 'EDEDED'),
    ]));
    rows.write(_wRow([
      _wCell(w[0], [_wPar('الرمز', bold: true)], fill: 'D9D9D9'),
      _wCell(w[1], [_wPar('اسم المقرر', bold: true)], fill: 'D9D9D9'),
      _wCell(w[2], [_wPar('فئة', bold: true)], fill: 'D9D9D9'),
      _wCell(w[3], [_wPar('زمرة', bold: true)], fill: 'D9D9D9'),
      _wCell(w[4] + w[5], [_wPar('اليوم و الوقت', bold: true)], span: 2, fill: 'D9D9D9'),
    ]));
    for (final c in e.value) {
      final n = courses[c]?.name ?? '';
      for (final r in rowsFor(s, c)) {
        rows.write(_wRow([
          _wCell(w[0], [_wPar(c)]),
          _wCell(w[1], [_wPar(n.isEmpty ? c : n)]),
          _wCell(w[2], [_wPar(r.cat)]),
          _wCell(w[3], [_wPar(r.grp)]),
          _wCell(w[4], [_wPar(r.day)]),
          _wCell(w[5], [_wPar(r.time)]),
        ]));
      }
    }
    body.write('<w:tbl><w:tblPr><w:bidiVisual/><w:tblW w:w="$total" w:type="dxa"/>'
        '<w:tblBorders>$borders</w:tblBorders><w:tblLayout w:type="fixed"/></w:tblPr>'
        '<w:tblGrid>${w.map((x) => '<w:gridCol w:w="$x"/>').join()}</w:tblGrid>$rows</w:tbl>');
    body.write(_wPar(''));
  }
  const head = '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>';
  final doc = '$head<w:document xmlns:w="http://schemas.openxmlformats.org/wordprocessingml/2006/main">'
      '<w:body>$body<w:sectPr><w:pgSz w:w="11906" w:h="16838"/>'
      '<w:pgMar w:top="720" w:right="720" w:bottom="720" w:left="720" w:header="360" w:footer="360" w:gutter="0"/>'
      '<w:bidi/></w:sectPr></w:body></w:document>';
  final files = <String, List<int>>{
    '[Content_Types].xml': utf8.encode(
        '$head<Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types">'
        '<Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/>'
        '<Default Extension="xml" ContentType="application/xml"/>'
        '<Override PartName="/word/document.xml" ContentType="application/vnd.openxmlformats-officedocument.wordprocessingml.document.main+xml"/>'
        '</Types>'),
    '_rels/.rels': utf8.encode(
        '$head<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">'
        '<Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/officeDocument" Target="word/document.xml"/>'
        '</Relationships>'),
    'word/document.xml': utf8.encode(doc),
  };
  return zipStore(files);
}

String _esc(String s) =>
    s.replaceAll('&', '&amp;').replaceAll('<', '&lt;').replaceAll('>', '&gt;');

Uint8List buildXlsx(Map<String, List<List<Object?>>> sheets) {
  const head = '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>';
  final names = sheets.keys.toList();
  final files = <String, List<int>>{};
  final ct = StringBuffer(
      '$head<Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types">'
      '<Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/>'
      '<Default Extension="xml" ContentType="application/xml"/>'
      '<Override PartName="/xl/workbook.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.sheet.main+xml"/>');
  final wbx = StringBuffer(
      '$head<workbook xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main" '
      'xmlns:r="http://schemas.openxmlformats.org/officeDocument/2006/relationships"><sheets>');
  final rels = StringBuffer(
      '$head<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">');
  for (var i = 0; i < names.length; i++) {
    final n = i + 1;
    ct.write(
        '<Override PartName="/xl/worksheets/sheet$n.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.worksheet+xml"/>');
    wbx.write('<sheet name="${_esc(names[i])}" sheetId="$n" r:id="rId$n"/>');
    rels.write(
        '<Relationship Id="rId$n" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/worksheet" Target="worksheets/sheet$n.xml"/>');
    final sb = StringBuffer(
        '$head<worksheet xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main">'
        '<sheetViews><sheetView rightToLeft="1" workbookViewId="0"/></sheetViews><sheetData>');
    final data = sheets[names[i]]!;
    for (var r = 0; r < data.length; r++) {
      sb.write('<row r="${r + 1}">');
      for (var c = 0; c < data[r].length; c++) {
        final v = data[r][c];
        if (v == null) continue;
        final ref = '${_colName(c)}${r + 1}';
        if (v is num) {
          sb.write('<c r="$ref"><v>$v</v></c>');
        } else {
          sb.write(
              '<c r="$ref" t="inlineStr"><is><t xml:space="preserve">${_esc(v.toString())}</t></is></c>');
        }
      }
      sb.write('</row>');
    }
    sb.write('</sheetData></worksheet>');
    files['xl/worksheets/sheet$n.xml'] = utf8.encode(sb.toString());
  }
  ct.write('</Types>');
  wbx.write('</sheets></workbook>');
  rels.write('</Relationships>');
  files['[Content_Types].xml'] = utf8.encode(ct.toString());
  files['_rels/.rels'] = utf8.encode(
      '$head<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">'
      '<Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/officeDocument" Target="xl/workbook.xml"/></Relationships>');
  files['xl/workbook.xml'] = utf8.encode(wbx.toString());
  files['xl/_rels/workbook.xml.rels'] = utf8.encode(rels.toString());
  return zipStore(files);
}

const String ocrScript = r'''
param([string]$path)
$ErrorActionPreference = 'Stop'
[Console]::OutputEncoding = [System.Text.Encoding]::UTF8
Add-Type -AssemblyName System.Runtime.WindowsRuntime
$null = [Windows.Media.Ocr.OcrEngine, Windows.Foundation, ContentType = WindowsRuntime]
$null = [Windows.Graphics.Imaging.BitmapDecoder, Windows.Foundation, ContentType = WindowsRuntime]
$null = [Windows.Graphics.Imaging.SoftwareBitmap, Windows.Foundation, ContentType = WindowsRuntime]
$null = [Windows.Storage.StorageFile, Windows.Foundation, ContentType = WindowsRuntime]
$null = [Windows.Storage.Streams.IRandomAccessStream, Windows.Foundation, ContentType = WindowsRuntime]
$null = [Windows.Globalization.Language, Windows.Foundation, ContentType = WindowsRuntime]
$asTask = ([System.WindowsRuntimeSystemExtensions].GetMethods() | Where-Object {
  $_.Name -eq 'AsTask' -and $_.GetParameters().Count -eq 1 -and $_.GetParameters()[0].ParameterType.Name -eq 'IAsyncOperation`1' })[0]
function Await($op, $type) {
  $m = $asTask.MakeGenericMethod($type)
  $t = $m.Invoke($null, @($op))
  $t.Wait(-1) | Out-Null
  $t.Result
}
$file = Await ([Windows.Storage.StorageFile]::GetFileFromPathAsync($path)) ([Windows.Storage.StorageFile])
$stream = Await ($file.OpenAsync([Windows.Storage.FileAccessMode]::Read)) ([Windows.Storage.Streams.IRandomAccessStream])
$decoder = Await ([Windows.Graphics.Imaging.BitmapDecoder]::CreateAsync($stream)) ([Windows.Graphics.Imaging.BitmapDecoder])
$bmp = Await ($decoder.GetSoftwareBitmapAsync()) ([Windows.Graphics.Imaging.SoftwareBitmap])
$engine = [Windows.Media.Ocr.OcrEngine]::TryCreateFromUserProfileLanguages()
if ($null -eq $engine) {
  $engine = [Windows.Media.Ocr.OcrEngine]::TryCreateFromLanguage((New-Object Windows.Globalization.Language 'en-US'))
}
if ($null -eq $engine) { throw 'No OCR language available' }
$res = Await ($engine.RecognizeAsync($bmp)) ([Windows.Media.Ocr.OcrResult])
foreach ($l in $res.Lines) { $l.Text }
''';

// ---------- أدوات مشتركة ----------

String fmtNum(double v) =>
    v == v.roundToDouble() ? v.toStringAsFixed(0) : v.toStringAsFixed(1);

double? readNum(String text, double lo, double hi) {
  final v = double.tryParse(text.trim().replaceAll(',', '.'));
  if (v == null || v < lo || v > hi) return null;
  return v;
}

class StudentSearch extends StatefulWidget {
  final Map<String, Student> students;
  final String? selectedId;
  final ValueChanged<String> onSelect;
  final bool gradFilter;
  final bool showGpa;
  const StudentSearch({
    super.key,
    required this.students,
    required this.selectedId,
    required this.onSelect,
    this.gradFilter = false,
    this.showGpa = false,
  });
  @override
  State<StudentSearch> createState() => _StudentSearchState();
}

class _StudentSearchState extends State<StudentSearch> {
  final TextEditingController qC = TextEditingController();
  bool gradOnly = false;

  @override
  void dispose() {
    qC.dispose();
    super.dispose();
  }

  List<Student> matches() {
    final q = qC.text.trim().toLowerCase();
    final list = widget.students.values
        .where((s) =>
            (!gradOnly || isGrad(s)) &&
            (q.isEmpty || s.id.contains(q) || s.name.toLowerCase().contains(q)))
        .toList();
    list.sort((a, b) => a.name.compareTo(b.name));
    return list;
  }

  void search() {
    final q = qC.text.trim();
    if (widget.students.containsKey(q)) {
      widget.onSelect(q);
      return;
    }
    final m = matches();
    if (m.length == 1) widget.onSelect(m.first.id);
    setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    final m = matches();
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Row(children: [
        Expanded(
          child: TextField(
            controller: qC,
            decoration: const InputDecoration(
              labelText: 'الرقم الجامعي (أو جزء من الاسم)',
              prefixIcon: Icon(Icons.search),
              border: OutlineInputBorder(),
            ),
            onSubmitted: (_) => search(),
            onChanged: (_) => setState(() {}),
          ),
        ),
        const SizedBox(width: 10),
        FilledButton(onPressed: search, child: const Text('بحث')),
      ]),
      if (widget.gradFilter)
        Padding(
          padding: const EdgeInsets.only(top: 8),
          child: Align(
            alignment: AlignmentDirectional.centerStart,
            child: FilterChip(
              avatar: const Icon(Icons.circle, color: Colors.red, size: 12),
              label: Text(
                  'الخريجون فقط (${widget.students.values.where(isGrad).length})'),
              selected: gradOnly,
              onSelected: (v) => setState(() => gradOnly = v),
            ),
          ),
        ),
      const SizedBox(height: 8),
      if (widget.students.isEmpty)
        const Text('لم يتم تحديد طلاب بعد.')
      else if (m.isEmpty)
        Text('لا يوجد طالب مطابق ضمن الطلاب المحددين.',
            style: TextStyle(color: t.colorScheme.error))
      else
        Container(
          height: (m.length * 44.0 + 2).clamp(46.0, 240.0),
          decoration: BoxDecoration(
            border: Border.all(color: t.colorScheme.outlineVariant),
            borderRadius: BorderRadius.circular(8),
          ),
          clipBehavior: Clip.antiAlias,
          child: ListView.builder(
            itemExtent: 44,
            itemCount: m.length,
            itemBuilder: (ctx, i) {
              final x = m[i];
              return ListTile(
                dense: true,
                selected: x.id == widget.selectedId,
                selectedTileColor: t.colorScheme.primaryContainer,
                leading: Text(x.id, style: const TextStyle(fontWeight: FontWeight.w600)),
                title: widget.showGpa
                    ? nameWithGpa(x)
                    : Text(x.name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: x.reg == 0
                            ? const TextStyle(color: zeroRegColor, fontWeight: FontWeight.w700)
                            : null),
                trailing: isGrad(x) ? gradBadge() : null,
                onTap: () => widget.onSelect(x.id),
              );
            },
          ),
        ),
    ]);
  }
}

Widget needImageView() {
  return const Center(
    child: Padding(
      padding: EdgeInsets.all(24),
      child: Text(
        'لا يمكن الوصول لبيانات الطلاب قبل رفع صورة الطلاب. افتح تبويب «المصفوفة» وارفع صورة فيها أسماء الطلاب وأرقامهم الجامعية.',
        textAlign: TextAlign.center,
      ),
    ),
  );
}

// ساعات التخرج: قيمة افتراضية يمكن تعديلها، مع قيمة خاصة لكل تخصص عند الحاجة
int gradDefault = 151;
Map<String, int> gradByMajor = {};
int gradFor(String major) => gradByMajor[major] ?? gradDefault;
bool isGrad(Student s) => s.pass + s.reg >= gradFor(s.major);

// الاسم مع المعدل الجامعي؛ وإذا كان المعدل أقل من 2 يُضاء الاسم بالأحمر
Widget nameWithGpa(Student x) {
  final low = x.gpa < 2;
  return Row(children: [
    Flexible(
      child: Container(
        padding: low ? const EdgeInsets.symmetric(horizontal: 8, vertical: 2) : null,
        decoration: low
            ? BoxDecoration(
                color: const Color(0x22FF1744),
                borderRadius: BorderRadius.circular(6),
                boxShadow: const [
                  BoxShadow(color: Color(0xAAFF1744), blurRadius: 10, spreadRadius: 1)
                ],
              )
            : null,
        child: Text(x.name,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: low
                ? TextStyle(color: x.reg == 0 ? zeroRegColor : const Color(0xFFD50000), fontWeight: FontWeight.w700)
                : (x.reg == 0 ? const TextStyle(color: zeroRegColor, fontWeight: FontWeight.w700) : null)),
      ),
    ),
    const SizedBox(width: 10),
    Text('المعدل ${x.gpa.toStringAsFixed(2)}',
        style: TextStyle(
            fontSize: 12,
            fontWeight: FontWeight.w600,
            color: low ? const Color(0xFFD50000) : null)),
  ]);
}

Widget gradBadge() => Row(mainAxisSize: MainAxisSize.min, children: [
      Container(
        width: 10,
        height: 10,
        decoration: BoxDecoration(
          color: Colors.red,
          shape: BoxShape.circle,
          boxShadow: [BoxShadow(color: Colors.red.withOpacity(.7), blurRadius: 6)],
        ),
      ),
      const SizedBox(width: 5),
      const Text('خريج',
          style: TextStyle(color: Colors.red, fontWeight: FontWeight.w700, fontSize: 12)),
    ]);

Widget studentCard(ThemeData t, Student s, {bool showGpa = false}) => Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            Flexible(
                child: Text(s.name,
                    style: t.textTheme.titleLarge?.copyWith(color: regColor(s)))),
            if (s.reg == 0) ...[
              const SizedBox(width: 10),
              const Chip(
                  label: Text('0 ساعة مسجلة', style: TextStyle(color: zeroRegColor)),
                  visualDensity: VisualDensity.compact),
            ],
            if (isGrad(s)) ...[const SizedBox(width: 12), gradBadge()],
          ]),
          Text('${s.id}  •  ${s.major}  •  السنة ${s.year}',
              style: TextStyle(color: t.colorScheme.outline)),
          if (showGpa) ...[
            const SizedBox(height: 8),
            Text('المعدل الحالي في الملف: ${s.gpa.toStringAsFixed(2)}',
                style: t.textTheme.titleMedium?.copyWith(color: t.colorScheme.primary)),
            Text('للعرض فقط، أدخل المعدل والساعات في الحقول أدناه.',
                style: t.textTheme.bodySmall?.copyWith(color: t.colorScheme.outline)),
          ],
        ]),
      ),
    );

// ================= صفحة حساب المعدل =================

class GpaPage extends StatefulWidget {
  final Map<String, Student> students;
  final Map<String, Course> courses;
  final bool ready;
  final List<String> Function(String major) universe;
  const GpaPage({
    super.key,
    required this.students,
    required this.courses,
    required this.ready,
    required this.universe,
  });
  @override
  State<GpaPage> createState() => _GpaPageState();
}

class _GpaPageState extends State<GpaPage> {
  String? selId;
  final Set<String> picked = {};
  final Map<String, TextEditingController> marks = {};
  final Map<String, TextEditingController> prevMarks = {};
  final TextEditingController gpaC = TextEditingController();
  final TextEditingController hoursC = TextEditingController();

  void _clearCourseFields() {
    for (final c in marks.values) {
      c.dispose();
    }
    for (final c in prevMarks.values) {
      c.dispose();
    }
    marks.clear();
    prevMarks.clear();
  }

  @override
  void dispose() {
    gpaC.dispose();
    hoursC.dispose();
    _clearCourseFields();
    super.dispose();
  }

  void select(String id) {
    setState(() {
      selId = id;
      picked.clear();
      _clearCourseFields();
      gpaC.clear();
      hoursC.clear();
    });
  }

  double? parseMark(String code) => readNum(marks[code]?.text ?? '', 0, 100);
  String fmt(double v) => v.toStringAsFixed(2);

  void setPicked(String c, bool on) {
    setState(() {
      if (on) {
        picked.add(c);
        marks.putIfAbsent(c, () => TextEditingController());
        prevMarks.putIfAbsent(c, () => TextEditingController());
      } else {
        picked.remove(c);
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    if (!widget.ready) return needImageView();
    final t = Theme.of(context);
    final s = selId == null ? null : widget.students[selId];
    return Align(
      alignment: Alignment.topCenter,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 980),
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            StudentSearch(students: widget.students, selectedId: selId, onSelect: select),
            if (s != null) ..._body(t, s),
          ],
        ),
      ),
    );
  }

  List<Widget> _body(ThemeData t, Student s) {
    final cs = t.colorScheme;
    final curGpa = readNum(gpaC.text, 0, 4);
    final totH = readNum(hoursC.text, 0, 1000);
    final points = (curGpa != null && totH != null) ? curGpa * totH : null;
    final pts = points ?? 0.0;
    final cg = curGpa ?? 0.0;
    final th = totH ?? 0.0;
    final strict = curGpa != null && curGpa >= 2;
    final rem = s.rem.toList()..sort();

    double addH = 0, addP = 0;
    var retakes = 0;
    final missing = <String>[];
    final badPrev = <String>[];
    for (final c in picked) {
      final cr = (widget.courses[c]?.cr ?? 0).toDouble();
      final m = parseMark(c);
      if (m == null) {
        missing.add(c);
        continue;
      }
      final newPts = gradeFor(m).points;
      final pt = prevMarks[c]?.text.trim() ?? '';
      if (pt.isEmpty) {
        // مقرر جديد: تضاف ساعاته ونقاطه
        addH += cr;
        addP += newPts * cr;
      } else {
        // مقرر معاد: لا تضاف ساعاته، يضاف فرق النقاط فقط
        final pm = readNum(pt, 0, 100);
        if (pm == null || (strict ? pm >= 50 : pm >= 60)) {
          badPrev.add(c);
          continue;
        }
        addP += (newPts - gradeFor(pm).points) * cr;
        retakes++;
      }
    }
    final inputsOk = points != null;
    final ready = inputsOk && picked.isNotEmpty && missing.isEmpty && badPrev.isEmpty;
    final newH = th + addH;
    final newGpa = (ready && newH > 0) ? (pts + addP) / newH : 0.0;

    String hint() {
      if (!inputsOk) return 'أدخل المعدل الحالي (0 إلى 4) والساعات الكلية أولًا.';
      if (picked.isEmpty) return 'حدد مقررًا واحدًا على الأقل لحساب المعدل الجديد.';
      if (missing.isNotEmpty) {
        return 'أدخل العلامة الجديدة (من 0 إلى 100) للمقررات: ${missing.map(nameOf).join('، ')}';
      }
      return 'العلامة السابقة غير صالحة للمقررات: ${badPrev.map(nameOf).join('، ')}. '
          '${strict ? 'عندما يكون المعدل 2 فأعلى تُقبل إعادة المقررات الراسبة فقط (علامتها السابقة أقل من 50).' : 'عندما يكون المعدل أقل من 2 تُقبل إعادة المقررات التي علامتها السابقة أقل من 60.'}';
    }

    String modeNote() {
      if (curGpa == null) {
        return 'اترك «العلامة السابقة» فارغة للمقرر الجديد، وأدخلها للمقرر المُعاد.';
      }
      if (curGpa < 2) {
        return 'المعدل أقل من 2: يُسمح بإعادة المقررات التي علامتها السابقة أقل من 50 أو بين 50 و59، وبأخذ مقررات جديدة. '
            'المقرر المُعاد لا تضاف ساعاته (محسوبة أصلًا)، ويضاف فرق النقاط فقط (للراسب نقاطه القديمة صفر).';
      }
      return 'المعدل 2 فأعلى: يُسمح بإعادة المقررات الراسبة فقط (علامتها السابقة أقل من 50) وبأخذ مقررات جديدة، '
          'ولا تُقبل إعادة مقرر علامته بين 50 و59. اترك «العلامة السابقة» فارغة للمقرر الجديد.';
    }

    final done = (curGpa != null && curGpa < 2)
        ? widget.universe(s.major).where((c) => !s.rem.contains(c)).toList()
        : <String>[];
    final dark = t.brightness == Brightness.dark;
    final hiBg = dark ? const Color(0xFF4A3B00) : const Color(0xFFFFE9A8);
    final hiFg = dark ? const Color(0xFFFFE08A) : const Color(0xFF3D2F00);
    final hiBorder = dark ? const Color(0xFFFFC107) : const Color(0xFFE0A100);

    final result = Card(
      color: hiBg,
      shape: RoundedRectangleBorder(
        side: BorderSide(color: hiBorder, width: 2),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Padding(
        padding: const EdgeInsets.all(18),
        child: !ready
            ? Text(hint(), style: TextStyle(color: hiFg, fontSize: 15))
            : Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text('المعدل السابق ${fmt(cg)}  ←  المعدل الجديد',
                    style: TextStyle(color: hiFg, fontSize: 15)),
                Text(fmt(newGpa),
                    style: t.textTheme.displayMedium
                        ?.copyWith(color: hiFg, fontWeight: FontWeight.w700)),
                const SizedBox(height: 8),
                Text(
                    'النقاط السابقة ${fmt(pts)} + صافي نقاط المقررات ${fmt(addP)} = ${fmt(pts + addP)}\n'
                    'الساعات الكلية ${fmtNum(th)} + ساعات المقررات الجديدة ${fmtNum(addH)} = ${fmtNum(newH)}\n'
                    'مقررات معادة: $retakes (لا تضاف ساعاتها، ويضاف فرق النقاط فقط)\n'
                    'التغير عن المعدل السابق: ${newGpa - cg >= 0 ? '+' : ''}${fmt(newGpa - cg)}',
                    style: TextStyle(color: hiFg, height: 1.7, fontSize: 14)),
              ]),
      ),
    );

    return [
      const SizedBox(height: 14),
      studentCard(t, s, showGpa: true),
      const SizedBox(height: 10),
      result,
      const SizedBox(height: 10),
      Card(
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Wrap(spacing: 12, runSpacing: 12, crossAxisAlignment: WrapCrossAlignment.center, children: [
            SizedBox(
              width: 190,
              child: TextField(
                controller: gpaC,
                keyboardType: const TextInputType.numberWithOptions(decimal: true),
                decoration: const InputDecoration(
                    labelText: 'المعدل الحالي (السابق)', border: OutlineInputBorder()),
                onChanged: (_) => setState(() {}),
              ),
            ),
            SizedBox(
              width: 190,
              child: TextField(
                controller: hoursC,
                keyboardType: const TextInputType.numberWithOptions(decimal: true),
                decoration: const InputDecoration(
                    labelText: 'الساعات الكلية', border: OutlineInputBorder()),
                onChanged: (_) => setState(() {}),
              ),
            ),
            Text(points == null ? 'النقاط الكلية: —' : 'النقاط الكلية: ${fmt(points)}',
                style: t.textTheme.titleMedium),
          ]),
        ),
      ),
      const SizedBox(height: 10),
      Text('المقررات المتبقية (${rem.length}) - حدد المقررات وأدخل العلامات',
          style: t.textTheme.titleSmall),
      const SizedBox(height: 4),
      Text(modeNote(), style: t.textTheme.bodySmall?.copyWith(color: cs.outline)),
      const SizedBox(height: 6),
      if (rem.isEmpty)
        const Padding(
            padding: EdgeInsets.all(12), child: Text('لا توجد مقررات متبقية لهذا الطالب.')),
      Card(child: Column(children: [for (final c in rem) _courseRow(t, c)])),
      if (done.isNotEmpty) ...[
        const SizedBox(height: 14),
        Text('المقررات المنجزة (${done.length}) - تظهر لأن المعدل أقل من 2، يمكنك الاختيار منها أيضًا',
            style: t.textTheme.titleSmall),
        const SizedBox(height: 6),
        Card(child: Column(children: [for (final c in done) _courseRow(t, c)])),
      ],
      const SizedBox(height: 10),
      Card(
        child: ExpansionTile(
          title: const Text('جدول العلامات والحروف'),
          children: [
            for (final g in [...grades, failGrade])
              ListTile(
                dense: true,
                title: Text('${g.letter}   •   ${g.range}'),
                trailing: Text(g.points.toStringAsFixed(2)),
              ),
          ],
        ),
      ),
    ];
  }

  String nameOf(String c) {
    final n = widget.courses[c]?.name ?? '';
    return n.isEmpty ? c : n;
  }

  Widget _courseRow(ThemeData t, String c) {
    final cs = t.colorScheme;
    final k = widget.courses[c];
    final on = picked.contains(c);
    final m = on ? parseMark(c) : null;
    final g = m == null ? null : gradeFor(m);
    final pm = on ? readNum(prevMarks[c]?.text ?? '', 0, 100) : null;
    final pg = pm == null ? null : gradeFor(pm);
    return InkWell(
      onTap: () => setPicked(c, !on),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
        child: Row(children: [
          Checkbox(value: on, onChanged: (v) => setPicked(c, v == true)),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(nameOf(c), style: courseColor(c) == null ? null : TextStyle(color: courseColor(c))),
              Text('$c  •  ${k?.cr ?? 0} ساعات',
                  style: t.textTheme.bodySmall?.copyWith(color: cs.outline)),
            ]),
          ),
          if (on) ...[
            if (pg != null)
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 6),
                child: Text(pg.letter, style: TextStyle(color: cs.outline)),
              ),
            SizedBox(
              width: 112,
              child: TextField(
                controller: prevMarks[c],
                keyboardType: const TextInputType.numberWithOptions(decimal: true),
                decoration: const InputDecoration(
                    labelText: 'العلامة السابقة', isDense: true, border: OutlineInputBorder()),
                onChanged: (_) => setState(() {}),
              ),
            ),
            const SizedBox(width: 8),
            if (g != null)
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 6),
                child: Text('${g.letter} (${g.points.toStringAsFixed(2)})',
                    style: TextStyle(color: cs.primary, fontWeight: FontWeight.w600)),
              ),
            SizedBox(
              width: 112,
              child: TextField(
                controller: marks[c],
                keyboardType: const TextInputType.numberWithOptions(decimal: true),
                decoration: const InputDecoration(
                    labelText: 'العلامة الجديدة', isDense: true, border: OutlineInputBorder()),
                onChanged: (_) => setState(() {}),
              ),
            ),
            const SizedBox(width: 8),
          ],
        ]),
      ),
    );
  }
}

// ================= صفحة اختيار المواد وتصدير PDF =================

Future<Uint8List> renderWidgetPng(
    BuildContext context, Widget w, Size size, double pixelRatio) async {
  final key = GlobalKey();
  final overlay = Overlay.of(context);
  final entry = OverlayEntry(
    builder: (_) => Positioned(
      left: -4000,
      top: 0,
      width: size.width,
      height: size.height,
      child: RepaintBoundary(
        key: key,
        child: Directionality(
          textDirection: TextDirection.rtl,
          child: Theme(
            data: ThemeData.light(),
            child: Material(color: Colors.white, child: w),
          ),
        ),
      ),
    ),
  );
  overlay.insert(entry);
  try {
    await WidgetsBinding.instance.endOfFrame;
    await WidgetsBinding.instance.endOfFrame;
    final boundary = key.currentContext!.findRenderObject() as RenderRepaintBoundary;
    final image = await boundary.toImage(pixelRatio: pixelRatio);
    final data = await image.toByteData(format: ui.ImageByteFormat.png);
    return data!.buffer.asUint8List();
  } finally {
    entry.remove();
  }
}

class PdfBlock {
  final Student s;
  final List<String> codes;
  PdfBlock(this.s, this.codes);
}

class PickPage extends StatefulWidget {
  final Map<String, Student> students;
  final Map<String, Course> courses;
  final bool ready;
  final Map<String, List<String>> confirmed;
  final VoidCallback onChanged;
  final void Function(String action, String details) onLog;
  final Program program;
  final List<Map<String, Map<String, List<Pick>>>> plans;
  final void Function(String sid) onAssign;
  final void Function(List<String> ids) onAssignMany;
  final List<String> Function(String major) universe;
  final Map<String, Prereq> prereqs;
  const PickPage({
    super.key,
    required this.students,
    required this.courses,
    required this.ready,
    required this.confirmed,
    required this.onChanged,
    required this.onLog,
    required this.program,
    required this.plans,
    required this.onAssign,
    required this.onAssignMany,
    required this.universe,
    required this.prereqs,
  });
  @override
  State<PickPage> createState() => _PickPageState();
}

class _PickPageState extends State<PickPage> {
  String? selId;
  final Set<String> picked = {};
  bool busy = false;

  void select(String id) => setState(() {
        selId = id;
        picked
          ..clear()
          ..addAll(widget.confirmed[id] ?? const <String>[]);
      });

  void toast(String m) {
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(m)));
  }

  // تخطيط الصفحات: لكل طالب جدول مستقل، ويُقسَّم عند امتلاء الصفحة
  static const double pageAvail = 960;
  static const double headRows = 46 + 38 + 18;

  Future<void> batchConfirm() async {
    final res = await showDialog<Map<String, List<String>>>(
      context: context,
      builder: (_) => BatchConfirmDialog(
        students: widget.students.values.toList(),
        courses: widget.courses,
        prereqs: widget.prereqs,
        confirmed: widget.confirmed,
      ),
    );
    if (res == null || res.isEmpty) return;
    setState(() {
      res.forEach((id, codes) => widget.confirmed[id] = List<String>.of(codes));
    });
    widget.onChanged();
    widget.onAssignMany(res.keys.toList());
    final all = <String>{for (final v in res.values) ...v};
    widget.onLog('تأكيد جماعي',
        '${res.length} طالب | ${all.map((c) => (widget.courses[c]?.name ?? '').isEmpty ? c : widget.courses[c]!.name).join('، ')}');
    toast('تم تأكيد جداول ${res.length} طالب');
  }

  int optIdx = 0; // الخيار المختار للعرض والتصدير (0 = الأول)

  Widget optionChips(ThemeData t) => Wrap(
          spacing: 8,
          runSpacing: 4,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            Text('الخيار:', style: t.textTheme.titleSmall),
            for (var k = 0; k < 3; k++)
              ChoiceChip(
                label: Text(const ['الأول', 'الثاني', 'الثالث'][k]),
                selected: optIdx == k,
                onSelected: (_) => setState(() => optIdx = k),
              ),
          ]);

  List<SchedRow> rowsOf(String sid, String c) => scheduleRows(
      widget.program, widget.plans[optIdx][sid]?[c], c, widget.courses[c]?.name ?? '');

  double rowEst(String sid, String c) {
    final n = widget.courses[c]?.name ?? '';
    return rowsOf(sid, c).length * (n.length > 26 ? 64.0 : 42.0);
  }

  List<List<PdfBlock>> paginate(List<MapEntry<Student, List<String>>> items) {
    final pages = <List<PdfBlock>>[[]];
    var used = 0.0;
    for (final e in items) {
      final codes = List<String>.of(e.value);
      while (codes.isNotEmpty) {
        if (used + headRows + rowEst(e.key.id, codes.first) > pageAvail && pages.last.isNotEmpty) {
          pages.add([]);
          used = 0;
        }
        final take = <String>[];
        var h = headRows;
        while (codes.isNotEmpty && used + h + rowEst(e.key.id, codes.first) <= pageAvail) {
          h += rowEst(e.key.id, codes.first);
          take.add(codes.removeAt(0));
        }
        if (take.isEmpty) {
          h += rowEst(e.key.id, codes.first);
          take.add(codes.removeAt(0));
        }
        pages.last.add(PdfBlock(e.key, take));
        used += h;
      }
    }
    return pages;
  }

  Widget pdfBlock(PdfBlock b) {
    const black = Colors.black;
    const line = BorderSide(color: Colors.black87, width: 1);
    TextStyle ts({bool bold = false, double size = 13}) => TextStyle(
        color: black, fontSize: size, fontWeight: bold ? FontWeight.w700 : FontWeight.w400);
    const total = 698.0;
    const wCode = 96.0, wName = 220.0, wGrp = 50.0, wDay = 141.0;

    Widget cell(double w, Widget child, {Color? bg, double minH = 40}) => Container(
          width: w,
          constraints: BoxConstraints(minHeight: minH),
          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 8),
          alignment: Alignment.center,
          decoration: BoxDecoration(color: bg, border: const Border(left: line, bottom: line)),
          child: child,
        );
    Widget txt(String t, {bool bold = false, double size = 13}) =>
        Text(t, textAlign: TextAlign.center, style: ts(bold: bold, size: size));
    const head = Color(0xFFF1F4F3);

    return Container(
      width: total + 1,
      decoration: const BoxDecoration(border: Border(top: line, right: line)),
      child: Column(children: [
        IntrinsicHeight(
          child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            cell(
              384,
              Row(mainAxisAlignment: MainAxisAlignment.center, children: [
                Flexible(child: Text(b.s.name, style: ts(bold: true, size: 15))),
                const SizedBox(width: 18),
                Text(b.s.id, style: ts(size: 15)),
              ]),
              minH: 46,
            ),
            cell(
              total - 384,
              Align(
                alignment: AlignmentDirectional.centerStart,
                child: Text('المرشد الأكاديمي:', style: ts()),
              ),
              minH: 46,
            ),
          ]),
        ),
        IntrinsicHeight(
          child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            cell(wCode, txt('الرمز', bold: true), bg: head, minH: 38),
            cell(wName, txt('اسم المقرر', bold: true), bg: head, minH: 38),
            cell(wGrp, txt('فئة', bold: true), bg: head, minH: 38),
            cell(wGrp, txt('زمرة', bold: true), bg: head, minH: 38),
            cell(wDay * 2, txt('اليوم و الوقت', bold: true), bg: head, minH: 38),
          ]),
        ),
        for (final c in b.codes)
          for (final r in rowsOf(b.s.id, c))
            IntrinsicHeight(
              child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                cell(wCode, txt(c), minH: 42),
                cell(wName, txt(widget.courses[c]?.name ?? ''), minH: 42),
                cell(wGrp, txt(r.cat), minH: 42),
                cell(wGrp, txt(r.grp), minH: 42),
                cell(wDay, txt(r.day), minH: 42),
                cell(wDay, txt(r.time), minH: 42),
              ]),
            ),
      ]),
    );
  }

  Widget pdfPage(List<PdfBlock> blocks, int pageNo, int pages) {
    return Container(
      width: 794,
      height: 1123,
      color: Colors.white,
      padding: const EdgeInsets.all(48),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        for (final b in blocks) ...[
          pdfBlock(b),
          const SizedBox(height: 18),
        ],
        const Spacer(),
        if (pages > 1)
          Align(
            alignment: Alignment.center,
            child: Text('صفحة ${pageNo + 1} من $pages',
                style: const TextStyle(color: Colors.black54, fontSize: 11)),
          ),
      ]),
    );
  }

  List<MapEntry<Student, List<String>>> itemsFor(Iterable<String> ids) {
    final out = <MapEntry<Student, List<String>>>[];
    for (final id in ids) {
      final st = widget.students[id];
      final codes = widget.confirmed[id];
      if (st == null || codes == null || codes.isEmpty) continue;
      out.add(MapEntry(st, codes));
    }
    return out;
  }

  Future<void> exportPdf(List<MapEntry<Student, List<String>>> items, String fileName) async {
    if (items.isEmpty) return;
    setState(() => busy = true);
    try {
      final pages = paginate(items);
      final doc = pw.Document();
      for (var i = 0; i < pages.length; i++) {
        final png = await renderWidgetPng(
            context, pdfPage(pages[i], i, pages.length), const Size(794, 1123), 2.5);
        final img = pw.MemoryImage(png);
        doc.addPage(pw.Page(
          pageFormat: PdfPageFormat.a4,
          margin: pw.EdgeInsets.zero,
          build: (pw.Context c) => pw.SizedBox(
            width: PdfPageFormat.a4.width,
            height: PdfPageFormat.a4.height,
            child: pw.Image(img, fit: pw.BoxFit.fill),
          ),
        ));
      }
      final bytes = await doc.save();
      final path = await FilePicker.platform.saveFile(
        dialogTitle: 'حفظ ملف PDF',
        fileName: fileName,
        type: FileType.custom,
        allowedExtensions: ['pdf'],
      );
      if (path == null) return;
      final out = path.toLowerCase().endsWith('.pdf') ? path : '$path.pdf';
      await File(out).writeAsBytes(bytes);
      widget.onLog('تصدير PDF', '${items.length} طالب (الخيار ${optIdx + 1}) → $out');
      if (mounted) toast('تم حفظ الملف: $out');
    } catch (e) {
      if (mounted) toast('تعذر إنشاء ملف PDF: $e');
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Widget schedulePreview(Student s, List<String> codes, ThemeData t) {
    final cs = t.colorScheme;
    if (widget.program.isEmpty) {
      return Padding(
        padding: const EdgeInsets.only(top: 10),
        child: Text(
            'لتعبئة الفئة والزمرة واليوم والوقت تلقائيًا ارفع البرنامج الدراسي من تبويب «البرنامج الدراسي».',
            style: t.textTheme.bodySmall?.copyWith(color: cs.outline)),
      );
    }
    final tiles = <Widget>[];
    for (final c in codes) {
      final problem = scheduleProblem(widget.program, widget.plans[optIdx][s.id]?[c], c);
      final rows = rowsOf(s.id, c);
      final nm = (widget.courses[c]?.name ?? '').isEmpty ? c : widget.courses[c]!.name;
      tiles.add(ListTile(
        dense: true,
        title: Text('$c  •  $nm'),
        subtitle: problem != null
            ? Text(problem, style: TextStyle(color: cs.error))
            : Text([
                for (final r in rows)
                  [
                    if (r.cat.isNotEmpty) 'فئة ${r.cat}',
                    if (r.grp.isNotEmpty) 'زمرة ${r.grp}',
                    '${r.day} ${r.time}',
                  ].join(' • ')
              ].join('\n')),
      ));
    }
    return Padding(
      padding: const EdgeInsets.only(top: 12),
      child: Card(
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 8),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 4, 16, 4),
              child: Text('الفئات والأوقات الموزَّعة', style: t.textTheme.titleSmall),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 6),
              child: optionChips(t),
            ),
            ...tiles,
          ]),
        ),
      ),
    );
  }

  Future<void> exportDocx(List<MapEntry<Student, List<String>>> items, String fileName) async {
    if (items.isEmpty) return;
    setState(() => busy = true);
    try {
      final bytes = buildDocx(items, widget.courses, (st, c) => rowsOf(st.id, c));
      final path = await FilePicker.platform.saveFile(
        dialogTitle: 'حفظ ملف Word',
        fileName: fileName,
        type: FileType.custom,
        allowedExtensions: ['docx'],
      );
      if (path == null) return;
      final out = path.toLowerCase().endsWith('.docx') ? path : '$path.docx';
      await File(out).writeAsBytes(bytes);
      widget.onLog('تصدير Word', '${items.length} طالب (الخيار ${optIdx + 1}) → $out');
      if (mounted) toast('تم حفظ الملف: $out');
    } catch (e) {
      if (mounted) toast('تعذر إنشاء ملف Word: $e');
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    if (!widget.ready) return needImageView();
    final t = Theme.of(context);
    final cs = t.colorScheme;
    final s = selId == null ? null : widget.students[selId];
    final remAll = s == null ? <String>[] : (s.rem.toList()..sort());
    // المقررات التي لم يستوفِ الطالب متطلباتها السابقة لا تُعرض للاختيار
    final blocked = <String, String>{};
    if (s != null) {
      for (final c in remAll) {
        final why = prereqBlock(widget.prereqs, s, c, widget.courses);
        if (why != null) blocked[c] = why;
      }
    }
    final rem = remAll.where((c) => !blocked.containsKey(c)).toList();
    // المعدل أقل من 2: تُعرض المقررات المنجزة أيضًا مع المتبقية
    final done = (s != null && s.gpa < 2)
        ? (widget.universe(s.major).where((c) => !s.rem.contains(c)).toList()..sort())
        : <String>[];
    final chosen = [...rem, ...done].where(picked.contains).toList();
    var hrs = 0;
    for (final c in chosen) {
      hrs += widget.courses[c]?.cr ?? 0;
    }
    // الحد الأقصى للساعات: معدل أقل من 3 ← 18 ساعة، 3 فأكثر ← 21 ساعة
    final limitH = (s != null && s.gpa >= 3) ? 21 : 18;
    final conf = s == null ? null : widget.confirmed[s.id];
    final isConfirmed = conf != null &&
        conf.length == chosen.length &&
        conf.toSet().containsAll(chosen);
    final confIds = widget.confirmed.keys.where((id) => widget.students.containsKey(id)).toList();

    Widget spinner() => const SizedBox(
        width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2));

    return Align(
      alignment: Alignment.topCenter,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 940),
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            Align(
              alignment: AlignmentDirectional.centerStart,
              child: FilledButton.tonalIcon(
                onPressed: batchConfirm,
                icon: const Icon(Icons.groups_outlined),
                label: const Text('تأكيد جماعي لمجموعة طلاب'),
              ),
            ),
            const SizedBox(height: 10),
            StudentSearch(
                students: widget.students,
                selectedId: selId,
                onSelect: select,
                gradFilter: true,
                showGpa: true),
            if (s != null) ...[
              const SizedBox(height: 14),
              studentCard(t, s),
              const SizedBox(height: 10),
              Row(children: [
                Expanded(
                  child: Text(
                      'المقررات المتاحة (${rem.length}) - المختار: ${chosen.length} مقرر، $hrs من $limitH ساعة',
                      style: t.textTheme.titleSmall
                          ?.copyWith(color: hrs > limitH ? cs.error : null)),
                ),
                TextButton(
                    onPressed: () => setState(() {
                          var h = hrs;
                          var skipped = 0;
                          for (final c in rem) {
                            if (picked.contains(c)) continue;
                            final a = widget.courses[c]?.cr ?? 0;
                            if (h + a > limitH) {
                              skipped++;
                              continue;
                            }
                            picked.add(c);
                            h += a;
                          }
                          if (skipped > 0) {
                            toast('لم يُحدَّد $skipped مقرر لأن الحد الأقصى $limitH ساعة');
                          }
                        }),
                    child: const Text('تحديد الكل')),
                TextButton(
                    onPressed: () => setState(picked.clear), child: const Text('إلغاء التحديد')),
              ]),
              Padding(
                padding: const EdgeInsets.only(bottom: 6),
                child: Text(
                    'الحد الأقصى للساعات $limitH (${s.gpa >= 3 ? 'المعدل 3 فأعلى' : 'المعدل أقل من 3'})',
                    style: t.textTheme.bodySmall?.copyWith(color: cs.outline)),
              ),
              if (rem.isEmpty)
                const Padding(
                    padding: EdgeInsets.all(12),
                    child: Text('لا توجد مقررات متبقية لهذا الطالب.')),
              Card(
                child: Column(children: [
                  for (final c in rem)
                    CheckboxListTile(
                      value: picked.contains(c),
                      onChanged: (v) => setState(() {
                        if (v == true) {
                          final a = widget.courses[c]?.cr ?? 0;
                          if (hrs + a > limitH) {
                            toast('لا يمكن تجاوز $limitH ساعة (المختار الآن $hrs ساعة)');
                            return;
                          }
                          picked.add(c);
                        } else {
                          picked.remove(c);
                        }
                      }),
                      title: Text(
                          (widget.courses[c]?.name ?? '').isEmpty
                              ? c
                              : widget.courses[c]!.name,
                          style: courseColor(c) == null ? null : TextStyle(color: courseColor(c))),
                      subtitle: Text('$c  •  ${widget.courses[c]?.cr ?? 0} ساعات',
                          style: TextStyle(color: cs.outline)),
                      controlAffinity: ListTileControlAffinity.leading,
                      dense: true,
                    ),
                ]),
              ),
              if (done.isNotEmpty) ...[
                const SizedBox(height: 14),
                Text(
                    'المقررات المنجزة (${done.length}) - تظهر لأن المعدل أقل من 2، ويمكنك اختيار منها أيضًا',
                    style: t.textTheme.titleSmall),
                const SizedBox(height: 6),
              Card(
                child: Column(children: [
                  for (final c in done)
                    CheckboxListTile(
                      value: picked.contains(c),
                      onChanged: (v) => setState(() {
                        if (v == true) {
                          final a = widget.courses[c]?.cr ?? 0;
                          if (hrs + a > limitH) {
                            toast('لا يمكن تجاوز $limitH ساعة (المختار الآن $hrs ساعة)');
                            return;
                          }
                          picked.add(c);
                        } else {
                          picked.remove(c);
                        }
                      }),
                      title: Text(
                          (widget.courses[c]?.name ?? '').isEmpty
                              ? c
                              : widget.courses[c]!.name,
                          style: courseColor(c) == null ? null : TextStyle(color: courseColor(c))),
                      subtitle: Text('$c  •  ${widget.courses[c]?.cr ?? 0} ساعات',
                          style: TextStyle(color: cs.outline)),
                      controlAffinity: ListTileControlAffinity.leading,
                      dense: true,
                    ),
                ]),
              ),
              ],
              if (blocked.isNotEmpty) ...[
                const SizedBox(height: 14),
                Card(
                  child: ExpansionTile(
                    leading: Icon(Icons.lock_outline, color: cs.error),
                    title: Text('مقررات متبقية غير متاحة حاليًا (${blocked.length})'),
                    subtitle: const Text('لم تُستوفَ متطلباتها السابقة'),
                    children: [
                      for (final e in blocked.entries)
                        ListTile(
                          dense: true,
                          title: Text((widget.courses[e.key]?.name ?? '').isEmpty
                              ? e.key
                              : widget.courses[e.key]!.name),
                          subtitle: Text('${e.key}\n${e.value}',
                              style: TextStyle(color: cs.error)),
                        ),
                    ],
                  ),
                ),
              ],
              const SizedBox(height: 12),
              Wrap(spacing: 10, runSpacing: 8, crossAxisAlignment: WrapCrossAlignment.center, children: [
                if (!isConfirmed)
                  FilledButton.icon(
                    onPressed: (chosen.isEmpty || hrs > limitH)
                        ? null
                        : () {
                            setState(() => widget.confirmed[s.id] = List<String>.of(chosen));
                            widget.onChanged();
                            widget.onAssign(s.id);
                            widget.onLog('تأكيد مواد طالب',
                                '${s.id} ${s.name}: ${chosen.map((c) => (widget.courses[c]?.name ?? '').isNotEmpty ? widget.courses[c]!.name : c).join('، ')}');
                          },
                    icon: const Icon(Icons.check_circle_outline),
                    label: Text(conf != null ? 'تحديث التأكيد' : 'تأكيد المواد'),
                  )
                else ...[
                  Chip(
                    avatar: Icon(Icons.check_circle, color: cs.primary),
                    label: const Text('تم تأكيد المواد'),
                  ),
                  TextButton(
                      onPressed: () {
                        setState(() => widget.confirmed.remove(s.id));
                        widget.onChanged();
                        widget.onAssign(s.id);
                        widget.onLog('إلغاء تأكيد مواد', '${s.id} ${s.name}');
                      },
                      child: const Text('إلغاء التأكيد')),
                ],
                FilledButton.tonalIcon(
                  onPressed: (!isConfirmed || busy)
                      ? null
                      : () => exportPdf(itemsFor([s.id]), 'courses-${s.id}-opt${optIdx + 1}.pdf'),
                  icon: busy ? spinner() : const Icon(Icons.picture_as_pdf),
                  label: const Text('تصدير PDF لهذا الطالب'),
                ),
                FilledButton.tonalIcon(
                  onPressed: (!isConfirmed || busy)
                      ? null
                      : () => exportDocx(itemsFor([s.id]), 'courses-${s.id}-opt${optIdx + 1}.docx'),
                  icon: busy ? spinner() : const Icon(Icons.description),
                  label: const Text('تصدير Word لهذا الطالب'),
                ),
              ]),
              const SizedBox(height: 6),
              Text(
                  'أكّد المواد أولًا ثم صدّر. يحتوي الملف على جدول لكل طالب (الاسم والرقم الجامعي والمقررات)، وتبقى خانات المرشد الأكاديمي والفئة والزمرة واليوم والوقت فارغة لتعبئتها بعد الطباعة.',
                  style: t.textTheme.bodySmall?.copyWith(color: cs.outline)),
              if (isConfirmed) schedulePreview(s, conf!, t),
            ],
            if (confIds.isNotEmpty) ...[
              const SizedBox(height: 18),
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(14),
                  child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                    Text('الطلاب المؤكدة موادهم (${confIds.length})',
                        style: t.textTheme.titleSmall),
                    const SizedBox(height: 6),
                    for (final id in confIds)
                      ListTile(
                        dense: true,
                        contentPadding: EdgeInsets.zero,
                        leading: Text(id, style: const TextStyle(fontWeight: FontWeight.w600)),
                        title: nameWithGpa(widget.students[id]!),
                        subtitle: Text('${widget.confirmed[id]!.length} مقرر'),
                        onTap: () => select(id),
                        trailing: IconButton(
                          tooltip: 'إزالة',
                          icon: const Icon(Icons.close),
                          onPressed: () {
                            setState(() => widget.confirmed.remove(id));
                            widget.onChanged();
                            widget.onAssign(id);
                            widget.onLog('إلغاء تأكيد مواد', '$id ${widget.students[id]?.name ?? ''}');
                          },
                        ),
                      ),
                    const SizedBox(height: 8),
                    optionChips(t),
                    const SizedBox(height: 4),
                    Text(
                        'الخيار المحدد هو الذي يُصدَّر في ملفات PDF وWord (لهذا الطالب أو لكل المؤكدين).',
                        style: t.textTheme.bodySmall?.copyWith(color: cs.outline)),
                    const SizedBox(height: 8),
                    Wrap(spacing: 10, runSpacing: 8, children: [
                      FilledButton.icon(
                        onPressed: busy
                            ? null
                            : () => exportPdf(itemsFor(confIds), 'courses-all-opt${optIdx + 1}.pdf'),
                        icon: busy ? spinner() : const Icon(Icons.picture_as_pdf),
                        label: Text('تصدير PDF لكل الطلاب المؤكدين (${confIds.length})'),
                      ),
                      FilledButton.icon(
                        onPressed: busy
                            ? null
                            : () => exportDocx(itemsFor(confIds), 'courses-all-opt${optIdx + 1}.docx'),
                        icon: busy ? spinner() : const Icon(Icons.description),
                        label: Text('تصدير Word لكل الطلاب المؤكدين (${confIds.length})'),
                      ),
                    ]),
                  ]),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

// ================= التأكيد الجماعي =================

class _BatchPlan {
  final Student s;
  final List<String> take;
  final List<String> notes;
  final int hours;
  _BatchPlan(this.s, this.take, this.notes, this.hours);
}

class BatchConfirmDialog extends StatefulWidget {
  final List<Student> students;
  final Map<String, Course> courses;
  final Map<String, Prereq> prereqs;
  final Map<String, List<String>> confirmed;
  const BatchConfirmDialog({
    super.key,
    required this.students,
    required this.courses,
    required this.prereqs,
    required this.confirmed,
  });
  @override
  State<BatchConfirmDialog> createState() => _BatchConfirmDialogState();
}

class _BatchConfirmDialogState extends State<BatchConfirmDialog> {
  int step = 0;
  int? year;
  String? major;
  bool lowOnly = false;
  final Set<String> sel = {};
  final List<String> order = [];
  List<_BatchPlan> plans = [];

  String nm(String c) =>
      (widget.courses[c]?.name ?? '').isEmpty ? c : widget.courses[c]!.name;
  int cr(String c) => widget.courses[c]?.cr ?? 0;
  int limitOf(Student s) => s.gpa >= 3 ? 21 : 18;
  bool eligible(Student s, String c) =>
      s.rem.contains(c) && prereqBlock(widget.prereqs, s, c, widget.courses) == null;

  List<Student> get filtered {
    final l = widget.students.where((s) {
      if (year != null && s.year != year) return false;
      if (major != null && s.major != major) return false;
      if (lowOnly && s.gpa >= 2) return false;
      return true;
    }).toList()
      ..sort((a, b) => a.name.compareTo(b.name));
    return l;
  }

  List<Student> get chosenStudents =>
      widget.students.where((s) => sel.contains(s.id)).toList();

  Map<String, int> get candidates {
    final m = <String, int>{};
    for (final s in chosenStudents) {
      for (final c in s.rem) {
        if (eligible(s, c)) m[c] = (m[c] ?? 0) + 1;
      }
    }
    return m;
  }

  void buildPlans() {
    final out = <_BatchPlan>[];
    for (final s in chosenStudents) {
      final take = <String>[];
      final notes = <String>[];
      var h = 0;
      final lim = limitOf(s);
      for (final c in order) {
        if (!s.rem.contains(c)) {
          notes.add('${nm(c)}: ليس ضمن المتبقي (منجز أو خارج الخطة)');
          continue;
        }
        final why = prereqBlock(widget.prereqs, s, c, widget.courses);
        if (why != null) {
          notes.add('${nm(c)}: $why');
          continue;
        }
        if (h + cr(c) > lim) {
          notes.add('${nm(c)}: يتجاوز حد $lim ساعة');
          continue;
        }
        take.add(c);
        h += cr(c);
      }
      out.add(_BatchPlan(s, take, notes, h));
    }
    plans = out;
  }

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    final cs = t.colorScheme;
    final list = filtered;
    final years = (widget.students.map((s) => s.year).toSet().toList()..sort());
    final majors = (widget.students.map((s) => s.major).toSet().toList()..sort());
    Widget body;
    List<Widget> actions;
    String title;
    if (step == 0) {
      title = 'تأكيد جماعي - 1/3: اختر الطلاب';
      body = Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Wrap(spacing: 10, runSpacing: 6, crossAxisAlignment: WrapCrossAlignment.center, children: [
          DropdownButton<int?>(
            value: year,
            hint: const Text('السنة'),
            items: [
              const DropdownMenuItem<int?>(value: null, child: Text('كل السنوات')),
              for (final y in years) DropdownMenuItem<int?>(value: y, child: Text('السنة $y')),
            ],
            onChanged: (v) => setState(() => year = v),
          ),
          DropdownButton<String?>(
            value: major,
            hint: const Text('الاختصاص'),
            items: [
              const DropdownMenuItem<String?>(value: null, child: Text('كل الاختصاصات')),
              for (final m in majors)
                DropdownMenuItem<String?>(value: m, child: Text(m.isEmpty ? '—' : m)),
            ],
            onChanged: (v) => setState(() => major = v),
          ),
          FilterChip(
            label: const Text('المعدل أقل من 2'),
            selected: lowOnly,
            onSelected: (v) => setState(() => lowOnly = v),
          ),
        ]),
        Row(children: [
          TextButton(
              onPressed: () => setState(() => sel.addAll(list.map((s) => s.id))),
              child: Text('تحديد المعروضين (${list.length})')),
          TextButton(onPressed: () => setState(sel.clear), child: const Text('إلغاء التحديد')),
          const Spacer(),
          Text('المحدد: ${sel.length}'),
        ]),
        const Divider(height: 1),
        Expanded(
          child: ListView(children: [
            for (final s in list)
              CheckboxListTile(
                dense: true,
                value: sel.contains(s.id),
                onChanged: (v) => setState(() {
                  if (v == true) {
                    sel.add(s.id);
                  } else {
                    sel.remove(s.id);
                  }
                }),
                title: nameWithGpa(s),
                subtitle: Text(
                    '${s.id} • سنة ${s.year}${widget.confirmed.containsKey(s.id) ? ' • مؤكد سابقًا (سيُحدَّث)' : ''}'),
                controlAffinity: ListTileControlAffinity.leading,
              ),
          ]),
        ),
      ]);
      actions = [
        TextButton(onPressed: () => Navigator.pop(context), child: const Text('إلغاء')),
        FilledButton(
            onPressed: sel.isEmpty ? null : () => setState(() => step = 1),
            child: const Text('التالي')),
      ];
    } else if (step == 1) {
      title = 'تأكيد جماعي - 2/3: اختر المقررات';
      final cand = candidates;
      final codes = cand.keys.toList()
        ..sort((a, b) {
          final c = cand[b]!.compareTo(cand[a]!);
          return c != 0 ? c : a.compareTo(b);
        });
      var h = 0;
      for (final c in order) {
        h += cr(c);
      }
      body = Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Text(
            'المقررات المتاحة لطلاب المجموعة (${sel.length} طالب). المختار: ${order.length} مقرر، $h ساعة. المقرر الذي لا ينطبق على طالب يُتخطى له، وحد الساعات (18 أو 21) يُراعى لكل طالب.',
            style: t.textTheme.bodySmall?.copyWith(color: cs.outline)),
        const SizedBox(height: 6),
        Expanded(
          child: ListView(children: [
            for (final c in codes)
              CheckboxListTile(
                dense: true,
                value: order.contains(c),
                onChanged: (v) => setState(() {
                  if (v == true) {
                    order.add(c);
                  } else {
                    order.remove(c);
                  }
                }),
                title: Text(nm(c),
                    style: courseColor(c) == null ? null : TextStyle(color: courseColor(c))),
                subtitle: Text('$c • ${cr(c)} ساعات • ينطبق على ${cand[c]} من ${sel.length}'),
                controlAffinity: ListTileControlAffinity.leading,
              ),
            if (codes.isEmpty)
              const Padding(
                  padding: EdgeInsets.all(16),
                  child: Text('لا توجد مقررات متاحة لهؤلاء الطلاب.')),
          ]),
        ),
      ]);
      actions = [
        TextButton(onPressed: () => setState(() => step = 0), child: const Text('رجوع')),
        FilledButton(
            onPressed: order.isEmpty
                ? null
                : () => setState(() {
                      buildPlans();
                      step = 2;
                    }),
            child: const Text('معاينة')),
      ];
    } else {
      title = 'تأكيد جماعي - 3/3: التقرير';
      final ok = plans.where((p) => p.take.isNotEmpty).toList();
      body = Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Text('سيُثبَّت جدول ${ok.length} من ${plans.length} طالب. راجع ما تُخطّي ثم أكّد.',
            style: t.textTheme.titleSmall),
        const SizedBox(height: 6),
        Expanded(
          child: ListView(children: [
            for (final p in plans)
              Card(
                child: ExpansionTile(
                  initiallyExpanded: p.notes.isNotEmpty || p.take.isEmpty,
                  title: Text(p.s.name),
                  subtitle: Text(p.take.isEmpty
                      ? 'لن يُثبَّت له شيء'
                      : 'سيُثبَّت ${p.take.length} مقرر (${p.hours} ساعة)${widget.confirmed.containsKey(p.s.id) ? ' • يستبدل التأكيد السابق' : ''}'),
                  children: [
                    for (final c in p.take)
                      ListTile(dense: true, leading: const Icon(Icons.check, size: 18), title: Text(nm(c))),
                    for (final n in p.notes)
                      ListTile(
                          dense: true,
                          leading: Icon(Icons.block, size: 18, color: cs.error),
                          title: Text(n, style: TextStyle(color: cs.error))),
                  ],
                ),
              ),
          ]),
        ),
      ]);
      actions = [
        TextButton(onPressed: () => setState(() => step = 1), child: const Text('رجوع')),
        FilledButton(
            onPressed: ok.isEmpty
                ? null
                : () => Navigator.pop(context, <String, List<String>>{
                      for (final p in ok) p.s.id: p.take,
                    }),
            child: Text('تأكيد الكل (${ok.length} طالب)')),
      ];
    }
    return AlertDialog(
      title: Text(title),
      content: SizedBox(width: 760, height: 520, child: body),
      actions: actions,
    );
  }
}

// ================= صفحة البرنامج الدراسي =================

class ProgramPage extends StatefulWidget {
  final Program program;
  final String fileName;
  final bool busy;
  final String? error;
  final VoidCallback onUpload;
  final int catLimit, grpLimit;
  final void Function(int cat, int grp) onLimits;
  final int prereqCount;
  final String prereqName;
  final String? prereqError;
  final VoidCallback onUploadPrereq;
  const ProgramPage({
    super.key,
    required this.program,
    required this.fileName,
    required this.busy,
    required this.error,
    required this.onUpload,
    required this.catLimit,
    required this.grpLimit,
    required this.onLimits,
    required this.prereqCount,
    required this.prereqName,
    required this.prereqError,
    required this.onUploadPrereq,
  });
  @override
  State<ProgramPage> createState() => _ProgramPageState();
}

class _ProgramPageState extends State<ProgramPage> {
  final qC = TextEditingController();
  late final TextEditingController catC = TextEditingController(text: '${widget.catLimit}');
  late final TextEditingController grpC = TextEditingController(text: '${widget.grpLimit}');

  @override
  void dispose() {
    qC.dispose();
    catC.dispose();
    grpC.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    final cs = t.colorScheme;
    final p = widget.program;
    final q = qC.text.trim().toLowerCase();
    final codes = p.byCode.keys.where((c) {
      if (q.isEmpty) return true;
      final n = p.byCode[c]!.first.name.toLowerCase();
      return c.toLowerCase().contains(q) || n.contains(q);
    }).toList()
      ..sort();
    return Align(
      alignment: Alignment.topCenter,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 860),
        child: ListView(padding: const EdgeInsets.all(16), children: [
          Card(
            child: Padding(
              padding: const EdgeInsets.all(18),
              child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                Text('البرنامج الدراسي للفصل', style: t.textTheme.titleMedium),
                const SizedBox(height: 6),
                Text(
                    'ارفع ملف الإكسل الذي فيه ورقة «prog» (رمز المقرر، الفئة، الزمرة، السعة، اليوم، وقت من، وقت الى). '
                    'عند تأكيد مواد طالب يوزّع البرنامج فئاته وزمره تلقائيًا بلا تعارض زمني، ويملأ الجدول بالأيام والأوقات.',
                    style: t.textTheme.bodySmall?.copyWith(color: cs.outline)),
                const SizedBox(height: 12),
                Wrap(spacing: 12, runSpacing: 8, crossAxisAlignment: WrapCrossAlignment.center, children: [
                  FilledButton.icon(
                    onPressed: widget.busy ? null : widget.onUpload,
                    icon: widget.busy
                        ? const SizedBox(
                            width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))
                        : const Icon(Icons.event_note),
                    label: Text(p.isEmpty ? 'رفع البرنامج الدراسي' : 'استبدال البرنامج الدراسي'),
                  ),
                  if (!p.isEmpty)
                    Text('${widget.fileName}  •  ${p.byCode.length} مقرر  •  ${p.sectionCount} فئة/زمرة'),
                ]),
                if (widget.error != null)
                  Padding(
                    padding: const EdgeInsets.only(top: 10),
                    child: Text(widget.error!, style: TextStyle(color: cs.error)),
                  ),
                const Divider(height: 28),
                Text('الحد الأعلى للتسجيل', style: t.textTheme.titleSmall),
                const SizedBox(height: 4),
                Text(
                    'عند وصول الفئة أو الزمرة إلى الحد يُنقل الطالب إلى فئة أو زمرة أخرى. وإذا كانت سعة الفئة أو الزمرة في الملف أقل من الحد فتُعتمد السعة.',
                    style: t.textTheme.bodySmall?.copyWith(color: cs.outline)),
                const SizedBox(height: 10),
                Wrap(spacing: 12, runSpacing: 8, crossAxisAlignment: WrapCrossAlignment.center, children: [
                  SizedBox(
                      width: 140,
                      child: TextField(
                          controller: catC,
                          keyboardType: TextInputType.number,
                          decoration: const InputDecoration(
                              labelText: 'حد الفئة', border: OutlineInputBorder(), isDense: true))),
                  SizedBox(
                      width: 140,
                      child: TextField(
                          controller: grpC,
                          keyboardType: TextInputType.number,
                          decoration: const InputDecoration(
                              labelText: 'حد الزمرة', border: OutlineInputBorder(), isDense: true))),
                  FilledButton.tonal(
                    onPressed: () {
                      final c = int.tryParse(catC.text.trim()), g = int.tryParse(grpC.text.trim());
                      if (c == null || g == null || c <= 0 || g <= 0) {
                        ScaffoldMessenger.of(context)
                            .showSnackBar(const SnackBar(content: Text('أدخل رقمين صحيحين أكبر من صفر')));
                        return;
                      }
                      widget.onLimits(c, g);
                    },
                    child: const Text('حفظ الحدود'),
                  ),
                ]),
              ]),
            ),
          ),
          const SizedBox(height: 12),
          Card(
            child: Padding(
              padding: const EdgeInsets.all(18),
              child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                Text('المقررات ومتطلباتها السابقة', style: t.textTheme.titleMedium),
                const SizedBox(height: 6),
                Text(
                    'ارفع ملف الإكسل الذي فيه (رمز المقرر، نوع المتطلب، رموز المقررات السابقة، الحد الأدنى للساعات). '
                    'في صفحة تجهيز الجدول تظهر للطالب فقط المقررات التي أتمّ متطلباتها السابقة وبلغ الحد الأدنى من الساعات (المنجزة + المسجلة).',
                    style: t.textTheme.bodySmall?.copyWith(color: cs.outline)),
                const SizedBox(height: 12),
                Wrap(spacing: 12, runSpacing: 8, crossAxisAlignment: WrapCrossAlignment.center, children: [
                  FilledButton.icon(
                    onPressed: widget.busy ? null : widget.onUploadPrereq,
                    icon: const Icon(Icons.account_tree_outlined),
                    label: Text(widget.prereqCount == 0 ? 'رفع المتطلبات السابقة' : 'استبدال المتطلبات السابقة'),
                  ),
                  if (widget.prereqCount > 0)
                    Text('${widget.prereqName}  •  ${widget.prereqCount} مقرر'),
                ]),
                if (widget.prereqError != null)
                  Padding(
                    padding: const EdgeInsets.only(top: 10),
                    child: Text(widget.prereqError!, style: TextStyle(color: cs.error)),
                  ),
              ]),
            ),
          ),
          if (!p.isEmpty) ...[
            const SizedBox(height: 12),
            TextField(
              controller: qC,
              onChanged: (_) => setState(() {}),
              decoration: const InputDecoration(
                  prefixIcon: Icon(Icons.search),
                  hintText: 'ابحث برمز المقرر أو اسمه',
                  border: OutlineInputBorder(),
                  isDense: true),
            ),
            const SizedBox(height: 8),
            for (final c in codes)
              Card(
                child: ExpansionTile(
                  title: Text('$c  •  ${p.byCode[c]!.first.name}'),
                  subtitle: Text(
                      'فئات: ${p.byCode[c]!.where((x) => x.kind == 'C').length}  •  زمر: ${p.byCode[c]!.where((x) => x.kind == 'G').length}'),
                  children: [
                    for (final x in p.byCode[c]!)
                      ListTile(
                        dense: true,
                        title: Text(x.kind == 'C'
                            ? 'فئة ${x.num}'
                            : (x.num > 0 ? 'زمرة ${x.num}' : 'حصة')),
                        subtitle: Text(
                            '${x.sessions.map((e) => '${e.dayName} ${e.time}').join('  +  ')}'
                            '${x.teacher.isEmpty ? '' : '\nالمدرس: ${x.teacher}'}'),
                        trailing: Text(x.cap > 0 ? 'السعة ${x.cap}' : ''),
                      ),
                  ],
                ),
              ),
          ],
        ]),
      ),
    );
  }
}

// ================= صفحة الأرشيف =================

class ArchivePage extends StatefulWidget {
  final List<ArchiveFile> files;
  final int? activeId;
  final String? error;
  final VoidCallback onAdd;
  final ValueChanged<int> onActivate;
  final ValueChanged<int> onDelete;
  final DateTime? unlockedUntil;
  final VoidCallback onLock;
  final VoidCallback onShowLog;
  final ValueChanged<int> onExport;
  final VoidCallback onExportAll;
  final VoidCallback onImport;
  const ArchivePage({
    super.key,
    required this.unlockedUntil,
    required this.onLock,
    required this.onShowLog,
    required this.onExport,
    required this.onExportAll,
    required this.onImport,
    required this.files,
    required this.activeId,
    required this.error,
    required this.onAdd,
    required this.onActivate,
    required this.onDelete,
  });
  @override
  State<ArchivePage> createState() => _ArchivePageState();
}

class _ArchivePageState extends State<ArchivePage> {
  int? confirmId;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    final cs = t.colorScheme;
    return Align(
      alignment: Alignment.topCenter,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 840),
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            Row(children: [
              Expanded(child: Text('أرشيف الملفات', style: t.textTheme.titleLarge)),
              FilledButton.icon(
                  onPressed: widget.onAdd,
                  icon: const Icon(Icons.add),
                  label: const Text('إضافة ملف جديد')),
            ]),
            const SizedBox(height: 6),
            Wrap(crossAxisAlignment: WrapCrossAlignment.center, spacing: 8, children: [
              if (widget.unlockedUntil != null)
                Text(
                    'الأرشيف مفتوح حتى ${widget.unlockedUntil!.hour.toString().padLeft(2, '0')}:${widget.unlockedUntil!.minute.toString().padLeft(2, '0')}',
                    style: TextStyle(color: cs.primary)),
              TextButton.icon(
                  onPressed: widget.onLock,
                  icon: const Icon(Icons.lock_outline, size: 18),
                  label: const Text('قفل الآن')),
              TextButton.icon(
                  onPressed: widget.onShowLog,
                  icon: const Icon(Icons.history, size: 18),
                  label: const Text('سجل العمليات')),
              TextButton.icon(
                  onPressed: widget.onExportAll,
                  icon: const Icon(Icons.inventory_2_outlined, size: 18),
                  label: const Text('تصدير نسخة كاملة من الأرشيف')),
              TextButton.icon(
                  onPressed: widget.onImport,
                  icon: const Icon(Icons.file_open_outlined, size: 18),
                  label: const Text('استيراد نسخة مشفّرة')),
            ]),
            Text(
                'تُحفظ الملفات المرفوعة في قاعدة بيانات SQLite على جهازك، فلا تحتاج لرفعها في كل مرة. فعّل أي ملف ليصبح هو المعروض في كل الصفحات.',
                style: TextStyle(color: cs.outline)),
            if (widget.error != null)
              Padding(
                padding: const EdgeInsets.only(top: 10),
                child: Text(widget.error!, style: TextStyle(color: cs.error)),
              ),
            const SizedBox(height: 12),
            if (widget.files.isEmpty)
              const Padding(
                  padding: EdgeInsets.all(24),
                  child: Center(child: Text('لا توجد ملفات في الأرشيف بعد.'))),
            for (final f in widget.files)
              Card(
                color: f.active ? cs.primaryContainer : null,
                child: ListTile(
                  leading: Icon(f.active ? Icons.check_circle : Icons.description_outlined,
                      color: f.active ? cs.primary : cs.outline),
                  title: Text(f.name),
                  subtitle: Text(
                      'أضيف: ${f.addedAt.substring(0, 16).replaceFirst('T', ' ')}  •  ${f.count} طالب'),
                  trailing: Row(mainAxisSize: MainAxisSize.min, children: [
                    if (f.active)
                      const Chip(label: Text('نشط'))
                    else
                      FilledButton.tonal(
                          onPressed: () => widget.onActivate(f.id),
                          child: const Text('تنشيط')),
                    IconButton(
                        tooltip: 'تصدير نسخة مشفّرة',
                        icon: const Icon(Icons.lock_outline),
                        onPressed: () => widget.onExport(f.id)),
                    const SizedBox(width: 4),
                    confirmId == f.id
                        ? TextButton(
                            style: TextButton.styleFrom(foregroundColor: cs.error),
                            onPressed: () {
                              setState(() => confirmId = null);
                              widget.onDelete(f.id);
                            },
                            child: const Text('تأكيد الحذف'))
                        : IconButton(
                            tooltip: 'حذف من الأرشيف',
                            icon: const Icon(Icons.delete_outline),
                            onPressed: () => setState(() => confirmId = f.id)),
                  ]),
                ),
              ),
          ],
        ),
      ),
    );
  }
}
