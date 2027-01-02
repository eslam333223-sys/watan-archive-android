import 'dart:convert';
import 'dart:io';
import 'package:excel/excel.dart' as xl;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart';
import 'package:path/path.dart' as p;
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:share_plus/share_plus.dart';
import 'package:sqflite/sqflite.dart';
import 'db_and_backup.dart';
import 'package:flutter_tesseract_ocr/flutter_tesseract_ocr.dart';
import 'package:image_picker/image_picker.dart';
import 'package:file_picker/file_picker.dart';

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
  final VoidCallback? onExitPreviewPressed;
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
    this.onExitPreviewPressed,
    this.onOpenSignalDetail,
  });

  @override
  State<ReportsAndStatsPage> createState() => _ReportsAndStatsPageState();
}

class _ReportsAndStatsPageState extends State<ReportsAndStatsPage> {
  String _period = 'الكل';
  late String _selectedDeptFilter;
  bool _includePersons = true;
  bool _loading = true;

  List<String> _availableDepts = [];
  List<Map<String, dynamic>> _filteredSignals = [];
  Map<String, List<Map<String, dynamic>>> _personsBySignal = {};
  Map<String, List<Map<String, dynamic>>> _historyBySignal = {};
  Map<String, int> _statusCounts = {};
  Map<String, int> _mainCategoryCounts = {};
  Map<String, Map<String, int>> _subCategoryCountsByMain = {};
  Map<String, int> _topSubCategories = {};
  Map<String, int> _exhibitCounts = {};
  Map<String, Map<String, int>> _deptBreakdown = {};

  int _totalSuspects = 0;
  int _totalDetained = 0;
  int _totalSearchInquiries = 0;

  final List<String> _periods = ['الكل', 'يومي', 'أسبوعي', 'شهري', 'ربعي', 'نصف سنوي', 'سنوي'];

  @override
  void initState() {
    super.initState();
    _selectedDeptFilter = (widget.isAdmin || ArchiveDbService.instance.isPreviewMode) ? 'جميع الأقسام' : widget.currentDepartment;
    _loadReportData();
  }

  DateTime? _getStartDateForPeriod(String pName) {
    if (pName == 'الكل') return null;
    final now = DateTime.now();
    switch (pName) {
      case 'يومي':
        return DateTime(now.year, now.month, now.day);
      case 'أسبوعي':
        return now.subtract(const Duration(days: 7));
      case 'شهري':
        return DateTime(now.year, now.month - 1, now.day);
      case 'ربعي':
        return DateTime(now.year, now.month - 3, now.day);
      case 'نصف سنوي':
        return DateTime(now.year, now.month - 6, now.day);
      case 'سنوي':
        return DateTime(now.year - 1, now.month, now.day);
      default:
        return null;
    }
  }

  Future<void> _loadReportData() async {
    setState(() => _loading = true);
    final db = ArchiveDbService.instance.db!;

    final dRows = await db.query('departments', orderBy: 'id ASC');
    final depts = <String>[
      if (widget.isAdmin || ArchiveDbService.instance.isPreviewMode) 'جميع الأقسام',
      ...dRows.map((e) => e['name'].toString()),
    ];

    final whereClauses = <String>[];
    final whereArgs = <dynamic>[];

    if (_selectedDeptFilter != 'جميع الأقسام') {
      whereClauses.add('department = ?');
      whereArgs.add(_selectedDeptFilter);
    }

    final startDt = _getStartDateForPeriod(_period);
    if (startDt != null) {
      whereClauses.add('created_at >= ?');
      whereArgs.add(DateFormat('yyyy-MM-dd 00:00:00').format(startDt));
    }

    final rows = await db.query(
      'signals',
      where: whereClauses.isEmpty ? null : whereClauses.join(' AND '),
      whereArgs: whereArgs.isEmpty ? null : whereArgs,
      orderBy: 'created_at DESC',
    );

    final pMap = <String, List<Map<String, dynamic>>>{};
    final hMap = <String, List<Map<String, dynamic>>>{};
    final stCounts = <String, int>{for (final s in kSignalActionStatuses) s: 0};
    final mainCounts = <String, int>{};
    final subCounts = <String, Map<String, int>>{};
    final flatSubCounts = <String, int>{};
    final exCounts = <String, int>{};
    final dBreak = <String, Map<String, int>>{};

    int suspects = 0;
    int detained = 0;
    int searchInq = 0;

    for (final r in rows) {
      final uid = r['signal_uid'].toString();
      final deptName = r['department'].toString();
      final st = r['status'].toString();
      stCounts[st] = (stCounts[st] ?? 0) + 1;

      dBreak.putIfAbsent(deptName, () => {'total': 0, 'done': 0, 'suspects': 0, 'search': 0});
      dBreak[deptName]!['total'] = (dBreak[deptName]!['total'] ?? 0) + 1;
      if (kClosedActionStatuses.contains(st)) {
        dBreak[deptName]!['done'] = (dBreak[deptName]!['done'] ?? 0) + 1;
      }

      final mainCat = (r['main_category'] ?? '').toString().trim().isNotEmpty
          ? r['main_category'].toString().trim()
          : 'تصنيفات عامة / سابقة';
      final subCat = (r['sub_category'] ?? '').toString().trim().isNotEmpty
          ? r['sub_category'].toString().trim()
          : (r['task_type'] ?? 'غير محدد').toString().trim();

      if (subCat.contains('بحث وتحري')) {
        searchInq++;
        dBreak[deptName]!['search'] = (dBreak[deptName]!['search'] ?? 0) + 1;
      }

      mainCounts[mainCat] = (mainCounts[mainCat] ?? 0) + 1;
      subCounts.putIfAbsent(mainCat, () => {});
      subCounts[mainCat]![subCat] = (subCounts[mainCat]![subCat] ?? 0) + 1;
      flatSubCounts[subCat] = (flatSubCounts[subCat] ?? 0) + 1;

      final exhibit = (r['attached_exhibits'] ?? '').toString().trim();
      if (exhibit.isNotEmpty && exhibit != 'لا يوجد مبرزات') {
        exCounts[exhibit] = (exCounts[exhibit] ?? 0) + 1;
      }

      final persons = await db.query('signal_persons', where: 'signal_uid = ?', whereArgs: [uid]);
      pMap[uid] = persons.map((e) => Map<String, dynamic>.from(e)).toList();
      for (final pr in persons) {
        final role = pr['person_role'].toString();
        if (role == 'مشتبه به' || role == 'متهم' || role == 'مطلوب') {
          suspects++;
          dBreak[deptName]!['suspects'] = (dBreak[deptName]!['suspects'] ?? 0) + 1;
        }
        if (role == 'موقوف') {
          detained++;
        }
      }

      final hist = await db.query('signal_status_history', where: 'signal_uid = ?', whereArgs: [uid], orderBy: 'id ASC');
      hMap[uid] = hist.map((e) => Map<String, dynamic>.from(e)).toList();
    }

    final sortedTop = flatSubCounts.entries.toList()..sort((a, b) => b.value.compareTo(a.value));
    final topMap = <String, int>{for (final e in sortedTop.take(6)) e.key: e.value};

    if (!mounted) return;
    setState(() {
      _availableDepts = depts;
      _filteredSignals = rows.map((e) => Map<String, dynamic>.from(e)).toList();
      _personsBySignal = pMap;
      _historyBySignal = hMap;
      _statusCounts = stCounts;
      _mainCategoryCounts = mainCounts;
      _subCategoryCountsByMain = subCounts;
      _topSubCategories = topMap;
      _exhibitCounts = exCounts;
      _deptBreakdown = dBreak;
      _totalSuspects = suspects;
      _totalDetained = detained;
      _totalSearchInquiries = searchInq;
      _loading = false;
    });
  }

