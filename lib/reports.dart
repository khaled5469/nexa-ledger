import 'package:flutter/material.dart';

import 'workspace_ui.dart';

import 'package:sqflite/sqflite.dart';

import 'report_data.dart';
import 'report_charts.dart';

enum ReportPeriod { all, month, year, custom }

class ReportsPage extends StatefulWidget {
  const ReportsPage({super.key, required this.db, this.loader, this.clock});
  final Database db;
  final Future<ReportSnapshot> Function(ReportRange?)? loader;
  final DateTime Function()? clock;
  @override
  State<ReportsPage> createState() => _ReportsPageState();
}

class _ReportsPageState extends State<ReportsPage> {
  ReportPeriod selected = ReportPeriod.all;
  ReportRange? range;
  late Future<ReportSnapshot> report;
  static const labels = {
    ReportPeriod.all: 'All time',
    ReportPeriod.month: 'This month',
    ReportPeriod.year: 'This year',
    ReportPeriod.custom: 'Custom',
  };
  DateTime now() => widget.clock?.call() ?? DateTime.now();
  Future<ReportSnapshot> load() =>
      widget.loader?.call(range) ??
      loadReport(widget.db, range, performanceAsOf: now());
  @override
  void initState() {
    super.initState();
    report = load();
  }

  Future<void> changePeriod(ReportPeriod choice) async {
    final today = now();
    ReportRange? next;
    if (choice == ReportPeriod.custom) {
      final initial = range ?? ReportRange.month(today);
      String format(DateTime d) =>
          "${d.day.toString().padLeft(2, '0')}/${d.month.toString().padLeft(2, '0')}/${d.year.toString().padLeft(4, '0')}";
      DateTime? parse(String value) {
        final m = RegExp(r'^([0-9]{2})/([0-9]{2})/([0-9]{4})$')
            .firstMatch(value.trim());
        if (m == null) return null;
        final day = int.parse(m[1]!),
            month = int.parse(m[2]!),
            year = int.parse(m[3]!);
        if (year < 1900 || year > today.year + 1) return null;
        final date = DateTime(year, month, day);
        return date.day == day && date.month == month && date.year == year
            ? date
            : null;
      }

      var first = format(initial.start), last = format(initial.last);
      final form = GlobalKey<FormState>();
      final picked = await showDialog<ReportRange>(
        context: context,
        builder: (context) => AlertDialog(
          title: const Text('Custom report dates'),
          scrollable: true,
          content: Form(
            key: form,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Text('Enter inclusive local dates in DD/MM/YYYY format.'),
                const SizedBox(height: 12),
                TextFormField(
                  key: const Key('report-start'),
                  initialValue: first,
                  keyboardType: TextInputType.datetime,
                  decoration: const InputDecoration(
                    labelText: 'From (DD/MM/YYYY)',
                  ),
                  onChanged: (s) => first = s,
                  validator: (s) =>
                      parse(s ?? '') == null ? 'Enter a valid date' : null,
                ),
                TextFormField(
                  key: const Key('report-end'),
                  initialValue: last,
                  keyboardType: TextInputType.datetime,
                  decoration: const InputDecoration(
                    labelText: 'To (DD/MM/YYYY)',
                  ),
                  onChanged: (s) => last = s,
                  validator: (s) {
                    final end = parse(s ?? ''), start = parse(first);
                    if (end == null) return 'Enter a valid date';
                    if (start != null && end.isBefore(start))
                      return 'End date precedes start';
                    return null;
                  },
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () {
                if (form.currentState!.validate())
                  Navigator.pop(
                    context,
                    ReportRange(parse(first)!, parse(last)!),
                  );
              },
              child: const Text('Apply'),
            ),
          ],
        ),
      );
      if (picked == null || !mounted) return;
      next = picked;
    } else if (choice == ReportPeriod.month) {
      next = ReportRange.month(today);
    } else if (choice == ReportPeriod.year) {
      next = ReportRange.year(today);
    }
    if (mounted)
      setState(() {
        selected = choice;
        range = next;
        report = load();
      });
  }

