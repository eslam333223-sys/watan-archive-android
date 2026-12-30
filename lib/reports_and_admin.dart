import 'dart:io';
import 'dart:math' as math;
import 'package:excel/excel.dart' as xl;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart';
import 'package:path/path.dart' as p;
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:share_plus/share_plus.dart';
import 'db_and_backup.dart';

class ReportsAndStatsPage extends StatefulWidget {
  final String currentDepartment;
  final bool isAdmin;
  final String username;
  final bool canCivil;
  final bool civilConnected;
  final VoidCallback? onOpenArchiveList;
  final VoidCallback? onNewCasePressed;
  final VoidCallback? onLogoutPressed;
  final VoidCallback? onConnectCivilPressed;
  final VoidCallback? onImportOfficersPressed;
  final VoidCallback? onBackupPressed;
  final VoidCallback? onSecurityPrefsPressed;
  final VoidCallback? onOpenAdminCenterPressed;
  final void Function(Map<String, dynamic> signal)? onOpenSignalDetail;

  const ReportsAndStatsPage({
    super.key,
    required this.currentDepartment,
    required this.isAdmin,
    required this.username,
    this.canCivil = true,
    this.civilConnected = false,
    this.onOpenArchiveList,
    this.onNewCasePressed,
    this.onLogoutPressed,
    this.onConnectCivilPressed,
    this.onImportOfficersPressed,
    this.onBackupPressed,
    this.onSecurityPrefsPressed,
    this.onOpenAdminCenterPressed,
    this.onOpenSignalDetail,
  });

  @override
  State<ReportsAndStatsPage> createState() => _ReportsAndStatsPageState();
}

class _ReportsAndStatsPageState extends State<ReportsAndStatsPage> {
  String _period = 'الكل';
  String _selectedDept = 'الكل';
  String _selectedMainCat = 'الكل';
  String _selectedStatus = 'الكل';

