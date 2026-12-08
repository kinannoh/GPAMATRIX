import 'dart:io';

import 'package:excel/excel.dart' hide Border, BorderStyle;
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

void main() => runApp(const App());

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
      title: 'مصفوفة المتبقي',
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

class _HomeState extends State<Home> {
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

  final ScrollController vA = ScrollController();
  final ScrollController vB = ScrollController();
  final ScrollController hC = ScrollController();
  bool syncing = false;

  static const double nameW = 230, rowH = 32, headH = 100, hoursH = 24, ccW = 34;
  static const List<double> infoW = [100, 56, 62, 66, 66, 84, 66];
  static const List<String> infoH = [
    'الرقم الجامعي', 'السنة', 'المعدل', 'المنجزة', 'المسجلة', 'الحالة', 'المتبقي'
  ];

  @override
  void initState() {
    super.initState();
    vA.addListener(() => _sync(vA, vB));
    vB.addListener(() => _sync(vB, vA));
  }

  void _sync(ScrollController a, ScrollController b) {
    if (syncing || !a.hasClients || !b.hasClients) return;
    if ((b.offset - a.offset).abs() < 0.5) return;
    syncing = true;
    b.jumpTo(a.offset.clamp(0.0, b.position.maxScrollExtent));
    syncing = false;
  }

  @override
  void dispose() {
    vA.dispose();
    vB.dispose();
    hC.dispose();
    super.dispose();
  }

  // ---------- قراءة الملف ----------
  String cs(Data? d) {
    final v = d?.value;
    if (v == null) return '';
    if (v is DoubleCellValue) {
      final x = v.value;
      return x == x.roundToDouble() ? x.toInt().toString() : x.toString();
    }
    if (v is TextCellValue) return v.value.toString();
    if (v is IntCellValue) return v.value.toString();
    return v.toString();
  }

  int yearNum(String s) {
    final m = RegExp(r'\d+').firstMatch(s);
    return m == null ? 1 : int.parse(m.group(0)!);
  }

