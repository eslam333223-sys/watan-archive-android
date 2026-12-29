import 'dart:convert';
import 'dart:io';
import 'package:excel/excel.dart' as xl;
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart';
import 'package:path/path.dart' as p;
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:share_plus/share_plus.dart';
import 'package:sqflite/sqflite.dart';
import 'db_and_backup.dart';
import 'security_and_license.dart';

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
    _selectedDeptFilter = widget.isAdmin ? 'جميع الأقسام' : widget.currentDepartment;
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
      if (widget.isAdmin) 'جميع الأقسام',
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
    final topMap = <String, int>{for (final e in sortedTop.take(9)) e.key: e.value};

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
    final sheet = excel['سجل القضايا التفصيلي'];
    final statsSheet = excel['الإحصائية العددية'];
    excel.delete('Sheet1');

    final headers = <String>[
      'رقم الاستدلال',
      'نوع القضية',
      'القسم',
      'التصنيف الرئيسي',
      'التصنيف الفرعي',
      'الضابط المكلف',
      'تاريخ التكليف',
      'تاريخ الواقعة',
      'مكان الواقعة',
      'المبرزات المرفقة',
      'الجهة',
      'موضوع القضية',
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
    sb.writeln('<p><b>إجمالي القضايا:</b> ${_filteredSignals.length} | <b>المشتبه بهم:</b> $_totalSuspects | <b>الموقوفون:</b> $_totalDetained</p>');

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

    sb.writeln('<h4>ثالثاً: سجل القضايا التفصيلي:</h4>');
    sb.writeln('<table><tr><th>رقم الاستدلال</th><th>القسم</th><th>التصنيف</th><th>الضابط المكلف</th><th>تاريخ الواقعة</th><th>مكان الواقعة</th><th>موضوع القضية</th><th>الإجراء</th>');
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
          pw.Header(level: 0, text: 'Watan Archive Report ($_period) | Total Cases: ${_filteredSignals.length}'),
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

  Future<void> _shareSummaryText() async {
    final sb = StringBuffer();
    sb.writeln('📊 *التقرير الإحصائي الشامل - إدارة المباحث العامة*');
    sb.writeln('النطاق: $_selectedDeptFilter | الفترة: $_period');
    sb.writeln('• إجمالي القضايا والجولات: ${_filteredSignals.length}');
    sb.writeln('• التكليفات المنجزة: ${(_statusCounts['منجز'] ?? 0) + (_statusCounts['نشاط منجز'] ?? 0)}');
    sb.writeln('• مهام البحث والتحري: $_totalSearchInquiries');
    sb.writeln('• إجمالي المشتبه بهم: $_totalSuspects | الموقوفين: $_totalDetained');
    sb.writeln('------------------');
    for (final st in kSignalActionStatuses) {
      sb.writeln('• $st: ${_statusCounts[st] ?? 0}');
    }
    await Share.share(sb.toString());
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
            borderRadius: BorderRadius.circular(16),
            side: const BorderSide(color: Color(0xFFD4AF37), width: 1.2),
          ),
          title: const Row(
            children: [
              Icon(Icons.manage_search, color: Color(0xFFFBBF24)),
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
                            labelText: 'رقم الهوية أو الاسم أو رقم الاستدلال',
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
                      const SizedBox(width: 6),
                      IconButton.filled(
                        style: IconButton.styleFrom(backgroundColor: const Color(0xFF0284C7)),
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
                    ],
                  ),
                  if (searched) ...[
                    const SizedBox(height: 12),
                    Text('نتائج القضايا والأرشيف (${caseRes.length}):', style: const TextStyle(fontWeight: FontWeight.bold, color: Color(0xFF38BDF8), fontSize: 13)),
                    if (caseRes.isEmpty)
                      const Padding(
                        padding: EdgeInsets.symmetric(vertical: 4),
                        child: Text('لا توجد قضايا مطابقة في الأرشيف.', style: TextStyle(fontSize: 12, color: Colors.white54)),
                      )
                    else
                      ...caseRes.map((c) => Card(
                            color: const Color(0xFF0A141E),
                            child: ListTile(
                              dense: true,
                              title: Text('استدلال ${c['signal_number']} | ${c['subject']}', style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 12.5, color: Color(0xFFFBBF24))),
                              subtitle: Text(
                                'القسم: ${c['department']} | الحالة: ${c['status']}${c['_matched_person'] != null ? '\nالمرتبط: ${c['_matched_person']}' : ''}',
                                style: const TextStyle(fontSize: 11.5),
                              ),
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
            TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('إغلاق')),
          ],
        ),
      ),
    );
  }

  Color _statusColor(String st) {
    switch (st) {
      case 'منجز':
        return const Color(0xFF22C55E);
      case 'قيد العمل':
        return const Color(0xFF38BDF8);
      case 'حفظ مؤقت':
        return const Color(0xFFF59E0B);
      case 'تنازل':
        return const Color(0xFFA855F7);
      case 'تعهد':
        return const Color(0xFF14B8A6);
      case 'نشاط منجز':
        return const Color(0xFF84CC16);
      case 'خارج الاختصاص':
        return Colors.redAccent;
      default:
        return Colors.amber;
    }
  }

  @override
  Widget build(BuildContext context) {
    final totalCases = _filteredSignals.length;
    final completedTasks = (_statusCounts['منجز'] ?? 0) + (_statusCounts['نشاط منجز'] ?? 0);
    final incomingCases = _filteredSignals.where((s) => s['direction'] == 'وارد').length;
    final maxBarVal = _topSubCategories.isEmpty ? 1 : _topSubCategories.values.reduce((a, b) => a > b ? a : b);

    return Scaffold(
      backgroundColor: const Color(0xFF0A141E),
      appBar: AppBar(
        backgroundColor: const Color(0xFF112233),
        leading: Navigator.canPop(context)
            ? IconButton(
                tooltip: 'رجوع للخلف',
                icon: const Icon(Icons.arrow_back, color: Color(0xFFFBBF24)),
                onPressed: () => Navigator.pop(context),
              )
            : const Icon(Icons.shield, color: Color(0xFFFBBF24)),
        titleSpacing: 0,
        title: const Text(
          'الإحصائيات الشاملة',
          style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold, color: Color(0xFFFBBF24)),
          maxLines: 1,
          overflow: TextOverflow.visible,
        ),
        actions: [
          IconButton(
            tooltip: 'استعلام سريع (هوية / اسم / رقم استدلال)',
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
              if (v == 'civil' && widget.onConnectCivilPressed != null) widget.onConnectCivilPressed!();
              if (v == 'officers' && widget.onImportOfficersPressed != null) widget.onImportOfficersPressed!();
              if (v == 'backup' && widget.onBackupPressed != null) widget.onBackupPressed!();
              if (v == 'security' && widget.onSecurityPrefsPressed != null) widget.onSecurityPrefsPressed!();
              if (v == 'admin' && widget.onOpenAdminCenterPressed != null) widget.onOpenAdminCenterPressed!();
              if (v == 'logout' && widget.onLogoutPressed != null) widget.onLogoutPressed!();
            },
            itemBuilder: (_) => [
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
          : SingleChildScrollView(
              padding: const EdgeInsets.all(12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  // ترويسة الإنفوجرافيك الرسمية
                  Container(
                    padding: const EdgeInsets.all(14),
                    decoration: BoxDecoration(
                      gradient: const LinearGradient(
                        colors: [Color(0xFF0F293A), Color(0xFF15384F)],
                        begin: Alignment.topRight,
                        end: Alignment.bottomLeft,
                      ),
                      borderRadius: BorderRadius.circular(14),
                      border: Border.all(color: const Color(0xFFD4AF37), width: 1.2),
                    ),
                    child: Column(
                      children: [
                        Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            Text(widget.currentDepartment, style: const TextStyle(fontSize: 11.5, color: Color(0xFFD4AF37), fontWeight: FontWeight.bold)),
                            const Icon(Icons.local_police, color: Color(0xFFD4AF37), size: 30),
                            Text('التقرير: $_period', style: const TextStyle(fontSize: 11.5, color: Color(0xFFD4AF37), fontWeight: FontWeight.bold)),
                          ],
                        ),
                        const SizedBox(height: 6),
                        Text(
                          'التقرير الإحصائي الشامل لعام ${DateTime.now().year}',
                          textAlign: TextAlign.center,
                          style: const TextStyle(fontSize: 17, fontWeight: FontWeight.bold, color: Color(0xFFFBBF24)),
                        ),
                        const Text(
                          'ملخص المهام الميدانية والقضايا والضبطيات والتصنيفات',
                          textAlign: TextAlign.center,
                          style: TextStyle(fontSize: 12, color: Colors.white70),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 10),

                  // أزرار الوصول السريع لسجل القضايا وإدخال قضية جديدة
                  if (widget.onOpenArchiveList != null || widget.onNewCasePressed != null) ...[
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
                              icon: const Icon(Icons.folder_shared),
                              label: const Text('سجل القضايا والأرشيف', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 13)),
                            ),
                          ),
                        if (widget.onOpenArchiveList != null && widget.onNewCasePressed != null) const SizedBox(width: 8),
                        if (widget.onNewCasePressed != null)
                          Expanded(
                            child: ElevatedButton.icon(
                              onPressed: () async {
                                widget.onNewCasePressed!();
                              },
                              style: ElevatedButton.styleFrom(
                                backgroundColor: const Color(0xFF16A34A),
                                foregroundColor: Colors.white,
                                padding: const EdgeInsets.symmetric(vertical: 12),
                              ),
                              icon: const Icon(Icons.add_circle_outline),
                              label: const Text('إدخال قضية جديدة', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 13)),
                            ),
                          ),
                      ],
                    ),
                    const SizedBox(height: 10),
                  ],

                  if (widget.isAdmin && _availableDepts.isNotEmpty) ...[
                    DropdownButtonFormField<String>(
                      value: _selectedDeptFilter,
                      decoration: InputDecoration(
                        labelText: 'نطاق الإحصائية (جميع الأقسام أو قسم محدد)',
                        filled: true,
                        fillColor: const Color(0xFF132638),
                        border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
                      ),
                      items: _availableDepts.map((d) => DropdownMenuItem(value: d, child: Text(d))).toList(),
                      onChanged: (v) {
                        if (v != null) {
                          setState(() => _selectedDeptFilter = v);
                          _loadReportData();
                        }
                      },
                    ),
                    const SizedBox(height: 8),
                  ],

                  SingleChildScrollView(
                    scrollDirection: Axis.horizontal,
                    child: Row(
                      children: _periods.map((pItem) {
                        final sel = _period == pItem;
                        return Padding(
                          padding: const EdgeInsets.only(left: 6),
                          child: ChoiceChip(
                            label: Text(pItem, style: TextStyle(fontWeight: FontWeight.bold, color: sel ? Colors.black : Colors.white)),
                            selected: sel,
                            selectedColor: const Color(0xFFD4AF37),
                            onSelected: (_) {
                              setState(() => _period = pItem);
                              _loadReportData();
                            },
                          ),
                        );
                      }).toList(),
                    ),
                  ),
                  const SizedBox(height: 12),

                  // مؤشرات الأداء العام (4 بطاقات رئيسية كما في الصورة)
                  _sectionBanner('مؤشرات الأداء العام'),
                  const SizedBox(height: 8),
                  GridView.count(
                    crossAxisCount: 2,
                    shrinkWrap: true,
                    physics: const NeverScrollableScrollPhysics(),
                    childAspectRatio: 2.1,
                    crossAxisSpacing: 8,
                    mainAxisSpacing: 8,
                    children: [
                      _kpiCard('إجمالي المهام والقضايا', '$totalCases', Icons.assignment_turned_in),
                      _kpiCard('مهام البحث والتحري', '$_totalSearchInquiries', Icons.search),
                      _kpiCard('القضايا الواردة', '$incomingCases', Icons.move_to_inbox),
                      _kpiCard('التكليفات المنجزة', '$completedTasks', Icons.verified),
                    ],
                  ),
                  const SizedBox(height: 12),

                  // توزيع المهام حسب الأقسام الجغرافية
                  if (_deptBreakdown.isNotEmpty) ...[
                    _sectionBanner('توزيع المهام حسب الأقسام'),
                    const SizedBox(height: 8),
                    Container(
                      decoration: BoxDecoration(
                        color: const Color(0xFF132638),
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(color: const Color(0xFFD4AF37).withOpacity(0.5)),
                      ),
                      child: Column(
                        children: [
                          Container(
                            padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 6),
                            decoration: const BoxDecoration(
                              color: Color(0xFF1D3B53),
                              borderRadius: BorderRadius.vertical(top: Radius.circular(11)),
                            ),
                            child: const Row(
                              children: [
                                Expanded(flex: 3, child: Text('القسم', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 11.5, color: Color(0xFFFBBF24)))),
                                Expanded(flex: 2, child: Text('القضايا', textAlign: TextAlign.center, style: TextStyle(fontWeight: FontWeight.bold, fontSize: 11.5, color: Color(0xFFFBBF24)))),
                                Expanded(flex: 2, child: Text('المنجزة', textAlign: TextAlign.center, style: TextStyle(fontWeight: FontWeight.bold, fontSize: 11.5, color: Color(0xFFFBBF24)))),
                                Expanded(flex: 2, child: Text('المشتبه بهم', textAlign: TextAlign.center, style: TextStyle(fontWeight: FontWeight.bold, fontSize: 11.5, color: Color(0xFFFBBF24)))),
                                Expanded(flex: 2, child: Text('بحث وتحري', textAlign: TextAlign.center, style: TextStyle(fontWeight: FontWeight.bold, fontSize: 11.5, color: Color(0xFFFBBF24)))),
                              ],
                            ),
                          ),
                          ..._deptBreakdown.entries.map((e) => Container(
                                padding: const EdgeInsets.symmetric(vertical: 7, horizontal: 6),
                                decoration: const BoxDecoration(border: Border(top: BorderSide(color: Colors.white12))),
                                child: Row(
                                  children: [
                                    Expanded(flex: 3, child: Text(e.key, style: const TextStyle(fontSize: 11.5, fontWeight: FontWeight.bold))),
                                    Expanded(flex: 2, child: Text('${e.value['total'] ?? 0}', textAlign: TextAlign.center, style: const TextStyle(fontSize: 12))),
                                    Expanded(flex: 2, child: Text('${e.value['done'] ?? 0}', textAlign: TextAlign.center, style: const TextStyle(fontSize: 12, color: Color(0xFF22C55E)))),
                                    Expanded(flex: 2, child: Text('${e.value['suspects'] ?? 0}', textAlign: TextAlign.center, style: const TextStyle(fontSize: 12, color: Color(0xFFFBBF24)))),
                                    Expanded(flex: 2, child: Text('${e.value['search'] ?? 0}', textAlign: TextAlign.center, style: const TextStyle(fontSize: 12, color: Color(0xFF38BDF8)))),
                                  ],
                                ),
                              )),
                        ],
                      ),
                    ),
                    const SizedBox(height: 8),
                  ],

                  // شريط إجمالي المشتبه بهم والموقوفين
                  Row(
                    children: [
                      Expanded(child: _pillCounter('إجمالي المشتبه بهم: $_totalSuspects')),
                      const SizedBox(width: 8),
                      Expanded(child: _pillCounter('إجمالي الموقوفين: $_totalDetained موقوفاً')),
                    ],
                  ),
                  const SizedBox(height: 14),

                  // أبرز القضايا المسجلة بأشرطة بيانية أفقية
                  if (_topSubCategories.isNotEmpty) ...[
                    _sectionBanner('أبرز القضايا المسجلة'),
                    const SizedBox(height: 8),
                    Container(
                      padding: const EdgeInsets.all(12),
                      decoration: BoxDecoration(
                        color: const Color(0xFF132638),
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(color: const Color(0xFFD4AF37).withOpacity(0.4)),
                      ),
                      child: Column(
                        children: _topSubCategories.entries.map((entry) {
                          final ratio = (entry.value / maxBarVal).clamp(0.05, 1.0);
                          return Padding(
                            padding: const EdgeInsets.only(bottom: 8),
                            child: Row(
                              children: [
                                Expanded(
                                  flex: 4,
                                  child: Text(entry.key, style: const TextStyle(fontSize: 11.5), maxLines: 1, overflow: TextOverflow.ellipsis),
                                ),
                                const SizedBox(width: 8),
                                Expanded(
                                  flex: 5,
                                  child: Stack(
                                    children: [
                                      Container(height: 14, decoration: BoxDecoration(color: Colors.white10, borderRadius: BorderRadius.circular(4))),
                                      FractionallySizedBox(
                                        widthFactor: ratio,
                                        child: Container(height: 14, decoration: BoxDecoration(color: const Color(0xFFD4AF37), borderRadius: BorderRadius.circular(4))),
                                      ),
                                    ],
                                  ),
                                ),
                                const SizedBox(width: 8),
                                SizedBox(
                                  width: 34,
                                  child: Text('${entry.value}', style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 12, color: Color(0xFFFBBF24))),
                                ),
                              ],
                            ),
                          );
                        }).toList(),
                      ),
                    ),
                    const SizedBox(height: 14),
                  ],

                  // الضبطيات والمبرزات
                  if (_exhibitCounts.isNotEmpty) ...[
                    _sectionBanner('الضبطيات والمبرزات المرفقة'),
                    const SizedBox(height: 8),
                    GridView.count(
                      crossAxisCount: 2,
                      shrinkWrap: true,
                      physics: const NeverScrollableScrollPhysics(),
                      childAspectRatio: 2.5,
                      crossAxisSpacing: 8,
                      mainAxisSpacing: 8,
                      children: _exhibitCounts.entries
                          .map((e) => _kpiCard(e.key, '${e.value}', Icons.inventory_2))
                          .toList(),
                    ),
                    const SizedBox(height: 14),
                  ],

                  // تفصيل الإجراءات السبعة
                  _sectionBanner('تفصيل حالات الإنجاز والإجراءات'),
                  const SizedBox(height: 8),
                  GridView.count(
                    crossAxisCount: 2,
                    shrinkWrap: true,
                    physics: const NeverScrollableScrollPhysics(),
                    childAspectRatio: 2.45,
                    crossAxisSpacing: 8,
                    mainAxisSpacing: 8,
                    children: kSignalActionStatuses
              .map((st) => InkWell(
                    borderRadius: BorderRadius.circular(12),
                    onTap: () => _showCasesByStatusDialog(st),
                    child: _statBox(st, '${_statusCounts[st] ?? 0}', _statusColor(st)),
                  ))

                        .toList(),
                  ),
                  const SizedBox(height: 14),

                  // الإحصائية العددية لكل تصنيف رئيسي وفرعي
                  _sectionBanner('الإحصائية العددية لكل تصنيف رئيسي وفرعي'),
                  const SizedBox(height: 8),
                  if (_mainCategoryCounts.isEmpty)
                    const Card(
                      color: Color(0xFF132638),
                      child: Padding(
                        padding: EdgeInsets.all(16),
                        child: Text('لا توجد قضايا مسجلة في هذه الفترة.', textAlign: TextAlign.center, style: TextStyle(color: Colors.white70)),
                      ),
                    )
                  else
                    ..._mainCategoryCounts.entries.map((entry) {
                      final mainTitle = entry.key;
                      final mainTotal = entry.value;
                      final subMap = _subCategoryCountsByMain[mainTitle] ?? {};
                      return Card(
                        color: const Color(0xFF132638),
                        margin: const EdgeInsets.only(bottom: 8),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(12),
                          side: BorderSide(color: const Color(0xFFD4AF37).withOpacity(0.4)),
                        ),
                        child: ExpansionTile(
                          initiallyExpanded: false,
                          iconColor: const Color(0xFFFBBF24),
                          title: Text(mainTitle, style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 13.5, color: Colors.white)),
                          trailing: Container(
                            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                            decoration: BoxDecoration(color: const Color(0xFFD4AF37), borderRadius: BorderRadius.circular(12)),
                            child: Text('$mainTotal', style: const TextStyle(color: Colors.black, fontWeight: FontWeight.bold, fontSize: 13)),
                          ),
                          children: subMap.entries.map((subEntry) {
                            return Container(
                              decoration: const BoxDecoration(
                                border: Border(top: BorderSide(color: Color(0xFF334155), width: 0.6)),
                              ),
                              child: ListTile(
                                dense: true,
                                leading: const Icon(Icons.subdirectory_arrow_left, size: 16, color: Color(0xFF22C55E)),
                                title: Text(subEntry.key, style: const TextStyle(fontSize: 12.5, color: Colors.white70)),
                                trailing: Text(
                                  '${subEntry.value}',
                                  style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 13.5, color: Color(0xFF22C55E)),
                                ),
                              ),
                            );
                          }).toList(),
                        ),
                      );
                    }),
                  const SizedBox(height: 14),
                  SwitchListTile(
                    value: _includePersons,
                    tileColor: const Color(0xFF132638),
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                    title: const Text('تضمين بيانات الأشخاص في التقرير المصدّر', style: TextStyle(fontSize: 13)),
                    onChanged: (v) => setState(() => _includePersons = v),
                  ),
                  const SizedBox(height: 10),
                  Row(
                    children: [
                      Expanded(
                        child: ElevatedButton.icon(
                          onPressed: _exportExcel,
                          style: ElevatedButton.styleFrom(backgroundColor: const Color(0xFF16A34A), foregroundColor: Colors.white),
                          icon: const Icon(Icons.table_chart, size: 18),
                          label: const Text('Excel'),
                        ),
                      ),
                      const SizedBox(width: 6),
                      Expanded(
                        child: ElevatedButton.icon(
                          onPressed: _exportWordDoc,
                          style: ElevatedButton.styleFrom(backgroundColor: const Color(0xFF2563EB), foregroundColor: Colors.white),
                          icon: const Icon(Icons.description, size: 18),
                          label: const Text('Word'),
                        ),
                      ),
                      const SizedBox(width: 6),
                      Expanded(
                        child: ElevatedButton.icon(
                          onPressed: _exportPdf,
                          style: ElevatedButton.styleFrom(backgroundColor: const Color(0xFFDC2626), foregroundColor: Colors.white),
                          icon: const Icon(Icons.picture_as_pdf, size: 18),
                          label: const Text('PDF'),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 16),
                ],
              ),
            ),
    );
  }

  Widget _sectionBanner(String title) {
    return Container(
      padding: const EdgeInsets.symmetric(vertical: 6, horizontal: 12),
      decoration: BoxDecoration(
        color: const Color(0xFF1A364D),
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: const Color(0xFFD4AF37), width: 1),
      ),
      child: Text(
        title,
        textAlign: TextAlign.center,
        style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 13.5, color: Color(0xFFFBBF24)),
      ),
    );
  }

  Widget _kpiCard(String title, String val, IconData icon) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
      decoration: BoxDecoration(
        color: const Color(0xFF132638),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: const Color(0xFFD4AF37).withOpacity(0.55)),
      ),
      child: Row(
        children: [
          Icon(icon, color: const Color(0xFFD4AF37), size: 26),
          const SizedBox(width: 8),
          Expanded(
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(val, style: const TextStyle(fontSize: 18, fontWeight: FontWeight.bold, color: Color(0xFFFBBF24))),
                Text(title, style: const TextStyle(fontSize: 11, color: Colors.white70), maxLines: 1, overflow: TextOverflow.ellipsis),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _pillCounter(String text) {
    return Container(
      padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 10),
      decoration: BoxDecoration(
        color: const Color(0xFF1A364D),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: const Color(0xFFD4AF37).withOpacity(0.6)),
      ),
      child: Text(text, textAlign: TextAlign.center, style: const TextStyle(fontSize: 12, fontWeight: FontWeight.bold, color: Color(0xFFFBBF24))),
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
                'قضايا حالة: $statusName (${rows.length})',
                style: TextStyle(fontSize: 15, color: col, fontWeight: FontWeight.bold),
              ),
            ),
          ],
        ),
        content: SizedBox(
          width: double.maxFinite,
          child: rows.isEmpty
              ? const Text('لا توجد قضايا مسجلة تحت هذه الحالة حالياً.', style: TextStyle(color: Colors.white70))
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
                        title: Text(
                          'استدلال ${r['signal_number']} | ${r['subject']}',
                          style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 12.5, color: Color(0xFFFBBF24)),
                        ),
                        subtitle: Text(
                          'القسم: ${r['department']} | التصنيف: ${r['main_category']} - ${r['sub_category']}',
                          style: const TextStyle(fontSize: 11),
                        ),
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

  Widget _statBox(String title, String val, Color col) {
    return Container(
      padding: const EdgeInsets.all(8),
      decoration: BoxDecoration(
        color: const Color(0xFF132638),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: col.withOpacity(0.55)),
      ),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Text(val, style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold, color: col)),
          Text(title, textAlign: TextAlign.center, style: const TextStyle(fontSize: 11.5, color: Colors.white70)),
        ],
      ),
    );
  }
}
class AdminControlCenterPage extends StatefulWidget {
  const AdminControlCenterPage({super.key});