  List<String> _departments = ['الكل'];
  List<String> _mainCategories = ['الكل'];
  List<Map<String, dynamic>> _filteredSignals = [];
  Map<String, int> _statusCounts = {};
  Map<String, int> _categoryCounts = {};
  Map<String, int> _deptCounts = {};
  int _totalAttachments = 0;
  int _totalPersons = 0;
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _selectedDept = widget.isAdmin ? 'الكل' : widget.currentDepartment;
    _loadReportData();
  }

  DateTime? _periodStartDate() {
    final now = DateTime.now();
    switch (_period) {
      case 'اليوم':
        return DateTime(now.year, now.month, now.day);
      case 'هذا الأسبوع':
        return now.subtract(const Duration(days: 7));
      case 'هذا الشهر':
        return DateTime(now.year, now.month, 1);
      case 'هذه السنة':
        return DateTime(now.year, 1, 1);
      default:
        return null;
    }
  }

  Future<void> _loadReportData() async {
    setState(() => _loading = true);
    final db = ArchiveDbService.instance.db!;

    final deptRows = await db.query('departments', orderBy: 'id ASC');
    final catRows = await db.query('main_categories', orderBy: 'id ASC');
    final customCatRows = await db.query('dept_custom_categories');

    final depts = ['الكل', ...deptRows.map((e) => e['name'].toString())];
    final catSet = <String>{
      ...catRows.map((e) => e['name'].toString()),
      ...customCatRows.map((e) => e['main_category'].toString()),
    };
    final cats = ['الكل', ...catSet];

    final whereParts = <String>[];
    final args = <dynamic>[];

    if (!widget.isAdmin && widget.currentDepartment != 'المدير العام' && widget.currentDepartment != 'نائب المدير العام') {
      whereParts.add('department = ?');
      args.add(widget.currentDepartment);
    } else if (_selectedDept != 'الكل') {
      whereParts.add('department = ?');
      args.add(_selectedDept);
    }

    if (_selectedMainCat != 'الكل') {
      whereParts.add('main_category = ?');
      args.add(_selectedMainCat);
    }

    if (_selectedStatus != 'الكل') {
      whereParts.add('status = ?');
      args.add(_selectedStatus);
    }

    final startDt = _periodStartDate();
    if (startDt != null) {
      whereParts.add('created_at >= ?');
      args.add(startDt.toIso8601String());
    }

    final rows = await db.query(
      'signals',
      where: whereParts.isEmpty ? null : whereParts.join(' AND '),
      whereArgs: whereParts.isEmpty ? null : args,
      orderBy: 'created_at DESC',
    );

    final sCounts = <String, int>{for (final st in kDefaultStatuses) st: 0};
    final cCounts = <String, int>{};
    final dCounts = <String, int>{};

    for (final r in rows) {
      final st = r['status'].toString();
      final mc = r['main_category'].toString();
      final dp = r['department'].toString();
      sCounts[st] = (sCounts[st] ?? 0) + 1;
      cCounts[mc] = (cCounts[mc] ?? 0) + 1;
      dCounts[dp] = (dCounts[dp] ?? 0) + 1;
    }

    int attSum = 0;
    int perSum = 0;
    for (final r in rows) {
      final sid = r['id'] as int;
      final aCnt = Sqflite.firstIntValue(await db.rawQuery('SELECT COUNT(*) FROM signal_attachments WHERE signal_id = ?', [sid])) ?? 0;
      final pCnt = Sqflite.firstIntValue(await db.rawQuery('SELECT COUNT(*) FROM signal_persons WHERE signal_id = ?', [sid])) ?? 0;
      attSum += aCnt;
      perSum += pCnt;
    }

    setState(() {
      _departments = depts;
      _mainCategories = cats;
      _filteredSignals = rows;
      _statusCounts = sCounts;
      _categoryCounts = cCounts;
      _deptCounts = dCounts;
      _totalAttachments = attSum;
      _totalPersons = perSum;
      _loading = false;
    });
  }

  Future<void> _showQuickInquiryDialog() async {
    final searchCtrl = TextEditingController();
    List<Map<String, dynamic>> archiveHits = [];
    List<Map<String, dynamic>> civilHits = [];
    bool searched = false;

    await showDialog(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setSt) => AlertDialog(
          backgroundColor: const Color(0xFF132638),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(16),
            side: const BorderSide(color: Color(0xFFD4AF37), width: 1.4),
          ),
          title: const Row(
            children: [
              Icon(Icons.manage_search, color: Color(0xFFFBBF24), size: 26),
              SizedBox(width: 8),
              Expanded(
                child: Text(
                  'الاستعلام الشامل السريع (هوية / اسم / رقم ملف)',
                  style: TextStyle(fontSize: 15, color: Color(0xFFFBBF24), fontWeight: FontWeight.bold),
                ),
              ),
            ],
          ),
          content: SizedBox(
            width: double.maxFinite,
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  TextField(
                    controller: searchCtrl,
                    decoration: const InputDecoration(
                      labelText: 'أدخل رقم الهوية أو الاسم أو رقم الملف/الإشارة',
                      prefixIcon: Icon(Icons.search, color: Color(0xFFFBBF24)),
                      border: OutlineInputBorder(),
                    ),
                  ),
                  const SizedBox(height: 10),
                  ElevatedButton.icon(
                    onPressed: () async {
                      final q = searchCtrl.text.trim();
                      if (q.isEmpty) return;
                      final db = ArchiveDbService.instance.db!;
                      final whereParts = <String>[
                        '(s.signal_number LIKE ? OR s.subject LIKE ? OR s.details LIKE ? OR EXISTS (SELECT 1 FROM signal_persons sp WHERE sp.signal_id = s.id AND (sp.id_number LIKE ? OR sp.full_name LIKE ?)))',
                      ];
                      final args = <dynamic>['%$q%', '%$q%', '%$q%', '%$q%', '%$q%'];
                      if (!widget.isAdmin && widget.currentDepartment != 'المدير العام' && widget.currentDepartment != 'نائب المدير العام') {
                        whereParts.add('s.department = ?');
                        args.add(widget.currentDepartment);
                      }
                      final aRows = await db.rawQuery(
                        'SELECT s.* FROM signals s WHERE ${whereParts.join(' AND ')} ORDER BY s.created_at DESC LIMIT 20',
                        args,
                      );
                      final cRows = await ArchiveDbService.instance.lookupCivilById(q);
                      setSt(() {
                        archiveHits = aRows;
                        civilHits = cRows;
                        searched = true;
                      });
                    },
                    style: ElevatedButton.styleFrom(
                      backgroundColor: const Color(0xFFD4AF37),
                      foregroundColor: Colors.black,
                    ),
                    icon: const Icon(Icons.search),
                    label: const Text('استعلام فوري', style: TextStyle(fontWeight: FontWeight.bold)),
                  ),
                  if (searched) ...[
                    const SizedBox(height: 14),
                    Text(
                      'نتائج الأرشيف (${archiveHits.length}):',
                      style: const TextStyle(fontWeight: FontWeight.bold, color: Color(0xFF38BDF8)),
                    ),
                    if (archiveHits.isEmpty)
                      const Padding(
                        padding: EdgeInsets.symmetric(vertical: 4),
                        child: Text('لا توجد ملفات مطابقة في الأرشيف.', style: TextStyle(fontSize: 12, color: Colors.white60)),
                      ),
                    ...archiveHits.map((s) => Card(
                          color: const Color(0xFF0A141E),
                          child: ListTile(
                            dense: true,
                            onTap: widget.onOpenSignalDetail == null
                                ? null
                                : () {
                                  Navigator.pop(ctx);
                                  widget.onOpenSignalDetail!(s);
                                },
                            title: Text('ملف ${s['signal_number']} | ${s['subject']}', style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 12.5)),
                            subtitle: Text('القسم: ${s['department']} | الحالة: ${s['status']}', style: const TextStyle(fontSize: 11.5)),
                            trailing: const Icon(Icons.open_in_new, size: 16, color: Color(0xFFFBBF24)),
                          ),
                        )),
                    const Divider(),
                    Text(
                      'نتائج السجل المدني والضباط (${civilHits.length}):',
                      style: const TextStyle(fontWeight: FontWeight.bold, color: Color(0xFF22C55E)),
                    ),
                    if (civilHits.isEmpty)
                      const Padding(
                        padding: EdgeInsets.symmetric(vertical: 4),
                        child: Text('لا توجد نتائج مطابقة في السجل المدني أو سجل الضباط.', style: TextStyle(fontSize: 12, color: Colors.white60)),
                      ),
                    ...civilHits.map((c) => Card(
                          color: const Color(0xFF0A141E),
                          child: ListTile(
                            dense: true,
                            title: Text('${c['full_name']} (${c['id_number']})', style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 12.5)),
                            subtitle: Text('${c['source']} ${c['workplace'] ?? c['address'] ?? ''}', style: const TextStyle(fontSize: 11.5)),
                          ),
                        )),
                  ],
                ],
              ),
            ),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('إغلاق')),
          ],
        ),
      ),
    );
  }

  Future<void> _showManageDeptCategoriesDialog() async {
    final db = ArchiveDbService.instance.db!;
    final dept = widget.currentDepartment;
    final mainCtrl = TextEditingController();
    final subCtrl = TextEditingController();
    final fieldCtrl = TextEditingController();

    await showDialog(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setSt) => FutureBuilder<List<dynamic>>(
          future: Future.wait([
            db.query('dept_custom_categories', where: 'department = ?', whereArgs: [dept], orderBy: 'id DESC'),
            db.query('dept_custom_fields', where: 'department = ?', whereArgs: [dept], orderBy: 'id DESC'),
          ]),
          builder: (_, snap) {
            final cats = (snap.data?[0] as List<Map<String, dynamic>>?) ?? [];
            final fields = (snap.data?[1] as List<Map<String, dynamic>>?) ?? [];

            return AlertDialog(
              backgroundColor: const Color(0xFF132638),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(16),
                side: const BorderSide(color: Color(0xFFD4AF37), width: 1.4),
              ),
              title: Row(
                children: [
                  const Icon(Icons.tune, color: Color(0xFFFBBF24)),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      'تصنيفات وخانات ($dept)',
                      style: const TextStyle(fontSize: 15, color: Color(0xFFFBBF24), fontWeight: FontWeight.bold),
                    ),
                  ),
                ],
              ),
              content: SizedBox(
                width: double.maxFinite,
                child: SingleChildScrollView(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      const Text('1. إضافة / تعديل تصنيف رئيسي وفرعي للقسم:', style: TextStyle(fontWeight: FontWeight.bold, color: Color(0xFF38BDF8), fontSize: 13)),
                      const SizedBox(height: 6),
                      TextField(
                        controller: mainCtrl,
                        decoration: const InputDecoration(labelText: 'التصنيف الرئيسي (مثلاً: اسم القسم أو الوحدة)', border: OutlineInputBorder(), isDense: true),
                      ),
                      const SizedBox(height: 6),
                      TextField(
                        controller: subCtrl,
                        decoration: const InputDecoration(labelText: 'التصنيف الفرعي (المهمة أو نوع المعاملة)', border: OutlineInputBorder(), isDense: true),
                      ),
                      const SizedBox(height: 6),
                      ElevatedButton.icon(
                        onPressed: () async {
                          final m = mainCtrl.text.trim();
                          final s = subCtrl.text.trim();
                          if (m.isEmpty || s.isEmpty) return;
                          await db.insert(
                            'dept_custom_categories',
                            {'department': dept, 'main_category': m, 'sub_name': s},
                            conflictAlgorithm: ConflictAlgorithm.ignore,
                          );
                          mainCtrl.clear();
                          subCtrl.clear();
                          setSt(() {});
                          _loadReportData();
                        },
                        style: ElevatedButton.styleFrom(backgroundColor: const Color(0xFF0284C7), foregroundColor: Colors.white),
                        icon: const Icon(Icons.add),
                        label: const Text('إضافة التصنيف للقسم'),
                      ),
                      const SizedBox(height: 8),
                      ...cats.map((c) => Card(
                            color: const Color(0xFF0A141E),
                            margin: const EdgeInsets.only(bottom: 4),
                            child: ListTile(
                              dense: true,
                              title: Text('${c['main_category']} ◀ ${c['sub_name']}', style: const TextStyle(fontSize: 12)),
                              trailing: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  IconButton(
                                    icon: const Icon(Icons.edit, size: 17, color: Color(0xFF38BDF8)),
                                    onPressed: () async {
                                      final em = TextEditingController(text: c['main_category'].toString());
                                      final es = TextEditingController(text: c['sub_name'].toString());
                                      final ok = await showDialog<bool>(
                                        context: ctx,
                                        builder: (dCtx) => AlertDialog(
                                          backgroundColor: const Color(0xFF132638),
                                          title: const Text('تعديل التصنيف', style: TextStyle(fontSize: 15)),
                                          content: Column(
                                            mainAxisSize: MainAxisSize.min,
                                            children: [
                                              TextField(controller: em, decoration: const InputDecoration(labelText: 'التصنيف الرئيسي')),
                                              const SizedBox(height: 8),
                                              TextField(controller: es, decoration: const InputDecoration(labelText: 'التصنيف الفرعي')),
                                            ],
                                          ),
                                          actions: [
                                            TextButton(onPressed: () => Navigator.pop(dCtx, false), child: const Text('إلغاء')),
                                            ElevatedButton(onPressed: () => Navigator.pop(dCtx, true), child: const Text('حفظ')),
                                          ],
                                        ),
                                      );
                                      if (ok == true && em.text.trim().isNotEmpty && es.text.trim().isNotEmpty) {
                                        await db.update(
                                          'dept_custom_categories',
                                          {'main_category': em.text.trim(), 'sub_name': es.text.trim()},
                                          where: 'id = ?',
                                          whereArgs: [c['id']],
                                        );
                                        setSt(() {});
                                        _loadReportData();
                                      }
                                    },
                                  ),
                                  IconButton(
                                    icon: const Icon(Icons.delete, size: 17, color: Colors.redAccent),
                                    onPressed: () async {
                                      await db.delete('dept_custom_categories', where: 'id = ?', whereArgs: [c['id']]);
                                      setSt(() {});
                                      _loadReportData();
                                    },
                                  ),
                                ],
                              ),
                            ),
                          )),
                      const Divider(height: 18),
                      const Text('2. خانات إدخال مخصصة إضافية للقسم:', style: TextStyle(fontWeight: FontWeight.bold, color: Color(0xFF22C55E), fontSize: 13)),
                      const SizedBox(height: 6),
                      Row(
                        children: [
                          Expanded(
                            child: TextField(
                              controller: fieldCtrl,
                              decoration: const InputDecoration(labelText: 'اسم الخانة (مثلاً: جهة التكليف)', border: OutlineInputBorder(), isDense: true),
                            ),
                          ),
                          const SizedBox(width: 6),
                          ElevatedButton(
                            onPressed: () async {
                              final f = fieldCtrl.text.trim();
                              if (f.isEmpty) return;
                              await db.insert(
                                'dept_custom_fields',
                                {'department': dept, 'field_label': f},
                                conflictAlgorithm: ConflictAlgorithm.ignore,
                              );
                              fieldCtrl.clear();
                              setSt(() {});
                            },
                            style: ElevatedButton.styleFrom(backgroundColor: const Color(0xFF16A34A), foregroundColor: Colors.white),
                            child: const Text('إضافة'),
                          ),
                        ],
                      ),
                      const SizedBox(height: 6),
                      Wrap(
                        spacing: 6,
                        children: fields
                            .map((f) => Chip(
                                  backgroundColor: const Color(0xFF0A141E),
                                  label: Text(f['field_label'].toString(), style: const TextStyle(fontSize: 12)),
                                  onDeleted: () async {
                                    await db.delete('dept_custom_fields', where: 'id = ?', whereArgs: [f['id']]);
                                    setSt(() {});
                                  },
                                ))
                            .toList(),
                      ),
                    ],
                  ),
                ),
              ),
              actions: [
                TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('تم وإغلاق')),
              ],
            );
          },
        ),
      ),
    );
  }

  Future<void> _exportReportExcel() async {
    final excel = xl.Excel.createExcel();
    final sheet = excel['تقرير_الإحصائيات'];
    excel.delete('Sheet1');

    sheet.appendRow([
      xl.TextCellValue('رقم الملف'),
      xl.TextCellValue('الجهة/الاتجاه'),
      xl.TextCellValue('القسم المختص'),
      xl.TextCellValue('التصنيف الرئيسي'),
      xl.TextCellValue('التصنيف الفرعي'),
      xl.TextCellValue('الموضوع'),
      xl.TextCellValue('الحالة'),
      xl.TextCellValue('تاريخ التكليف'),
      xl.TextCellValue('أدخل بواسطة'),
    ]);

    for (final s in _filteredSignals) {
      sheet.appendRow([
        xl.TextCellValue(s['signal_number'].toString()),
        xl.TextCellValue(s['direction'].toString()),
        xl.TextCellValue(s['department'].toString()),
        xl.TextCellValue(s['main_category'].toString()),
        xl.TextCellValue(s['sub_category'].toString()),
        xl.TextCellValue(s['subject'].toString()),
        xl.TextCellValue(s['status'].toString()),
        xl.TextCellValue(s['assignment_date'].toString()),
        xl.TextCellValue(s['created_by'].toString()),
      ]);
    }

    final bytes = excel.encode()!;
    final outPath = p.join(
      ArchiveDbService.instance.tempDecryptedDir.path,
      'Watan_Report_${DateTime.now().millisecondsSinceEpoch}.xlsx',
    );
    await File(outPath).writeAsBytes(bytes, flush: true);
    await ArchiveDbService.instance.logAudit(widget.username, widget.currentDepartment, 'تصدير إكسل', 'عدد ${_filteredSignals.length} ملف');
    await Share.shareXFiles([XFile(outPath)], text: 'تقرير إحصائيات الأرشيف الرقمي (Excel)');
  }

  Future<void> _exportReportWordDoc() async {
    final sb = StringBuffer();
    sb.writeln('<!DOCTYPE html><html dir="rtl" lang="ar"><head><meta charset="utf-8">');
    sb.writeln('<style>body{font-family:Arial,sans-serif;direction:rtl;padding:20px;}');
    sb.writeln('h2{color:#0f2942;border-bottom:2px solid #d4af37;padding-bottom:6px;}');
    sb.writeln('table{width:100%;border-collapse:collapse;margin-top:14px;font-size:12px;}');
    sb.writeln('th,td{border:1px solid #444;padding:6px;text-align:right;}');
    sb.writeln('th{background:#0f2942;color:#fff;}</style></head><body>');
    sb.writeln('<h2>تقرير الإحصائيات والتصنيفات - الأرشيف الرقمي</h2>');
    sb.writeln('<p><b>الفترة الزمنية:</b> $_period | <b>القسم:</b> $_selectedDept | <b>التصنيف:</b> $_selectedMainCat | <b>الحالة:</b> $_selectedStatus</p>');
    sb.writeln('<p><b>إجمالي الملفات:</b> ${_filteredSignals.length} | <b>المرفقات:</b> $_totalAttachments | <b>الأشخاص المرتبطون:</b> $_totalPersons</p>');
    sb.writeln('<table><thead><tr><th>م</th><th>رقم الملف</th><th>القسم</th><th>التصنيف الرئيسي</th><th>الفرعي</th><th>الموضوع</th><th>الحالة</th><th>التاريخ</th></tr></thead><tbody>');
    for (int i = 0; i < _filteredSignals.length; i++) {
      final s = _filteredSignals[i];
      sb.writeln('<tr><td>${i + 1}</td><td>${s['signal_number']}</td><td>${s['department']}</td><td>${s['main_category']}</td><td>${s['sub_category']}</td><td>${s['subject']}</td><td>${s['status']}</td><td>${s['assignment_date']}</td></tr>');
    }
    sb.writeln('</tbody></table></body></html>');

    final outPath = p.join(
      ArchiveDbService.instance.tempDecryptedDir.path,
      'Watan_Report_${DateTime.now().millisecondsSinceEpoch}.doc',
    );
    await File(outPath).writeAsString(sb.toString(), flush: true);
    await ArchiveDbService.instance.logAudit(widget.username, widget.currentDepartment, 'تصدير وورد', 'عدد ${_filteredSignals.length} ملف');
    await Share.shareXFiles([XFile(outPath)], text: 'تقرير إحصائيات الأرشيف الرقمي (Word)');
  }

  Future<void> _exportReportPdf() async {
    final fontData = await rootBundle.load('assets/fonts/Cairo-Regular.ttf');
    final arabicFont = pw.Font.ttf(fontData);
    final pdf = pw.Document();

    pdf.addPage(
      pw.MultiPage(
        pageFormat: PdfPageFormat.a4.landscape,
        textDirection: pw.TextDirection.rtl,
        theme: pw.ThemeData.withFont(base: arabicFont, bold: arabicFont),
        build: (ctx) => [
          pw.Header(
            level: 0,
            child: pw.Row(
              mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
              children: [
                pw.Text('التقرير الإحصائي الشامل - الأرشيف الرقمي', style: pw.TextStyle(fontSize: 16, fontWeight: pw.FontWeight.bold)),
                pw.Text('التاريخ: ${DateFormat('yyyy-MM-dd').format(DateTime.now())}', style: const pw.TextStyle(fontSize: 11)),
              ],
            ),
          ),
          pw.Text('الفترة: $_period  |  القسم: $_selectedDept  |  التصنيف: $_selectedMainCat  |  الحالة: $_selectedStatus  |  الإجمالي: ${_filteredSignals.length}', style: const pw.TextStyle(fontSize: 11)),
          pw.SizedBox(height: 10),
          pw.TableHelper.fromTextArray(
            headerStyle: pw.TextStyle(fontWeight: pw.FontWeight.bold, fontSize: 9, color: PdfColors.white),
            headerDecoration: const pw.BoxDecoration(color: PdfColors.blueGrey900),
            cellStyle: const pw.TextStyle(fontSize: 8.5),
            cellAlignment: pw.Alignment.centerRight,
            headers: ['الحالة', 'الموضوع', 'التصنيف الفرعي', 'التصنيف الرئيسي', 'القسم', 'رقم الملف', 'م'],
            data: List.generate(_filteredSignals.length, (i) {
              final s = _filteredSignals[i];
              return [
                s['status'].toString(),
                s['subject'].toString(),
                s['sub_category'].toString(),
                s['main_category'].toString(),
                s['department'].toString(),
                s['signal_number'].toString(),
                '${i + 1}',
              ];
            }),
          ),
        ],
      ),
    );

    final outPath = p.join(
      ArchiveDbService.instance.tempDecryptedDir.path,
      'Watan_Report_${DateTime.now().millisecondsSinceEpoch}.pdf',
    );
    await File(outPath).writeAsBytes(await pdf.save(), flush: true);
    await ArchiveDbService.instance.logAudit(widget.username, widget.currentDepartment, 'تصدير PDF', 'عدد ${_filteredSignals.length} ملف');
    await Share.shareXFiles([XFile(outPath)], text: 'تقرير إحصائيات الأرشيف الرقمي (PDF)');
  }
  Color _statusColor(String status) {
    switch (status) {
      case 'منجز':
      case 'نشاط منجز':
        return const Color(0xFF22C55E);
      case 'قيد العمل':
        return const Color(0xFF38BDF8);
      case 'حفظ مؤقت':
        return const Color(0xFFF59E0B);
      case 'تنازل':
      case 'تعهد':
        return const Color(0xFFA855F7);
      default:
        return Colors.redAccent;
    }
  }

  @override
  Widget build(BuildContext context) {
    final total = _filteredSignals.length;
    final doneCount = (_statusCounts['منجز'] ?? 0) + (_statusCounts['نشاط منجز'] ?? 0);
    final inProgressCount = _statusCounts['قيد العمل'] ?? 0;
    final completionRate = total == 0 ? 0.0 : (doneCount / total) * 100.0;

    return Scaffold(
      appBar: AppBar(
        backgroundColor: const Color(0xFF0A141E),
        leading: Padding(
          padding: const EdgeInsets.all(8.0),
          child: Container(
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              border: Border.all(color: const Color(0xFFD4AF37), width: 1.5),
              color: const Color(0xFF132638),
            ),
            child: const Icon(Icons.shield, color: Color(0xFFFBBF24), size: 22),
          ),
        ),
        titleSpacing: 0,
        title: const Text(
          'الإحصائيات الشاملة',
          style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold, color: Color(0xFFFBBF24)),
          maxLines: 1,
          overflow: TextOverflow.visible,
        ),
        actions: [
          IconButton(
            tooltip: 'استعلام سريع (هوية / اسم / رقم ملف)',
            icon: const Icon(Icons.manage_search, color: Color(0xFFFBBF24), size: 25),
            onPressed: _showQuickInquiryDialog,
          ),
          IconButton(
            tooltip: 'تحديث الإحصائيات',
            icon: const Icon(Icons.refresh, color: Color(0xFF38BDF8), size: 23),
            onPressed: _loadReportData,
          ),
          PopupMenuButton<String>(
            tooltip: 'الإدارة والإعدادات والصلاحيات',
            icon: const Icon(Icons.more_vert, color: Color(0xFFFBBF24)),
            color: const Color(0xFF132638),
            onSelected: (v) {
              if (v == 'dept_cats') _showManageDeptCategoriesDialog();
              if (v == 'civil' && widget.onConnectCivilPressed != null) widget.onConnectCivilPressed!();
              if (v == 'officers' && widget.onImportOfficersPressed != null) widget.onImportOfficersPressed!();
              if (v == 'backup' && widget.onBackupPressed != null) widget.onBackupPressed!();
              if (v == 'security' && widget.onSecurityPrefsPressed != null) widget.onSecurityPrefsPressed!();
              if (v == 'admin' && widget.onOpenAdminCenterPressed != null) widget.onOpenAdminCenterPressed!();
              if (v == 'logout' && widget.onLogoutPressed != null) widget.onLogoutPressed!();
            },
            itemBuilder: (_) => [
              const PopupMenuItem(
                value: 'dept_cats',
                child: Row(
                  children: [
                    Icon(Icons.tune, color: Color(0xFF38BDF8), size: 20),
                    SizedBox(width: 10),
                    Text('إدارة تصنيفات وخانات القسم', style: TextStyle(fontSize: 13)),
                  ],
                ),
              ),
              if (widget.canCivil)
                PopupMenuItem(
                  value: 'civil',
                  child: Row(
                    children: [
                      Icon(Icons.storage, color: widget.civilConnected ? const Color(0xFF22C55E) : Colors.orangeAccent, size: 20),
                      const SizedBox(width: 10),
                      const Text('ربط السجل المدني (aids.db)', style: TextStyle(fontSize: 13)),
                    ],
                  ),
                ),
              const PopupMenuItem(
                value: 'officers',
                child: Row(
                  children: [
                    Icon(Icons.military_tech, color: Color(0xFFFBBF24), size: 20),
                    SizedBox(width: 10),
                    Text('ربط مستند إكسل (بيانات الضباط)', style: TextStyle(fontSize: 13)),
                  ],
                ),
              ),
              const PopupMenuItem(
                value: 'backup',
                child: Row(
                  children: [
                    Icon(Icons.archive, color: Color(0xFF38BDF8), size: 20),
                    SizedBox(width: 10),
                    Text('النسخ الاحتياطي والاستعادة (ZIP)', style: TextStyle(fontSize: 13)),
                  ],
                ),
              ),
              const PopupMenuItem(
                value: 'security',
                child: Row(
                  children: [
                    Icon(Icons.fingerprint, color: Color(0xFF22C55E), size: 20),
                    SizedBox(width: 10),
                    Text('إعدادات البصمة وقفل النمط', style: TextStyle(fontSize: 13)),
                  ],
                ),
              ),
              if (widget.isAdmin)
                const PopupMenuItem(
                  value: 'admin',
                  child: Row(
                    children: [
                      Icon(Icons.admin_panel_settings, color: Color(0xFFFBBF24), size: 20),
                      SizedBox(width: 10),
                      Text('مركز تحكم المدير العام والضباط', style: TextStyle(fontSize: 13)),
                    ],
                  ),
                ),
              const PopupMenuItem(
                value: 'logout',
                child: Row(
                  children: [
                    Icon(Icons.lock_outline, color: Colors.redAccent, size: 20),
                    SizedBox(width: 10),
                    Text('تسجيل الخروج وقفل التطبيق', style: TextStyle(fontSize: 13, color: Colors.redAccent)),
                  ],
                ),
              ),
            ],
          ),
        ],
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : ListView(
              padding: const EdgeInsets.all(14),
              children: [
                if (widget.onOpenArchiveList != null || widget.onNewCasePressed != null) ...[
                  Container(
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      gradient: const LinearGradient(
                        colors: [Color(0xFF132638), Color(0xFF0A141E)],
                        begin: Alignment.topRight,
                        end: Alignment.bottomLeft,
                      ),
                      borderRadius: BorderRadius.circular(14),
                      border: Border.all(color: const Color(0xFFD4AF37), width: 1.2),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Row(
                          children: [
                            const Icon(Icons.verified_user, color: Color(0xFFFBBF24), size: 20),
                            const SizedBox(width: 8),
                            Expanded(
                              child: Text(
                                'القسم النشط: ${widget.currentDepartment} (${widget.username})',
                                style: const TextStyle(fontSize: 13, fontWeight: FontWeight.bold, color: Color(0xFFFBBF24)),
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 10),
                        Row(
                          children: [
                            if (widget.onOpenArchiveList != null)
                              Expanded(
                                child: ElevatedButton.icon(
                                  onPressed: widget.onOpenArchiveList,
                                  style: ElevatedButton.styleFrom(
                                    backgroundColor: const Color(0xFF0284C7),
                                    foregroundColor: Colors.white,
                                    padding: const EdgeInsets.symmetric(vertical: 12),
                                  ),
                                  icon: const Icon(Icons.folder_open),
                                  label: const Text('سجل الملفات والأرشيف', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 12.5)),
                                ),
                              ),
                            if (widget.onOpenArchiveList != null && widget.onNewCasePressed != null)
                              const SizedBox(width: 10),
                            if (widget.onNewCasePressed != null)
                              Expanded(
                                child: ElevatedButton.icon(
                                  onPressed: widget.onNewCasePressed,
                                  style: ElevatedButton.styleFrom(
                                    backgroundColor: const Color(0xFFD4AF37),
                                    foregroundColor: Colors.black,
                                    padding: const EdgeInsets.symmetric(vertical: 12),
                                  ),
                                  icon: const Icon(Icons.add_circle_outline),
                                  label: const Text('إدخال ملف / إشارة جديدة', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 12.5)),
                                ),
                              ),
                          ],
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 12),
                ],
                Card(
                  color: const Color(0xFF132638),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(14),
                    side: const BorderSide(color: Color(0xFF1E3A5F)),
                  ),
                  child: Padding(
                    padding: const EdgeInsets.all(12),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Text('فلترة التقرير والإحصائيات:', style: TextStyle(fontWeight: FontWeight.bold, color: Color(0xFFFBBF24))),
                        const SizedBox(height: 8),
                        Wrap(
                          spacing: 6,
                          runSpacing: 6,
                          children: ['اليوم', 'هذا الأسبوع', 'هذا الشهر', 'هذه السنة', 'الكل']
                              .map((pItem) => ChoiceChip(
                                    label: Text(pItem, style: const TextStyle(fontSize: 12)),
                                    selected: _period == pItem,
                                    onSelected: (_) {
                                      setState(() => _period = pItem);
                                      _loadReportData();
                                    },
                                  ))
                              .toList(),
                        ),
                        const SizedBox(height: 10),
                        if (widget.isAdmin || widget.currentDepartment == 'المدير العام' || widget.currentDepartment == 'نائب المدير العام')
                          Padding(
                            padding: const EdgeInsets.only(bottom: 8),
                            child: DropdownButtonFormField<String>(
                              value: _departments.contains(_selectedDept) ? _selectedDept : 'الكل',
                              decoration: const InputDecoration(labelText: 'القسم المختص', border: OutlineInputBorder(), isDense: true),
                              items: _departments.map((d) => DropdownMenuItem(value: d, child: Text(d))).toList(),
                              onChanged: (v) {
                                setState(() => _selectedDept = v ?? 'الكل');
                                _loadReportData();
                              },
                            ),
                          ),
                        Row(
                          children: [
                            Expanded(
                              child: DropdownButtonFormField<String>(
                                value: _mainCategories.contains(_selectedMainCat) ? _selectedMainCat : 'الكل',
                                isExpanded: true,
                                decoration: const InputDecoration(labelText: 'التصنيف الرئيسي', border: OutlineInputBorder(), isDense: true),
                                items: _mainCategories.map((c) => DropdownMenuItem(value: c, child: Text(c, overflow: TextOverflow.ellipsis))).toList(),
                                onChanged: (v) {
                                  setState(() => _selectedMainCat = v ?? 'الكل');
                                  _loadReportData();
                                },
                              ),
                            ),
                            const SizedBox(width: 8),
                            Expanded(
                              child: DropdownButtonFormField<String>(
                                value: _selectedStatus,
                                isExpanded: true,
                                decoration: const InputDecoration(labelText: 'الحالة', border: OutlineInputBorder(), isDense: true),
                                items: ['الكل', ...kDefaultStatuses].map((st) => DropdownMenuItem(value: st, child: Text(st))).toList(),
                                onChanged: (v) {
                                  setState(() => _selectedStatus = v ?? 'الكل');
                                  _loadReportData();
                                },
                              ),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(height: 12),
                Card(
                  color: const Color(0xFF132638),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(16),
                    side: const BorderSide(color: Color(0xFFD4AF37), width: 1.2),
                  ),
                  child: Padding(
                    padding: const EdgeInsets.all(14),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Row(
                          children: [
                            Icon(Icons.pie_chart, color: Color(0xFFFBBF24)),
                            SizedBox(width: 8),
                            Text(
                              'مؤشر الإنجاز العام وتوزيع الحالات',
                              style: TextStyle(fontSize: 15, fontWeight: FontWeight.bold, color: Color(0xFFFBBF24)),
                            ),
                          ],
                        ),
                        const SizedBox(height: 14),
                        Row(
                          children: [
                            SizedBox(
                              width: 130,
                              height: 130,
                              child: CustomPaint(
                                painter: _StatusDonutPainter(
                                  statusCounts: _statusCounts,
                                  colorForStatus: _statusColor,
                                ),
                                child: Center(
                                  child: Column(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      Text(
                                        '$total',
                                        style: const TextStyle(fontSize: 22, fontWeight: FontWeight.bold, color: Colors.white),
                                      ),
                                      const Text('إجمالي', style: TextStyle(fontSize: 11, color: Colors.white70)),
                                    ],
                                  ),
                                ),
                              ),
                            ),
                            const SizedBox(width: 16),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  _kpiProgressRow('نسبة الإنجاز الكلية', '${completionRate.toStringAsFixed(1)}%', completionRate / 100.0, const Color(0xFF22C55E)),
                                  const SizedBox(height: 10),
                                  _kpiProgressRow('الملفات المنجزة', '$doneCount من $total', total == 0 ? 0 : doneCount / total, const Color(0xFF38BDF8)),
                                  const SizedBox(height: 10),
                                  _kpiProgressRow('ملفات قيد العمل', '$inProgressCount من $total', total == 0 ? 0 : inProgressCount / total, const Color(0xFFF59E0B)),
                                  const SizedBox(height: 10),
                                  Row(
                                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                                    children: [
                                      Text('المرفقات: $_totalAttachments', style: const TextStyle(fontSize: 12, color: Colors.white70)),
                                      Text('الأشخاص: $_totalPersons', style: const TextStyle(fontSize: 12, color: Colors.white70)),
                                    ],
                                  ),
                                ],
                              ),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(height: 12),
                const Text('تفصيل حالات الإنجاز والإجراءات (اضغط لعرض الملفات):', style: TextStyle(fontWeight: FontWeight.bold, color: Color(0xFF38BDF8))),
                const SizedBox(height: 8),
                GridView.count(
                  crossAxisCount: 3,
                  shrinkWrap: true,
                  physics: const NeverScrollableScrollPhysics(),
                  mainAxisSpacing: 8,
                  crossAxisSpacing: 8,
                  childAspectRatio: 1.35,
                  children: kDefaultStatuses
                      .map((st) => InkWell(
                            borderRadius: BorderRadius.circular(12),
                            onTap: () => _showCasesByStatusDialog(st),
                            child: _statBox(st, '${_statusCounts[st] ?? 0}', _statusColor(st)),
                          ))
                      .toList(),
                ),
                const SizedBox(height: 14),
                if (_categoryCounts.isNotEmpty) ...[
                  const Text('التحليل الإحصائي حسب التصنيف:', style: TextStyle(fontWeight: FontWeight.bold, color: Color(0xFFFBBF24))),
                  const SizedBox(height: 8),
                  Card(
                    color: const Color(0xFF132638),
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
                    child: Padding(
                      padding: const EdgeInsets.all(12),
                      child: Column(
                        children: _categoryCounts.entries.map((e) {
                          final pct = total == 0 ? 0.0 : (e.value / total);
                          return Padding(
                            padding: const EdgeInsets.only(bottom: 10),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Row(
                                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                                  children: [
                                    Expanded(child: Text(e.key, style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600))),
                                    Text('${e.value} (${(pct * 100).toStringAsFixed(0)}%)', style: const TextStyle(fontSize: 12, color: Color(0xFFFBBF24), fontWeight: FontWeight.bold)),
                                  ],
                                ),
                                const SizedBox(height: 5),
                                ClipRRect(
                                  borderRadius: BorderRadius.circular(6),
                                  child: LinearProgressIndicator(
                                    value: pct,
                                    minHeight: 8,
                                    backgroundColor: const Color(0xFF0A141E),
                                    valueColor: const AlwaysStoppedAnimation(Color(0xFF38BDF8)),
                                  ),
                                ),
                              ],
                            ),
                          );
                        }).toList(),
                      ),
                    ),
                  ),
                ],
                const SizedBox(height: 12),
                if (_deptCounts.isNotEmpty) ...[
                  const Text('مقارنة الأداء والإنتاجية حسب الأقسام:', style: TextStyle(fontWeight: FontWeight.bold, color: Color(0xFF22C55E))),
                  const SizedBox(height: 8),
                  Card(
                    color: const Color(0xFF132638),
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
                    child: Padding(
                      padding: const EdgeInsets.all(12),
                      child: Column(
                        children: _deptCounts.entries.map((e) {
                          final pct = total == 0 ? 0.0 : (e.value / total);
                          return Padding(
                            padding: const EdgeInsets.only(bottom: 10),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Row(
                                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                                  children: [
                                    Expanded(child: Text(e.key, style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600))),
                                    Text('${e.value} (${(pct * 100).toStringAsFixed(0)}%)', style: const TextStyle(fontSize: 12, color: Color(0xFF22C55E), fontWeight: FontWeight.bold)),
                                  ],
                                ),
                                const SizedBox(height: 5),
                                ClipRRect(
                                  borderRadius: BorderRadius.circular(6),
                                  child: LinearProgressIndicator(
                                    value: pct,
                                    minHeight: 8,
                                    backgroundColor: const Color(0xFF0A141E),
                                    valueColor: const AlwaysStoppedAnimation(Color(0xFF22C55E)),
                                  ),
                                ),
                              ],
                            ),
                          );
                        }).toList(),
                      ),
                    ),
                  ),
                ],
                const SizedBox(height: 16),
                const Text('تصدير ومشاركة التقرير الإحصائي:', style: TextStyle(fontWeight: FontWeight.bold, color: Color(0xFFFBBF24))),
                const SizedBox(height: 8),
                Row(
                  children: [
                    Expanded(
                      child: ElevatedButton.icon(
                        onPressed: _exportReportExcel,
                        style: ElevatedButton.styleFrom(backgroundColor: const Color(0xFF16A34A), foregroundColor: Colors.white),
                        icon: const Icon(Icons.table_chart, size: 18),
                        label: const Text('Excel', style: TextStyle(fontWeight: FontWeight.bold)),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: ElevatedButton.icon(
                        onPressed: _exportReportWordDoc,
                        style: ElevatedButton.styleFrom(backgroundColor: const Color(0xFF0284C7), foregroundColor: Colors.white),
                        icon: const Icon(Icons.description, size: 18),
                        label: const Text('Word', style: TextStyle(fontWeight: FontWeight.bold)),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: ElevatedButton.icon(
                        onPressed: _exportReportPdf,
                        style: ElevatedButton.styleFrom(backgroundColor: const Color(0xFFDC2626), foregroundColor: Colors.white),
                        icon: const Icon(Icons.picture_as_pdf, size: 18),
                        label: const Text('PDF', style: TextStyle(fontWeight: FontWeight.bold)),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 24),
              ],
            ),
    );
  }

  Widget _kpiProgressRow(String label, String trailing, double val, Color color) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Text(label, style: const TextStyle(fontSize: 11.5, color: Colors.white70)),
            Text(trailing, style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.bold, color: color)),
          ],
        ),
        const SizedBox(height: 4),
        ClipRRect(
          borderRadius: BorderRadius.circular(5),
          child: LinearProgressIndicator(
            value: val.clamp(0.0, 1.0),
            minHeight: 6,
            backgroundColor: const Color(0xFF0A141E),
            valueColor: AlwaysStoppedAnimation(color),
          ),
        ),
      ],
    );
  }

  Future<void> _showCasesByStatusDialog(String statusName) async {
    final db = ArchiveDbService.instance.db;
    if (db == null) return;
    final whereParts = <String>['status = ?'];
    final args = <dynamic>[statusName];
    if (!widget.isAdmin && widget.currentDepartment != 'المدير العام' && widget.currentDepartment != 'نائب المدير العام') {
      whereParts.add('department = ?');
      args.add(widget.currentDepartment);
    }
    final rows = await db.query(
      'signals',
      where: whereParts.join(' AND '),
      whereArgs: args,
      orderBy: 'created_at DESC',
    );
    if (!mounted) return;
    final col = _statusColor(statusName);

    await showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: const Color(0xFF132638),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(16),
          side: BorderSide(color: col, width: 1.3),
        ),
        title: Row(
          children: [
            Icon(Icons.folder_special, color: col),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                'ملفات حالة: $statusName (${rows.length})',
                style: TextStyle(fontSize: 15, color: col, fontWeight: FontWeight.bold),
              ),
            ),
          ],
        ),
        content: SizedBox(
          width: double.maxFinite,
          child: rows.isEmpty
              ? const Text('لا توجد ملفات مسجلة تحت هذه الحالة حالياً.', style: TextStyle(color: Colors.white70))
              : ListView.builder(
                  shrinkWrap: true,
                  itemCount: rows.length,
                  itemBuilder: (_, idx) {
                    final r = rows[idx];
                    return Card(
                      color: const Color(0xFF0A141E),
                      margin: const EdgeInsets.only(bottom: 6),
                      child: ListTile(
                        dense: true,
                        onTap: widget.onOpenSignalDetail == null
                            ? null
                            : () {
                                Navigator.pop(ctx);
                                widget.onOpenSignalDetail!(r);
                              },
                        title: Text(
                          'ملف ${r['signal_number']} | ${r['subject']}',
                          style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 12.5, color: Color(0xFFFBBF24)),
                        ),
                        subtitle: Text(
                          'القسم: ${r['department']} | التصنيف: ${r['main_category']} - ${r['sub_category']}',
                          style: const TextStyle(fontSize: 11),
                        ),
                        trailing: const Icon(Icons.open_in_new, size: 17, color: Color(0xFF38BDF8)),
                      ),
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

  Widget _statBox(String title, String val, Color color) {
    return Container(
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: const Color(0xFF132638),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: color.withOpacity(0.55)),
      ),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Text(val, style: TextStyle(fontSize: 19, fontWeight: FontWeight.bold, color: color)),
          const SizedBox(height: 3),
          Text(
            title,
            textAlign: TextAlign.center,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(fontSize: 11, color: Colors.white70),
          ),
        ],
      ),
    );
  }
}

