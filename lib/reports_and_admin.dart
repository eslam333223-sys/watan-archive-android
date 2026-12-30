import 'dart:convert';
import 'dart:io';
import 'package:excel/excel.dart' as xl;
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart' as intl;
import 'package:path/path.dart' as p;
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:share_plus/share_plus.dart';
import 'package:sqflite/sqflite.dart';
import 'db_and_backup.dart';
import 'security_and_license.dart';

class ReportsAndStatsPage extends StatefulWidget {
  final Map<String, dynamic> currentUser;
  final VoidCallback onRefreshParent;
  final void Function(Map<String, dynamic> signal)? onOpenSignalDetail;

  const ReportsAndStatsPage({
    super.key,
    required this.currentUser,
    required this.onRefreshParent,
    this.onOpenSignalDetail,
  });

  @override
  State<ReportsAndStatsPage> createState() => _ReportsAndStatsPageState();
}

class _ReportsAndStatsPageState extends State<ReportsAndStatsPage> {
  String _selectedDepartment = 'جميع الأقسام';
  String _selectedMainCat = 'جميع التصنيفات';
  String _selectedSubCat = 'الكل';
  String _selectedStatus = 'جميع الحالات';
  DateTime? _fromDate;
  DateTime? _toDate;
  bool _includePersonsInExport = true;
  bool _loading = true;

  List<String> _departments = ['جميع الأقسام'];
  List<String> _mainCategories = ['جميع التصنيفات'];
  List<String> _subCategories = ['الكل'];
  List<Map<String, dynamic>> _filteredSignals = [];
  int _totalLinkedPersons = 0;

  bool get _isAdmin => widget.currentUser['role_level'] == 'admin';
  String get _userDept => (widget.currentUser['department'] ?? '').toString();

  @override
  void initState() {
    super.initState();
    if (!_isAdmin) {
      _selectedDepartment = _userDept;
    }
    _initFiltersAndLoad();
  }

  Future<void> _initFiltersAndLoad() async {
    final db = ArchiveDbService.instance.db!;
    final deptRows = await db.query('departments', orderBy: 'id ASC');
    final isCrim = _isAdmin || ArchiveDbService.instance.isStandardCriminalDepartment(_userDept);

    final mainSet = <String>{};
    if (isCrim) {
      final catRows = await db.query('main_categories', orderBy: 'id ASC');
      mainSet.addAll(catRows.map((e) => e['name'].toString()));
    }
    final customRows = _isAdmin
        ? await db.query('dept_custom_categories', orderBy: 'id ASC')
        : await db.query('dept_custom_categories', where: 'department = ?', whereArgs: [_userDept], orderBy: 'id ASC');
    mainSet.addAll(customRows.map((e) => e['main_category'].toString()));

    if (mounted) {
      setState(() {
        _departments = ['جميع الأقسام', ...deptRows.map((e) => e['name'].toString())];
        _mainCategories = ['جميع التصنيفات', ...mainSet];
      });
    }
    await _loadSubCategories();
    await _runStatisticsQuery();
  }

  Future<void> _loadSubCategories() async {
    final db = ArchiveDbService.instance.db!;
    if (_selectedMainCat == 'جميع التصنيفات') {
      setState(() {
        _subCategories = ['الكل'];
        _selectedSubCat = 'الكل';
      });
      return;
    }
    final subSet = <String>{};
    final stdRows = await db.query('sub_categories', where: 'main_category = ?', whereArgs: [_selectedMainCat]);
    subSet.addAll(stdRows.map((e) => e['sub_name'].toString()));

    final custRows = _isAdmin
        ? await db.query('dept_custom_categories', where: 'main_category = ?', whereArgs: [_selectedMainCat])
        : await db.query(
            'dept_custom_categories',
            where: 'department = ? AND main_category = ?',
            whereArgs: [_userDept, _selectedMainCat],
          );
    subSet.addAll(custRows.map((e) => e['sub_name'].toString()));

    setState(() {
      _subCategories = ['الكل', ...subSet];
      if (!_subCategories.contains(_selectedSubCat)) {
        _selectedSubCat = 'الكل';
      }
    });
  }

  Future<void> _runStatisticsQuery() async {
    setState(() => _loading = true);
    final db = ArchiveDbService.instance.db!;
    final whereClauses = <String>[];
    final whereArgs = <dynamic>[];

    if (!_isAdmin) {
      whereClauses.add('department = ?');
      whereArgs.add(_userDept);
    } else if (_selectedDepartment != 'جميع الأقسام') {
      whereClauses.add('department = ?');
      whereArgs.add(_selectedDepartment);
    }

    if (_selectedMainCat != 'جميع التصنيفات') {
      whereClauses.add('main_category = ?');
      whereArgs.add(_selectedMainCat);
    }
    if (_selectedSubCat != 'الكل') {
      whereClauses.add('sub_category = ?');
      whereArgs.add(_selectedSubCat);
    }
    if (_selectedStatus != 'جميع الحالات') {
      whereClauses.add('status = ?');
      whereArgs.add(_selectedStatus);
    }
    if (_fromDate != null) {
      whereClauses.add('assignment_date >= ?');
      whereArgs.add(intl.DateFormat('yyyy-MM-dd').format(_fromDate!));
    }
    if (_toDate != null) {
      whereClauses.add('assignment_date <= ?');
      whereArgs.add(intl.DateFormat('yyyy-MM-dd').format(_toDate!));
    }

    final rows = await db.query(
      'signals',
      where: whereClauses.isEmpty ? null : whereClauses.join(' AND '),
      whereArgs: whereArgs.isEmpty ? null : whereArgs,
      orderBy: 'id DESC',
    );

    int personsCount = 0;
    for (final r in rows) {
      final uid = r['signal_uid'].toString();
      final pCount = Sqflite.firstIntValue(
            await db.rawQuery('SELECT COUNT(*) FROM signal_persons WHERE signal_uid = ?', [uid]),
          ) ??
          0;
      personsCount += pCount;
    }

    if (mounted) {
      setState(() {
        _filteredSignals = rows;
        _totalLinkedPersons = personsCount;
        _loading = false;
      });
    }
  }

  int _countByStatus(String st) {
    return _filteredSignals.where((e) => e['status'] == st).length;
  }

  int _countByKeyword(List<String> keywords) {
    return _filteredSignals.where((e) {
      final hay = '${e['main_category']} ${e['sub_category']} ${e['subject']} ${e['seized_items']} ${e['custom_fields_json']}';
      return keywords.any((k) => hay.contains(k));
    }).length;
  }