  @override
  State<AdminControlCenterPage> createState() => _AdminControlCenterPageState();
}

class _AdminControlCenterPageState extends State<AdminControlCenterPage> {
  List<String> _depts = [];
  List<String> _mainCategories = [];
  String _selectedMainCategory = '';
  List<String> _subCategories = [];
  List<Map<String, dynamic>> _users = [];
  List<Map<String, dynamic>> _officers = [];
  final _devCodeCtrl = TextEditingController();
  int _licenseDays = 365;
  String _generatedKey = '';

  @override
  void initState() {
    super.initState();
    _reloadAll();
  }

  Future<void> _reloadAll() async {
    final db = ArchiveDbService.instance.db!;
    final dRows = await db.query('departments', orderBy: 'id ASC');
    final mRows = await db.query('main_categories', orderBy: 'id ASC');
    final uRows = await db.query('users');
    final oRows = await db.query('officers', orderBy: 'full_name ASC');

    final dList = dRows.map((e) => e['name'].toString()).toList();
    final mList = mRows.map((e) => e['name'].toString()).toList();

    if (!mList.contains(_selectedMainCategory) && mList.isNotEmpty) {
      _selectedMainCategory = mList.first;
    }

    final sRows = _selectedMainCategory.isEmpty
        ? <Map<String, dynamic>>[]
        : await db.query('sub_categories', where: 'main_category = ?', whereArgs: [_selectedMainCategory], orderBy: 'id ASC');

    if (!mounted) return;
    setState(() {
      _depts = dList;
      _mainCategories = mList;
      _subCategories = sRows.map((e) => e['sub_name'].toString()).toList();
      _users = uRows.map((e) => Map<String, dynamic>.from(e)).toList();
      _officers = oRows.map((e) => Map<String, dynamic>.from(e)).toList();
    });
  }