  String _formatHistorySummary(String uid) {
    final list = _historyBySignal[uid] ?? [];
    if (list.isEmpty) return '';
    return list.map((h) => '${h['status_name']} (${h['action_time']})').join(' -> ');
  }
  Future<void> _exportExcel() async {
    final excel = xl.Excel.createExcel();
    final sheet = excel['سجل الملفات التفصيلي'];
    final statsSheet = excel['الإحصائية العددية'];
    excel.delete('Sheet1');

    final headers = <String>[
      'رقم الاستدلال / الملف',
      'النوع',
      'القسم',
      'التصنيف الرئيسي',
      'التصنيف الفرعي',
      'الضابط المكلف',
      'تاريخ التكليف',
      'تاريخ الواقعة',
      'مكان الواقعة',
      'المبرزات المرفقة',
      'الجهة',
      'الموضوع',
      'خانات القسم المخصصة',
      'الإجراء / الحالة الحالية',
      'تاريخ الإدخال',
      'السجل الزمني للإجراءات',
      if (_includePersons) 'الأشخاص المرتبطون',
    ];
    sheet.appendRow(headers.map((h) => xl.TextCellValue(h)).toList());

    for (final s in _filteredSignals) {
      final uid = s['signal_uid'].toString();
      final persons = _personsBySignal[uid] ?? [];
      final pText = persons.map((pr) => '${pr['full_name']} (${pr['person_id']} - ${pr['person_role']})').join(' | ');
      final mainCat = (s['main_category'] ?? '').toString().isNotEmpty ? s['main_category'].toString() : '-';
      final subCat = (s['sub_category'] ?? '').toString().isNotEmpty ? s['sub_category'].toString() : s['task_type'].toString();

      String customTxt = '';
      try {
        final cf = jsonDecode((s['custom_fields_json'] ?? '{}').toString()) as Map<String, dynamic>;
        customTxt = cf.entries.where((e) => e.value.toString().trim().isNotEmpty).map((e) => '${e.key}: ${e.value}').join(' | ');
      } catch (_) {}

      sheet.appendRow([
        xl.TextCellValue(s['signal_number'].toString()),
        xl.TextCellValue(s['direction'].toString()),
        xl.TextCellValue(s['department'].toString()),
        xl.TextCellValue(mainCat),
        xl.TextCellValue(subCat),
        xl.TextCellValue((s['assigned_officer_name'] ?? '').toString()),
        xl.TextCellValue((s['assignment_date'] ?? '').toString()),
        xl.TextCellValue((s['incident_date'] ?? '').toString()),
        xl.TextCellValue((s['incident_location'] ?? '').toString()),
        xl.TextCellValue((s['attached_exhibits'] ?? '').toString()),
        xl.TextCellValue(s['external_entity'].toString()),
        xl.TextCellValue(s['subject'].toString()),
        xl.TextCellValue(customTxt),
        xl.TextCellValue(s['status'].toString()),
        xl.TextCellValue(s['created_at'].toString()),
        xl.TextCellValue(_formatHistorySummary(uid)),
        if (_includePersons) xl.TextCellValue(pText),
      ]);
    }

    statsSheet.appendRow([xl.TextCellValue('التصنيف الرئيسي'), xl.TextCellValue('التصنيف الفرعي'), xl.TextCellValue('العدد')]);
    _mainCategoryCounts.forEach((mKey, mVal) {
      statsSheet.appendRow([xl.TextCellValue(mKey), xl.TextCellValue('--- إجمالي التصنيف ---'), xl.IntCellValue(mVal)]);
      final subs = _subCategoryCountsByMain[mKey] ?? {};
      subs.forEach((sKey, sVal) {
        statsSheet.appendRow([xl.TextCellValue(mKey), xl.TextCellValue(sKey), xl.IntCellValue(sVal)]);
      });
    });

    final bytes = excel.encode();
    if (bytes == null) return;
    final outPath = p.join(ArchiveDbService.instance.rootDir, 'التقرير_الإحصائي_${_period}_${DateTime.now().millisecondsSinceEpoch}.xlsx');
    await File(outPath).writeAsBytes(bytes);
    await Share.shareXFiles([XFile(outPath)], text: 'التقرير الإحصائي ($_period) - إدارة المباحث العامة');
  }

  Future<void> _exportWordDoc() async {
    final sb = StringBuffer();
    sb.writeln('<html dir="rtl" lang="ar"><head><meta charset="utf-8"><style>');
    sb.writeln('body { font-family: Arial, sans-serif; direction: rtl; }');
    sb.writeln('table { width: 100%; border-collapse: collapse; margin-top: 12px; }');
    sb.writeln('th, td { border: 1px solid #333; padding: 6px; text-align: right; font-size: 11px; }');
    sb.writeln('th { background-color: #1E293B; color: #FFFFFF; }');
    sb.writeln('</style></head><body>');
    sb.writeln('<h2 style="text-align:center;">إدارة المباحث العامة - وطن للأرشيف الإلكتروني</h2>');
    sb.writeln('<h3 style="text-align:center;">التقرير الإحصائي الشامل ($_period) - النطاق: $_selectedDeptFilter</h3>');
    sb.writeln('<p><b>إجمالي الملفات:</b> ${_filteredSignals.length} | <b>المشتبه بهم:</b> $_totalSuspects | <b>الموقوفون:</b> $_totalDetained</p>');

    sb.writeln('<h4>أولاً: الإحصائية العددية حسب الإجراءات:</h4><table><tr>');
    for (final st in kSignalActionStatuses) {
      sb.writeln('<th>$st</th>');
    }
    sb.writeln('</tr><tr>');
    for (final st in kSignalActionStatuses) {
      sb.writeln('<td style="text-align:center;font-weight:bold;">${_statusCounts[st] ?? 0}</td>');
    }
    sb.writeln('</tr></table>');

    sb.writeln('<h4>ثانياً: الإحصائية العددية لكل تصنيف رئيسي وفرعي:</h4>');
    sb.writeln('<table><tr><th>التصنيف الرئيسي</th><th>التصنيف الفرعي</th><th>العدد</th></tr>');
    _mainCategoryCounts.forEach((mKey, mVal) {
      sb.writeln('<tr style="background:#E2E8F0;"><td colspan="2"><b>$mKey</b></td><td><b>$mVal</b></td></tr>');
      final subs = _subCategoryCountsByMain[mKey] ?? {};
      subs.forEach((sKey, sVal) {
        sb.writeln('<tr><td></td><td>$sKey</td><td>$sVal</td></tr>');
      });
    });
    sb.writeln('</table>');

    sb.writeln('<h4>ثالثاً: سجل الملفات التفصيلي:</h4>');
    sb.writeln('<table><tr><th>رقم الملف</th><th>القسم</th><th>التصنيف</th><th>الضابط المكلف</th><th>تاريخ الواقعة</th><th>مكان الواقعة</th><th>الموضوع</th><th>الإجراء</th>');
    if (_includePersons) sb.writeln('<th>الأشخاص المرتبطون</th>');
    sb.writeln('</tr>');

    for (final s in _filteredSignals) {
      final uid = s['signal_uid'].toString();
      final persons = _personsBySignal[uid] ?? [];
      final pText = persons.map((pr) => '${pr['full_name']} (${pr['person_id']} - ${pr['person_role']})').join('<br>');
      final mainCat = (s['main_category'] ?? '').toString();
      final subCat = (s['sub_category'] ?? '').toString().isNotEmpty ? s['sub_category'].toString() : s['task_type'].toString();
      sb.writeln('<tr><td>${s['signal_number']}</td><td>${s['department']}</td><td>$mainCat - $subCat</td><td>${s['assigned_officer_name'] ?? ''}</td><td>${s['incident_date'] ?? ''}</td><td>${s['incident_location'] ?? ''}</td><td>${s['subject']}</td><td>${s['status']}</td>');
      if (_includePersons) sb.writeln('<td>$pText</td>');
      sb.writeln('</tr>');
    }
    sb.writeln('</table></body></html>');

    final outPath = p.join(ArchiveDbService.instance.rootDir, 'التقرير_الشامل_${_period}_${DateTime.now().millisecondsSinceEpoch}.doc');
    await File(outPath).writeAsBytes(utf8.encode(sb.toString()));
    await Share.shareXFiles([XFile(outPath)], text: 'تقرير Word ($_period) - إدارة المباحث العامة');
  }

