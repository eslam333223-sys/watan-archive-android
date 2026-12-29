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
import 'security_and_license.dart';

class ReportsAndStatsPage extends StatefulWidget {
  final String currentDepartment;
  final bool isAdmin;
  final String username;

  const ReportsAndStatsPage({
    super.key,
    required this.currentDepartment,
    required this.isAdmin,
    required this.username,
  });

  @override
  State<ReportsAndStatsPage> createState() => _ReportsAndStatsPageState();
}

class _ReportsAndStatsPageState extends State<ReportsAndStatsPage> {
  String _period = 'الكل';
  late String _selectedDeptFilter;
  bool _includePersons = false;
  bool _loading = true;

  List<String> _availableDepts = [];
  List<Map<String, dynamic>> _filteredSignals = [];
  Map<String, List<Map<String, dynamic>>> _personsBySignal = {};
  Map<String, List<Map<String, dynamic>>> _historyBySignal = {};
  Map<String, int> _statusCounts = {};
  Map<String, int> _mainCategoryCounts = {};
  Map<String, Map<String, int>> _subCategoryCountsByMain = {};

  final List<String> _periods = ['الكل', 'يومي', 'أسبوعي', 'شهري', 'ربعي', 'نصف سنوي', 'سنوي'];

  @override
  void initState() {
    super.initState();
    _selectedDeptFilter = widget.currentDepartment;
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

    for (final r in rows) {
      final uid = r['signal_uid'].toString();
      final st = r['status'].toString();
      stCounts[st] = (stCounts[st] ?? 0) + 1;

      final mainCat = (r['main_category'] ?? '').toString().trim().isNotEmpty
          ? r['main_category'].toString().trim()
          : 'تصنيفات عامة / سابقة';
      final subCat = (r['sub_category'] ?? '').toString().trim().isNotEmpty
          ? r['sub_category'].toString().trim()
          : (r['task_type'] ?? 'غير محدد').toString().trim();

      mainCounts[mainCat] = (mainCounts[mainCat] ?? 0) + 1;
      subCounts.putIfAbsent(mainCat, () => {});
      subCounts[mainCat]![subCat] = (subCounts[mainCat]![subCat] ?? 0) + 1;

      final persons = await db.query('signal_persons', where: 'signal_uid = ?', whereArgs: [uid]);
      pMap[uid] = persons.map((e) => Map<String, dynamic>.from(e)).toList();

      final hist = await db.query('signal_status_history', where: 'signal_uid = ?', whereArgs: [uid], orderBy: 'id ASC');
      hMap[uid] = hist.map((e) => Map<String, dynamic>.from(e)).toList();
    }

    if (!mounted) return;
    setState(() {
      _availableDepts = depts;
      _filteredSignals = rows.map((e) => Map<String, dynamic>.from(e)).toList();
      _personsBySignal = pMap;
      _historyBySignal = hMap;
      _statusCounts = stCounts;
      _mainCategoryCounts = mainCounts;
      _subCategoryCountsByMain = subCounts;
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
    final sheet = excel['التقرير التفصيلي'];
    final statsSheet = excel['الإحصائية العددية'];
    excel.delete('Sheet1');

    final headers = <String>[
      'رقم الإشارة',
      'النوع',
      'القسم',
      'التصنيف الرئيسي',
      'التصنيف الفرعي',
      'الجهة',
      'الموضوع',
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
    final outPath = p.join(ArchiveDbService.instance.rootDir, 'تقرير_إحصائي_${_period}_${DateTime.now().millisecondsSinceEpoch}.xlsx');
    await File(outPath).writeAsBytes(bytes);
    await Share.shareXFiles([XFile(outPath)], text: 'تقرير إحصائي ($_period) - إدارة المباحث العامة');
  }

  Future<void> _exportWordDoc() async {
    final sb = StringBuffer();
    sb.writeln('<html dir="rtl" lang="ar"><head><meta charset="utf-8"><style>');
    sb.writeln('body { font-family: Arial, sans-serif; direction: rtl; }');
    sb.writeln('table { width: 100%; border-collapse: collapse; margin-top: 12px; }');
    sb.writeln('th, td { border: 1px solid #333; padding: 6px; text-align: right; font-size: 12px; }');
    sb.writeln('th { background-color: #1E293B; color: #FFFFFF; }');
    sb.writeln('</style></head><body>');
    sb.writeln('<h2 style="text-align:center;">إدارة المباحث العامة - وطن للأرشيف الإلكتروني</h2>');
    sb.writeln('<h3 style="text-align:center;">الإحصائية والتقرير الشامل ($_period) - النطاق: $_selectedDeptFilter</h3>');
    sb.writeln('<p><b>إجمالي الإشارات:</b> ${_filteredSignals.length} | <b>تاريخ الإصدار:</b> ${DateFormat('yyyy-MM-dd HH:mm').format(DateTime.now())}</p>');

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

    sb.writeln('<h4>ثالثاً: سجل الإشارات التفصيلي وبصمات الإجراءات:</h4>');
    sb.writeln('<table><tr><th>رقم الإشارة</th><th>القسم</th><th>التصنيف الرئيسي</th><th>التصنيف الفرعي</th><th>الموضوع</th><th>الإجراء الحالي</th><th>السجل الزمني للإجراءات</th>');
    if (_includePersons) sb.writeln('<th>الأشخاص المرتبطون</th>');
    sb.writeln('</tr>');

    for (final s in _filteredSignals) {
      final uid = s['signal_uid'].toString();
      final persons = _personsBySignal[uid] ?? [];
      final pText = persons.map((pr) => '${pr['full_name']} (${pr['person_id']} - ${pr['person_role']})').join('<br>');
      final mainCat = (s['main_category'] ?? '').toString().isNotEmpty ? s['main_category'].toString() : '-';
      final subCat = (s['sub_category'] ?? '').toString().isNotEmpty ? s['sub_category'].toString() : s['task_type'].toString();
      sb.writeln('<tr><td>${s['signal_number']}</td><td>${s['department']}</td><td>$mainCat</td><td>$subCat</td><td>${s['subject']}</td><td>${s['status']}</td><td>${_formatHistorySummary(uid)}</td>');
      if (_includePersons) sb.writeln('<td>$pText</td>');
      sb.writeln('</tr>');
    }
    sb.writeln('</table></body></html>');

    final outPath = p.join(ArchiveDbService.instance.rootDir, 'تقرير_شامل_${_period}_${DateTime.now().millisecondsSinceEpoch}.doc');
    await File(outPath).writeAsBytes(utf8.encode(sb.toString()));
    await Share.shareXFiles([XFile(outPath)], text: 'تقرير Word ($_period) - إدارة المباحث العامة');
  }

  Future<void> _exportPdf() async {
    final pdf = pw.Document();
    pdf.addPage(
      pw.MultiPage(
        pageFormat: PdfPageFormat.a4.landscape,
        build: (ctx) => [
          pw.Header(level: 0, text: 'Watan Archive Report ($_period) | Total: ${_filteredSignals.length}'),
          pw.TableHelper.fromTextArray(
            headers: ['Signal #', 'Department', 'Main Category', 'Sub Category', 'Subject', 'Status', 'Date'],
            data: _filteredSignals.map((s) {
              final mainCat = (s['main_category'] ?? '').toString();
              final subCat = (s['sub_category'] ?? '').toString().isNotEmpty ? s['sub_category'].toString() : s['task_type'].toString();
              return [
                s['signal_number'].toString(),
                s['department'].toString(),
                mainCat,
                subCat,
                s['subject'].toString(),
                s['status'].toString(),
                s['created_at'].toString().split(' ')[0],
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
    return Scaffold(
      appBar: AppBar(
        backgroundColor: const Color(0xFF1E293B),
        leading: IconButton(
          tooltip: 'رجوع للخلف',
          icon: const Icon(Icons.arrow_back, color: Color(0xFFFBBF24)),
          onPressed: () => Navigator.pop(context),
        ),
        title: const Text('الإحصائيات الشاملة والتصنيفات', style: TextStyle(fontSize: 15, color: Color(0xFF38BDF8))),
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : SingleChildScrollView(
              padding: const EdgeInsets.all(14),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (widget.isAdmin && _availableDepts.isNotEmpty) ...[
                    DropdownButtonFormField<String>(
                      value: _selectedDeptFilter,
                      decoration: InputDecoration(
                        labelText: 'نطاق الإحصائية (جميع الأقسام أو قسم محدد)',
                        filled: true,
                        fillColor: const Color(0xFF1E293B),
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
                    const SizedBox(height: 10),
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
                            selectedColor: const Color(0xFF38BDF8),
                            onSelected: (_) {
                              setState(() => _period = pItem);
                              _loadReportData();
                            },
                          ),
                        );
                      }).toList(),
                    ),
                  ),
                  const SizedBox(height: 10),
                  SwitchListTile(
                    value: _includePersons,
                    tileColor: const Color(0xFF1E293B),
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
                  const SizedBox(height: 14),
                  const Text('أولاً: الإحصائية العامة الشاملة (حسب الإجراء):', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 14.5, color: Color(0xFFFBBF24))),
                  const SizedBox(height: 8),
                  GridView.count(
                    crossAxisCount: 2,
                    shrinkWrap: true,
                    physics: const NeverScrollableScrollPhysics(),
                    childAspectRatio: 2.35,
                    crossAxisSpacing: 8,
                    mainAxisSpacing: 8,
                    children: [
                      _statBox('إجمالي الإشارات الكلي', '${_filteredSignals.length}', const Color(0xFFFBBF24)),
                      ...kSignalActionStatuses.map((st) => _statBox(st, '${_statusCounts[st] ?? 0}', _statusColor(st))),
                    ],
                  ),
                  const SizedBox(height: 16),
                  const Text('ثانياً: الإحصائية العددية لكل تصنيف رئيسي وفرعي:', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 14.5, color: Color(0xFF38BDF8))),
                  const SizedBox(height: 8),
                  if (_mainCategoryCounts.isEmpty)
                    const Card(
                      color: Color(0xFF1E293B),
                      child: Padding(
                        padding: EdgeInsets.all(16),
                        child: Text('لا توجد إشارات مسجلة في هذه الفترة.', textAlign: TextAlign.center, style: TextStyle(color: Colors.white70)),
                      ),
                    )
                  else
                    ..._mainCategoryCounts.entries.map((entry) {
                      final mainTitle = entry.key;
                      final mainTotal = entry.value;
                      final subMap = _subCategoryCountsByMain[mainTitle] ?? {};
                      return Card(
                        color: const Color(0xFF1E293B),
                        margin: const EdgeInsets.only(bottom: 8),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(12),
                          side: BorderSide(color: const Color(0xFF38BDF8).withOpacity(0.35)),
                        ),
                        child: ExpansionTile(
                          initiallyExpanded: true,
                          iconColor: const Color(0xFFFBBF24),
                          title: Text(mainTitle, style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 13.5, color: Colors.white)),
                          trailing: Container(
                            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                            decoration: BoxDecoration(color: const Color(0xFF38BDF8), borderRadius: BorderRadius.circular(12)),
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
                ],
              ),
            ),
    );
  }

  Widget _statBox(String title, String val, Color col) {
    return Container(
      padding: const EdgeInsets.all(8),
      decoration: BoxDecoration(
        color: const Color(0xFF1E293B),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: col.withOpacity(0.55)),
      ),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Text(val, style: TextStyle(fontSize: 19, fontWeight: FontWeight.bold, color: col)),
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
                CheckboxListTile(value: cAdd, title: const Text('إدخال إشارات'), onChanged: (v) => setSt(() => cAdd = v ?? false)),
                CheckboxListTile(value: cEdit, title: const Text('تعديل واعتماد'), onChanged: (v) => setSt(() => cEdit = v ?? false)),
                CheckboxListTile(value: cDel, title: const Text('حذف سجلات'), onChanged: (v) => setSt(() => cDel = v ?? false)),
                CheckboxListTile(value: cTrans, title: const Text('تحويل بين الأقسام'), onChanged: (v) => setSt(() => cTrans = v ?? false)),
                CheckboxListTile(value: cRep, title: const Text('إصدار تقارير'), onChanged: (v) => setSt(() => cRep = v ?? false)),
                CheckboxListTile(value: cCiv, title: const Text('الربط بالسجل المدني'), onChanged: (v) => setSt(() => cCiv = v ?? false)),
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

  @override
  Widget build(BuildContext context) {
    return DefaultTabController(
      length: 4,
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
              Tab(text: 'المستخدمون'),
              Tab(text: 'تفعيل الأجهزة'),
            ],
          ),
        ),
        body: TabBarView(
          children: [
            // 1. تبويب إدارة الأقسام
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
                                  tooltip: 'تعديل القسم',
                                  icon: const Icon(Icons.edit, color: Color(0xFF38BDF8)),
                                  onPressed: () => _addOrEditDepartment(oldDept: dName),
                                ),
                                IconButton(
                                  tooltip: 'حذف القسم',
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
            // 2. تبويب إدارة التصنيفات والمهام لجميع الأقسام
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
                      IconButton(
                        tooltip: 'إضافة تصنيف رئيسي',
                        icon: const Icon(Icons.add_circle, color: Color(0xFF22C55E)),
                        onPressed: () => _addOrEditMainCategory(),
                      ),
                      if (_selectedMainCategory.isNotEmpty) ...[
                        IconButton(
                          tooltip: 'تعديل التصنيف الرئيسي',
                          icon: const Icon(Icons.edit, color: Color(0xFF38BDF8)),
                          onPressed: () => _addOrEditMainCategory(oldMain: _selectedMainCategory),
                        ),
                        IconButton(
                          tooltip: 'حذف التصنيف الرئيسي',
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
                                IconButton(
                                  icon: const Icon(Icons.edit, color: Color(0xFF38BDF8)),
                                  onPressed: () => _addOrEditSubCategory(oldSub: subName),
                                ),
                                IconButton(
                                  icon: const Icon(Icons.delete, color: Colors.redAccent),
                                  onPressed: () async {
                                    await ArchiveDbService.instance.db!.delete(
                                      'sub_categories',
                                      where: 'main_category = ? AND sub_name = ?',
                                      whereArgs: [_selectedMainCategory, subName],
                                    );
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
            // 3. تبويب المستخدمون (إضافة + تعديل + تفعيل)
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
                            leading: Icon(
                              active ? Icons.check_circle : Icons.block,
                              color: active ? const Color(0xFF22C55E) : Colors.redAccent,
                            ),
                            title: Text('${u['display_name']} (${u['username']})'),
                            subtitle: Text('القسم: ${u['department']} | ${active ? "مفعّل" : "موقوف"}'),
                            trailing: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                IconButton(
                                  tooltip: 'تعديل بيانات وكلمة مرور وتفعيل المستخدم',
                                  icon: const Icon(Icons.edit, color: Color(0xFF38BDF8)),
                                  onPressed: () => _addOrEditUserDialog(existingUser: u),
                                ),
                                if (u['username'] == 'admin')
                                  const Icon(Icons.shield, color: Colors.amber)
                                else
                                  IconButton(
                                    tooltip: 'حذف المستخدم',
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
            // 4. تبويب تفعيل الأجهزة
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
