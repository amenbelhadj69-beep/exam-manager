import 'package:flutter/material.dart';

import '../models/correction.dart';
import '../services/dashboard_stats.dart';
import '../services/database.dart';
import 'results_screen.dart';

/// Overview of exams and corrected copies: key figures, score distribution,
/// per-exam summary, hardest questions and the latest corrections.
class DashboardScreen extends StatefulWidget {
  /// Opens another tab of the home page (1 = Exams, 2 = Correction, 3 = Results).
  final void Function(int tab)? onOpenTab;
  const DashboardScreen({super.key, this.onOpenTab});

  @override
  State<DashboardScreen> createState() => _DashboardScreenState();
}

class _DashboardScreenState extends State<DashboardScreen> {
  DashboardStats? stats;

  @override
  void initState() {
    super.initState();
    refresh();
  }

  Future<void> refresh() async {
    final db = DatabaseService.instance;
    final exams = await db.allExams();
    final results = await db.results();
    if (!mounted) return;
    setState(() => stats = DashboardStats.compute(exams, results));
  }

  @override
  Widget build(BuildContext context) {
    final s = stats;
    return Scaffold(
      appBar: AppBar(
        title: const Text('Dashboard'),
        actions: [IconButton(tooltip: 'Refresh', onPressed: refresh, icon: const Icon(Icons.refresh))],
      ),
      body: s == null
          ? const Center(child: CircularProgressIndicator())
          : RefreshIndicator(
              onRefresh: refresh,
              child: ListView(
                padding: const EdgeInsets.fromLTRB(12, 4, 12, 24),
                children: [
                  _KeyFigures(stats: s),
                  if (s.copyCount == 0)
                    _EmptyState(examCount: s.examCount, onOpenTab: widget.onOpenTab)
                  else ...[
                    _Section(
                      title: 'Score distribution',
                      subtitle: 'Number of copies per mark band (out of 20)',
                      child: ScoreDistributionChart(counts: s.distribution),
                    ),
                    _Section(
                      title: 'Exams',
                      child: Column(children: [for (final e in s.perExam) _ExamRow(summary: e)]),
                    ),
                    if (s.hardestQuestions.isNotEmpty)
                      _Section(
                        title: 'Hardest questions',
                        subtitle: 'Lowest share of exact answers',
                        child: Column(children: [for (final q in s.hardestQuestions) _QuestionRow(stat: q)]),
                      ),
                    _Section(title: 'Reading', child: _ReadingFigures(stats: s)),
                    _Section(
                      title: 'Latest corrections',
                      trailing: TextButton(
                        onPressed: () => widget.onOpenTab?.call(3),
                        child: const Text('See all'),
                      ),
                      child: Column(children: [
                        for (final r in s.recent) _RecentTile(record: r, onChanged: refresh),
                      ]),
                    ),
                  ],
                ],
              ),
            ),
    );
  }
}

String _pct(double x) => '${(x * 100).round()}%';
String _on20(double x) => x.toStringAsFixed(x == x.roundToDouble() ? 0 : 1);

class _KeyFigures extends StatelessWidget {
  final DashboardStats stats;
  const _KeyFigures({required this.stats});

  @override
  Widget build(BuildContext context) {
    final s = stats;
    final has = s.copyCount > 0;
    final tiles = [
      _Tile(icon: Icons.quiz_outlined, value: '${s.examCount}', label: 'Exams'),
      _Tile(
        icon: Icons.fact_check_outlined,
        value: '${s.copyCount}',
        label: 'Copies corrected',
        note: has ? '${s.copiesLast7Days} in the last 7 days' : null,
      ),
      _Tile(icon: Icons.functions, value: has ? '${_on20(s.average)}/20' : '-', label: 'Average mark'),
      _Tile(
        icon: Icons.emoji_events_outlined,
        value: has ? _pct(s.passRate) : '-',
        label: 'Pass rate (10/20 or more)',
      ),
    ];
    return LayoutBuilder(builder: (context, c) {
      final perRow = c.maxWidth > 700 ? 4 : 2;
      final w = (c.maxWidth - 8 * (perRow - 1)) / perRow;
      return Wrap(spacing: 8, runSpacing: 8, children: [for (final t in tiles) SizedBox(width: w, child: t)]);
    });
  }
}