  Future<void> _exportPdf() async {
    final pdf = pw.Document();
    pdf.addPage(
      pw.MultiPage(
        pageFormat: PdfPageFormat.a4.landscape,
        build: (ctx) => [
          pw.Header(level: 0, text: 'Watan Archive Report ($_period) | Total Files: ${_filteredSignals.length}'),
          pw.TableHelper.fromTextArray(
            headers: ['Ref #', 'Department', 'Category', 'Officer', 'Location', 'Subject', 'Status'],
            data: _filteredSignals.map((s) {
              final subCat = (s['sub_category'] ?? '').toString().isNotEmpty ? s['sub_category'].toString() : s['task_type'].toString();
              return [
                s['signal_number'].toString(),
                s['department'].toString(),
                subCat,
                (s['assigned_officer_name'] ?? '').toString(),
                (s['incident_location'] ?? '').toString(),
                s['subject'].toString(),
                s['status'].toString(),
              ];
            }).toList(),
          ),
        ],
      ),
    );

    final outPath = p.join(ArchiveDbService.instance.rootDir, 'تقرير_${_period}_${DateTime.now().millisecondsSinceEpoch}.pdf');
    await File(outPath).writeAsBytes(await pdf.save());
    await Share.shareXFiles([XFile(outPath)], text: 'تقرير PDF ($_period) - إدارة المباحث العامة');
  }