  Future<void> pickFile() async {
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
      loadBytes(bytes, f.name);
    } catch (e) {
      setState(() {
        error = 'تعذرت قراءة الملف: $e';
        busy = false;
      });
    }
  }

  void loadBytes(List<int> bytes, String name) {
    final ex = Excel.decodeBytes(bytes);
    if (ex.tables.isEmpty) throw 'الملف لا يحتوي أي ورقة.';
    final rows = ex.tables.values.first.rows;
    if (rows.isEmpty) throw 'الملف فارغ.';
    final idx = <String, int>{};
    for (var i = 0; i < rows.first.length; i++) {
      idx[cs(rows.first[i]).trim().toLowerCase()] = i;
    }
    int? col(String k) => idx[k];
    final cId = col('id'), cCode = col('course num'), cName = col('الاسم');
    if (cId == null || cCode == null || cName == null) {
      throw 'لم أجد الأعمدة المطلوبة (ID وCourse Num والاسم) في الصف الأول.';
    }
    final cCn = col('المساق'), cYear = col('class rank'), cCr = col('cr');
    final cReg = col('sem reg crd'), cPass = col('cum pass crd');
    final cGpa = col('cum gpa'), cSt = col('last app oper'), cMj = col('last_major');
    String g(List<Data?> r, int? c) =>
        (c == null || c >= r.length) ? '' : cs(r[c]).trim();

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
      custom.clear();
      major = it.isNotEmpty ? it.first : majors.first;
      yearF = null;
      q = '';
      fileName = name;
      loaded = true;
      busy = false;
      error = null;
    });
  }

  // ---------- بيانات مشتقة ----------
  List<Student> inMajor() => students.values.where((s) => s.major == major).toList();

  List<String> courseCodes(List<Student> list) {
    final set = <String>{};
    for (final s in list) {
      set.addAll(s.rem);
    }
    custom.forEach((c, m) {
      if (m == major) set.add(c);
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
                  setState(() => students.remove(s!.id));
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
                setState(() {
                  Student t;
                  if (isNew) {
                    t = Student(
                        id: nid, name: nm, year: year, pass: p, reg: r, gpa: g,
                        status: status, major: mj);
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
                });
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
    final ex = Excel.createExcel();
    ex.rename('Sheet1', 'المصفوفة');
    final m = ex['المصفوفة'];
    m.appendRow([
      for (final h in [
        'الرقم الجامعي', 'الاسم', 'السنة', 'المعدل', 'الساعات المنجزة',
        'الساعات المسجلة', 'الحالة', 'عدد المتبقي'
      ])
        TextCellValue(h),
      for (final c in codes) TextCellValue(c),
    ]);
    for (final s in rows) {
      m.appendRow([
        TextCellValue(s.id),
        TextCellValue(s.name),
        IntCellValue(s.year),
        DoubleCellValue(s.gpa),
        IntCellValue(s.pass),
        IntCellValue(s.reg),
        TextCellValue(statusLabel(s.status)),
        IntCellValue(s.rem.length),
        for (final c in codes)
          s.rem.contains(c) ? TextCellValue('*') : IntCellValue(1),
      ]);
    }
    final o = ex['المتبقي'];
    o.appendRow([
      for (final h in [
        'ID', 'المساق', 'Course Num', 'الاسم', 'Class Rank', 'Cr', 'Sem Reg Crd',
        'Cum Pass Crd', 'Cum Gpa', 'LAST APP OPER', 'LAST_MAJOR'
      ])
        TextCellValue(h),
    ]);
    for (final s in all) {
      for (final c in (s.rem.toList()..sort())) {
        final k = courses[c] ?? Course('', 0);
        o.appendRow([
          TextCellValue(s.id),
          TextCellValue(k.name),
          TextCellValue(c),
          TextCellValue(s.name),
          TextCellValue('Year ${s.year}'),
          IntCellValue(k.cr),
          IntCellValue(s.reg),
          IntCellValue(s.pass),
          DoubleCellValue(s.gpa),
          TextCellValue(s.status),
          TextCellValue(s.major),
        ]);
      }
    }
    final cc = ex['المقررات'];
    cc.appendRow([TextCellValue('رمز المقرر'), TextCellValue('اسم المقرر'), TextCellValue('الساعات')]);
    for (final c in codes) {
      final k = courses[c] ?? Course('', 0);
      cc.appendRow([TextCellValue(c), TextCellValue(k.name), IntCellValue(k.cr)]);
    }
    final path = await FilePicker.platform.saveFile(
      dialogTitle: 'حفظ المصفوفة',
      fileName: 'remaining-matrix.xlsx',
      type: FileType.custom,
      allowedExtensions: ['xlsx'],
    );
    if (path == null) return;
    final bytes = ex.encode();
    if (bytes == null) {
      toast('تعذر إنشاء الملف');
      return;
    }
    final out = path.toLowerCase().endsWith('.xlsx') ? path : '$path.xlsx';
    try {
      await File(out).writeAsBytes(bytes);
      toast('تم حفظ الملف: $out');
    } catch (e) {
      toast('تعذر حفظ الملف: $e');
    }
  }

  Future<void> copyMatrix() async {
    final all = inMajor();
    final codes = courseCodes(all);
    final b = StringBuffer();
    b.writeln(['الرقم الجامعي', 'الاسم', 'السنة', 'المعدل', 'المنجزة', 'المسجلة', 'المتبقي', ...codes].join('\t'));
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
      length: 2,
      child: Scaffold(
        appBar: AppBar(
          title: const Text('مصفوفة المتبقي'),
          actions: [
            if (loaded)
              TextButton.icon(
                  onPressed: busy ? null : pickFile,
                  icon: const Icon(Icons.upload_file),
                  label: const Text('رفع ملف آخر')),
            const SizedBox(width: 12),
          ],
          bottom: const TabBar(tabs: [
            Tab(text: 'المصفوفة'),
            Tab(text: 'حساب المعدل'),
          ]),
        ),
        body: TabBarView(
          physics: const NeverScrollableScrollPhysics(),
          children: [
            !loaded ? welcome() : content(),
            GpaPage(
                students: students,
                courses: courses,
                loaded: loaded,
                onUpload: pickFile),
          ],
        ),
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
        Text(
            'الطلاب المعروضون: ${rows.length} من ${all.length}   •   المقررات: ${codes.length}   •   مجموع خانات (*): $stars   •   الملف: $fileName',
            style: TextStyle(color: cs.outline)),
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
                      child: Text(c,
                          style: const TextStyle(fontSize: 11, fontFamily: 'Consolas')),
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
                        child: Text(s.name.isEmpty ? '(بدون اسم)' : s.name,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(fontWeight: FontWeight.w500)),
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

class GpaPage extends StatefulWidget {
  final Map<String, Student> students;
  final Map<String, Course> courses;
  final bool loaded;
  final VoidCallback onUpload;
  const GpaPage({
    super.key,
    required this.students,
    required this.courses,
    required this.loaded,
    required this.onUpload,
  });
  @override
  State<GpaPage> createState() => _GpaPageState();
}

class _GpaPageState extends State<GpaPage> {
  final TextEditingController qC = TextEditingController();
  String? selId;
  bool showSug = false;
  final Set<String> picked = {};
  final Map<String, TextEditingController> marks = {};

  @override
  void dispose() {
    qC.dispose();
    for (final c in marks.values) {
      c.dispose();
    }
    super.dispose();
  }

  void select(String id) {
    setState(() {
      selId = id;
      showSug = false;
      picked.clear();
      for (final c in marks.values) {
        c.dispose();
      }
      marks.clear();
      qC.text = id;
    });
  }

  void search() {
    final q = qC.text.trim();
    if (widget.students.containsKey(q)) {
      select(q);
    } else {
      setState(() {
        showSug = true;
        selId = null;
      });
    }
  }

  List<Student> suggestions() {
    final q = qC.text.trim().toLowerCase();
    if (q.isEmpty) return [];
    return widget.students.values
        .where((s) => s.id.contains(q) || s.name.toLowerCase().contains(q))
        .take(8)
        .toList();
  }

  double? parseMark(String code) {
    final t = marks[code]?.text.trim().replaceAll(',', '.') ?? '';
    final v = double.tryParse(t);
    if (v == null || v < 0 || v > 100) return null;
    return v;
  }

  String fmt(double v) => v.toStringAsFixed(2);

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    if (!widget.loaded) {
      return Center(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          const Text('ارفع ملف الإكسل أولًا لتظهر بيانات الطلاب.'),
          const SizedBox(height: 12),
          FilledButton.icon(
              onPressed: widget.onUpload,
              icon: const Icon(Icons.upload_file),
              label: const Text('اختيار ملف xlsx')),
        ]),
      );
    }
    final s = selId == null ? null : widget.students[selId];
    return Align(
      alignment: Alignment.topCenter,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 940),
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: [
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
                  onChanged: (_) => setState(() => showSug = true),
                ),
              ),
              const SizedBox(width: 10),
              FilledButton(onPressed: search, child: const Text('بحث')),
            ]),
            if (showSug && s == null) ..._suggestionTiles(t),
            if (s != null) ..._studentSection(t, s),
          ],
        ),
      ),
    );
  }

  List<Widget> _suggestionTiles(ThemeData t) {
    final sug = suggestions();
    if (qC.text.trim().isEmpty) return [];
    if (sug.isEmpty) {
      return [
        Padding(
          padding: const EdgeInsets.only(top: 14),
          child: Text('لا يوجد طالب مطابق.',
              style: TextStyle(color: t.colorScheme.error)),
        )
      ];
    }
    return [
      const SizedBox(height: 8),
      Card(
        child: Column(children: [
          for (final x in sug)
            ListTile(
              dense: true,
              title: Text(x.name),
              subtitle: Text('${x.id}  •  ${x.major}'),
              onTap: () => select(x.id),
            ),
        ]),
      ),
    ];
  }

  List<Widget> _studentSection(ThemeData t, Student s) {
    final cs = t.colorScheme;
    final totalH = s.pass + s.reg;
    final points = totalH * s.gpa;
    final rem = s.rem.toList()..sort();

    double addH = 0, addP = 0;
    final missing = <String>[];
    for (final c in picked) {
      final cr = (widget.courses[c]?.cr ?? 0).toDouble();
      final m = parseMark(c);
      if (m == null) {
        missing.add(c);
        continue;
      }
      addH += cr;
      addP += gradeFor(m).points * cr;
    }
    final newH = totalH + addH;
    final newGpa = newH > 0 ? (points + addP) / newH : 0.0;
    final ready = picked.isNotEmpty && missing.isEmpty;

    Widget stat(String l, String v) => Padding(
          padding: const EdgeInsets.only(left: 28, top: 6),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(l, style: t.textTheme.bodySmall?.copyWith(color: cs.outline)),
            Text(v, style: t.textTheme.titleMedium),
          ]),
        );

    return [
      const SizedBox(height: 14),
      Card(
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(s.name, style: t.textTheme.titleLarge),
            Text('${s.id}  •  ${s.major}  •  السنة ${s.year}',
                style: TextStyle(color: cs.outline)),
            const SizedBox(height: 6),
            Wrap(children: [
              stat('المعدل الحالي', fmt(s.gpa)),
              stat('الساعات المنجزة', '${s.pass}'),
              stat('الساعات المسجلة', '${s.reg}'),
              stat('الساعات الكلية', '$totalH'),
              stat('النقاط الكلية', fmt(points)),
            ]),
          ]),
        ),
      ),
      const SizedBox(height: 10),
      Text('المقررات المتبقية (${rem.length}) - حدد المقررات التي تريد حسابها وأدخل علامة كل مقرر',
          style: t.textTheme.titleSmall),
      const SizedBox(height: 6),
      if (rem.isEmpty)
        const Padding(
            padding: EdgeInsets.all(12), child: Text('لا توجد مقررات متبقية لهذا الطالب.')),
      Card(
        child: Column(children: [
          for (final c in rem) _courseRow(t, c),
        ]),
      ),
      const SizedBox(height: 10),
      Card(
        color: cs.primaryContainer,
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: !ready
              ? Text(
                  picked.isEmpty
                      ? 'حدد مقررًا واحدًا على الأقل لحساب المعدل الجديد.'
                      : 'أدخل علامة (من 0 إلى 100) للمقررات: ${missing.join('، ')}',
                  style: TextStyle(color: cs.onPrimaryContainer))
              : Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text('المعدل الجديد',
                      style: TextStyle(color: cs.onPrimaryContainer)),
                  Text(fmt(newGpa),
                      style: t.textTheme.displaySmall
                          ?.copyWith(color: cs.onPrimaryContainer, fontWeight: FontWeight.w600)),
                  const SizedBox(height: 6),
                  Text(
                      'النقاط السابقة ${fmt(points)} + نقاط المقررات الجديدة ${fmt(addP)} = ${fmt(points + addP)}\n'
                      'الساعات الكلية $totalH + ساعات المقررات الجديدة ${addH.toStringAsFixed(0)} = ${newH.toStringAsFixed(0)}\n'
                      'التغير عن المعدل الحالي: ${newGpa - s.gpa >= 0 ? '+' : ''}${fmt(newGpa - s.gpa)}',
                      style: TextStyle(color: cs.onPrimaryContainer, height: 1.6)),
                ]),
        ),
      ),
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

  Widget _courseRow(ThemeData t, String c) {
    final cs = t.colorScheme;
    final k = widget.courses[c];
    final on = picked.contains(c);
    final m = on ? parseMark(c) : null;
    final g = m == null ? null : gradeFor(m);
    return InkWell(
      onTap: () => setState(() {
        if (on) {
          picked.remove(c);
        } else {
          picked.add(c);
          marks.putIfAbsent(c, () => TextEditingController());
        }
      }),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
        child: Row(children: [
          Checkbox(
            value: on,
            onChanged: (v) => setState(() {
              if (v == true) {
                picked.add(c);
                marks.putIfAbsent(c, () => TextEditingController());
              } else {
                picked.remove(c);
              }
            }),
          ),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(k?.name.isNotEmpty == true ? k!.name : c),
              Text('$c  •  ${k?.cr ?? 0} ساعات',
                  style: t.textTheme.bodySmall?.copyWith(color: cs.outline)),
            ]),
          ),
          if (on) ...[
            if (g != null)
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 10),
                child: Text('${g.letter}  (${g.points.toStringAsFixed(2)})',
                    style: TextStyle(color: cs.primary, fontWeight: FontWeight.w600)),
              ),
            SizedBox(
              width: 100,
              child: TextField(
                controller: marks[c],
                keyboardType: const TextInputType.numberWithOptions(decimal: true),
                decoration: const InputDecoration(
                    labelText: 'العلامة', isDense: true, border: OutlineInputBorder()),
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