class _Tile extends StatelessWidget {
  final IconData icon;
  final String value;
  final String label;
  final String? note;
  const _Tile({required this.icon, required this.value, required this.label, this.note});

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    return Card(
      margin: EdgeInsets.zero,
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Icon(icon, size: 20, color: t.colorScheme.primary),
          const SizedBox(height: 6),
          Text(value, style: t.textTheme.headlineSmall?.copyWith(fontWeight: FontWeight.w600)),
          Text(label, style: t.textTheme.bodySmall),
          if (note != null) Text(note!, style: t.textTheme.bodySmall?.copyWith(color: t.colorScheme.outline)),
        ]),
      ),
    );
  }
}

class _Section extends StatelessWidget {
  final String title;
  final String? subtitle;
  final Widget? trailing;
  final Widget child;
  const _Section({required this.title, this.subtitle, this.trailing, required this.child});

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    return Card(
      margin: const EdgeInsets.only(top: 12),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            Expanded(child: Text(title, style: t.textTheme.titleMedium)),
            if (trailing != null) trailing!,
          ]),
          if (subtitle != null) Text(subtitle!, style: t.textTheme.bodySmall),
          const SizedBox(height: 10),
          child,
        ]),
      ),
    );
  }
}

/// Single-series bar chart: one bar per mark band, count shown above each bar.
/// Tap (or hover) a bar for the exact figure.
class ScoreDistributionChart extends StatelessWidget {
  final List<int> counts;
  const ScoreDistributionChart({super.key, required this.counts});

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    final max = counts.fold<int>(0, (a, b) => a > b ? a : b);
    final total = counts.fold<int>(0, (a, b) => a + b);
    const chartH = 120.0;
    return Semantics(
      label: 'Score distribution: ${[
        for (var i = 0; i < counts.length; i++) '${scoreBands[i].$3}: ${counts[i]}'
      ].join(', ')}',
      child: Column(children: [
        SizedBox(
          height: chartH + 18,
          child: Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
            for (var i = 0; i < counts.length; i++)
              Expanded(
                child: Tooltip(
                  triggerMode: TooltipTriggerMode.tap,
                  message: '${scoreBands[i].$3}/20: ${counts[i]} cop${counts[i] == 1 ? 'y' : 'ies'}'
                      '${total == 0 ? '' : ' (${_pct(counts[i] / total)})'}',
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 4),
                    child: Column(mainAxisAlignment: MainAxisAlignment.end, children: [
                      if (counts[i] > 0) Text('${counts[i]}', style: t.textTheme.labelSmall),
                      const SizedBox(height: 2),
                      Container(
                        height: max == 0 ? 0 : (counts[i] / max * chartH).clamp(counts[i] > 0 ? 3.0 : 0.0, chartH),
                        decoration: BoxDecoration(
                          color: t.colorScheme.primary,
                          borderRadius: const BorderRadius.vertical(top: Radius.circular(4)),
                        ),
                      ),
                    ]),
                  ),
                ),
              ),
          ]),
        ),
        Container(height: 1, color: t.colorScheme.outlineVariant),
        const SizedBox(height: 4),
        Row(children: [
          for (final b in scoreBands)
            Expanded(child: Text(b.$3, textAlign: TextAlign.center, style: t.textTheme.labelSmall)),
        ]),
      ]),
    );
  }
}

class _ExamRow extends StatelessWidget {
  final ExamSummary summary;
  const _ExamRow({required this.summary});

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    final e = summary;
    final pass = e.passRate >= 0.5;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Row(children: [
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(e.title, style: t.textTheme.bodyLarge, maxLines: 1, overflow: TextOverflow.ellipsis),
            Text(
              '${e.copies} cop${e.copies == 1 ? 'y' : 'ies'} · best ${_on20(e.best)} · lowest ${_on20(e.lowest)}',
              style: t.textTheme.bodySmall,
            ),
          ]),
        ),
        Column(crossAxisAlignment: CrossAxisAlignment.end, children: [
          Text('${_on20(e.average)}/20', style: t.textTheme.titleMedium),
          Row(mainAxisSize: MainAxisSize.min, children: [
            Icon(pass ? Icons.check_circle : Icons.error_outline,
                size: 14, color: pass ? Colors.green.shade700 : Colors.red.shade700),
            const SizedBox(width: 3),
            Text('${_pct(e.passRate)} passed', style: t.textTheme.bodySmall),
          ]),
        ]),
      ]),
    );
  }
}