class _StatusDonutPainter extends CustomPainter {
  final Map<String, int> statusCounts;
  final Color Function(String) colorForStatus;

  _StatusDonutPainter({
    required this.statusCounts,
    required this.colorForStatus,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final total = statusCounts.values.fold(0, (a, b) => a + b);
    final center = Offset(size.width / 2, size.height / 2);
    final radius = math.min(size.width, size.height) / 2 - 10;

    final bgPaint = Paint()
      ..color = const Color(0xFF0A141E)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 16;
    canvas.drawCircle(center, radius, bgPaint);

    if (total == 0) return;

    double startAngle = -math.pi / 2;
    for (final entry in statusCounts.entries) {
      if (entry.value <= 0) continue;
      final sweep = (entry.value / total) * 2 * math.pi;
      final paint = Paint()
        ..color = colorForStatus(entry.key)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 16
        ..strokeCap = StrokeCap.butt;
      canvas.drawArc(Rect.fromCircle(center: center, radius: radius), startAngle, sweep, false, paint);
      startAngle += sweep;
    }
  }

  @override
  bool shouldRepaint(covariant _StatusDonutPainter oldDelegate) => true;
}

class AdminControlCenterPage extends StatefulWidget {
  const AdminControlCenterPage({super.key});

  @override
  State<AdminControlCenterPage> createState() => _AdminControlCenterPageState();
}

class _AdminControlCenterPageState extends State<AdminControlCenterPage> with SingleTickerProviderStateMixin {
  late TabController _tabCtrl;