  @override
  Widget build(BuildContext context) {
    final formatter = MaterialLocalizations.of(context);
    final active = range;
    final endLabel = active == null
        ? 'All posted transactions'
        : 'As at ${formatter.formatMediumDate(active.last)}';
    final periodLabel = active == null
        ? 'All posted transactions'
        : '${formatter.formatMediumDate(active.start)} – ${formatter.formatMediumDate(active.last)}';
    Widget line(String label, BigInt value) => Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(child: Text(label)),
              const SizedBox(width: 10),
              Flexible(
                  child: Text(reportMoney(value), textAlign: TextAlign.end)),
            ],
          ),
        );
    Widget heading(String label) => Padding(
          padding: const EdgeInsets.all(12),
          child: Text(label, style: Theme.of(context).textTheme.titleLarge),
        );
    return Scaffold(
      appBar: AppBar(title: const Text('Financial reports')),
      floatingActionButton: nexaWorkspaceMenu(
        context,
        WorkspaceSection.finance,
        enabled: true,
      ),
      body: ListView(
        padding: nexaPagePadding(context),
        children: [
          const NexaPageIntro(
            kicker: "Finance / reporting",
            title: "Reports",
            subtitle: "Actual posted amounts, not estimates.",
          ),
          Wrap(
            spacing: 8,
            runSpacing: 6,
            children: [
              for (final e in labels.entries)
                ChoiceChip(
                  label: Text(e.value),
                  selected: selected == e.key,
                  onSelected: (_) => changePeriod(e.key),
                ),
            ],
          ),
          const SizedBox(height: 10),
          Text('$periodLabel · Local posting dates · MYR'),
          const Text('Development preview'),
          FutureBuilder<ReportSnapshot>(
            future: report,
            builder: (context, snapshot) {
              if (snapshot.connectionState != ConnectionState.done)
                return const Center(child: LinearProgressIndicator());
              if (snapshot.hasError || !snapshot.hasData)
                return const Text(
                  'Cannot calculate report. Check your ledger or backup.',
                );
              final s = snapshot.data!, c = s.closing, p = s.period;
              final colors = Theme.of(context).colorScheme;
              final revenue = -p.balance('4000'),
                  cost = p.balance('5000'),
                  gross = revenue - cost;
              return Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (s.closedMonths.isNotEmpty)
                    ShopPerformanceCard(months: s.closedMonths),
                  if (!p.reconciles || !c.reconciles)
                    const Text(
                      'WARNING: Some chart data is unavailable because the journal does not reconcile.',
                    ),
                  heading('Profit and loss · selected period'),
                  Card(
                    color: Theme.of(context).colorScheme.primaryContainer,
                    child: Padding(
                      padding: const EdgeInsets.all(16),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const Text(
                            'OPERATING RESULT',
                            style: TextStyle(
                              fontSize: 11,
                              fontWeight: FontWeight.w800,
                              letterSpacing: .8,
                            ),
                          ),
                          const SizedBox(height: 5),
                          Text(
                            reportMoney(p.operatingResult),
                            style: Theme.of(context)
                                .textTheme
                                .headlineMedium
                                ?.copyWith(
                                  fontWeight: FontWeight.w800,
                                  color: Theme.of(context).colorScheme.primary,
                                ),
                          ),
                          Text(
                            periodLabel,
                            style: Theme.of(context).textTheme.bodySmall,
                          ),
                        ],
                      ),
                    ),
                  ),
                  if (p.reconciles)
                    ReportAmountBars(
                      title: 'Profit and loss chart',
                      caption:
                          'Selected posting period · Revenues, costs and results are net of reversals.',
                      entries: [
                        ReportBarEntry(
                          'Sales revenue',
                          revenue,
                          colors.primary,
                        ),
                        ReportBarEntry(
                          'Cost of goods sold',
                          -cost,
                          colors.tertiary,
                        ),
                        ReportBarEntry(
                          'Operating expenses',
                          -p.operatingExpenses,
                          colors.tertiary,
                        ),
                        ReportBarEntry(
                          'Stock count gain / (loss)',
                          -p.balance('6100'),
                          colors.tertiary,
                        ),
                        ReportBarEntry(
                          'Operating result',
                          p.operatingResult,
                          p.operatingResult.isNegative
                              ? colors.error
                              : colors.primary,
                        ),
                      ],
                    ),
                  line('Sales revenue', revenue),
                  line('Cost of goods sold', cost),
                  line('Gross profit', gross),
                  line('Operating expenses', p.operatingExpenses),
                  if (p.custom.isNotEmpty) ...[
                    const Padding(
                        padding: EdgeInsets.symmetric(horizontal: 12),
                        child: Text('Operating expense breakdown')),
                    line('General operating expenses', p.balance('6000')),
                    for (final a in p.custom)
                      line('${a.code} · ${a.name}', p.balance(a.code)),
                  ],
                  line('Inventory count loss / (gain)', p.balance('6100')),
                  line('Net operating result (before tax)', p.operatingResult),
                  const Text(
                    'Posting activity within the selected dates. No tax calculation or accrual adjustments.',
                  ),
                  const Divider(),
                  heading('Cash movement · selected period'),
                  if (p.reconciles)
                    ReportAmountBars(
                      title: 'Cash in / out chart',
                      caption:
                          'Actual posted cash receipts and payments, including owner movements and corrections. Setup cash is separate.',
                      entries: [
                        ReportBarEntry(
                          'Cash received',
                          s.cashReceived,
                          colors.primary,
                        ),
                        ReportBarEntry(
                          'Cash paid',
                          -s.cashPaid,
                          colors.tertiary,
                        ),
                        ReportBarEntry(
                          'Net cash movement',
                          s.cashMovement,
                          s.cashMovement.isNegative
                              ? colors.error
                              : colors.primary,
                        ),
                      ],
                    ),
                  line('Opening cash', s.opening.balance('1000')),
                  if (s.openingSetupCash != BigInt.zero)
                    line('Cash brought forward at setup', s.openingSetupCash),
                  line('Cash received (excluding setup)', s.cashReceived),
                  line('Cash paid', s.cashPaid),
                  line('Net cash movement', s.cashMovement),
                  line('Closing cash', c.balance('1000')),
                  const Divider(),
                  heading('Trial balance · cumulative'),
                  Text(endLabel),
                  for (final a in c.accountNames.entries)
                    line(a.value, c.balance(a.key)),
                  line('Journal debits', c.debits),
                  line('Journal credits', c.credits),
                  Text(
                    c.debits == c.credits
                        ? 'Journal balanced'
                        : 'WARNING: Journal imbalance',
                  ),
                  const Divider(),
                  heading('Balance sheet preview'),
                  Text(endLabel),
                  if (c.reconciles)
                    ReportAmountBars(
                      title: 'Posted financial position',
                      caption:
                          'Cumulative balances; payables shown as a deduction for comparison.',
                      entries: [
                        ReportBarEntry(
                          'Cash',
                          c.balance('1000'),
                          colors.primary,
                        ),
                        ReportBarEntry(
                          'Receivables',
                          c.balance('1100'),
                          colors.primary,
                        ),
                        ReportBarEntry(
                          'Inventory',
                          c.balance('1200'),
                          colors.primary,
                        ),
                        ReportBarEntry(
                          'Payables (deduction)',
                          -c.liabilities,
                          colors.tertiary,
                        ),
                      ],
                    ),
                  line('Cash', c.balance('1000')),
                  line('Receivables', c.balance('1100')),
                  line('Inventory', c.balance('1200')),
                  line('Total assets', c.assets),
                  line('Payables', c.liabilities),
                  line('Owner capital', -c.balance('3000')),
                  line('Owner drawings (deduction)', -c.balance('3100')),
                  line('Accumulated operating result', c.operatingResult),
                  line('Liabilities and equity', c.liabilities + c.equity),
                  Text(
                    c.assets == c.liabilities + c.equity
                        ? 'Balance sheet reconciles'
                        : 'WARNING: Balance sheet imbalance',
                  ),
                  const Text(
                    'Cumulative since first posting. Opening setup supports cash, customer/supplier balances and stock only. Period closing is not implemented. Not suitable for statutory reporting.',
                  ),
                ],
              );
            },
          ),
        ],
      ),
    );
  }
}