class _QuestionRow extends StatelessWidget {
  final QuestionStat stat;
  const _QuestionRow({required this.stat});

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    final q = stat;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          Expanded(
            child: Text('Q${q.number}. ${q.text}', maxLines: 2, overflow: TextOverflow.ellipsis),
          ),
          const SizedBox(width: 8),
          Text('${_pct(q.successRate)} exact', style: t.textTheme.labelMedium),
        ]),
        const SizedBox(height: 4),
        ClipRRect(
          borderRadius: BorderRadius.circular(4),
          child: LinearProgressIndicator(
            value: q.successRate,
            minHeight: 6,
            color: t.colorScheme.primary,
            backgroundColor: t.colorScheme.surfaceContainerHighest,
          ),
        ),
        const SizedBox(height: 2),
        Text('${q.examTitle} · ${q.exact}/${q.answered} copies', style: t.textTheme.bodySmall),
      ]),
    );
  }
}

class _ReadingFigures extends StatelessWidget {
  final DashboardStats stats;
  const _ReadingFigures({required this.stats});

  @override
  Widget build(BuildContext context) {
    final s = stats;
    Widget item(IconData i, String v, String l) => Expanded(
          child: Column(children: [
            Icon(i, size: 20),
            Text(v, style: Theme.of(context).textTheme.titleMedium),
            Text(l, textAlign: TextAlign.center, style: Theme.of(context).textTheme.bodySmall),
          ]),
        );
    return Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
      item(Icons.document_scanner_outlined, '${s.scanned}', 'Read from photo'),
      item(Icons.keyboard_outlined, '${s.manual}', 'Entered by hand'),
      item(Icons.edit_outlined, '${s.editedByHand}', 'Fixed after reading'),
      item(Icons.warning_amber, '${s.withWarnings}', 'With warnings'),
    ]);
  }
}

class _RecentTile extends StatelessWidget {
  final CorrectionRecord record;
  final VoidCallback onChanged;
  const _RecentTile({required this.record, required this.onChanged});

  @override
  Widget build(BuildContext context) {
    final r = record;
    final pass = r.scoreOn20 >= 10;
    return ListTile(
      contentPadding: EdgeInsets.zero,
      leading: CircleAvatar(
        backgroundColor: pass ? Colors.green.shade100 : Colors.red.shade100,
        child: Text(r.scoreOn20.toStringAsFixed(0)),
      ),
      title: Text(r.student, maxLines: 1, overflow: TextOverflow.ellipsis),
      subtitle: Text('${r.examTitle} · V${r.version}', maxLines: 1, overflow: TextOverflow.ellipsis),
      trailing: Text('${_on20(r.scoreOn20)}/20'),
      onTap: () async {
        await Navigator.push(context, MaterialPageRoute(builder: (_) => ResultDetailScreen(record: r)));
        onChanged();
      },
    );
  }
}

class _EmptyState extends StatelessWidget {
  final int examCount;
  final void Function(int tab)? onOpenTab;
  const _EmptyState({required this.examCount, this.onOpenTab});

  @override
  Widget build(BuildContext context) => Card(
        margin: const EdgeInsets.only(top: 12),
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(children: [
            const Icon(Icons.insights_outlined, size: 40),
            const SizedBox(height: 8),
            Text(
              examCount == 0
                  ? 'Start by creating or importing an exam.'
                  : 'No corrected copy yet. Correct a few copies to see the statistics here.',
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: 12),
            FilledButton.icon(
              onPressed: () => onOpenTab?.call(examCount == 0 ? 1 : 2),
              icon: Icon(examCount == 0 ? Icons.add : Icons.document_scanner),
              label: Text(examCount == 0 ? 'Go to Exams' : 'Start correcting'),
            ),
          ]),
        ),
      );
}