  Future<void> _showQuickInquiryDialog() async {
    final qCtrl = TextEditingController();
    List<Map<String, dynamic>> civilRes = [];
    List<Map<String, dynamic>> caseRes = [];
    bool loading = false;
    bool searched = false;

    await showDialog(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setSt) => AlertDialog(
          backgroundColor: const Color(0xFF132638),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(18),
            side: const BorderSide(color: Color(0xFFD4AF37), width: 1.2),
          ),
          title: const Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(Icons.person_search, color: Color(0xFFFBBF24)),
              SizedBox(width: 8),
              Text('استعلام سريع وموحد', style: TextStyle(fontSize: 16, color: Color(0xFFFBBF24), fontWeight: FontWeight.bold)),
            ],
          ),
          content: SizedBox(
            width: double.maxFinite,
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: TextField(
                          controller: qCtrl,
                          decoration: const InputDecoration(
                            labelText: 'رقم الهوية أو الاسم أو رقم الملف',
                            border: OutlineInputBorder(),
                          ),
                          onSubmitted: (_) async {
                            if (qCtrl.text.trim().isEmpty) return;
                            setSt(() => loading = true);
                            final res = await ArchiveDbService.instance.unifiedQuickInquiry(qCtrl.text);
                            setSt(() {
                              civilRes = List<Map<String, dynamic>>.from(res['civil']);
                              caseRes = List<Map<String, dynamic>>.from(res['cases']);
                              loading = false;
                              searched = true;
                            });
                          },
                        ),
                      ),
                      const SizedBox(width: 8),
                      CircleAvatar(
                        radius: 22,
                        backgroundColor: const Color(0xFF0284C7),
                        child: IconButton(
                          icon: loading
                              ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
                              : const Icon(Icons.search, color: Colors.white),
                          onPressed: () async {
                            if (qCtrl.text.trim().isEmpty) return;
                            setSt(() => loading = true);
                            final res = await ArchiveDbService.instance.unifiedQuickInquiry(qCtrl.text);
                            setSt(() {
                              civilRes = List<Map<String, dynamic>>.from(res['civil']);
                              caseRes = List<Map<String, dynamic>>.from(res['cases']);
                              loading = false;
                              searched = true;
                            });
                          },
                        ),
                      ),
                    ],
                  ),
                  if (searched) ...[
                    const SizedBox(height: 12),
                    Text('نتائج الملفات والأرشيف (${caseRes.length}):', style: const TextStyle(fontWeight: FontWeight.bold, color: Color(0xFF38BDF8), fontSize: 13)),
                    if (caseRes.isEmpty)
                      const Padding(
                        padding: EdgeInsets.symmetric(vertical: 4),
                        child: Text('لا توجد ملفات مطابقة في الأرشيف.', style: TextStyle(fontSize: 12, color: Colors.white54)),
                      )
                    else
                      ...caseRes.map((c) => Card(
                            color: const Color(0xFF0A141E),
                            child: ListTile(
                              dense: true,
                              onTap: () {
                                Navigator.pop(ctx);
                                if (widget.onOpenSignalDetail != null) {
                                  widget.onOpenSignalDetail!(c);
                                }
                              },
                              title: Text('ملف ${c['signal_number']} | ${c['subject']}', style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 12.5, color: Color(0xFFFBBF24))),
                              subtitle: Text(
                                'القسم: ${c['department']} | الحالة: ${c['status']}${c['_matched_person'] != null ? '\nالمرتبط: ${c['_matched_person']}' : ''}',
                                style: const TextStyle(fontSize: 11.5),
                              ),
                              trailing: const Icon(Icons.open_in_new, size: 16, color: Color(0xFF38BDF8)),
                            ),
                          )),
                    const Divider(),
                    Text('نتائج السجل المدني (${civilRes.length}):', style: const TextStyle(fontWeight: FontWeight.bold, color: Color(0xFF22C55E), fontSize: 13)),
                    if (civilRes.isEmpty)
                      const Padding(
                        padding: EdgeInsets.symmetric(vertical: 4),
                        child: Text('لا توجد نتائج في السجل المدني.', style: TextStyle(fontSize: 12, color: Colors.white54)),
                      )
                    else
                      ...civilRes.map((pItem) => Card(
                            color: const Color(0xFF0A141E),
                            child: ListTile(
                              dense: true,
                              title: Text(pItem['full_name'].toString(), style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 12.5, color: Color(0xFF22C55E))),
                              subtitle: Text('هوية: ${pItem['id']} | ${pItem['governorate']} | الأم: ${pItem['mother_name']} | جوال: ${pItem['mobile']}', style: const TextStyle(fontSize: 11)),
                            ),
                          )),
                  ],
                ],
              ),
            ),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('إغلاق', style: TextStyle(color: Color(0xFF38BDF8)))),
          ],
        ),
      ),
    );
  }

  void _openFilteredCasesSheet(String title, List<Map<String, dynamic>> casesList) {
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: const Color(0xFF132638),
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
        side: BorderSide(color: Color(0xFFD4AF37), width: 1.2),
      ),
      builder: (ctx) => DraggableScrollableSheet(
        expand: false,
        initialChildSize: 0.72,
        maxChildSize: 0.92,
        builder: (_, scrollCtrl) => Column(
          children: [
            const SizedBox(height: 10),
            Container(width: 45, height: 4, decoration: BoxDecoration(color: Colors.white30, borderRadius: BorderRadius.circular(10))),
            Padding(
              padding: const EdgeInsets.all(14),
              child: Row(
                children: [
                  const Icon(Icons.folder_special, color: Color(0xFFFBBF24)),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text('$title (${casesList.length})', style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 15, color: Color(0xFFFBBF24))),
                  ),
                  IconButton(icon: const Icon(Icons.close), onPressed: () => Navigator.pop(ctx)),
                ],
              ),
            ),
            const Divider(height: 1),
            Expanded(
              child: casesList.isEmpty
                  ? const Center(child: Text('لا توجد ملفات مطابقة لهذا البند حالياً.', style: TextStyle(color: Colors.white60)))
                  : ListView.builder(
                      controller: scrollCtrl,
                      padding: const EdgeInsets.all(12),
                      itemCount: casesList.length,
                      itemBuilder: (_, i) {
                        final s = casesList[i];
                        final subCat = (s['sub_category'] ?? '').toString().isNotEmpty ? s['sub_category'].toString() : s['task_type'].toString();
                        return Card(
                          color: const Color(0xFF0A141E),
                          margin: const EdgeInsets.only(bottom: 8),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(12),
                            side: BorderSide(color: const Color(0xFFD4AF37).withOpacity(0.35)),
                          ),
                          child: InkWell(
                            borderRadius: BorderRadius.circular(12),
                            onTap: () {
                              Navigator.pop(ctx);
                              if (widget.onOpenSignalDetail != null) {
                                widget.onOpenSignalDetail!(s);
                              }
                            },
                            child: ListTile(
                              title: Text('${s['direction']} ${s['signal_number']} | ${s['subject']}', style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 13, color: Color(0xFFFBBF24))),
                              subtitle: Text(
                                'القسم: ${s['department']} | التصنيف: $subCat\nالحالة: ${s['status']} | التاريخ: ${s['assignment_date']}',
                                style: const TextStyle(fontSize: 11.5, color: Colors.white70),
                              ),
                              trailing: const Icon(Icons.arrow_forward_ios, size: 15, color: Color(0xFFFBBF24)),
                            ),
                          ),
                        );
                      },
                    ),
            ),
          ],
        ),
      ),
    );
  }
  @override
  Widget build(BuildContext context) {
    final total = _filteredSignals.length;
    final doneCount = kClosedActionStatuses.fold<int>(0, (sum, st) => sum + (_statusCounts[st] ?? 0));
    final inProgressCount = _statusCounts['قيد العمل'] ?? 0;
    final progressRatio = total == 0 ? 0.0 : (doneCount / total);
    final isPreview = ArchiveDbService.instance.isPreviewMode;

    return Scaffold(
      appBar: AppBar(
        title: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(Icons.shield, color: Color(0xFFFBBF24), size: 22),
            const SizedBox(width: 8),
            const Text('الإحصائيات الشاملة', style: TextStyle(fontSize: 17, fontWeight: FontWeight.bold, color: Color(0xFFFBBF24))),
          ],
        ),
        actions: [
          if (widget.canCivil)
            IconButton(
              icon: Icon(Icons.person_search, color: widget.civilConnected ? const Color(0xFF22C55E) : const Color(0xFFFBBF24)),
              tooltip: 'استعلام سريع وموحد',
              onPressed: _showQuickInquiryDialog,
            ),
          IconButton(
            icon: const Icon(Icons.refresh, color: Color(0xFF38BDF8)),
            tooltip: 'تحديث الإحصائيات',
            onPressed: _loadReportData,
          ),
          PopupMenuButton<String>(
            icon: const Icon(Icons.more_vert, color: Color(0xFFFBBF24)),
            color: const Color(0xFF132638),
            onSelected: (v) {
              if (v == 'dept_cats') {
                showModalBottomSheet(
                  context: context,
                  isScrollControlled: true,
                  backgroundColor: const Color(0xFF132638),
                  shape: const RoundedRectangleBorder(
                    borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
                    side: BorderSide(color: Color(0xFFD4AF37), width: 1.2),
                  ),
                  builder: (_) => DepartmentCategoriesManagerSheet(
                    department: widget.currentDepartment,
                    onUpdated: _loadReportData,
                  ),
                );
              } else if (v == 'civil' && widget.onConnectCivilPressed != null) {
                widget.onConnectCivilPressed!();
              } else if (v == 'officers' && widget.onImportOfficersPressed != null) {
                widget.onImportOfficersPressed!();
              } else if (v == 'backup' && widget.onBackupPressed != null) {
                widget.onBackupPressed!();
              } else if (v == 'security' && widget.onSecurityPrefsPressed != null) {
                widget.onSecurityPrefsPressed!();
              } else if (v == 'ocr') {
                showModalBottomSheet(
                  context: context,
                  isScrollControlled: true,
                  backgroundColor: const Color(0xFF132638),
                  builder: (_) => const OcrScannerSheet(),
                );
                
              } else if (v == 'admin' && widget.onOpenAdminCenterPressed != null) {
                widget.onOpenAdminCenterPressed!();
              } else if (v == 'logout' && widget.onLogoutPressed != null) {
                widget.onLogoutPressed!();
              } else if (v == 'exit_app') {
                SystemNavigator.pop();
              }
            },
            itemBuilder: (_) => [
              const PopupMenuItem(
                value: 'dept_cats',
                child: Row(children: [Icon(Icons.tune, color: Color(0xFFFBBF24), size: 20), SizedBox(width: 10), Text('إدارة تصنيفات وخانات القسم')]),
              ),
              if (widget.onConnectCivilPressed != null)
                const PopupMenuItem(
                  value: 'civil',
                  child: Row(children: [Icon(Icons.contact_phone, color: Color(0xFF38BDF8), size: 20), SizedBox(width: 10), Text('ربط قاعدة السجل المدني (aids.db)')]),
                ),
              if (widget.onImportOfficersPressed != null)
                const PopupMenuItem(
                  value: 'officers',
                  child: Row(children: [Icon(Icons.upload_file, color: Color(0xFFFBBF24), size: 20), SizedBox(width: 10), Text('استيراد كشف الضباط (Excel)')]),
                ),
              if (widget.onBackupPressed != null)
                const PopupMenuItem(
                  value: 'backup',
                  child: Row(children: [Icon(Icons.backup, color: Color(0xFF22C55E), size: 20), SizedBox(width: 10), Text('النسخ الاحتياطي، المعاينة والدمج')]),
                ),
              if (widget.onSecurityPrefsPressed != null)
                const PopupMenuItem(
                  value: 'security',
        child: Row(children: [Icon(Icons.security, color: Colors.purpleAccent, size: 20), SizedBox(width: 10), Text('إعدادات الأمان الشخصي')]),
                ),
                const PopupMenuItem(
                  value: 'ocr',
                  child: Row(children: [Icon(Icons.document_scanner, color: Color(0xFF38BDF8), size: 20), SizedBox(width: 10), Text('استخراج نص من صورة (OCR)')]),
                ),
              
              if (widget.isAdmin && widget.onOpenAdminCenterPressed != null)
                const PopupMenuItem(
                  value: 'admin',
                  child: Row(children: [Icon(Icons.admin_panel_settings, color: Colors.orangeAccent, size: 20), SizedBox(width: 10), Text('إدارة المستخدمين والصلاحيات')]),
                ),
              if (widget.onLogoutPressed != null)
                const PopupMenuItem(
                  value: 'logout',
                  child: Row(children: [Icon(Icons.logout, color: Colors.redAccent, size: 20), SizedBox(width: 10), Text('تسجيل الخروج', style: TextStyle(color: Colors.redAccent))]),
                ),
              const PopupMenuItem(
                value: 'exit_app',
                child: Row(children: [Icon(Icons.power_settings_new, color: Colors.red, size: 20), SizedBox(width: 10), Text('إغلاق البرنامج نهائياً', style: TextStyle(color: Colors.red, fontWeight: FontWeight.bold))]),
              ),
            ],
          ),
        ],
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : RefreshIndicator(
              onRefresh: _loadReportData,
              child: ListView(
                padding: const EdgeInsets.all(14),
                children: [
                  if (isPreview)
                    Container(
                      margin: const EdgeInsets.only(bottom: 12),
                      padding: const EdgeInsets.all(12),
                      decoration: BoxDecoration(
                        color: Colors.amber.shade900.withOpacity(0.35),
                        borderRadius: BorderRadius.circular(14),
                        border: Border.all(color: const Color(0xFFFBBF24), width: 1.5),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              const Icon(Icons.visibility, color: Color(0xFFFBBF24)),
                              const SizedBox(width: 8),
                              Expanded(
                                child: Text(
                                  'وضع المعاينة المستقلة: ${ArchiveDbService.instance.previewDepartmentName ?? ''}',
                                  style: const TextStyle(fontWeight: FontWeight.bold, color: Color(0xFFFBBF24), fontSize: 13.5),
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 4),
                          const Text(
                            'أنت تتصفح هذه النسخة بشكل معزول تماماً دون أي تأثير على قاعدة بياناتك.',
                            style: TextStyle(fontSize: 11.5, color: Colors.white70),
                          ),
                          const SizedBox(height: 8),
                          Row(
                            children: [
                              Expanded(
                                child: ElevatedButton.icon(
                                  style: ElevatedButton.styleFrom(backgroundColor: const Color(0xFFFBBF24), foregroundColor: Colors.black),
                                  icon: const Icon(Icons.exit_to_app, size: 18),
                                  label: const Text('إنهاء المعاينة والعودة لقاعدتي', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 12)),
                                  onPressed: widget.onExitPreviewPressed,
                                ),
                              ),
                            ],
                          ),
                        ],
                      ),
                    ),
                  Container(
                    padding: const EdgeInsets.all(14),
                    decoration: BoxDecoration(
                      gradient: const LinearGradient(colors: [Color(0xFF132638), Color(0xFF0E1D2C)]),
                      borderRadius: BorderRadius.circular(16),
                      border: Border.all(color: const Color(0xFFD4AF37), width: 1.2),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            const Icon(Icons.analytics, color: Color(0xFFFBBF24), size: 28),
                            const SizedBox(width: 10),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    'التقرير الإحصائي الشامل لعام ${DateTime.now().year}',
                                    style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 15, color: Color(0xFFFBBF24)),
                                  ),
                                  Text(
                                    'إدارة المباحث العامة • ${widget.currentDepartment}',
                                    style: const TextStyle(fontSize: 11.5, color: Colors.white70),
                                  ),
                                ],
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 12),
                        Row(
                          children: [
                            if (widget.onNewCasePressed != null && !isPreview)
                              Expanded(
                                child: ElevatedButton.icon(
                                  style: ElevatedButton.styleFrom(
                                    backgroundColor: const Color(0xFF16A34A),
                                    foregroundColor: Colors.white,
                                    padding: const EdgeInsets.symmetric(vertical: 11),
                                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                                  ),
                                  icon: const Icon(Icons.add_circle_outline, size: 19),
                                  label: const Text('إدخال ملف / معاملة جديدة', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 12.5)),
                                  onPressed: widget.onNewCasePressed,
                                ),
                              ),
                            if (widget.onNewCasePressed != null && !isPreview && widget.onOpenArchiveList != null)
                              const SizedBox(width: 8),
                            if (widget.onOpenArchiveList != null)
                              Expanded(
                                child: ElevatedButton.icon(
                                  style: ElevatedButton.styleFrom(
                                    backgroundColor: const Color(0xFF0284C7),
                                    foregroundColor: Colors.white,
                                    padding: const EdgeInsets.symmetric(vertical: 11),
                                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                                  ),
                                  icon: const Icon(Icons.folder_special, size: 19),
                                  label: const Text('سجل الملفات والأرشيف', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 12.5)),
                                  onPressed: widget.onOpenArchiveList,
                                ),
                              ),
                          ],
                        ),
                        if ((widget.isAdmin || isPreview) && _availableDepts.isNotEmpty) ...[
                          const SizedBox(height: 12),
                          DropdownButtonFormField<String>(
                            value: _availableDepts.contains(_selectedDeptFilter) ? _selectedDeptFilter : 'جميع الأقسام',
                            dropdownColor: const Color(0xFF132638),
                            decoration: const InputDecoration(
                              labelText: 'تصفية الإحصائيات حسب القسم',
                              isDense: true,
                              border: OutlineInputBorder(),
                              prefixIcon: Icon(Icons.account_balance, color: Color(0xFF38BDF8)),
                            ),
                            items: _availableDepts.map((d) => DropdownMenuItem(value: d, child: Text(d, style: const TextStyle(fontSize: 13)))).toList(),
                            onChanged: (v) {
                              if (v != null) {
                                setState(() => _selectedDeptFilter = v);
                                _loadReportData();
                              }
                            },
                          ),
                        ],
                        const SizedBox(height: 10),
                        SingleChildScrollView(
                          scrollDirection: Axis.horizontal,
                          child: Row(
                            children: _periods.map((per) {
                              final sel = _period == per;
                              return Padding(
                                padding: const EdgeInsets.only(left: 6),
                                child: ChoiceChip(
                                  label: Text(per, style: TextStyle(fontSize: 11.5, fontWeight: sel ? FontWeight.bold : FontWeight.normal, color: sel ? Colors.black : Colors.white)),
                                  selected: sel,
                                  selectedColor: const Color(0xFFFBBF24),
                                  onSelected: (_) {
                                    setState(() => _period = per);
                                    _loadReportData();
                                  },
                                ),
                              );
                            }).toList(),
                          ),
                        ),
                        const SizedBox(height: 10),
                        Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            Text('نسبة الإنجاز العام: ${(progressRatio * 100).toStringAsFixed(0)}%', style: const TextStyle(fontSize: 12, color: Color(0xFF22C55E), fontWeight: FontWeight.bold)),
                            Text('$doneCount من $total ملف', style: const TextStyle(fontSize: 11.5, color: Colors.white70)),
                          ],
                        ),
                        const SizedBox(height: 5),
                        ClipRRect(
                          borderRadius: BorderRadius.circular(8),
                          child: LinearProgressIndicator(
                            value: progressRatio,
                            minHeight: 8,
                            backgroundColor: Colors.white12,
                            color: const Color(0xFF22C55E),
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 14),
                  const Row(
                    children: [
                      Icon(Icons.bar_chart, color: Color(0xFFFBBF24), size: 20),
                      SizedBox(width: 6),
                      Text('مؤشرات الأداء العام', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 14.5, color: Colors.white)),
                    ],
                  ),
                  const SizedBox(height: 8),
                  GridView.count(
                    crossAxisCount: 2,
                    shrinkWrap: true,
                    physics: const NeverScrollableScrollPhysics(),
                    mainAxisSpacing: 10,
                    crossAxisSpacing: 10,
                    childAspectRatio: 1.65,
                    children: [
                      _bigKpiCard('إجمالي القضايا والملفات', total, Icons.folder_copy, const Color(0xFF38BDF8), () => _openFilteredCasesSheet('إجمالي الملفات', _filteredSignals)),
                      _bigKpiCard('المشتبه بهم والمطلوبون', _totalSuspects, Icons.person_search, const Color(0xFFFBBF24), () => _openFilteredCasesSheet('ملفات مرتبطة بمشتبه بهم', _filteredSignals)),
                      _bigKpiCard('الموقوفون على ذمة التحقيق', _totalDetained, Icons.gavel, Colors.redAccent, () => _openFilteredCasesSheet('ملفات الموقوفين', _filteredSignals)),
                      _bigKpiCard('قيد العمل والمتابعة', inProgressCount, Icons.pending_actions, const Color(0xFF22C55E), () => _openFilteredCasesSheet('ملفات قيد العمل', _filteredSignals.where((e) => e['status'] == 'قيد العمل').toList())),
                    ],
                  ),
                  if (_deptBreakdown.isNotEmpty) ...[
                    const SizedBox(height: 16),
                    const Row(
                      children: [
                        Icon(Icons.account_balance_wallet, color: Color(0xFFFBBF24), size: 20),
                        SizedBox(width: 6),
                        Text('توزيع المهام حسب الأقسام', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 14.5, color: Colors.white)),
                      ],
                    ),
                    const SizedBox(height: 8),
                    Container(
                      decoration: BoxDecoration(
                        color: const Color(0xFF132638),
                        borderRadius: BorderRadius.circular(14),
                        border: Border.all(color: Colors.white12),
                      ),
                      child: SingleChildScrollView(
                        scrollDirection: Axis.horizontal,
                        child: DataTable(
                          headingRowColor: WidgetStateProperty.all(const Color(0xFF0A141E)),
                          columns: const [
                            DataColumn(label: Text('القسم', style: TextStyle(color: Color(0xFFFBBF24), fontWeight: FontWeight.bold, fontSize: 12))),
                            DataColumn(label: Text('الإجمالي', style: TextStyle(color: Color(0xFF38BDF8), fontWeight: FontWeight.bold, fontSize: 12))),
                            DataColumn(label: Text('منجز', style: TextStyle(color: Color(0xFF22C55E), fontWeight: FontWeight.bold, fontSize: 12))),
                            DataColumn(label: Text('بحث وتحري', style: TextStyle(color: Colors.cyanAccent, fontWeight: FontWeight.bold, fontSize: 12))),
                            DataColumn(label: Text('مشتبهون', style: TextStyle(color: Colors.orangeAccent, fontWeight: FontWeight.bold, fontSize: 12))),
                          ],
                          rows: _deptBreakdown.entries.map((e) {
                            final d = e.value;
                            return DataRow(
                              onSelectChanged: (_) => _openFilteredCasesSheet(
                                'ملفات قسم: ${e.key}',
                                _filteredSignals.where((s) => s['department'] == e.key).toList(),
                              ),
                              cells: [
                                DataCell(Text(e.key, style: const TextStyle(fontSize: 12, fontWeight: FontWeight.bold))),
                                DataCell(Text('${d['total'] ?? 0}', style: const TextStyle(fontSize: 12))),
                                DataCell(Text('${d['done'] ?? 0}', style: const TextStyle(fontSize: 12, color: Color(0xFF22C55E)))),
                                DataCell(Text('${d['search'] ?? 0}', style: const TextStyle(fontSize: 12))),
                                DataCell(Text('${d['suspects'] ?? 0}', style: const TextStyle(fontSize: 12, color: Colors.orangeAccent))),
                              ],
                            );
                          }).toList(),
                        ),
                      ),
                    ),
                  ],
                  if (_topSubCategories.isNotEmpty) ...[
                    const SizedBox(height: 16),
                    const Row(
                      children: [
                        Icon(Icons.pie_chart, color: Color(0xFFFBBF24), size: 20),
                        SizedBox(width: 6),
                        Text('أبرز المعاملات والقضايا المسجلة', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 14.5, color: Colors.white)),
                      ],
                    ),
                    const SizedBox(height: 8),
                    Container(
                      padding: const EdgeInsets.all(12),
                      decoration: BoxDecoration(
                        color: const Color(0xFF132638),
                        borderRadius: BorderRadius.circular(14),
                        border: Border.all(color: Colors.white12),
                      ),
                      child: Column(
                        children: _topSubCategories.entries.map((entry) {
                          final ratio = total == 0 ? 0.0 : (entry.value / total);
                          return InkWell(
                            onTap: () => _openFilteredCasesSheet(
                              'تصنيف: ${entry.key}',
                              _filteredSignals.where((e) => e['sub_category'] == entry.key || e['task_type'] == entry.key).toList(),
                            ),
                            child: Padding(
                              padding: const EdgeInsets.symmetric(vertical: 6),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Row(
                                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                                    children: [
                                      Expanded(child: Text(entry.key, style: const TextStyle(fontSize: 12, color: Colors.white))),
                                      Text('${entry.value}', style: const TextStyle(fontSize: 12, fontWeight: FontWeight.bold, color: Color(0xFFFBBF24))),
                                    ],
                                  ),
                                  const SizedBox(height: 4),
                                  ClipRRect(
                                    borderRadius: BorderRadius.circular(6),
                                    child: LinearProgressIndicator(
                                      value: ratio,
                                      minHeight: 7,
                                      backgroundColor: Colors.white10,
                                      color: const Color(0xFFFBBF24),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          );
                        }).toList(),
                      ),
                    ),
                  ],
                  const SizedBox(height: 16),
                  const Row(
                    children: [
                      Icon(Icons.check_circle_outline, color: Color(0xFF22C55E), size: 20),
                      SizedBox(width: 6),
                      Text('تفصيل حالات الإنجاز والإجراءات', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 14.5, color: Colors.white)),
                    ],
                  ),
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: kSignalActionStatuses.map((st) {
                      final cnt = _statusCounts[st] ?? 0;
                      return ActionChip(
                        backgroundColor: const Color(0xFF132638),
                        side: BorderSide(color: const Color(0xFFD4AF37).withOpacity(0.45)),
                        label: Text('$st ($cnt)', style: const TextStyle(fontSize: 12, color: Colors.white)),
                        onPressed: () => _openFilteredCasesSheet(
                          'ملفات حالة: $st',
                          _filteredSignals.where((e) => e['status'] == st).toList(),
                        ),
                      );
                    }).toList(),
                  ),
                  const SizedBox(height: 14),
                  Container(
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: const Color(0xFF132638),
                      borderRadius: BorderRadius.circular(14),
                      border: Border.all(color: Colors.white12),
                    ),
                    child: Column(
                      children: [
                        SwitchListTile(
                          contentPadding: EdgeInsets.zero,
                          dense: true,
                          title: const Text('تضمين بيانات الأشخاص المرتبطين في التصدير', style: TextStyle(fontSize: 12.5)),
                          value: _includePersons,
                          onChanged: (v) => setState(() => _includePersons = v),
                        ),
                        const SizedBox(height: 6),
                        Row(
                          children: [
                            Expanded(
                              child: ElevatedButton.icon(
                                style: ElevatedButton.styleFrom(backgroundColor: Colors.green.shade700, foregroundColor: Colors.white),
                                icon: const Icon(Icons.table_chart, size: 17),
                                label: const Text('Excel', style: TextStyle(fontSize: 12)),
                                onPressed: _exportExcel,
                              ),
                            ),
                            const SizedBox(width: 6),
                            Expanded(
                              child: ElevatedButton.icon(
                                style: ElevatedButton.styleFrom(backgroundColor: Colors.blue.shade800, foregroundColor: Colors.white),
                                icon: const Icon(Icons.description, size: 17),
                                label: const Text('Word', style: TextStyle(fontSize: 12)),
                                onPressed: _exportWordDoc,
                              ),
                            ),
                            const SizedBox(width: 6),
                            Expanded(
                              child: ElevatedButton.icon(
                                style: ElevatedButton.styleFrom(backgroundColor: Colors.red.shade800, foregroundColor: Colors.white),
                                icon: const Icon(Icons.picture_as_pdf, size: 17),
                                label: const Text('PDF', style: TextStyle(fontSize: 12)),
                                onPressed: _exportPdf,
                              ),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 24),
                ],
              ),
            ),
    );
  }

  Widget _bigKpiCard(String label, int val, IconData icon, Color color, VoidCallback onTap) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(14),
      child: Container(
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
          color: const Color(0xFF132638),
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: color.withOpacity(0.45)),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Icon(icon, color: color, size: 22),
                Text('$val', style: TextStyle(fontSize: 22, fontWeight: FontWeight.bold, color: color)),
              ],
            ),
            Text(label, maxLines: 2, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 12, color: Colors.white70, fontWeight: FontWeight.w600)),
          ],
        ),
      ),
    );
  }
}