  @override
  void initState() {
    super.initState();
    _tabCtrl = TabController(length: 4, vsync: this);
  }

  @override
  void dispose() {
    _tabCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        backgroundColor: const Color(0xFF0A141E),
        title: const Text('مركز تحكم المدير العام والضباط', style: TextStyle(fontSize: 16)),
        bottom: TabBar(
          controller: _tabCtrl,
          isScrollable: true,
          indicatorColor: const Color(0xFFFBBF24),
          tabs: const [
            Tab(icon: Icon(Icons.people), text: 'المستخدمون والصلاحيات'),
            Tab(icon: Icon(Icons.account_tree), text: 'الأقسام'),
            Tab(icon: Icon(Icons.category), text: 'التصنيفات الأساسية'),
            Tab(icon: Icon(Icons.history), text: 'سجل الرقابة'),
          ],
        ),
      ),
      body: TabBarView(
        controller: _tabCtrl,
        children: const [
          _AdminUsersTab(),
          _AdminDepartmentsTab(),
          _AdminCategoriesTab(),
          _AdminAuditTab(),
        ],
      ),
    );
  }
}

class _AdminUsersTab extends StatefulWidget {
  const _AdminUsersTab();

  @override
  State<_AdminUsersTab> createState() => _AdminUsersTabState();
}

