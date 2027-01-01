import 'package:flutter/material.dart';
import 'package:sqflite/sqflite.dart';

import 'report_data.dart';

class DashboardSnapshot {
  const DashboardSnapshot(
    this.report,
    this.productCount,
    this.outOfStock,
    this.month,
  );
  final ReportSnapshot report;
  final int productCount, outOfStock;
  final DateTime month;
}

Future<DashboardSnapshot> loadDashboard(Database db, {DateTime? now}) {
  final day = now ?? DateTime.now();
  return db.transaction((tx) async {
    final report = await readReport(
      tx,
      ReportRange(DateTime(day.year, day.month, 1), day),
    );
    final counts = (await tx.rawQuery(
      'SELECT COUNT(*) AS products, COUNT(CASE WHEN qty=0 THEN 1 END) AS empty FROM products',
    )).single;
    return DashboardSnapshot(
      report,
      counts['products'] as int,
      counts['empty'] as int,
      day,
    );
  }, exclusive: false);
}

class DashboardOverview extends StatelessWidget {
  const DashboardOverview({
    super.key,
    required this.snapshot,
    required this.onRefresh,
    required this.onInventory,
    required this.onReports,
  });
  final Future<DashboardSnapshot> snapshot;
  final VoidCallback onRefresh, onInventory, onReports;

  @override
  Widget build(BuildContext context) => FutureBuilder<DashboardSnapshot>(
    future: snapshot,
    builder: (context, state) {
      if (state.connectionState != ConnectionState.done) {
        return const Padding(
          padding: EdgeInsets.all(16),
          child: Center(child: CircularProgressIndicator()),
        );
      }
      if (state.hasError || !state.hasData) {
        return Card(
          child: ListTile(
            title: const Text('Overview unavailable'),
            subtitle: const Text('Your records were not changed.'),
            trailing: IconButton(
              tooltip: 'Retry overview',
              onPressed: onRefresh,
              icon: const Icon(Icons.refresh),
            ),
          ),
        );
      }
      final d = state.data!, r = d.report, balances = r.closing;
      final month = MaterialLocalizations.of(context).formatMonthYear(d.month);
      final asOf = MaterialLocalizations.of(context).formatCompactDate(d.month);
      final colors = Theme.of(context).colorScheme;
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  'Business overview',
                  style: Theme.of(context).textTheme.titleLarge,
                ),
              ),
              IconButton(
                tooltip: 'Refresh overview',
                onPressed: onRefresh,
                icon: const Icon(Icons.refresh),
              ),
            ],
          ),
          Card(
            color: colors.primaryContainer,
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Posted cash balance',
                    style: TextStyle(color: colors.onPrimaryContainer),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    reportMoney(balances.balance('1000')),
                    style: Theme.of(context).textTheme.headlineSmall
                        ?.copyWith(color: colors.onPrimaryContainer),
                  ),
                  Text(
                    'Cumulative through $asOf',
                    style: TextStyle(color: colors.onPrimaryContainer),
                  ),
                ],
              ),
            ),
          ),
          LayoutBuilder(
            builder: (context, box) {
              final width = box.maxWidth >= 520
                  ? (box.maxWidth - 8) / 2
                  : box.maxWidth;
              return Wrap(
                spacing: 8,
                runSpacing: 4,
                children: [
                  for (final entry in <(String, BigInt)>[
                    ('Sales · $month to date', -r.period.balance('4000')),
                    (
                      'Profit / loss · $month to date',
                      r.period.operatingResult,
                    ),
                    ('Customer receivables', balances.balance('1100')),
                    ('Supplier payables', -balances.balance('2000')),
                    ('Inventory book value', balances.balance('1200')),
                  ])
                    SizedBox(
                      width: width,
                      child: Card(
                        child: ListTile(
                          title: Text(entry.$1),
                          subtitle: Text(
                            reportMoney(entry.$2),
                            style: Theme.of(context).textTheme.titleMedium,
                          ),
                        ),
                      ),
                    ),
                ],
              );
            },
          ),
          Card(
            child: ListTile(
              title: Text(
                '${d.productCount} products · ${d.outOfStock} out of stock',
              ),
              subtitle: const Text('Current inventory records'),
              trailing: const Icon(Icons.chevron_right),
              onTap: onInventory,
            ),
          ),
          OutlinedButton(
            onPressed: onReports,
            child: const Text('View financial reports'),
          ),
          const SizedBox(height: 8),
          Text(
            'Posted records only. Cash balance is not profit.',
            style: Theme.of(context).textTheme.bodySmall,
          ),
        ],
      );
    },
  );
}