class DepartmentCategoriesManagerSheet extends StatefulWidget {
  final String department;
  final VoidCallback onUpdated;

  const DepartmentCategoriesManagerSheet({
    super.key,
    required this.department,
    required this.onUpdated,
  });

  @override
  State<DepartmentCategoriesManagerSheet> createState() => _DepartmentCategoriesManagerSheetState();
}

class _DepartmentCategoriesManagerSheetState extends State<DepartmentCategoriesManagerSheet> {
  final _mainCtrl = TextEditingController();
  final _subCtrl = TextEditingController();
  final _fieldCtrl = TextEditingController();

  List<Map<String, dynamic>> _customCats = [];
  List<Map<String, dynamic>> _customFields = [];

  @override
  void initState() {
    super.initState();
    _mainCtrl.text = widget.department;
    _loadData();
  }

  Future<void> _loadData() async {
    final db = ArchiveDbService.instance.db!;
    final isGeneralManager = widget.department == 'المدير العام';
    final cats = isGeneralManager
        ? await db.query('dept_custom_categories', orderBy: 'id ASC')
        : await db.query(
            'dept_custom_categories',
            where: 'department = ?',
            whereArgs: [widget.department],
            orderBy: 'id ASC',
          );
    final fields = isGeneralManager
        ? await db.query('dept_custom_fields', orderBy: 'id ASC')
        : await db.query(
            'dept_custom_fields',
            where: 'department = ?',
            whereArgs: [widget.department],
            orderBy: 'id ASC',
          );
    if (mounted) {
      setState(() {
        _customCats = cats;
        _customFields = fields;
      });
    }
  }