class _AdminUsersTabState extends State<_AdminUsersTab> {
  List<Map<String, dynamic>> _users = [];
  List<String> _depts = [];

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final db = ArchiveDbService.instance.db!;
    final u = await db.query('users', orderBy: 'id ASC');
    final d = await db.query('departments', orderBy: 'id ASC');
    setState(() {
      _users = u;
      _depts = d.map((e) => e['name'].toString()).toList();
    });
  }

  Future<void> _openUserEditor({Map<String, dynamic>? existingUser}) async {
    final isEdit = existingUser != null;
    final userCtrl = TextEditingController(text: isEdit ? existingUser['username'].toString() : '');
    final passCtrl = TextEditingController();
    String role = isEdit ? existingUser['role_level'].toString() : 'operator';
    String dept = isEdit && _depts.contains(existingUser['department'].toString())
        ? existingUser['department'].toString()
        : (_depts.isNotEmpty ? _depts.first : 'المدير العام');

    bool cAdd = isEdit ? ((existingUser['can_add'] as int? ?? 1) == 1) : true;
    bool cEdit = isEdit ? ((existingUser['can_edit'] as int? ?? 1) == 1) : true;
    bool cDel = isEdit ? ((existingUser['can_delete'] as int? ?? 0) == 1) : false;
    bool cTrans = isEdit ? ((existingUser['can_transfer'] as int? ?? 1) == 1) : true;
    bool cRep = isEdit ? ((existingUser['can_reports'] as int? ?? 1) == 1) : true;
    bool cCiv = isEdit ? ((existingUser['can_civil_lookup'] as int? ?? 1) == 1) : true;
    bool cClass = isEdit
        ? ((existingUser['can_classify'] as int? ?? 1) == 1)
        : ArchiveDbService.instance.isStandardCriminalDepartment(dept);
    bool active = isEdit ? ((existingUser['is_active'] as int? ?? 1) == 1) : true;

    await showDialog(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setSt) => AlertDialog(
          backgroundColor: const Color(0xFF132638),
          title: Text(isEdit ? 'تعديل صلاحيات المستخدم' : 'إضافة مستخدم جديد', style: const TextStyle(color: Color(0xFFFBBF24))),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                TextField(
                  controller: userCtrl,
                  enabled: !isEdit,
                  decoration: const InputDecoration(labelText: 'اسم المستخدم (أو رقم الهوية)'),
                ),
                const SizedBox(height: 8),
                TextField(
                  controller: passCtrl,
                  obscureText: true,
                  decoration: InputDecoration(
                    labelText: isEdit ? 'كلمة مرور جديدة (اتركها فارغة للإبقاء)' : 'كلمة المرور',
                  ),
                ),
                const SizedBox(height: 8),
                DropdownButtonFormField<String>(
                  value: role,
                  decoration: const InputDecoration(labelText: 'المستوى الوظيفي'),
                  items: const [
                    DropdownMenuItem(value: 'admin', child: Text('مدير عام (كامل الصلاحيات)')),
                    DropdownMenuItem(value: 'dept_head', child: Text('رئيس قسم')),
                    DropdownMenuItem(value: 'operator', child: Text('مدخل بيانات / محقق')),
                  ],
                  onChanged: (v) => setSt(() => role = v ?? 'operator'),
                ),
                const SizedBox(height: 8),
                DropdownButtonFormField<String>(
                  value: dept,
                  decoration: const InputDecoration(labelText: 'القسم التابع له'),
                  items: _depts.map((d) => DropdownMenuItem(value: d, child: Text(d))).toList(),
                  onChanged: (v) {
                    final nextDept = v ?? dept;
                    setSt(() {
                      dept = nextDept;
                      if (!isEdit) {
                        cClass = ArchiveDbService.instance.isStandardCriminalDepartment(nextDept);
                      }
                    });
                  },
                ),
                const Divider(),
                CheckboxListTile(value: cAdd, title: const Text('إدخال ملفات/إشارات جديدة'), onChanged: (v) => setSt(() => cAdd = v ?? false)),
                CheckboxListTile(value: cEdit, title: const Text('تعديل بيانات الملفات والإجراءات'), onChanged: (v) => setSt(() => cEdit = v ?? false)),
                CheckboxListTile(value: cDel, title: const Text('حذف الملفات (صلاحية حساسة)'), onChanged: (v) => setSt(() => cDel = v ?? false)),
                CheckboxListTile(value: cTrans, title: const Text('إحالة وتحويل الملفات بين الأقسام'), onChanged: (v) => setSt(() => cTrans = v ?? false)),
                CheckboxListTile(value: cRep, title: const Text('عرض التقارير والإحصائيات'), onChanged: (v) => setSt(() => cRep = v ?? false)),
                CheckboxListTile(value: cCiv, title: const Text('الربط بالسجل المدني'), onChanged: (v) => setSt(() => cCiv = v ?? false)),
                CheckboxListTile(value: cClass, title: const Text('تفعيل التصنيفات الجنائية/الأمنية الافتراضية'), onChanged: (v) => setSt(() => cClass = v ?? false)),
                SwitchListTile(value: active, title: const Text('الحساب نشط ومفعّل'), onChanged: (v) => setSt(() => active = v)),
              ],
            ),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('إلغاء')),
            ElevatedButton(
              onPressed: () async {
                final uName = userCtrl.text.trim();
                final pRaw = passCtrl.text.trim();
                if (uName.isEmpty || (!isEdit && pRaw.isEmpty)) return;

                final map = <String, dynamic>{
                  'role_level': role,
                  'department': dept,
                  'can_add': cAdd ? 1 : 0,
                  'can_edit': cEdit ? 1 : 0,
                  'can_delete': cDel ? 1 : 0,
                  'can_transfer': cTrans ? 1 : 0,
                  'can_reports': cRep ? 1 : 0,
                  'can_civil_lookup': cCiv ? 1 : 0,
                  'can_classify': cClass ? 1 : 0,
                  'is_active': active ? 1 : 0,
                };
                if (pRaw.isNotEmpty) {
                  map['password_hash'] = sha256Text(pRaw);
                }

                final db = ArchiveDbService.instance.db!;
                if (isEdit) {
                  await db.update('users', map, where: 'id = ?', whereArgs: [existingUser['id']]);
                } else {
                  map['username'] = uName;
                  await db.insert('users', map);
                }
                if (ctx.mounted) Navigator.pop(ctx);
                _load();
              },
              child: const Text('حفظ'),
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: ListView.builder(
        padding: const EdgeInsets.all(12),
        itemCount: _users.length,
        itemBuilder: (_, idx) {
          final u = _users[idx];
          final isAct = (u['is_active'] as int? ?? 1) == 1;
          return Card(
            color: const Color(0xFF132638),
            child: ListTile(
              leading: CircleAvatar(
                backgroundColor: isAct ? const Color(0xFF0284C7) : Colors.grey,
                child: const Icon(Icons.person, color: Colors.white),
              ),
              title: Text('${u['username']} (${u['department']})', style: const TextStyle(fontWeight: FontWeight.bold)),
              subtitle: Text('المستوى: ${u['role_level']} | الحالة: ${isAct ? "نشط" : "معطّل"}'),
              trailing: IconButton(
                icon: const Icon(Icons.edit, color: Color(0xFFFBBF24)),
                onPressed: () => _openUserEditor(existingUser: u),
              ),
            ),
          );
        },
      ),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: () => _openUserEditor(),
        icon: const Icon(Icons.person_add),
        label: const Text('إضافة مستخدم'),
      ),
    );
  }
}