  Future<void> _addOrEditDepartment({String? oldDept}) async {
    final ctrl = TextEditingController(text: oldDept ?? '');
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: const Color(0xFF1E293B),
        title: Text(oldDept == null ? 'إضافة قسم جديد' : 'تعديل اسم القسم'),
        content: TextField(controller: ctrl, decoration: const InputDecoration(labelText: 'اسم القسم')),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('إلغاء')),
          ElevatedButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('حفظ')),
        ],
      ),
    );
    if (ok == true && ctrl.text.trim().isNotEmpty) {
      final db = ArchiveDbService.instance.db!;
      final newName = ctrl.text.trim();
      if (oldDept == null) {
        await db.insert('departments', {'name': newName}, conflictAlgorithm: ConflictAlgorithm.ignore);
      } else {
        await db.update('departments', {'name': newName}, where: 'name = ?', whereArgs: [oldDept]);
        await db.update('signals', {'department': newName}, where: 'department = ?', whereArgs: [oldDept]);
        await db.update('users', {'department': newName}, where: 'department = ?', whereArgs: [oldDept]);
      }
      await _reloadAll();
    }
  }

  Future<void> _addOrEditMainCategory({String? oldMain}) async {
    final ctrl = TextEditingController(text: oldMain ?? '');
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: const Color(0xFF1E293B),
        title: Text(oldMain == null ? 'إضافة تصنيف رئيسي جديد' : 'تعديل التصنيف الرئيسي'),
        content: TextField(controller: ctrl, decoration: const InputDecoration(labelText: 'اسم التصنيف الرئيسي')),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('إلغاء')),
          ElevatedButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('حفظ')),
        ],
      ),
    );
    if (ok == true && ctrl.text.trim().isNotEmpty) {
      final db = ArchiveDbService.instance.db!;
      final newName = ctrl.text.trim();
      if (oldMain == null) {
        await db.insert('main_categories', {'name': newName}, conflictAlgorithm: ConflictAlgorithm.ignore);
        _selectedMainCategory = newName;
      } else {
        await db.update('main_categories', {'name': newName}, where: 'name = ?', whereArgs: [oldMain]);
        await db.update('sub_categories', {'main_category': newName}, where: 'main_category = ?', whereArgs: [oldMain]);
        await db.update('signals', {'main_category': newName}, where: 'main_category = ?', whereArgs: [oldMain]);
        _selectedMainCategory = newName;
      }
      await _reloadAll();
    }
  }

  Future<void> _addOrEditSubCategory({String? oldSub}) async {
    if (_selectedMainCategory.isEmpty) return;
    final ctrl = TextEditingController(text: oldSub ?? '');
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: const Color(0xFF1E293B),
        title: Text(oldSub == null ? 'إضافة تصنيف فرعي / مهمة' : 'تعديل التصنيف الفرعي'),
        content: TextField(controller: ctrl, decoration: const InputDecoration(labelText: 'اسم التصنيف الفرعي')),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('إلغاء')),
          ElevatedButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('حفظ')),
        ],
      ),
    );
    if (ok == true && ctrl.text.trim().isNotEmpty) {
      final db = ArchiveDbService.instance.db!;
      final newName = ctrl.text.trim();
      if (oldSub == null) {
        await db.insert(
          'sub_categories',
          {'main_category': _selectedMainCategory, 'sub_name': newName},
          conflictAlgorithm: ConflictAlgorithm.ignore,
        );
      } else {
        await db.update(
          'sub_categories',
          {'sub_name': newName},
          where: 'main_category = ? AND sub_name = ?',
          whereArgs: [_selectedMainCategory, oldSub],
        );
        await db.update(
          'signals',
          {'sub_category': newName, 'task_type': newName},
          where: 'main_category = ? AND sub_category = ?',
          whereArgs: [_selectedMainCategory, oldSub],
        );
      }
      await _reloadAll();
    }
  }

  Future<void> _addOrEditUserDialog({Map<String, dynamic>? existingUser}) async {
    final isEdit = existingUser != null;
    final uCtrl = TextEditingController(text: isEdit ? existingUser['username'].toString() : '');
    final nCtrl = TextEditingController(text: isEdit ? existingUser['display_name'].toString() : '');
    final pCtrl = TextEditingController();
    String dept = isEdit && _depts.contains(existingUser['department'].toString())
        ? existingUser['department'].toString()
        : (_depts.isNotEmpty ? _depts.first : 'قسم العمليات');
    String role = isEdit ? existingUser['role_level'].toString() : 'officer';
    bool isActive = isEdit ? ((existingUser['is_active'] as int? ?? 1) == 1) : true;
    bool cAdd = isEdit ? ((existingUser['can_add'] as int? ?? 1) == 1) : true;
    bool cEdit = isEdit ? ((existingUser['can_edit'] as int? ?? 1) == 1) : true;
    bool cDel = isEdit ? ((existingUser['can_delete'] as int? ?? 0) == 1) : false;
    bool cTrans = isEdit ? ((existingUser['can_transfer'] as int? ?? 1) == 1) : true;
    bool cRep = isEdit ? ((existingUser['can_reports'] as int? ?? 1) == 1) : true;
    bool cCiv = isEdit ? ((existingUser['can_civil_lookup'] as int? ?? 1) == 1) : true;
    bool cClass = isEdit ? ((existingUser['can_classify'] as int? ?? 1) == 1) : true;
    await showDialog(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setSt) => AlertDialog(
          backgroundColor: const Color(0xFF1E293B),
          title: Text(
            isEdit ? 'تعديل بيانات وصلاحيات المستخدم' : 'إضافة مستخدم جديد وصلاحيات',
            style: const TextStyle(color: Color(0xFF38BDF8), fontSize: 16),
          ),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                TextField(
                  controller: uCtrl,
                  enabled: !isEdit,
                  decoration: const InputDecoration(labelText: 'اسم الدخول (إنجليزي)'),
                ),
                TextField(
                  controller: nCtrl,
                  decoration: const InputDecoration(labelText: 'الاسم والرتبة'),
                ),
                TextField(
                  controller: pCtrl,
                  obscureText: true,
                  decoration: InputDecoration(
                    labelText: isEdit ? 'كلمة مرور جديدة (اتركه فارغاً للإبقاء)' : 'كلمة المرور',
                  ),
                ),
                const SizedBox(height: 8),
                SwitchListTile(
                  value: isActive,
                  contentPadding: EdgeInsets.zero,
                  activeColor: const Color(0xFF22C55E),
                  title: const Text('تفعيل الحساب (السماح بالدخول)', style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.bold)),
                  onChanged: (v) => setSt(() => isActive = v),
                ),
                DropdownButtonFormField<String>(
                  value: dept,
                  decoration: const InputDecoration(labelText: 'القسم التابع له'),
                  items: _depts.map((d) => DropdownMenuItem(value: d, child: Text(d))).toList(),
                  onChanged: (v) => setSt(() => dept = v ?? dept),
                ),
                const SizedBox(height: 8),
                DropdownButtonFormField<String>(
                  value: role,
                  decoration: const InputDecoration(labelText: 'المستوى الإداري'),
                  items: const [
                    DropdownMenuItem(value: 'admin', child: Text('مدير عام / نائب مدير')),
                    DropdownMenuItem(value: 'head', child: Text('رئيس قسم')),
                    DropdownMenuItem(value: 'officer', child: Text('موظف إدخال / أرشيف')),
                  ],
                  onChanged: (v) => setSt(() {
                    role = v ?? 'officer';
                    if (role == 'admin' || role == 'head') {
                      cAdd = cEdit = cDel = cTrans = cRep = cCiv = true;
                    } else {
                      cAdd = cCiv = true;
                      cEdit = cDel = cTrans = cRep = false;
                    }
                  }),
                ),
                CheckboxListTile(value: cAdd, title: const Text('إدخال قضايا'), onChanged: (v) => setSt(() => cAdd = v ?? false)),
                CheckboxListTile(value: cEdit, title: const Text('تعديل واعتماد'), onChanged: (v) => setSt(() => cEdit = v ?? false)),
                CheckboxListTile(value: cDel, title: const Text('حذف سجلات'), onChanged: (v) => setSt(() => cDel = v ?? false)),
                CheckboxListTile(value: cTrans, title: const Text('تحويل بين الأقسام'), onChanged: (v) => setSt(() => cTrans = v ?? false)),
                CheckboxListTile(value: cRep, title: const Text('إصدار تقارير'), onChanged: (v) => setSt(() => cRep = v ?? false)),
                CheckboxListTile(value: cCiv, title: const Text('الربط بالسجل المدني'), onChanged: (v) => setSt(() => cCiv = v ?? false)),
                CheckboxListTile(value: cClass, title: const Text('تفعيل التصنيفات (الرئيسي والفرعي)'), onChanged: (v) => setSt(() => cClass = v ?? false)),

              ],
            ),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('إلغاء')),
            ElevatedButton(
              onPressed: () async {
                if (uCtrl.text.trim().isEmpty) return;
                if (!isEdit && pCtrl.text.isEmpty) return;
                final db = ArchiveDbService.instance.db!;
                final data = <String, dynamic>{
                  'display_name': nCtrl.text.trim().isEmpty ? uCtrl.text.trim() : nCtrl.text.trim(),
                  'is_active': isActive ? 1 : 0,
                  'role_level': role,
                  'department': dept,
                  'can_add': cAdd ? 1 : 0,
                  'can_edit': cEdit ? 1 : 0,
                  'can_delete': cDel ? 1 : 0,
                  'can_transfer': cTrans ? 1 : 0,
                  'can_reports': cRep ? 1 : 0,
                  'can_civil_lookup': cCiv ? 1 : 0,
                  'can_classify': cClass ? 1 : 0,

                };
                if (pCtrl.text.isNotEmpty) {
                  data['password_hash'] = sha256Text(pCtrl.text);
                }
                if (isEdit) {
                  await db.update('users', data, where: 'username = ?', whereArgs: [existingUser['username']]);
                } else {
                  data['username'] = uCtrl.text.trim();
                  await db.insert('users', data);
                }
                if (ctx.mounted) Navigator.pop(ctx);
                await _reloadAll();
              },
              child: const Text('حفظ التعديلات'),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _importOfficersSheet() async {
    final pick = await FilePicker.platform.pickFiles(type: FileType.custom, allowedExtensions: ['xlsx', 'xls']);
    if (pick == null || pick.files.single.path == null) return;
    final res = await ArchiveDbService.instance.importOfficersExcel(pick.files.single.path!);
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        backgroundColor: res['ok'] == true ? const Color(0xFF16A34A) : Colors.redAccent,
        content: Text(res['message'].toString()),
      ),
    );
    await _reloadAll();
  }

  @override
  Widget build(BuildContext context) {
    return DefaultTabController(
      length: 5,
      child: Scaffold(
        appBar: AppBar(
          backgroundColor: const Color(0xFF1E293B),
          leading: IconButton(
            tooltip: 'رجوع للخلف',
            icon: const Icon(Icons.arrow_back, color: Color(0xFFFBBF24)),
            onPressed: () => Navigator.pop(context),
          ),
          title: const Text('مركز تحكم المدير العام', style: TextStyle(fontSize: 16, color: Color(0xFF38BDF8))),
          bottom: const TabBar(
            isScrollable: true,
            tabs: [
              Tab(text: 'الأقسام'),
              Tab(text: 'التصنيفات والمهام'),
              Tab(text: 'بيانات الضباط'),
              Tab(text: 'المستخدمون'),
              Tab(text: 'تفعيل الأجهزة'),
            ],
          ),
        ),
        body: TabBarView(
          children: [
            // 1. الأقسام
            Padding(
              padding: const EdgeInsets.all(14),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  ElevatedButton.icon(
                    onPressed: () => _addOrEditDepartment(),
                    style: ElevatedButton.styleFrom(backgroundColor: const Color(0xFF16A34A), foregroundColor: Colors.white),
                    icon: const Icon(Icons.add_business),
                    label: const Text('إضافة قسم جديد'),
                  ),
                  const SizedBox(height: 10),
                  Expanded(
                    child: ListView.builder(
                      itemCount: _depts.length,
                      itemBuilder: (_, i) {
                        final dName = _depts[i];
                        return Card(
                          color: const Color(0xFF1E293B),
                          child: ListTile(
                            title: Text(dName, style: const TextStyle(fontWeight: FontWeight.bold)),
                            trailing: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                IconButton(
                                  icon: const Icon(Icons.edit, color: Color(0xFF38BDF8)),
                                  onPressed: () => _addOrEditDepartment(oldDept: dName),
                                ),
                                IconButton(
                                  icon: const Icon(Icons.delete, color: Colors.redAccent),
                                  onPressed: () async {
                                    await ArchiveDbService.instance.db!.delete('departments', where: 'name = ?', whereArgs: [dName]);
                                    await _reloadAll();
                                  },
                                ),
                              ],
                            ),
                          ),
                        );
                      },
                    ),
                  ),
                ],
              ),
            ),
            // 2. التصنيفات والمهام
            Padding(
              padding: const EdgeInsets.all(14),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: DropdownButtonFormField<String>(
                          value: _selectedMainCategory.isEmpty ? null : _selectedMainCategory,
                          isExpanded: true,
                          decoration: const InputDecoration(labelText: 'التصنيف الرئيسي (موحد لكل الأقسام)', border: OutlineInputBorder()),
                          items: _mainCategories.map((m) => DropdownMenuItem(value: m, child: Text(m, overflow: TextOverflow.ellipsis))).toList(),
                          onChanged: (v) {
                            if (v != null) {
                              setState(() => _selectedMainCategory = v);
                              _reloadAll();
                            }
                          },
                        ),
                      ),
                      IconButton(icon: const Icon(Icons.add_circle, color: Color(0xFF22C55E)), onPressed: () => _addOrEditMainCategory()),
                      if (_selectedMainCategory.isNotEmpty) ...[
                        IconButton(icon: const Icon(Icons.edit, color: Color(0xFF38BDF8)), onPressed: () => _addOrEditMainCategory(oldMain: _selectedMainCategory)),
                        IconButton(
                          icon: const Icon(Icons.delete, color: Colors.redAccent),
                          onPressed: () async {
                            final db = ArchiveDbService.instance.db!;
                            await db.delete('main_categories', where: 'name = ?', whereArgs: [_selectedMainCategory]);
                            await db.delete('sub_categories', where: 'main_category = ?', whereArgs: [_selectedMainCategory]);
                            _selectedMainCategory = '';
                            await _reloadAll();
                          },
                        ),
                      ],
                    ],
                  ),
                  const SizedBox(height: 10),
                  ElevatedButton.icon(
                    onPressed: () => _addOrEditSubCategory(),
                    style: ElevatedButton.styleFrom(backgroundColor: const Color(0xFF16A34A), foregroundColor: Colors.white),
                    icon: const Icon(Icons.add),
                    label: const Text('إضافة تصنيف فرعي / مهمة جديدة'),
                  ),
                  const SizedBox(height: 10),
                  Expanded(
                    child: ListView.builder(
                      itemCount: _subCategories.length,
                      itemBuilder: (_, i) {
                        final subName = _subCategories[i];
                        return Card(
                          color: const Color(0xFF1E293B),
                          child: ListTile(
                            title: Text(subName, style: const TextStyle(fontSize: 13)),
                            trailing: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                IconButton(icon: const Icon(Icons.edit, color: Color(0xFF38BDF8)), onPressed: () => _addOrEditSubCategory(oldSub: subName)),
                                IconButton(
                                  icon: const Icon(Icons.delete, color: Colors.redAccent),
                                  onPressed: () async {
                                    await ArchiveDbService.instance.db!.delete('sub_categories', where: 'main_category = ? AND sub_name = ?', whereArgs: [_selectedMainCategory, subName]);
                                    await _reloadAll();
                                  },
                                ),
                              ],
                            ),
                          ),
                        );
                      },
                    ),
                  ),
                ],
              ),
            ),
            // 3. بيانات الضباط (ربط مستند Excel)
            Padding(
              padding: const EdgeInsets.all(14),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  ElevatedButton.icon(
                    onPressed: _importOfficersSheet,
                    style: ElevatedButton.styleFrom(backgroundColor: const Color(0xFF16A34A), foregroundColor: Colors.white, padding: const EdgeInsets.symmetric(vertical: 12)),
                    icon: const Icon(Icons.upload_file),
                    label: const Text('ربط واستيراد مستند إكسل (بيانات الضباط)', style: TextStyle(fontWeight: FontWeight.bold)),
                  ),
                  const SizedBox(height: 8),
                  Text('عدد الضباط المربوطين حالياً: ${_officers.length}', style: const TextStyle(color: Color(0xFFFBBF24), fontWeight: FontWeight.bold)),
                  const SizedBox(height: 8),
                  Expanded(
                    child: ListView.builder(
                      itemCount: _officers.length,
                      itemBuilder: (_, i) {
                        final of = _officers[i];
                        return Card(
                          color: const Color(0xFF1E293B),
                          child: ListTile(
                            leading: const Icon(Icons.military_tech, color: Color(0xFFFBBF24)),
                            title: Text(of['full_name'].toString()),
                            subtitle: Text('هوية: ${of['officer_id']} | مكان العمل: ${of['workplace'] ?? '-'}'),

                            trailing: IconButton(
                              icon: const Icon(Icons.delete, color: Colors.redAccent),
                              onPressed: () async {
                                await ArchiveDbService.instance.db!.delete('officers', where: 'id = ?', whereArgs: [of['id']]);
                                await _reloadAll();
                              },
                            ),
                          ),
                        );
                      },
                    ),
                  ),
                ],
              ),
            ),
            // 4. المستخدمون
            Padding(
              padding: const EdgeInsets.all(14),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  ElevatedButton.icon(
                    onPressed: () => _addOrEditUserDialog(),
                    style: ElevatedButton.styleFrom(backgroundColor: const Color(0xFF2563EB), foregroundColor: Colors.white),
                    icon: const Icon(Icons.person_add),
                    label: const Text('إضافة موظف / رئيس قسم جديد'),
                  ),
                  const SizedBox(height: 10),
                  Expanded(
                    child: ListView.builder(
                      itemCount: _users.length,
                      itemBuilder: (_, i) {
                        final u = _users[i];
                        final active = (u['is_active'] as int? ?? 1) == 1;
                        return Card(
                          color: const Color(0xFF1E293B),
                          child: ListTile(
                            leading: Icon(active ? Icons.check_circle : Icons.block, color: active ? const Color(0xFF22C55E) : Colors.redAccent),
                            title: Text('${u['display_name']} (${u['username']})'),
                            subtitle: Text('القسم: ${u['department']} | ${active ? "مفعّل" : "موقوف"}'),
                            trailing: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                IconButton(
                                  icon: const Icon(Icons.edit, color: Color(0xFF38BDF8)),
                                  onPressed: () => _addOrEditUserDialog(existingUser: u),
                                ),
                                if (u['username'] == 'admin')
                                  const Icon(Icons.shield, color: Colors.amber)
                                else
                                  IconButton(
                                    icon: const Icon(Icons.delete, color: Colors.redAccent),
                                    onPressed: () async {
                                      await ArchiveDbService.instance.db!.delete('users', where: 'username = ?', whereArgs: [u['username']]);
                                      await _reloadAll();
                                    },
                                  ),
                              ],
                            ),
                          ),
                        );
                      },
                    ),
                  ),
                ],
              ),
            ),
            // 5. تفعيل الأجهزة
            SingleChildScrollView(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  const Text('إصدار مفتاح تفعيل لجهاز جديد:', style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold, color: Color(0xFFFBBF24))),
                  const SizedBox(height: 10),
                  TextField(
                    controller: _devCodeCtrl,
                    decoration: const InputDecoration(labelText: 'أدخل كود الجهاز (MA-XXXX-XXXX-XXXX)', border: OutlineInputBorder()),
                  ),
                  const SizedBox(height: 10),
                  DropdownButtonFormField<int>(
                    value: _licenseDays,
                    decoration: const InputDecoration(labelText: 'مدة الصلاحية المتفق عليها', border: OutlineInputBorder()),
                    items: const [
                      DropdownMenuItem(value: 30, child: Text('30 يوماً (شهر واحد)')),
                      DropdownMenuItem(value: 90, child: Text('90 يوماً (3 أشهر)')),
                      DropdownMenuItem(value: 180, child: Text('180 يوماً (6 أشهر)')),
                      DropdownMenuItem(value: 365, child: Text('365 يوماً (سنة كاملة)')),
                      DropdownMenuItem(value: 0, child: Text('ترخيص دائم (مدى الحياة)')),
                    ],
                    onChanged: (v) => setState(() => _licenseDays = v ?? 365),
                  ),
                  const SizedBox(height: 12),
                  ElevatedButton.icon(
                    onPressed: () {
                      if (_devCodeCtrl.text.trim().isEmpty) return;
                      setState(() {
                        _generatedKey = LicenseAndSecurityManager.generateActivationKey(_devCodeCtrl.text.trim(), _licenseDays);
                      });
                    },
                    style: ElevatedButton.styleFrom(backgroundColor: const Color(0xFF16A34A), foregroundColor: Colors.white),
                    icon: const Icon(Icons.vpn_key),
                    label: const Text('توليد مفتاح التفعيل'),
                  ),
                  if (_generatedKey.isNotEmpty) ...[
                    const SizedBox(height: 16),
                    Container(
                      padding: const EdgeInsets.all(14),
                      decoration: BoxDecoration(color: const Color(0xFF0F172A), borderRadius: BorderRadius.circular(12), border: Border.all(color: const Color(0xFF22C55E))),
                      child: Row(
                        children: [
                          Expanded(child: SelectableText(_generatedKey, style: const TextStyle(fontWeight: FontWeight.bold, color: Color(0xFF22C55E)))),
                          IconButton(
                            icon: const Icon(Icons.copy, color: Color(0xFF38BDF8)),
                            onPressed: () {
                              Clipboard.setData(ClipboardData(text: _generatedKey));
                              ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('تم نسخ مفتاح التفعيل')));
                            },
                          ),
                        ],
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