  Future<void> _addCategory() async {
    final m = _mainCtrl.text.trim().isEmpty ? widget.department : _mainCtrl.text.trim();
    final s = _subCtrl.text.trim();
    if (s.isEmpty) return;
    final db = ArchiveDbService.instance.db!;
    await db.insert(
      'dept_custom_categories',
      {'department': widget.department, 'main_category': m, 'sub_name': s},
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
    _subCtrl.clear();
    await _loadData();
    widget.onUpdated();
  }

  Future<void> _editCategoryDialog(Map<String, dynamic> row) async {
    final editMain = TextEditingController(text: row['main_category'].toString());
    final editSub = TextEditingController(text: row['sub_name'].toString());
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: const Color(0xFF132638),
        title: const Text('تعديل التصنيف والمهمة', style: TextStyle(color: Color(0xFFFBBF24), fontSize: 16)),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(controller: editMain, decoration: const InputDecoration(labelText: 'التصنيف الرئيسي (مثل اسم القسم)', border: OutlineInputBorder())),
            const SizedBox(height: 10),
            TextField(controller: editSub, decoration: const InputDecoration(labelText: 'التصنيف الفرعي (المهمة)', border: OutlineInputBorder())),
          ],
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('إلغاء')),
          ElevatedButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('حفظ التعديل')),
        ],
      ),
    );
    if (ok == true && editSub.text.trim().isNotEmpty) {
      final db = ArchiveDbService.instance.db!;
      await db.update(
        'dept_custom_categories',
        {
          'main_category': editMain.text.trim().isEmpty ? widget.department : editMain.text.trim(),
          'sub_name': editSub.text.trim(),
        },
        where: 'id = ?',
        whereArgs: [row['id']],
      );
      await _loadData();
      widget.onUpdated();
    }
  }

  
  Future<void> _importCategoriesFromExcel() async {
    final result = await FilePicker.platform.pickFiles(
      type: FileType.custom,
      allowedExtensions: ['xlsx'],
    );
    if (result == null || result.files.single.path == null) return;
    try {
      final bytes = await File(result.files.single.path!).readAsBytes();
      final excel = xl.Excel.decodeBytes(bytes);
      final db = ArchiveDbService.instance.db!;
      int addedCount = 0;
      for (final table in excel.tables.keys) {
        final sheet = excel.tables[table];
        if (sheet == null) continue;
        for (int i = 0; i < sheet.maxRows; i++) {
          final row = sheet.row(i);
          if (row.length < 2) continue;
          final mainCat = row[0]?.value?.toString().trim() ?? '';
          final subCat = row[1]?.value?.toString().trim() ?? '';
          if (mainCat.isEmpty || subCat.isEmpty) continue;
          if (i == 0 && (mainCat.contains('التصنيف الرئيسي') || subCat.contains('التصنيف الفرعي'))) {
            continue;
          }
          await db.insert(
            'dept_custom_categories',
            {
              'department': widget.department,
              'main_category': mainCat,
              'sub_name': subCat,
            },
            conflictAlgorithm: ConflictAlgorithm.ignore,
          );
          addedCount++;
        }
        break;
      }
      await _loadData();
      widget.onUpdated();
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('تم استيراد $addedCount تصنيف من ملف Excel بنجاح')),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('تعذر قراءة ملف Excel: $e'), backgroundColor: Colors.redAccent),
        );
      }
    }
  }
  

  Future<void> _addCustomField() async {
    final label = _fieldCtrl.text.trim();
    if (label.isEmpty) return;
    final db = ArchiveDbService.instance.db!;
    await db.insert(
      'dept_custom_fields',
      {'department': widget.department, 'field_label': label},
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
    _fieldCtrl.clear();
    await _loadData();
    widget.onUpdated();
  }

  Future<void> _editFieldDialog(Map<String, dynamic> row) async {
    final editCtrl = TextEditingController(text: row['field_label'].toString());
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: const Color(0xFF132638),
        title: const Text('تعديل اسم الخانة المخصصة', style: TextStyle(color: Color(0xFFFBBF24), fontSize: 16)),
        content: TextField(controller: editCtrl, decoration: const InputDecoration(labelText: 'اسم الخانة', border: OutlineInputBorder())),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('إلغاء')),
          ElevatedButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('حفظ')),
        ],
      ),
    );
    if (ok == true && editCtrl.text.trim().isNotEmpty) {
      final db = ArchiveDbService.instance.db!;
      await db.update('dept_custom_fields', {'field_label': editCtrl.text.trim()}, where: 'id = ?', whereArgs: [row['id']]);
      await _loadData();
      widget.onUpdated();
    }
  }

  @override
  Widget build(BuildContext context) {
    return DraggableScrollableSheet(
      expand: false,
      initialChildSize: 0.85,
      maxChildSize: 0.95,
      builder: (_, ctrl) => Padding(
        padding: EdgeInsets.only(bottom: MediaQuery.of(context).viewInsets.bottom),
        child: ListView(
          controller: ctrl,
          padding: const EdgeInsets.all(16),
          children: [
            Row(
              children: [
                const Icon(Icons.tune, color: Color(0xFFFBBF24)),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    'إدارة تصنيفات وخانات: ${widget.department}',
                    style: const TextStyle(fontSize: 15, fontWeight: FontWeight.bold, color: Color(0xFFFBBF24)),
                  ),
                ),
                IconButton(icon: const Icon(Icons.close), onPressed: () => Navigator.pop(context)),
              ],
            ),
            const Divider(),
            const Text('1) التصنيف الرئيسي والفرعي (المهام الخاصة بالقسم)', style: TextStyle(fontWeight: FontWeight.bold, color: Colors.white)),
            const SizedBox(height: 8),
            TextField(controller: _mainCtrl, decoration: const InputDecoration(labelText: 'التصنيف الرئيسي (مثلاً: اسم القسم)', border: OutlineInputBorder())),
            const SizedBox(height: 8),
            Row(
              children: [
                Expanded(child: TextField(controller: _subCtrl, decoration: const InputDecoration(labelText: 'التصنيف الفرعي (المهمة / المعاملة)', border: OutlineInputBorder()))),
                const SizedBox(width: 8),
                ElevatedButton.icon(
                  style: ElevatedButton.styleFrom(backgroundColor: const Color(0xFFFBBF24), foregroundColor: Colors.black),
                  onPressed: _addCategory,
                  icon: const Icon(Icons.add),
                  label: const Text('إضافة'),
                ),
              ],
            ),
                const SizedBox(height: 8),
                OutlinedButton.icon(
                  style: OutlinedButton.styleFrom(
                    foregroundColor: const Color(0xFF4ADE80),
                    side: const BorderSide(color: Color(0xFF4ADE80)),
                  ),
                  onPressed: _importCategoriesFromExcel,
                  icon: const Icon(Icons.upload_file),
                  label: const Text('استيراد من ملف Excel (عمودين: الرئيسي والفرعي)'),
                ),
            
            const SizedBox(height: 8),
            ..._customCats.map((c) => Card(
                  color: const Color(0xFF0A141E),
                  child: ListTile(
                    dense: true,
                    title: Text('${c['main_category']}  ◀  ${c['sub_name']}', style: const TextStyle(color: Colors.white, fontSize: 13)),
                    trailing: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        IconButton(
                          icon: const Icon(Icons.edit, color: Colors.amberAccent, size: 18),
                          onPressed: () => _editCategoryDialog(c),
                        ),
                        IconButton(
                          icon: const Icon(Icons.delete_outline, color: Colors.redAccent, size: 18),
                          onPressed: () async {
                            await ArchiveDbService.instance.db!.delete('dept_custom_categories', where: 'id = ?', whereArgs: [c['id']]);
                            await _loadData();
                            widget.onUpdated();
                          },
                        ),
                      ],
                    ),
                  ),
                )),
            const Divider(height: 24),
            const Text('2) الخانات المخصصة الإضافية حسب طبيعة عمل القسم', style: TextStyle(fontWeight: FontWeight.bold, color: Colors.white)),
            const SizedBox(height: 8),
            Row(
              children: [
                Expanded(child: TextField(controller: _fieldCtrl, decoration: const InputDecoration(labelText: 'اسم الخانة الجديدة (مثال: رقم الكتاب / الجهة)', border: OutlineInputBorder()))),
                const SizedBox(width: 8),
                ElevatedButton.icon(
                  style: ElevatedButton.styleFrom(backgroundColor: const Color(0xFF0284C7), foregroundColor: Colors.white),
                  onPressed: _addCustomField,
                  icon: const Icon(Icons.add_box_outlined),
                  label: const Text('إنشاء'),
                ),
              ],
            ),
            const SizedBox(height: 8),
            ..._customFields.map((f) => Card(
                  color: const Color(0xFF0A141E),
                  child: ListTile(
                    dense: true,
                    leading: const Icon(Icons.input, color: Color(0xFFFBBF24), size: 18),
                    title: Text(f['field_label'].toString(), style: const TextStyle(color: Colors.white, fontSize: 13)),
                    trailing: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        IconButton(
                          icon: const Icon(Icons.edit, color: Colors.amberAccent, size: 18),
                          onPressed: () => _editFieldDialog(f),
                        ),
                        IconButton(
                          icon: const Icon(Icons.delete_outline, color: Colors.redAccent, size: 18),
                          onPressed: () async {
                            await ArchiveDbService.instance.db!.delete('dept_custom_fields', where: 'id = ?', whereArgs: [f['id']]);
                            await _loadData();
                            widget.onUpdated();
                          },
                        ),
                      ],
                    ),
                  ),
                )),
          ],
        ),
      ),
    );
  }
}
class OcrScannerSheet extends StatefulWidget {
  const OcrScannerSheet({super.key});