class _AdminDepartmentsTab extends StatefulWidget {
  const _AdminDepartmentsTab();

  @override
  State<_AdminDepartmentsTab> createState() => _AdminDepartmentsTabState();
}

class _AdminDepartmentsTabState extends State<_AdminDepartmentsTab> {
  final _ctrl = TextEditingController();
  List<Map<String, dynamic>> _rows = [];

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final r = await ArchiveDbService.instance.db!.query('departments', orderBy: 'id ASC');
    setState(() => _rows = r);
  }

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.all(14),
      child: Column(
        children: [
          Row(
            children: [
              Expanded(
                child: TextField(
                  controller: _ctrl,
                  decoration: const InputDecoration(labelText: 'اسم قسم / إدارة جديدة', border: OutlineInputBorder()),
                ),
              ),
              const SizedBox(width: 8),
              ElevatedButton(
                onPressed: () async {
                  final v = _ctrl.text.trim();
                  if (v.isEmpty) return;
                  await ArchiveDbService.instance.db!.insert('departments', {'name': v}, conflictAlgorithm: ConflictAlgorithm.ignore);
                  _ctrl.clear();
                  _load();
                },
                child: const Text('إضافة'),
              ),
            ],
          ),
          const SizedBox(height: 12),
          Expanded(
            child: ListView.builder(
              itemCount: _rows.length,
              itemBuilder: (_, idx) {
                final d = _rows[idx];
                return Card(
                  color: const Color(0xFF132638),
                  child: ListTile(
                    title: Text(d['name'].toString()),
                    trailing: IconButton(
                      icon: const Icon(Icons.delete_outline, color: Colors.redAccent),
                      onPressed: () async {
                        await ArchiveDbService.instance.db!.delete('departments', where: 'id = ?', whereArgs: [d['id']]);
                        _load();
                      },
                    ),
                  ),
                );
              },
            ),
          ),
        ],
      ),
    );
  }
}

