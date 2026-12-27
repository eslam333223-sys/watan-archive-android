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
  String _period = 'يومي';
  bool _includePersons = false;
  bool _loading = true;
  List<Map<String, dynamic>> _filteredSignals = [];
  Map<String, List<Map<String, dynamic>>> _personsBySignal = {};
  Map<String, int> _taskBreakdown = {};

  final List<String> _periods = ['يومي', 'أسبوعي', 'شهري', 'ربعي', 'نصف سنوي', 'سنوي'];

  @override
  void initState() {
    super.initState();
    _loadReportData();
  }

  DateTime _getStartDateForPeriod(String pName) {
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
        return DateTime(now.year, now.month, now.day);
    }
  }

  Future<void> _loadReportData() async {
    setState(() => _loading = true);
    final db = ArchiveDbService.instance.db!;
    final startStr = DateFormat('yyyy-MM-dd 00:00:00').format(_getStartDateForPeriod(_period));

    List<Map<String, dynamic>> rows;
    if (widget.isAdmin && widget.currentDepartment == 'جميع الأقسام') {
      rows = await db.query('signals', where: 'created_at >= ?', whereArgs: [startStr], orderBy: 'created_at DESC');
    } else {
      rows = await db.query(
        'signals',
        where: 'department = ? AND created_at >= ?',
        whereArgs: [widget.currentDepartment, startStr],
        orderBy: 'created_at DESC',
      );
    }

    final pMap = <String, List<Map<String, dynamic>>>{};
    final tCounts = <String, int>{};

    for (final r in rows) {
      final uid = r['signal_uid'].toString();
      final task = r['task_type'].toString();
      tCounts[task] = (tCounts[task] ?? 0) + 1;
      final persons = await db.query('signal_persons', where: 'signal_uid = ?', whereArgs: [uid]);
      pMap[uid] = persons.map((e) => Map<String, dynamic>.from(e)).toList();
    }

    if (!mounted) return;
    setState(() {
      _filteredSignals = rows.map((e) => Map<String, dynamic>.from(e)).toList();
      _personsBySignal = pMap;
      _taskBreakdown = tCounts;
      _loading = false;
    });
  }

  Future<void> _exportExcel() async {
    final excel = xl.Excel.createExcel();
    final sheet = excel['التقرير'];
    excel.delete('Sheet1');

    final headers = <String>[
      'رقم الإشارة',
      'النوع',
      'القسم',
      'المهمة',
      'الجهة',
      'الموضوع',
      'الحالة',
      'التاريخ',
      if (_includePersons) 'الأشخاص المرتبطون (الاسم - الهوية - الصفة)',
    ];
    sheet.appendRow(headers.map((h) => xl.TextCellValue(h)).toList());

    for (final s in _filteredSignals) {
      final uid = s['signal_uid'].toString();
      final persons = _personsBySignal[uid] ?? [];
      final pText = persons.map((pr) => '${pr['full_name']} (${pr['person_id']} - ${pr['person_role']})').join(' | ');

      sheet.appendRow([
        xl.TextCellValue(s['signal_number'].toString()),
        xl.TextCellValue(s['direction'].toString()),
        xl.TextCellValue(s['department'].toString()),
        xl.TextCellValue(s['task_type'].toString()),
        xl.TextCellValue(s['external_entity'].toString()),
        xl.TextCellValue(s['subject'].toString()),
        xl.TextCellValue(s['status'].toString()),
        xl.TextCellValue(s['created_at'].toString()),
        if (_includePersons) xl.TextCellValue(pText),
      ]);
    }

    final bytes = excel.encode();
    if (bytes == null) return;
    final outPath = p.join(ArchiveDbService.instance.rootDir, 'تقرير_${_period}_${DateTime.now().millisecondsSinceEpoch}.xlsx');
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
    sb.writeln('<h3 style="text-align:center;">تقرير إحصائي ($_period) - القسم: ${widget.currentDepartment}</h3>');
    sb.writeln('<p>إجمالي الإشارات: ${_filteredSignals.length} | تاريخ الإصدار: ${DateFormat('yyyy-MM-dd HH:mm').format(DateTime.now())}</p>');
    sb.writeln('<table><tr><th>رقم الإشارة</th><th>النوع</th><th>القسم</th><th>المهمة</th><th>الموضوع</th><th>الحالة</th><th>التاريخ</th>');
    if (_includePersons) sb.writeln('<th>الأشخاص المرتبطون</th>');
    sb.writeln('</tr>');

    for (final s in _filteredSignals) {
      final uid = s['signal_uid'].toString();
      final persons = _personsBySignal[uid] ?? [];
      final pText = persons.map((pr) => '${pr['full_name']} (${pr['person_id']} - ${pr['person_role']})').join('<br>');
      sb.writeln('<tr><td>${s['signal_number']}</td><td>${s['direction']}</td><td>${s['department']}</td><td>${s['task_type']}</td><td>${s['subject']}</td><td>${s['status']}</td><td>${s['created_at']}</td>');
      if (_includePersons) sb.writeln('<td>$pText</td>');
      sb.writeln('</tr>');
    }
    sb.writeln('</table></body></html>');

    final outPath = p.join(ArchiveDbService.instance.rootDir, 'تقرير_${_period}_${DateTime.now().millisecondsSinceEpoch}.doc');
    await File(outPath).writeAsBytes(utf8.encode(sb.toString()));
    await Share.shareXFiles([XFile(outPath)], text: 'تقرير Word ($_period) - إدارة المباحث العامة');
  }

  Future<void> _exportPdf() async {
    final pdf = pw.Document();
    pdf.addPage(
      pw.MultiPage(
        pageFormat: PdfPageFormat.a4.landscape,
        build: (ctx) => [
          pw.Header(level: 0, text: 'Watan Archive - Mabaheth Report ($_period) | Total: ${_filteredSignals.length}'),
          pw.TableHelper.fromTextArray(
            headers: ['Signal #', 'Type', 'Department', 'Task', 'Subject', 'Status', 'Date', if (_includePersons) 'Persons'],
            data: _filteredSignals.map((s) {
              final uid = s['signal_uid'].toString();
              final persons = _personsBySignal[uid] ?? [];
              final pText = persons.map((pr) => '${pr['person_id']} (${pr['person_role']})').join(', ');
              return [
                s['signal_number'].toString(),
                s['direction'].toString(),
                s['department'].toString(),
                s['task_type'].toString(),
                s['subject'].toString(),
                s['status'].toString(),
                s['created_at'].toString().split(' ')[0],
                if (_includePersons) pText,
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

  @override
  Widget build(BuildContext context) {
    final completedCount = _filteredSignals.where((s) => s['status'] == 'منجز ومغلق').length;
    final inProgressCount = _filteredSignals.where((s) => s['status'] == 'قيد العمل').length;
    final stuckCount = _filteredSignals.where((s) => s['status'] == 'عالق / متأخر').length;

    return Scaffold(
      appBar: AppBar(
        backgroundColor: const Color(0xFF1E293B),
        leading: IconButton(
          tooltip: 'رجوع للخلف',
          icon: const Icon(Icons.arrow_back, color: Color(0xFFFBBF24)),
          onPressed: () => Navigator.pop(context),
        ),
        title: Text('الإحصائيات والتقارير (${widget.currentDepartment})', style: const TextStyle(fontSize: 15, color: Color(0xFF38BDF8))),
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : SingleChildScrollView(
              padding: const EdgeInsets.all(14),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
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
                    title: const Text('تضمين أسماء وأرقام هوية الأشخاص في التقرير المصدّر', style: TextStyle(fontSize: 13)),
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
                  GridView.count(
                    crossAxisCount: 2,
                    shrinkWrap: true,
                    physics: const NeverScrollableScrollPhysics(),
                    childAspectRatio: 2.3,
                    crossAxisSpacing: 8,
                    mainAxisSpacing: 8,
                    children: [
                      _statBox('إجمالي الإشارات', '${_filteredSignals.length}', const Color(0xFF38BDF8)),
                      _statBox('المنجزة والمغلقة', '$completedCount', const Color(0xFF22C55E)),
                      _statBox('قيد العمل', '$inProgressCount', const Color(0xFFF59E0B)),
                      _statBox('العالقة والمتأخرة', '$stuckCount', Colors.redAccent),
                    ],
                  ),
                  if (_taskBreakdown.isNotEmpty) ...[
                    const SizedBox(height: 14),
                    const Text('توزيع الإشارات حسب نوع المهمة:', style: TextStyle(fontWeight: FontWeight.bold, color: Color(0xFFFBBF24))),
                    const SizedBox(height: 6),
                    ..._taskBreakdown.entries.map((e) => Card(
                          color: const Color(0xFF1E293B),
                          child: ListTile(
                            dense: true,
                            title: Text(e.key, style: const TextStyle(fontWeight: FontWeight.bold)),
                            trailing: CircleAvatar(
                              radius: 14,
                              backgroundColor: const Color(0xFF38BDF8),
                              child: Text('${e.value}', style: const TextStyle(fontSize: 12, color: Colors.black, fontWeight: FontWeight.bold)),
                            ),
                          ),
                        )),
                  ],
                ],
              ),
            ),
    );
  }

  Widget _statBox(String title, String val, Color col) {
    return Container(
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: const Color(0xFF1E293B),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: col.withOpacity(0.5)),
      ),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Text(val, style: TextStyle(fontSize: 20, fontWeight: FontWeight.bold, color: col)),
          Text(title, style: const TextStyle(fontSize: 11.5, color: Colors.white70)),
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
  String _selectedDeptForTasks = 'قسم العمليات';
  List<String> _tasks = [];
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
    final uRows = await db.query('users');
    final dList = dRows.map((e) => e['name'].toString()).toList();
    if (!dList.contains(_selectedDeptForTasks) && dList.isNotEmpty) {
      _selectedDeptForTasks = dList.first;
    }
    final tRows = await db.query('department_tasks', where: 'department_name = ?', whereArgs: [_selectedDeptForTasks]);
    if (!mounted) return;
    setState(() {
      _depts = dList;
      _tasks = tRows.map((e) => e['task_name'].toString()).toList();
      _users = uRows.map((e) => Map<String, dynamic>.from(e)).toList();
    });
  }

  Future<void> _addOrEditTask({String? oldName}) async {
    final ctrl = TextEditingController(text: oldName ?? '');
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: const Color(0xFF1E293B),
        title: Text(oldName == null ? 'إضافة مهمة لـ $_selectedDeptForTasks' : 'تعديل اسم المهمة'),
        content: TextField(controller: ctrl, decoration: const InputDecoration(labelText: 'اسم المهمة / الإشارة')),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('إلغاء')),
          ElevatedButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('حفظ')),
        ],
      ),
    );
    if (ok == true && ctrl.text.trim().isNotEmpty) {
      final db = ArchiveDbService.instance.db!;
      if (oldName == null) {
        await db.insert('department_tasks', {'department_name': _selectedDeptForTasks, 'task_name': ctrl.text.trim()});
      } else {
        await db.update(
          'department_tasks',
          {'task_name': ctrl.text.trim()},
          where: 'department_name = ? AND task_name = ?',
          whereArgs: [_selectedDeptForTasks, oldName],
        );
      }
      await _reloadAll();
    }
  }

  Future<void> _addUserDialog() async {
    final uCtrl = TextEditingController();
    final nCtrl = TextEditingController();
    final pCtrl = TextEditingController();
    String dept = _depts.isNotEmpty ? _depts.first : 'قسم العمليات';
    String role = 'officer';
    bool cAdd = true, cEdit = true, cDel = false, cTrans = true, cRep = true, cCiv = true;

    await showDialog(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setSt) => AlertDialog(
          backgroundColor: const Color(0xFF1E293B),
          title: const Text('إضافة مستخدم وصلاحيات', style: TextStyle(color: Color(0xFF38BDF8), fontSize: 16)),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                TextField(controller: uCtrl, decoration: const InputDecoration(labelText: 'اسم الدخول (إنجليزي)')),
                TextField(controller: nCtrl, decoration: const InputDecoration(labelText: 'الاسم والرتبة')),
                TextField(controller: pCtrl, decoration: const InputDecoration(labelText: 'كلمة المرور')),
                const SizedBox(height: 8),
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
                if (uCtrl.text.trim().isEmpty || pCtrl.text.isEmpty) return;
                await ArchiveDbService.instance.db!.insert('users', {
                  'username': uCtrl.text.trim(),
                  'display_name': nCtrl.text.trim().isEmpty ? uCtrl.text.trim() : nCtrl.text.trim(),
                  'password_hash': sha256Text(pCtrl.text),
                  'role_level': role,
                  'department': dept,
                  'can_add': cAdd ? 1 : 0,
                  'can_edit': cEdit ? 1 : 0,
                  'can_delete': cDel ? 1 : 0,
                  'can_transfer': cTrans ? 1 : 0,
                  'can_reports': cRep ? 1 : 0,
                  'can_civil_lookup': cCiv ? 1 : 0,
                });
                if (ctx.mounted) Navigator.pop(ctx);
                await _reloadAll();
              },
              child: const Text('حفظ المستخدم'),
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return DefaultTabController(
      length: 3,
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
            tabs: [
              Tab(text: 'الأقسام والمهام'),
              Tab(text: 'المستخدمون'),
              Tab(text: 'تفعيل الأجهزة'),
            ],
          ),
        ),
        body: TabBarView(
          children: [
            Padding(
              padding: const EdgeInsets.all(14),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  DropdownButtonFormField<String>(
                    value: _selectedDeptForTasks,
                    decoration: const InputDecoration(labelText: 'اختر القسم لتعديل مهامه', border: OutlineInputBorder()),
                    items: _depts.map((d) => DropdownMenuItem(value: d, child: Text(d))).toList(),
                    onChanged: (v) {
                      if (v != null) {
                        setState(() => _selectedDeptForTasks = v);
                        _reloadAll();
                      }
                    },
                  ),
                  const SizedBox(height: 10),
                  ElevatedButton.icon(
                    onPressed: () => _addOrEditTask(),
                    style: ElevatedButton.styleFrom(backgroundColor: const Color(0xFF16A34A), foregroundColor: Colors.white),
                    icon: const Icon(Icons.add),
                    label: const Text('إضافة مهمة جديدة لهذا القسم'),
                  ),
                  const SizedBox(height: 10),
                  Expanded(
                    child: ListView.builder(
                      itemCount: _tasks.length,
                      itemBuilder: (_, i) => Card(
                        color: const Color(0xFF1E293B),
                        child: ListTile(
                          title: Text(_tasks[i]),
                          trailing: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              IconButton(icon: const Icon(Icons.edit, color: Color(0xFF38BDF8)), onPressed: () => _addOrEditTask(oldName: _tasks[i])),
                              IconButton(
                                icon: const Icon(Icons.delete, color: Colors.redAccent),
                                onPressed: () async {
                                  await ArchiveDbService.instance.db!.delete(
                                    'department_tasks',
                                    where: 'department_name = ? AND task_name = ?',
                                    whereArgs: [_selectedDeptForTasks, _tasks[i]],
                                  );
                                  await _reloadAll();
                                },
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.all(14),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  ElevatedButton.icon(
                    onPressed: _addUserDialog,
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
                        return Card(
                          color: const Color(0xFF1E293B),
                          child: ListTile(
                            title: Text('${u['display_name']} (${u['username']})'),
                            subtitle: Text('القسم: ${u['department']} | المستوى: ${u['role_level']}'),
                            trailing: u['username'] == 'admin'
                                ? const Icon(Icons.shield, color: Colors.amber)
                                : IconButton(
                                    icon: const Icon(Icons.delete, color: Colors.redAccent),
                                    onPressed: () async {
                                      await ArchiveDbService.instance.db!.delete('users', where: 'username = ?', whereArgs: [u['username']]);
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