  @override
  State<OcrScannerSheet> createState() => _OcrScannerSheetState();
}

class _OcrScannerSheetState extends State<OcrScannerSheet> {
  final TextEditingController _textCtrl = TextEditingController();
  final ImagePicker _picker = ImagePicker();
  String? _imagePath;
  String _lang = 'ara+eng';
  bool _busy = false;

  Future<void> _pickAndScan(ImageSource source) async {
    final XFile? file = await _picker.pickImage(source: source, imageQuality: 95);
    if (file == null) return;
    setState(() {
      _imagePath = file.path;
      _busy = true;
    });
    try {
      final String extracted = await FlutterTesseractOcr.extractText(
        file.path,
        language: _lang,
        args: {
          "preserve_interword_spaces": "1",
        },
      );
      if (mounted) {
        setState(() {
          _textCtrl.text = extracted.trim();
          _busy = false;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() => _busy = false);
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('تعذر استخراج النص: $e'), backgroundColor: Colors.redAccent),
        );
      }
    }
  }

  @override
  void dispose() {
    _textCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
return Padding(
        padding: EdgeInsets.only(
          bottom: MediaQuery.of(context).viewInsets.bottom + 16,
          left: 16,
          right: 16,
          top: 16,
        ),
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  const Icon(Icons.document_scanner, color: Color(0xFFFBBF24)),
                  const SizedBox(width: 8),
                  const Expanded(
                    child: Text(
                      'استخراج النص من صورة (بدون إنترنت)',
                      style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold, color: Color(0xFFFBBF24)),
                    ),
                  ),
                  IconButton(
                    icon: const Icon(Icons.close),
                    onPressed: () => Navigator.pop(context),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              DropdownButtonFormField<String>(
                value: _lang,
                dropdownColor: const Color(0xFF132638),
                decoration: const InputDecoration(
                  labelText: 'لغة المستند',
                  border: OutlineInputBorder(),
                  isDense: true,
                ),
                items: const [
                  DropdownMenuItem(value: 'ara+eng', child: Text('العربية + الإنجليزية معاً')),
                  DropdownMenuItem(value: 'ara', child: Text('العربية فقط')),
                  DropdownMenuItem(value: 'eng', child: Text('الإنجليزية فقط')),
                ],
                onChanged: (v) {
                  if (v != null) setState(() => _lang = v);
                },
              ),
              const SizedBox(height: 10),
              Row(
                children: [
                  Expanded(
                    child: ElevatedButton.icon(
                      style: ElevatedButton.styleFrom(backgroundColor: const Color(0xFF1E3A5F), foregroundColor: Colors.white),
                      icon: const Icon(Icons.photo_library),
                      label: const Text('من الاستوديو'),
                      onPressed: _busy ? null : () => _pickAndScan(ImageSource.gallery),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: ElevatedButton.icon(
                      style: ElevatedButton.styleFrom(backgroundColor: const Color(0xFF0F766E), foregroundColor: Colors.white),
                      icon: const Icon(Icons.camera_alt),
                      label: const Text('تصوير بالكاميرا'),
                      onPressed: _busy ? null : () => _pickAndScan(ImageSource.camera),
                    ),
                  ),
                ],
              ),
              if (_imagePath != null) ...[
                const SizedBox(height: 10),
                ClipRRect(
                  borderRadius: BorderRadius.circular(8),
                  child: Image.file(File(_imagePath!), height: 130, fit: BoxFit.cover),
                ),
              ],
              const SizedBox(height: 12),
              if (_busy)
                const Padding(
                  padding: EdgeInsets.symmetric(vertical: 20),
                  child: Column(
                    children: [
                      CircularProgressIndicator(color: Color(0xFFFBBF24)),
                      SizedBox(height: 10),
                      Text('جاري تحليل الصورة واستخراج النص...', style: TextStyle(color: Colors.white70)),
                    ],
                  ),
                )
              else ...[
                TextField(
                  controller: _textCtrl,
                  maxLines: 7,
                  decoration: const InputDecoration(
                    labelText: 'النص المستخرج (قابل للتعديل)',
                    border: OutlineInputBorder(),
                    alignLabelWithHint: true,
                  ),
                ),
                const SizedBox(height: 10),
                Row(
                  children: [
                    Expanded(
                      child: ElevatedButton.icon(
                        style: ElevatedButton.styleFrom(backgroundColor: const Color(0xFFFBBF24), foregroundColor: Colors.black),
                        icon: const Icon(Icons.copy),
                        label: const Text('نسخ النص', style: TextStyle(fontWeight: FontWeight.bold)),
                        onPressed: _textCtrl.text.trim().isEmpty
                            ? null
                            : () {
                                Clipboard.setData(ClipboardData(text: _textCtrl.text.trim()));
                                ScaffoldMessenger.of(context).showSnackBar(
                                  const SnackBar(content: Text('تم نسخ النص إلى الحافظة')),
                                );
                              },
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: OutlinedButton.icon(
                        icon: const Icon(Icons.share, color: Color(0xFF38BDF8)),
                        label: const Text('مشاركة / إرسال'),
                        onPressed: _textCtrl.text.trim().isEmpty
                            ? null
                            : () => Share.share(_textCtrl.text.trim()),
                      ),
                    ),
                  ],
                ),
              ],
            ],
        ),
      ),
    );
  }
}