class _AdminCategoriesTab extends StatefulWidget {
  const _AdminCategoriesTab();

  @override
  State<_AdminCategoriesTab> createState() => _AdminCategoriesTabState();
}

class _AdminCategoriesTabState extends State<_AdminCategoriesTab> {
  final _mainCtrl = TextEditingController();
  final _subCtrl = TextEditingController();
  List<String> _mains = [];
  String? _selectedMain;
  List<Map<String, dynamic>> _subs = [];

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final db = ArchiveDbService.instance.db!;
    final mRows = await db.query('main_categories', orderBy: 'id ASC');
    final list = mRows.map((e) => e['name'].toString()).toList();
    final activeMain = (_selectedMain != null && list.contains(_selectedMain)) ? _selectedMain : (list.isNotEmpty ? list.first : null);
    final sRows = activeMain == null ? <Map<String, dynamic>>[] : await db.query('sub_categories', where: 'main_category = ?', whereArgs: [activeMain]);
    setState(() {
      _mains = list;
      _selectedMain = activeMain;
      _subs = sRows;
    });
  }

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.all(14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(child: TextField(controller: _mainCtrl, decoration: const InputDecoration(labelText: 'تصنيف رئيسي جديد', border: OutlineInputBorder()))),
              const SizedBox(width: 8),
              ElevatedButton(
                onPressed: () async {
                  final v = _mainCtrl.text.trim();
                  if (v.isEmpty) return;
                  await ArchiveDbService.instance.db!.insert('main_categories', {'name': v}, conflictAlgorithm: ConflictAlgorithm.ignore);
                  _mainCtrl.clear();
                  _load();
                },
                child: const Text('إضافة'),
              ),
            ],
          ),
          const SizedBox(height: 10),
          if (_mains.isNotEmpty)
            DropdownButtonFormField<String>(
              value: _selectedMain,
              decoration: const InputDecoration(labelText: 'اختر التصنيف الرئيسي لعرض بنوده الفرعية', border: OutlineInputBorder()),
              items: _mains.map((m) => DropdownMenuItem(value: m, child: Text(m))).toList(),
              onChanged: (v) {
                _selectedMain = v;
                _load();
              },
            ),
          const SizedBox(height: 10),
          Row(
            children: [
              Expanded(child: TextField(controller: _subCtrl, decoration: const InputDecoration(labelText: 'تصنيف فرعي جديد', border: OutlineInputBorder()))),
              const SizedBox(width: 8),
              ElevatedButton(
                onPressed: () async {
                  final v = _subCtrl.text.trim();
                  if (v.isEmpty || _selectedMain == null) return;
                  await ArchiveDbService.instance.db!.insert('sub_categories', {'main_category': _selectedMain!, 'sub_name': v}, conflictAlgorithm: ConflictAlgorithm.ignore);
                  _subCtrl.clear();
                  _load();
                },
                child: const Text('إضافة'),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Expanded(
            child: ListView.builder(
              itemCount: _subs.length,
              itemBuilder: (_, idx) {
                final s = _subs[idx];
                return Card(
                  color: const Color(0xFF132638),
                  child: ListTile(
                    title: Text(s['sub_name'].toString()),
                    trailing: IconButton(
                      icon: const Icon(Icons.delete_outline, color: Colors.redAccent),
                      onPressed: () async {
                        await ArchiveDbService.instance.db!.delete('sub_categories', where: 'id = ?', whereArgs: [s['id']]);
                        _load();
                      },
                    ),
                  ),
                );
              },
            ),
          ),
        ],
      ),
    );
  }
}

class _AdminAuditTab extends StatelessWidget {
  const _AdminAuditTab();

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<List<Map<String, dynamic>>>(
      future: ArchiveDbService.instance.db!.query('audit_logs', orderBy: 'id DESC', limit: 150),
      builder: (_, snap) {
        if (!snap.hasData) return const Center(child: CircularProgressIndicator());
        final logs = snap.data!;
        if (logs.isEmpty) return const Center(child: Text('لا توجد عمليات مسجلة في سجل الرقابة حتى الآن.'));
        return ListView.builder(
          padding: const EdgeInsets.all(12),
          itemCount: logs.length,
          itemBuilder: (_, idx) {
            final l = logs[idx];
            return Card(
              color: const Color(0xFF132638),
              child: ListTile(
                leading: const Icon(Icons.security, color: Color(0xFFFBBF24)),
                title: Text('${l['action_type']} — ${l['target_info']}', style: const TextStyle(fontSize: 13, fontWeight: FontWeight.bold)),
                subtitle: Text('المستخدم: ${l['username']} (${l['department']}) | ${l['created_at'].toString().substring(0, 16).replaceFirst('T', ' ')}', style: const TextStyle(fontSize: 11.5)),
              ),
            );
          },
        );
      },
    );
  }
}