  void _showFilteredGroupSheet(String title, List<Map<String, dynamic>> items) {
    showModalBottomSheet(
      context: context,
      backgroundColor: const Color(0xFF111D35),
      isScrollControlled: true,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(20))),
      builder: (ctx) => DraggableScrollableSheet(
        expand: false,
        initialChildSize: 0.72,
        maxChildSize: 0.92,
        builder: (_, ctrl) => Column(
          children: [
            const SizedBox(height: 10),
            Container(width: 45, height: 4, decoration: BoxDecoration(color: Colors.white24, borderRadius: BorderRadius.circular(10))),
            Padding(
              padding: const EdgeInsets.all(16),
              child: Row(
                children: [
                  const Icon(Icons.folder_special, color: Color(0xFFD4AF37)),
                  const SizedBox(width: 10),
                  Expanded(child: Text('$title (${items.length})', style: const TextStyle(fontSize: 16, fontWeight: FontWeight.bold, color: Colors.white))),
                  IconButton(icon: const Icon(Icons.close, color: Colors.white70), onPressed: () => Navigator.pop(ctx)),
                ],
              ),
            ),
            Expanded(
              child: items.isEmpty
                  ? const Center(child: Text('لا توجد ملفات مطابقة لهذا البند', style: TextStyle(color: Colors.white54)))
                  : ListView.builder(
                      controller: ctrl,
                      padding: const EdgeInsets.symmetric(horizontal: 14),
                      itemCount: items.length,
                      itemBuilder: (_, i) {
                        final s = items[i];
                        return Card(
                          color: const Color(0xFF1A2946),
                          margin: const EdgeInsets.only(bottom: 8),
                          child: InkWell(
                            borderRadius: BorderRadius.circular(12),
                            onTap: () {
                              Navigator.pop(ctx);
                              if (widget.onOpenSignalDetail != null) {
                                widget.onOpenSignalDetail!(s);
                              }
                            },
                            child: ListTile(
                              title: Text(
                                '${s['direction']} ${s['signal_number']} | ${s['subject']}',
                                style: const TextStyle(color: Color(0xFFD4AF37), fontWeight: FontWeight.bold, fontSize: 13),
                              ),
                              subtitle: Text(
                                'القسم: ${s['department']} | التصنيف: ${s['main_category']} - ${s['sub_category']}\nالحالة: ${s['status']} | التاريخ: ${s['assignment_date']}',
                                style: const TextStyle(color: Colors.white70, fontSize: 12),
                              ),
                              trailing: const Icon(Icons.arrow_forward_ios, size: 15, color: Color(0xFFD4AF37)),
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
  Future<void> _exportReportExcel() async {
    try {
      final excel = xl.Excel.createExcel();
      final sheet = excel['تقرير_الأرشيف'];
      excel.delete('Sheet1');

      sheet.appendRow([
        xl.TextCellValue('م'),
        xl.TextCellValue('النوع / الاتجاه'),
        xl.TextCellValue('رقم الملف / الإشارة'),
        xl.TextCellValue('القسم'),
        xl.TextCellValue('التصنيف الرئيسي'),
        xl.TextCellValue('التصنيف الفرعي'),
        xl.TextCellValue('الحالة'),
        xl.TextCellValue('تاريخ التكليف'),
        xl.TextCellValue('الضابط المكلف'),
        xl.TextCellValue('الموضوع'),
        xl.TextCellValue('بيانات مخصصة ومبرزات'),
        if (_includePersonsInExport) xl.TextCellValue('الأشخاص المرتبطون'),
      ]);

      final db = ArchiveDbService.instance.db!;
      for (int i = 0; i < _filteredSignals.length; i++) {
        final s = _filteredSignals[i];
        String personsTxt = '';
        if (_includePersonsInExport) {
          final pRows = await db.query('signal_persons', where: 'signal_uid = ?', whereArgs: [s['signal_uid']]);
          personsTxt = pRows.map((p) => '${p['full_name']} (${p['id_number']} - ${p['person_role']})').join(' | ');
        }

        String extraTxt = (s['seized_items'] ?? '').toString();
        try {
          final cf = jsonDecode((s['custom_fields_json'] ?? '{}').toString()) as Map<String, dynamic>;
          final cfList = cf.entries.where((e) => e.value.toString().trim().isNotEmpty).map((e) => '${e.key}: ${e.value}').toList();
          if (cfList.isNotEmpty) {
            extraTxt = extraTxt.isEmpty ? cfList.join(' | ') : '$extraTxt | ${cfList.join(' | ')}';
          }
        } catch (_) {}

        sheet.appendRow([
          xl.IntCellValue(i + 1),
          xl.TextCellValue(s['direction'].toString()),
          xl.TextCellValue(s['signal_number'].toString()),
          xl.TextCellValue(s['department'].toString()),
          xl.TextCellValue(s['main_category'].toString()),
          xl.TextCellValue(s['sub_category'].toString()),
          xl.TextCellValue(s['status'].toString()),
          xl.TextCellValue(s['assignment_date'].toString()),
          xl.TextCellValue(s['assigned_officer_name'].toString()),
          xl.TextCellValue(s['subject'].toString()),
          xl.TextCellValue(extraTxt),
          if (_includePersonsInExport) xl.TextCellValue(personsTxt),
        ]);
      }

      final outBytes = excel.encode()!;
      final outPath = p.join(
        ArchiveDbService.instance.tempDecryptedDir.path,
        'Watan_Report_${DateTime.now().millisecondsSinceEpoch}.xlsx',
      );
      await File(outPath).writeAsBytes(outBytes, flush: true);
      await Share.shareXFiles([XFile(outPath)], text: 'تقرير إحصائي - وطن للأرشيف الإلكتروني');
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('خطأ في تصدير Excel: $e')));
      }
    }
  }

  Future<void> _exportReportWordDoc() async {
    try {
      final db = ArchiveDbService.instance.db!;
      final sb = StringBuffer();
      sb.writeln('<html dir="rtl" lang="ar"><head><meta charset="utf-8"><style>');
      sb.writeln('body{font-family:Arial,sans-serif;direction:rtl;text-align:right;}');
      sb.writeln('table{width:100%;border-collapse:collapse;margin-top:12px;}');
      sb.writeln('th,td{border:1px solid #333;padding:6px;font-size:12px;}');
      sb.writeln('th{background:#0B132B;color:#D4AF37;}');
      sb.writeln('</style></head><body>');
      sb.writeln('<h2>إدارة المباحث العامة - نظام وطن للأرشيف الإلكتروني</h2>');
      sb.writeln('<p>تقرير إحصائي مفصل | القسم: $_selectedDepartment | إجمالي الملفات: ${_filteredSignals.length}</p>');
      sb.writeln('<table><tr><th>م</th><th>النوع</th><th>الرقم</th><th>القسم</th><th>التصنيف</th><th>الحالة</th><th>التاريخ</th><th>الموضوع</th>');
      if (_includePersonsInExport) sb.writeln('<th>الأشخاص المرتبطون</th>');
      sb.writeln('</tr>');

      for (int i = 0; i < _filteredSignals.length; i++) {
        final s = _filteredSignals[i];
        String personsTxt = '';
        if (_includePersonsInExport) {
          final pRows = await db.query('signal_persons', where: 'signal_uid = ?', whereArgs: [s['signal_uid']]);
          personsTxt = pRows.map((p) => '${p['full_name']} (${p['person_role']})').join('<br>');
        }
        sb.writeln('<tr><td>${i + 1}</td><td>${s['direction']}</td><td>${s['signal_number']}</td><td>${s['department']}</td>');
        sb.writeln('<td>${s['main_category']} - ${s['sub_category']}</td><td>${s['status']}</td><td>${s['assignment_date']}</td><td>${s['subject']}</td>');
        if (_includePersonsInExport) sb.writeln('<td>$personsTxt</td>');
        sb.writeln('</tr>');
      }
      sb.writeln('</table></body></html>');

      final outPath = p.join(
        ArchiveDbService.instance.tempDecryptedDir.path,
        'Watan_Report_${DateTime.now().millisecondsSinceEpoch}.doc',
      );
      await File(outPath).writeAsString(sb.toString(), flush: true);
      await Share.shareXFiles([XFile(outPath)], text: 'تقرير Word - وطن للأرشيف الإلكتروني');
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('خطأ في تصدير Word: $e')));
      }
    }
  }

  Future<void> _exportReportPdf() async {
    try {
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
              child: pw.Text(
                'إدارة المباحث العامة - وطن للأرشيف الإلكتروني (إجمالي: ${_filteredSignals.length})',
                style: pw.TextStyle(font: arabicFont, fontSize: 16, fontWeight: pw.FontWeight.bold),
              ),
            ),
            pw.TableHelper.fromTextArray(
              headers: ['الموضوع', 'التاريخ', 'الحالة', 'التصنيف', 'القسم', 'الرقم', 'النوع'],
              data: _filteredSignals.map((s) => [
                s['subject'].toString(),
                s['assignment_date'].toString(),
                s['status'].toString(),
                '${s['main_category']} - ${s['sub_category']}',
                s['department'].toString(),
                s['signal_number'].toString(),
                s['direction'].toString(),
              ]).toList(),
              headerStyle: pw.TextStyle(font: arabicFont, fontWeight: pw.FontWeight.bold, fontSize: 10),
              cellStyle: pw.TextStyle(font: arabicFont, fontSize: 9),
              cellAlignment: pw.Alignment.centerRight,
            ),
          ],
        ),
      );

      final outPath = p.join(
        ArchiveDbService.instance.tempDecryptedDir.path,
        'Watan_Report_${DateTime.now().millisecondsSinceEpoch}.pdf',
      );
      await File(outPath).writeAsBytes(await pdf.save(), flush: true);
      await Share.shareXFiles([XFile(outPath)], text: 'تقرير PDF - وطن للأرشيف الإلكتروني');
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('خطأ في تصدير PDF: $e')));
      }
    }
  }

  Widget _statBox(String label, int count, Color color, VoidCallback onTap) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(14),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
        decoration: BoxDecoration(
          color: color.withValues(alpha: 0.14),
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: color.withValues(alpha: 0.45)),
        ),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Text('$count', style: TextStyle(fontSize: 20, fontWeight: FontWeight.bold, color: color)),
            const SizedBox(height: 4),
            Text(label, textAlign: TextAlign.center, maxLines: 2, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 11, color: Colors.white)),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final inProgress = _countByStatus('قيد العمل');
    final completed = _countByStatus('منجز');
    final tempSaved = _countByStatus('حفظ مؤقت');
    final waived = _countByStatus('تنازل');
    final pledged = _countByStatus('تعهد');
    final activityDone = _countByStatus('نشاط منجز');
    final outJurisdiction = _countByStatus('خارج الاختصاص');

    final theftsCount = _countByKeyword(['سرقة', 'نشل', 'نصب', 'احتيال']);
    final murdersCount = _countByKeyword(['قتل', 'شروع في القتل', 'إيذاء']);
    final weaponsCount = _countByKeyword(['سلاح', 'أسلحة', 'ذخيرة', 'ذخائر', 'متفجرات']);
    final drugsCount = _countByKeyword(['مخدر', 'مخدرات', 'مؤثرات عقلية']);
    final cyberCount = _countByKeyword(['إلكتروني', 'ابتزاز', 'اختراق', 'الشبكة']);

    return ListView(
      padding: const EdgeInsets.all(14),
      children: [
        Container(
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            color: const Color(0xFF111D35),
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: const Color(0xFFD4AF37).withValues(alpha: 0.4)),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  const Icon(Icons.analytics_outlined, color: Color(0xFFD4AF37)),
                  const SizedBox(width: 8),
                  const Expanded(
                    child: Text('الإحصائيات والتقارير الشاملة', style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold, color: Color(0xFFD4AF37))),
                  ),
                  IconButton(
                    icon: const Icon(Icons.refresh, color: Color(0xFFD4AF37)),
                    onPressed: _runStatisticsQuery,
                  ),
                ],
              ),
              const SizedBox(height: 10),
              if (_isAdmin)
                DropdownButtonFormField<String>(
                  value: _departments.contains(_selectedDepartment) ? _selectedDepartment : 'جميع الأقسام',
                  dropdownColor: const Color(0xFF1A2946),
                  decoration: const InputDecoration(labelText: 'نطاق القسم / الإدارة'),
                  items: _departments.map((d) => DropdownMenuItem(value: d, child: Text(d))).toList(),
                  onChanged: (v) {
                    if (v != null) {
                      setState(() => _selectedDepartment = v);
                      _runStatisticsQuery();
                    }
                  },
                ),
              const SizedBox(height: 10),
              Row(
                children: [
                  Expanded(
                    child: DropdownButtonFormField<String>(
                      value: _mainCategories.contains(_selectedMainCat) ? _selectedMainCat : 'جميع التصنيفات',
                      dropdownColor: const Color(0xFF1A2946),
                      isExpanded: true,
                      decoration: const InputDecoration(labelText: 'التصنيف الرئيسي'),
                      items: _mainCategories.map((c) => DropdownMenuItem(value: c, child: Text(c, overflow: TextOverflow.ellipsis))).toList(),
                      onChanged: (v) async {
                        if (v != null) {
                          setState(() => _selectedMainCat = v);
                          await _loadSubCategories();
                          await _runStatisticsQuery();
                        }
                      },
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: DropdownButtonFormField<String>(
                      value: _subCategories.contains(_selectedSubCat) ? _selectedSubCat : 'الكل',
                      dropdownColor: const Color(0xFF1A2946),
                      isExpanded: true,
                      decoration: const InputDecoration(labelText: 'التصنيف الفرعي'),
                      items: _subCategories.map((s) => DropdownMenuItem(value: s, child: Text(s, overflow: TextOverflow.ellipsis))).toList(),
                      onChanged: (v) {
                        if (v != null) {
                          setState(() => _selectedSubCat = v);
                          _runStatisticsQuery();
                        }
                      },
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              Row(
                children: [
                  Expanded(
                    child: DropdownButtonFormField<String>(
                      value: _selectedStatus,
                      dropdownColor: const Color(0xFF1A2946),
                      isExpanded: true,
                      decoration: const InputDecoration(labelText: 'حالة الملف'),
                      items: ['جميع الحالات', ...kDefaultStatuses].map((st) => DropdownMenuItem(value: st, child: Text(st))).toList(),
                      onChanged: (v) {
                        if (v != null) {
                          setState(() => _selectedStatus = v);
                          _runStatisticsQuery();
                        }
                      },
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: OutlinedButton.icon(
                      icon: const Icon(Icons.date_range, size: 16),
                      label: Text(
                        _fromDate == null && _toDate == null
                            ? 'الفترة الزمنية'
                            : '${_fromDate != null ? intl.DateFormat('MM/dd').format(_fromDate!) : '...'} - ${_toDate != null ? intl.DateFormat('MM/dd').format(_toDate!) : '...'}',
                        style: const TextStyle(fontSize: 12),
                      ),
                      onPressed: () async {
                        final range = await showDateRangePicker(
                          context: context,
                          firstDate: DateTime(2020),
                          lastDate: DateTime(2035),
                        );
                        if (range != null) {
                          setState(() {
                            _fromDate = range.start;
                            _toDate = range.end;
                          });
                          _runStatisticsQuery();
                        }
                      },
                    ),
                  ),
                ],
              ),
              if (_fromDate != null || _toDate != null)
                Align(
                  alignment: Alignment.centerLeft,
                  child: TextButton(
                    onPressed: () {
                      setState(() {
                        _fromDate = null;
                        _toDate = null;
                      });
                      _runStatisticsQuery();
                    },
                    child: const Text('إلغاء تصفية التاريخ', style: TextStyle(color: Colors.amberAccent, fontSize: 12)),
                  ),
                ),
            ],
          ),
        ),
        const SizedBox(height: 14),
        if (_loading)
          const Center(child: Padding(padding: EdgeInsets.all(24), child: CircularProgressIndicator()))
        else ...[
          GridView.count(
            crossAxisCount: 3,
            shrinkWrap: true,
            physics: const NeverScrollableScrollPhysics(),
            mainAxisSpacing: 8,
            crossAxisSpacing: 8,
            childAspectRatio: 1.25,
            children: [
              _statBox('إجمالي الملفات', _filteredSignals.length, const Color(0xFFD4AF37), () => _showFilteredGroupSheet('إجمالي الملفات', _filteredSignals)),
              _statBox('قيد العمل', inProgress, Colors.orangeAccent, () => _showFilteredGroupSheet('ملفات حالة: قيد العمل', _filteredSignals.where((e) => e['status'] == 'قيد العمل').toList())),
              _statBox('منجز', completed, Colors.greenAccent, () => _showFilteredGroupSheet('ملفات حالة: منجز', _filteredSignals.where((e) => e['status'] == 'منجز').toList())),
              _statBox('حفظ مؤقت', tempSaved, Colors.cyanAccent, () => _showFilteredGroupSheet('ملفات حالة: حفظ مؤقت', _filteredSignals.where((e) => e['status'] == 'حفظ مؤقت').toList())),
              _statBox('تنازل', waived, Colors.lightBlueAccent, () => _showFilteredGroupSheet('ملفات حالة: تنازل', _filteredSignals.where((e) => e['status'] == 'تنازل').toList())),
              _statBox('تعهد', pledged, Colors.tealAccent, () => _showFilteredGroupSheet('ملفات حالة: تعهد', _filteredSignals.where((e) => e['status'] == 'تعهد').toList())),
              _statBox('نشاط منجز', activityDone, Colors.purpleAccent, () => _showFilteredGroupSheet('ملفات حالة: نشاط منجز', _filteredSignals.where((e) => e['status'] == 'نشاط منجز').toList())),
              _statBox('خارج الاختصاص', outJurisdiction, Colors.redAccent, () => _showFilteredGroupSheet('ملفات حالة: خارج الاختصاص', _filteredSignals.where((e) => e['status'] == 'خارج الاختصاص').toList())),
              _statBox('الأشخاص المرتبطون', _totalLinkedPersons, Colors.amber, () => _showFilteredGroupSheet('جميع الملفات المرتبطة بأشخاص', _filteredSignals)),
            ],
          ),
          const SizedBox(height: 14),
          if (_isAdmin || ArchiveDbService.instance.isStandardCriminalDepartment(_userDept)) ...[
            const Text('مؤشرات التصنيفات النوعية والمضبوطات', style: TextStyle(fontWeight: FontWeight.bold, color: Color(0xFFD4AF37))),
            const SizedBox(height: 8),
            GridView.count(
              crossAxisCount: 3,
              shrinkWrap: true,
              physics: const NeverScrollableScrollPhysics(),
              mainAxisSpacing: 8,
              crossAxisSpacing: 8,
              childAspectRatio: 1.35,
              children: [
                _statBox('السرقات والاحتيال', theftsCount, Colors.amberAccent, () => _showFilteredGroupSheet('ملفات السرقات والاحتيال', _filteredSignals.where((e) => '${e['main_category']} ${e['sub_category']} ${e['subject']}'.contains('سرقة')).toList())),
                _statBox('القتل والاعتداء', murdersCount, Colors.redAccent, () => _showFilteredGroupSheet('ملفات القتل والاعتداء', _filteredSignals.where((e) => '${e['main_category']} ${e['sub_category']} ${e['subject']}'.contains('قتل')).toList())),
                _statBox('الأسلحة والذخائر', weaponsCount, Colors.deepOrangeAccent, () => _showFilteredGroupSheet('ملفات الأسلحة والذخائر', _filteredSignals.where((e) => '${e['main_category']} ${e['sub_category']} ${e['seized_items']}'.contains('سلاح')).toList())),
                _statBox('المخدرات', drugsCount, Colors.pinkAccent, () => _showFilteredGroupSheet('ملفات المخدرات', _filteredSignals.where((e) => '${e['main_category']} ${e['sub_category']} ${e['seized_items']}'.contains('مخدر')).toList())),
                _statBox('الجرائم الإلكترونية', cyberCount, Colors.lightBlueAccent, () => _showFilteredGroupSheet('ملفات الجرائم الإلكترونية', _filteredSignals.where((e) => '${e['main_category']} ${e['sub_category']} ${e['subject']}'.contains('إلكتروني')).toList())),
              ],
            ),
            const SizedBox(height: 14),
          ],
          Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(color: const Color(0xFF111D35), borderRadius: BorderRadius.circular(14)),
            child: Column(
              children: [
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('تضمين بيانات الأشخاص المرتبطين في التصدير', style: TextStyle(fontSize: 13)),
                  value: _includePersonsInExport,
                  onChanged: (v) => setState(() => _includePersonsInExport = v),
                ),
                const SizedBox(height: 6),
                Row(
                  children: [
                    Expanded(
                      child: ElevatedButton.icon(
                        style: ElevatedButton.styleFrom(backgroundColor: Colors.green.shade700, foregroundColor: Colors.white),
                        icon: const Icon(Icons.table_chart, size: 18),
                        label: const Text('Excel'),
                        onPressed: _exportReportExcel,
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: ElevatedButton.icon(
                        style: ElevatedButton.styleFrom(backgroundColor: Colors.blue.shade800, foregroundColor: Colors.white),
                        icon: const Icon(Icons.description, size: 18),
                        label: const Text('Word'),
                        onPressed: _exportReportWordDoc,
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: ElevatedButton.icon(
                        style: ElevatedButton.styleFrom(backgroundColor: Colors.red.shade800, foregroundColor: Colors.white),
                        icon: const Icon(Icons.picture_as_pdf, size: 18),
                        label: const Text('PDF'),
                        onPressed: _exportReportPdf,
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ],
      ],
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
    final cats = await db.query(
      'dept_custom_categories',
      where: 'department = ?',
      whereArgs: [widget.department],
      orderBy: 'id ASC',
    );
    final fields = await db.query(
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
        backgroundColor: const Color(0xFF111D35),
        title: const Text('تعديل التصنيف والمهمة', style: TextStyle(color: Color(0xFFD4AF37), fontSize: 16)),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(controller: editMain, decoration: const InputDecoration(labelText: 'التصنيف الرئيسي (مثل اسم القسم)')),
            const SizedBox(height: 10),
            TextField(controller: editSub, decoration: const InputDecoration(labelText: 'التصنيف الفرعي (المهمة)')),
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
        backgroundColor: const Color(0xFF111D35),
        title: const Text('تعديل اسم الخانة المخصصة', style: TextStyle(color: Color(0xFFD4AF37), fontSize: 16)),
        content: TextField(controller: editCtrl, decoration: const InputDecoration(labelText: 'اسم الخانة')),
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
                const Icon(Icons.tune, color: Color(0xFFD4AF37)),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    'إدارة تصنيفات وخانات: ${widget.department}',
                    style: const TextStyle(fontSize: 15, fontWeight: FontWeight.bold, color: Color(0xFFD4AF37)),
                  ),
                ),
                IconButton(icon: const Icon(Icons.close), onPressed: () => Navigator.pop(context)),
              ],
            ),
            const Divider(),
            const Text('1) التصنيف الرئيسي والفرعي (المهام الخاصة بالقسم)', style: TextStyle(fontWeight: FontWeight.bold, color: Colors.white)),
            const SizedBox(height: 8),
            TextField(controller: _mainCtrl, decoration: const InputDecoration(labelText: 'التصنيف الرئيسي (مثلاً: اسم القسم)')),
            const SizedBox(height: 8),
            Row(
              children: [
                Expanded(child: TextField(controller: _subCtrl, decoration: const InputDecoration(labelText: 'التصنيف الفرعي (المهمة / المعاملة)'))),
                const SizedBox(width: 8),
                ElevatedButton.icon(
                  onPressed: _addCategory,
                  icon: const Icon(Icons.add),
                  label: const Text('إضافة'),
                ),
              ],
            ),
            const SizedBox(height: 8),
            ..._customCats.map((c) => Card(
                  color: const Color(0xFF1A2946),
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
                Expanded(child: TextField(controller: _fieldCtrl, decoration: const InputDecoration(labelText: 'اسم الخانة الجديدة (مثال: رقم الكتاب / الجهة)'))),
                const SizedBox(width: 8),
                ElevatedButton.icon(
                  onPressed: _addCustomField,
                  icon: const Icon(Icons.add_box_outlined),
                  label: const Text('إنشاء'),
                ),
              ],
            ),
            const SizedBox(height: 8),
            ..._customFields.map((f) => Card(
                  color: const Color(0xFF1A2946),
                  child: ListTile(
                    dense: true,
                    leading: const Icon(Icons.input, color: Color(0xFFD4AF37), size: 18),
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

class QuickInquirySheet extends StatefulWidget {
  final Map<String, dynamic> currentUser;
  final void Function(Map<String, dynamic> signal)? onOpenSignalDetail;

  const QuickInquirySheet({
    super.key,
    required this.currentUser,
    this.onOpenSignalDetail,
  });

  @override
  State<QuickInquirySheet> createState() => _QuickInquirySheetState();
}

class _QuickInquirySheetState extends State<QuickInquirySheet> {
  final _qCtrl = TextEditingController();
  bool _searching = false;
  List<Map<String, dynamic>> _archiveSignals = [];
  List<Map<String, dynamic>> _archivePersons = [];
  List<Map<String, dynamic>> _civilResults = [];

  Future<void> _searchAll() async {
    final q = _qCtrl.text.trim();
    if (q.isEmpty) return;
    setState(() => _searching = true);

    final db = ArchiveDbService.instance.db!;
    final isAdmin = widget.currentUser['role_level'] == 'admin';
    final dept = (widget.currentUser['department'] ?? '').toString();

    final allSigs = isAdmin
        ? await db.query('signals', orderBy: 'id DESC')
        : await db.query('signals', where: 'department = ?', whereArgs: [dept], orderBy: 'id DESC');

    final matchedSigs = allSigs.where((s) {
      final hay = '${s['signal_number']} ${s['subject']} ${s['details']} ${s['notes']} ${s['seized_items']} ${s['custom_fields_json']} ${s['assigned_officer_name']}';
      return isFuzzyArabicMatch(q, hay);
    }).toList();

    final allPers = await db.query('signal_persons');
    final matchedPers = <Map<String, dynamic>>[];
    for (final pRow in allPers) {
      final hay = '${pRow['full_name']} ${pRow['id_number']} ${pRow['mobile']} ${pRow['address']}';
      if (isFuzzyArabicMatch(q, hay)) {
        final sigRows = await db.query('signals', where: 'signal_uid = ?', whereArgs: [pRow['signal_uid']]);
        if (sigRows.isNotEmpty) {
          final sig = sigRows.first;
          if (isAdmin || sig['department'] == dept) {
            matchedPers.add({'person': pRow, 'signal': sig});
          }
        }
      }
    }

    final civil = await ArchiveDbService.instance.lookupCivilById(q);

    if (mounted) {
      setState(() {
        _archiveSignals = matchedSigs;
        _archivePersons = matchedPers;
        _civilResults = civil;
        _searching = false;
      });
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
        child: Column(
          children: [
            const SizedBox(height: 10),
            Container(width: 45, height: 4, decoration: BoxDecoration(color: Colors.white24, borderRadius: BorderRadius.circular(10))),
            Padding(
              padding: const EdgeInsets.all(14),
              child: Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: _qCtrl,
                      autofocus: true,
                      onSubmitted: (_) => _searchAll(),
                      decoration: const InputDecoration(
                        hintText: 'ابحث بالاسم، رقم الهوية، رقم الملف، أو الموضوع...',
                        prefixIcon: Icon(Icons.search, color: Color(0xFFD4AF37)),
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  ElevatedButton(onPressed: _searchAll, child: const Text('بحث')),
                ],
              ),
            ),
            if (_searching) const LinearProgressIndicator(),
            Expanded(
              child: ListView(
                controller: ctrl,
                padding: const EdgeInsets.symmetric(horizontal: 14),
                children: [
                  if (_archiveSignals.isNotEmpty) ...[
                    Text('الملفات المطابقة في الأرشيف (${_archiveSignals.length})', style: const TextStyle(fontWeight: FontWeight.bold, color: Color(0xFFD4AF37))),
                    const SizedBox(height: 6),
                    ..._archiveSignals.map((s) => Card(
                          color: const Color(0xFF1A2946),
                          child: InkWell(
                            borderRadius: BorderRadius.circular(12),
                            onTap: () {
                              Navigator.pop(context);
                              if (widget.onOpenSignalDetail != null) {
                                widget.onOpenSignalDetail!(s);
                              }
                            },
                            child: ListTile(
                              title: Text('${s['direction']} ${s['signal_number']} | ${s['subject']}', style: const TextStyle(color: Colors.white, fontWeight: FontWeight.bold, fontSize: 13)),
                              subtitle: Text('القسم: ${s['department']} | الحالة: ${s['status']}', style: const TextStyle(color: Colors.white70, fontSize: 12)),
                              trailing: const Icon(Icons.open_in_new, color: Color(0xFFD4AF37), size: 18),
                            ),
                          ),
                        )),
                    const SizedBox(height: 12),
                  ],
                  if (_archivePersons.isNotEmpty) ...[
                    Text('الأشخاص المرتبطون بالملفات (${_archivePersons.length})', style: const TextStyle(fontWeight: FontWeight.bold, color: Colors.amberAccent)),
                    const SizedBox(height: 6),
                    ..._archivePersons.map((item) {
                      final per = item['person'] as Map<String, dynamic>;
                      final sig = item['signal'] as Map<String, dynamic>;
                      return Card(
                        color: const Color(0xFF1A2946),
                        child: InkWell(
                          borderRadius: BorderRadius.circular(12),
                          onTap: () {
                            Navigator.pop(context);
                            if (widget.onOpenSignalDetail != null) {
                              widget.onOpenSignalDetail!(sig);
                            }
                          },
                          child: ListTile(
                            title: Text('${per['full_name']} (${per['person_role']})', style: const TextStyle(color: Colors.amberAccent, fontWeight: FontWeight.bold, fontSize: 13)),
                            subtitle: Text('الهوية: ${per['id_number']} | الملف: ${sig['signal_number']} - ${sig['subject']}', style: const TextStyle(color: Colors.white70, fontSize: 12)),
                            trailing: const Icon(Icons.folder_open, color: Color(0xFFD4AF37), size: 18),
                          ),
                        ),
                      );
                    }),
                    const SizedBox(height: 12),
                  ],
                  if (_civilResults.isNotEmpty) ...[
                    Text('نتائج السجل المدني والضباط (${_civilResults.length})', style: const TextStyle(fontWeight: FontWeight.bold, color: Colors.lightGreenAccent)),
                    const SizedBox(height: 6),
                    ..._civilResults.map((c) => Card(
                          color: const Color(0xFF111D35),
                          child: ListTile(
                            title: Text('${c['full_name']}', style: const TextStyle(color: Colors.white, fontWeight: FontWeight.bold, fontSize: 13)),
                            subtitle: Text('${c['source']} | الهوية: ${c['id_number']} | ${c['address'] ?? c['workplace'] ?? ''}', style: const TextStyle(color: Colors.white70, fontSize: 12)),
                          ),
                        )),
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

class AdminControlCenterPage extends StatefulWidget {
  final Map<String, dynamic> currentUser;
  final VoidCallback onRefreshParent;

  const AdminControlCenterPage({
    super.key,
    required this.currentUser,
    required this.onRefreshParent,
  });

  @override
  State<AdminControlCenterPage> createState() => _AdminControlCenterPageState();
}

class _AdminControlCenterPageState extends State<AdminControlCenterPage> {
  List<Map<String, dynamic>> _users = [];
  List<Map<String, dynamic>> _departments = [];
  String _backupDeptScope = 'جميع الأقسام';
  String _selectedCatDept = 'المدير العام';

  @override
  void initState() {
    super.initState();
    _loadAdminData();
  }

  Future<void> _loadAdminData() async {
    final db = ArchiveDbService.instance.db!;
    final u = await db.query('users', orderBy: 'id ASC');
    final d = await db.query('departments', orderBy: 'id ASC');
    if (mounted) {
      setState(() {
        _users = u;
        _departments = d;
      });
    }
  }

  Future<void> _showUserEditor([Map<String, dynamic>? existing]) async {
    final userCtrl = TextEditingController(text: existing?['username']?.toString() ?? '');
    final nameCtrl = TextEditingController(text: existing?['display_name']?.toString() ?? '');
    final passCtrl = TextEditingController();
    String role = existing?['role_level']?.toString() ?? 'officer';
    String dept = existing?['department']?.toString() ?? (_departments.isNotEmpty ? _departments.first['name'].toString() : 'المدير العام');
    bool canAdd = (existing?['can_add'] ?? 1) == 1;
    bool canEdit = (existing?['can_edit'] ?? 1) == 1;
    bool canDelete = (existing?['can_delete'] ?? 0) == 1;
    bool canReports = (existing?['can_reports'] ?? 1) == 1;
    bool canCivil = (existing?['can_civil_lookup'] ?? 1) == 1;
    bool isActive = (existing?['is_active'] ?? 1) == 1;

    await showDialog(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setS) => AlertDialog(
          backgroundColor: const Color(0xFF111D35),
          title: Text(existing == null ? 'إضافة مستخدم جديد' : 'تعديل بيانات وصلاحيات المستخدم', style: const TextStyle(color: Color(0xFFD4AF37), fontSize: 16)),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                TextField(controller: userCtrl, enabled: existing == null, decoration: const InputDecoration(labelText: 'اسم المستخدم للدخول')),
                const SizedBox(height: 8),
                TextField(controller: nameCtrl, decoration: const InputDecoration(labelText: 'الرتبة والاسم الكامل')),
                const SizedBox(height: 8),
                TextField(controller: passCtrl, obscureText: true, decoration: InputDecoration(labelText: existing == null ? 'كلمة المرور' : 'كلمة مرور جديدة (اتركها فارغة للإبقاء)')),
                const SizedBox(height: 8),
                DropdownButtonFormField<String>(
                  value: role,
                  dropdownColor: const Color(0xFF1A2946),
                  decoration: const InputDecoration(labelText: 'مستوى الصلاحية'),
                  items: const [
                    DropdownMenuItem(value: 'admin', child: Text('مدير نظام شامل')),
                    DropdownMenuItem(value: 'dept_head', child: Text('رئيس قسم')),
                    DropdownMenuItem(value: 'officer', child: Text('ضابط / مدخل بيانات')),
                  ],
                  onChanged: (v) => setS(() => role = v ?? 'officer'),
                ),
                const SizedBox(height: 8),
                DropdownButtonFormField<String>(
                  value: _departments.any((e) => e['name'] == dept) ? dept : null,
                  dropdownColor: const Color(0xFF1A2946),
                  decoration: const InputDecoration(labelText: 'القسم التابع له'),
                  items: _departments.map((d) => DropdownMenuItem(value: d['name'].toString(), child: Text(d['name'].toString()))).toList(),
                  onChanged: (v) => setS(() => dept = v ?? dept),
                ),
                CheckboxListTile(dense: true, title: const Text('إضافة ملفات جديدة'), value: canAdd, onChanged: (v) => setS(() => canAdd = v ?? true)),
                CheckboxListTile(dense: true, title: const Text('تعديل الملفات'), value: canEdit, onChanged: (v) => setS(() => canEdit = v ?? true)),
                CheckboxListTile(dense: true, title: const Text('حذف الملفات'), value: canDelete, onChanged: (v) => setS(() => canDelete = v ?? false)),
                CheckboxListTile(dense: true, title: const Text('الإحصائيات والتقارير'), value: canReports, onChanged: (v) => setS(() => canReports = v ?? true)),
                CheckboxListTile(dense: true, title: const Text('الاستعلام في السجل المدني'), value: canCivil, onChanged: (v) => setS(() => canCivil = v ?? true)),
                CheckboxListTile(dense: true, title: const Text('الحساب نشط'), value: isActive, onChanged: (v) => setS(() => isActive = v ?? true)),
              ],
            ),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('إلغاء')),
            ElevatedButton(
              onPressed: () async {
                if (userCtrl.text.trim().isEmpty) return;
                final db = ArchiveDbService.instance.db!;
                final data = <String, dynamic>{
                  'username': userCtrl.text.trim(),
                  'display_name': nameCtrl.text.trim(),
                  'role_level': role,
                  'department': dept,
                  'can_add': canAdd ? 1 : 0,
                  'can_edit': canEdit ? 1 : 0,
                  'can_delete': canDelete ? 1 : 0,
                  'can_reports': canReports ? 1 : 0,
                  'can_civil_lookup': canCivil ? 1 : 0,
                  'can_classify': 1,
                  'is_active': isActive ? 1 : 0,
                };
                if (passCtrl.text.trim().isNotEmpty) {
                  data['password_hash'] = sha256Text(passCtrl.text.trim());
                } else if (existing == null) {
                  data['password_hash'] = sha256Text('123456');
                }
                if (existing == null) {
                  await db.insert('users', data, conflictAlgorithm: ConflictAlgorithm.replace);
                } else {
                  await db.update('users', data, where: 'id = ?', whereArgs: [existing['id']]);
                }
                if (ctx.mounted) Navigator.pop(ctx);
                await _loadAdminData();
                widget.onRefreshParent();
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
    final civilConnected = ArchiveDbService.instance.civilDb != null && ArchiveDbService.instance.civilDb!.isOpen;
    return ListView(
      padding: const EdgeInsets.all(14),
      children: [
        Card(
          color: const Color(0xFF111D35),
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text('الربط الخارجي واستيراد البيانات', style: TextStyle(fontWeight: FontWeight.bold, color: Color(0xFFD4AF37))),
                const SizedBox(height: 10),
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: Icon(Icons.storage, color: civilConnected ? Colors.greenAccent : Colors.orangeAccent),
                  title: Text(civilConnected ? 'قاعدة السجل المدني متصلة (aids.db)' : 'ربط قاعدة السجل المدني (aids.db)', style: const TextStyle(fontSize: 13)),
                  trailing: ElevatedButton(
                    onPressed: () async {
                      final res = await FilePicker.platform.pickFiles(type: FileType.any);
                      if (res != null && res.files.single.path != null) {
                        final out = await ArchiveDbService.instance.connectCivilRegistry(res.files.single.path!);
                        if (mounted) {
                          ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(out['message'].toString())));
                          setState(() {});
                        }
                      }
                    },
                    child: const Text('اختيار ملف'),
                  ),
                ),
                const Divider(),
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: const Icon(Icons.badge_outlined, color: Color(0xFFD4AF37)),
                  title: const Text('استيراد كشف الضباط من ملف Excel', style: TextStyle(fontSize: 13)),
                  trailing: ElevatedButton(
                    onPressed: () async {
                      final res = await FilePicker.platform.pickFiles(type: FileType.custom, allowedExtensions: ['xlsx', 'xls']);
                      if (res != null && res.files.single.path != null) {
                        final out = await ArchiveDbService.instance.importOfficersExcel(res.files.single.path!);
                        if (mounted) {
                          ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(out['message'].toString())));
                        }
                      }
                    },
                    child: const Text('استيراد'),
                  ),
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 12),
        Card(
          color: const Color(0xFF111D35),
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text('النسخ الاحتياطي والدمج المشفر (ZIP)', style: TextStyle(fontWeight: FontWeight.bold, color: Color(0xFFD4AF37))),
                const SizedBox(height: 10),
                DropdownButtonFormField<String>(
                  value: _backupDeptScope,
                  dropdownColor: const Color(0xFF1A2946),
                  decoration: const InputDecoration(labelText: 'نطاق التصدير'),
                  items: ['جميع الأقسام', ..._departments.map((d) => d['name'].toString())]
                      .map((e) => DropdownMenuItem<String>(value: e, child: Text(e)))
                      .toList(),
                  onChanged: (v) => setState(() => _backupDeptScope = v ?? 'جميع الأقسام'),
                ),
                const SizedBox(height: 10),
                Row(
                  children: [
                    Expanded(
                      child: ElevatedButton.icon(
                        icon: const Icon(Icons.backup),
                        label: const Text('تصدير نسخة'),
                        onPressed: () async {
                          final path = await ArchiveDbService.instance.exportBackupZip(specificDepartment: _backupDeptScope);
                          await Share.shareXFiles([XFile(path)], text: 'نسخة احتياطية - وطن للأرشيف الإلكتروني');
                        },
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: OutlinedButton.icon(
                        icon: const Icon(Icons.restore),
                        label: const Text('استيراد ودمج'),
                        onPressed: () async {
                          final res = await FilePicker.platform.pickFiles(type: FileType.custom, allowedExtensions: ['zip']);
                          if (res != null && res.files.single.path != null) {
                            final msg = await ArchiveDbService.instance.restoreBackupZip(res.files.single.path!);
                            if (mounted) {
                              ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(msg)));
                              widget.onRefreshParent();
                            }
                          }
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
          color: const Color(0xFF111D35),
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text('تخصيص تصنيفات وخانات أي قسم', style: TextStyle(fontWeight: FontWeight.bold, color: Color(0xFFD4AF37))),
                const SizedBox(height: 8),
                Row(
                  children: [
                    Expanded(
                      child: DropdownButtonFormField<String>(
                        value: _departments.any((e) => e['name'] == _selectedCatDept) ? _selectedCatDept : null,
                        dropdownColor: const Color(0xFF1A2946),
                        isExpanded: true,
                        items: _departments.map((d) => DropdownMenuItem<String>(value: d['name'].toString(), child: Text(d['name'].toString()))).toList(),
                        onChanged: (v) => setState(() => _selectedCatDept = v ?? _selectedCatDept),
                      ),
                    ),
                    const SizedBox(width: 8),
                    ElevatedButton.icon(
                      icon: const Icon(Icons.tune),
                      label: const Text('إدارة'),
                      onPressed: () {
                        showModalBottomSheet(
                          context: context,
                          isScrollControlled: true,
                          backgroundColor: const Color(0xFF111D35),
                          builder: (_) => DepartmentCategoriesManagerSheet(
                            department: _selectedCatDept,
                            onUpdated: widget.onRefreshParent,
                          ),
                        );
                      },
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 12),
        Card(
          color: const Color(0xFF111D35),
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: Column(
              children: [
                Row(
                  children: [
                    const Expanded(child: Text('إدارة المستخدمين والصلاحيات', style: TextStyle(fontWeight: FontWeight.bold, color: Color(0xFFD4AF37)))),
                    ElevatedButton.icon(
                      icon: const Icon(Icons.person_add, size: 18),
                      label: const Text('مستخدم جديد'),
                      onPressed: () => _showUserEditor(),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                ..._users.map((u) => ListTile(
                      contentPadding: EdgeInsets.zero,
                      leading: Icon(Icons.person, color: (u['is_active'] ?? 1) == 1 ? Colors.greenAccent : Colors.redAccent),
                      title: Text('${u['display_name']?.toString().isNotEmpty == true ? u['display_name'] : u['username']} (${u['username']})', style: const TextStyle(fontSize: 13, fontWeight: FontWeight.bold)),
                      subtitle: Text('القسم: ${u['department']} | الصلاحية: ${u['role_level']}', style: const TextStyle(fontSize: 11, color: Colors.white70)),
                      trailing: IconButton(
                        icon: const Icon(Icons.edit, color: Color(0xFFD4AF37), size: 18),
                        onPressed: () => _showUserEditor(u),
                      ),
                    )),
              ],
            ),
          ),
        ),
        const SizedBox(height: 12),
        Card(
          color: const Color(0xFF111D35),
          child: ListTile(
            leading: const Icon(Icons.vpn_key, color: Color(0xFFD4AF37)),
            title: const Text('معلومات ترخيص الجهاز', style: TextStyle(fontSize: 13)),
            subtitle: Text('معرف الجهاز: ${LicenseSecurityService.instance.deviceFingerprint}', style: const TextStyle(fontSize: 11)),
            trailing: IconButton(
              icon: const Icon(Icons.copy, size: 18),
              onPressed: () {
                Clipboard.setData(ClipboardData(text: LicenseSecurityService.instance.deviceFingerprint));
                ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('تم نسخ بصمة الجهاز')));
              },
            ),
          ),
        ),
      ],
    );
  }
}
