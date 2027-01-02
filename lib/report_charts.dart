import 'package:flutter/material.dart';

import 'report_data.dart';
import 'workspace_ui.dart';

/// Money is exact BigInt throughout. Only the final bounded pixel ratio is
/// converted to double, using a millionth of the shared chart domain.
class ReportChartScale {
  ReportChartScale(Iterable<BigInt> values) {
    for (final v in values) {
      if (v < low) low = v;
      if (v > high) high = v;
    }
  }
  BigInt low = BigInt.zero, high = BigInt.zero;
  double fraction(BigInt value) {
    final span = high - low;
    if (span == BigInt.zero) return 0;
    final raw = value - low;
    final delta = raw < BigInt.zero
        ? BigInt.zero
        : raw > span
            ? span
            : raw;
    return ((delta * BigInt.from(1000000)) ~/ span).toInt() / 1000000;
  }
}

class ReportBarEntry {
  const ReportBarEntry(this.label, this.value, this.color);
  final String label;
  final BigInt value;
  final Color color;
}

/// Shared-zero-axis signed bars. Each amount remains visible as text for
/// exact reading and for accessibility; no values are abbreviated.
class ReportAmountBars extends StatelessWidget {
  const ReportAmountBars({
    super.key,
    required this.title,
    required this.entries,
    this.caption,
  });
  final String title;
  final List<ReportBarEntry> entries;
  final String? caption;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context),
        colors = theme.colorScheme,
        scale = ReportChartScale(entries.map((e) => e.value));
    return Card(
      margin: const EdgeInsets.symmetric(vertical: 8),
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              title,
              style: theme.textTheme.titleMedium?.copyWith(
                fontWeight: FontWeight.w800,
              ),
            ),
            if (caption != null)
              Text(caption!, style: theme.textTheme.bodySmall),
            const SizedBox(height: 12),
            for (final entry in entries)
              Padding(
                padding: const EdgeInsets.only(bottom: 10),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Expanded(
                          child: Text(
                            entry.label,
                            style: theme.textTheme.bodySmall,
                          ),
                        ),
                        const SizedBox(width: 8),
                        Flexible(
                          child: Text(
                            reportMoney(entry.value),
                            textAlign: TextAlign.end,
                            style: theme.textTheme.bodySmall?.copyWith(
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 4),
                    ExcludeSemantics(
                      child: SizedBox(
                        height: 14,
                        child: CustomPaint(
                          painter: _HorizontalReportBar(
                            entry.value,
                            scale,
                            entry.color,
                            colors.surfaceContainerHighest,
                            colors.outline,
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            Text(
              scale.low == BigInt.zero && scale.high == BigInt.zero
                  ? 'All displayed values are zero.'
                  : 'Shared scale: ${reportMoney(scale.low)} to ${reportMoney(scale.high)}. The line marks zero.',
              style: theme.textTheme.labelSmall?.copyWith(
                color: colors.onSurfaceVariant,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _HorizontalReportBar extends CustomPainter {
  const _HorizontalReportBar(
    this.value,
    this.scale,
    this.color,
    this.track,
    this.axis,
  );
  final BigInt value;
  final ReportChartScale scale;
  final Color color, track, axis;
  @override
  void paint(Canvas canvas, Size size) {
    final rect = Offset.zero & size;
    canvas.drawRRect(
      RRect.fromRectAndRadius(rect, const Radius.circular(4)),
      Paint()..color = track,
    );
    final zero = scale.fraction(BigInt.zero) * size.width,
        end = scale.fraction(value) * size.width;
    canvas.drawRect(
      Rect.fromLTRB(
        end < zero ? end : zero,
        2,
        end > zero ? end : zero,
        size.height - 2,
      ),
      Paint()..color = color,
    );
    // Avoid a clipped line at the end of the chart.
    final axisX =
        zero.clamp(.5, size.width > 1 ? size.width - .5 : .5).toDouble();
    canvas.drawLine(
      Offset(axisX, 0),
      Offset(axisX, size.height),
      Paint()
        ..color = axis
        ..strokeWidth = 1,
    );
  }

  @override
  bool shouldRepaint(covariant _HorizontalReportBar old) =>
      value != old.value ||
      scale.low != old.scale.low ||
      scale.high != old.scale.high ||
      color != old.color ||
      track != old.track ||
      axis != old.axis;
}

String _monthLabel(DateTime date) {
  const names = [
    'Jan',
    'Feb',
    'Mar',
    'Apr',
    'May',
    'Jun',
    'Jul',
    'Aug',
    'Sep',
    'Oct',
    'Nov',
    'Dec',
  ];
  return '${names[date.month - 1]} ${date.year}';
}

class ShopPerformanceCard extends StatelessWidget {
  const ShopPerformanceCard({super.key, required this.months});
  final List<ClosedReportMonth> months;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context), colors = theme.colorScheme;
    final status = ShopPerformance.assess(months);
    final (icon, accent) = switch (status.status) {
      ShopStatus.good => (Icons.trending_up, colors.primary),
      ShopStatus.bad => (Icons.trending_down, colors.error),
      ShopStatus.balanced => (Icons.balance_outlined, colors.tertiary),
      ShopStatus.stagnant => (Icons.trending_flat, colors.tertiary),
      ShopStatus.unavailable => (Icons.info_outline, colors.onSurfaceVariant),
    };
    final latest = status.latest, previous = status.previous;
    return NexaSectionCard(
      title: 'Overall shop performance',
      icon: Icons.query_stats_outlined,
      children: [
        Text(
          'Latest two completed calendar months · Independent of the report date filter',
          style: theme.textTheme.bodySmall?.copyWith(
            color: colors.onSurfaceVariant,
          ),
        ),
        const SizedBox(height: 10),
        Container(
          decoration: BoxDecoration(
            color: colors.primaryContainer,
            borderRadius: BorderRadius.circular(12),
          ),
          padding: const EdgeInsets.all(14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Icon(icon, color: accent, size: 23),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      status.status.label,
                      key: const Key('shop-performance-status'),
                      style: theme.textTheme.titleLarge?.copyWith(
                        fontWeight: FontWeight.w800,
                        color: colors.onPrimaryContainer,
                      ),
                    ),
                  ),
                ],
              ),
              if (latest != null && previous != null)
                Padding(
                  padding: const EdgeInsets.only(top: 7),
                  child: Text(
                    '${_monthLabel(latest.month)} vs ${_monthLabel(previous.month)}',
                    style: theme.textTheme.labelMedium?.copyWith(
                      color: colors.onPrimaryContainer,
                    ),
                  ),
                ),
              const SizedBox(height: 6),
              Text(
                status.reason,
                style: theme.textTheme.bodyMedium?.copyWith(
                  color: colors.onPrimaryContainer,
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 12),
        if (latest != null &&
            previous != null &&
            latest.comparable &&
            previous.comparable) ...[
          _comparison(context, 'Net sales', latest.revenue, previous.revenue),
          _comparison(
            context,
            'Operating result (before tax)',
            latest.result,
            previous.result,
          ),
          const SizedBox(height: 8),
        ],
        if (months.isNotEmpty) ...[
          const Divider(height: 24),
          Text(
            'Closed-month trend',
            style: theme.textTheme.titleMedium?.copyWith(
              fontWeight: FontWeight.w800,
            ),
          ),
          Text(
            '${_monthLabel(months.first.month)} – ${_monthLabel(months.last.month)} · Current partial month excluded',
            style: theme.textTheme.bodySmall,
          ),
          const SizedBox(height: 10),
          _TrendChart(months: months),
        ],
        const SizedBox(height: 8),
        Text(
          'Guideposts from posted records only; not an industry benchmark or formal financial advice.',
          style: theme.textTheme.bodySmall
              ?.copyWith(color: colors.onSurfaceVariant),
        ),
        ExpansionTile(
          tilePadding: EdgeInsets.zero,
          childrenPadding: const EdgeInsets.only(bottom: 10),
          title: const Text('How the indicator works'),
          expandedCrossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              '• Bad: material operating loss, or both net sales and operating result falling by more than 5%.\n'
              '• Balanced: operating result within ±2% of positive net sales, or profitable with mixed trends.\n'
              '• Stagnant: profitable beyond break-even, with both measures within ±5% of the previous month.\n'
              '• Good: profitable beyond break-even, with meaningful improvement and neither measure materially falling.',
            ),
            const SizedBox(height: 6),
            Text(
              'Two comparable consecutive months and positive prior net sales are required. '
              'Loss / break-even conditions take priority before trend comparisons. '
              'Changes use the absolute previous amount; from zero, any change is material. '
              'Only posted operating results and sales are evaluated, not cash balance, stock quantities, or reference prices. '
              'Records may be incomplete even when the journal reconciles.',
              style: theme.textTheme.bodySmall
                  ?.copyWith(color: colors.onSurfaceVariant),
            ),
          ],
        ),
      ],
    );
  }

  Widget _comparison(
    BuildContext context,
    String label,
    BigInt now,
    BigInt before,
  ) {
    final theme = Theme.of(context);
    final delta = now - before;
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(label, style: theme.textTheme.labelMedium),
          Text(
            reportMoney(now),
            style: theme.textTheme.titleMedium?.copyWith(
              fontWeight: FontWeight.w800,
            ),
          ),
          Text(
            'Previous ${reportMoney(before)} · Change ${delta > BigInt.zero ? '+' : ''}${reportMoney(delta)}',
            style: theme.textTheme.bodySmall,
          ),
        ],
      ),
    );
  }
}

class _TrendChart extends StatelessWidget {
  const _TrendChart({required this.months});
  final List<ClosedReportMonth> months;
  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context), colors = theme.colorScheme;
    final salesColor = theme.brightness == Brightness.dark ? nexaSky : nexaBlue;
    final resultColor = colors.tertiary;
    final shown = months.where((m) => m.comparable);
    final scale = ReportChartScale([
      for (final m in shown) ...[m.revenue, m.result],
    ]);
    Widget key(Color color, String label) => Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 12,
              height: 12,
              decoration: BoxDecoration(
                color: color,
                borderRadius: BorderRadius.circular(2),
              ),
            ),
            const SizedBox(width: 6),
            Flexible(child: Text(label)),
          ],
        );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Wrap(
          spacing: 12,
          runSpacing: 6,
          children: [
            key(salesColor, 'Net sales'),
            key(resultColor, 'Operating result'),
          ],
        ),
        const SizedBox(height: 12),
        if (shown.isNotEmpty) ...[
          Text(
            'Shared scale: ${reportMoney(scale.low)} to ${reportMoney(scale.high)}',
            style: theme.textTheme.labelSmall,
          ),
          const SizedBox(height: 6),
          Semantics(
            label:
                'Grouped monthly chart. Bars share one scale and the line marks zero. Exact posted amounts are listed below.',
            child: ExcludeSemantics(
              child: SizedBox(
                height: 145,
                child: CustomPaint(
                  key: const Key('closed-month-chart'),
                  painter: _TrendPainter(
                    months,
                    scale,
                    salesColor,
                    resultColor,
                    colors.outline,
                    colors.error,
                  ),
                ),
              ),
            ),
          ),
          Row(
            children: [
              for (final m in months)
                Expanded(
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 1),
                    child: FittedBox(
                      fit: BoxFit.scaleDown,
                      child: Text(
                        m.month.month.toString().padLeft(2, '0'),
                        style: theme.textTheme.labelSmall,
                      ),
                    ),
                  ),
                ),
            ],
          ),
          Text(
            'Month of year · Missing or incomplete comparison months are blank. The line marks zero; red result bars indicate losses.',
            style: theme.textTheme.bodySmall,
          ),
        ] else
          const Text(
            'No complete months with reconciled operating activity to chart.',
          ),
        const SizedBox(height: 10),
        // Exact values are always accessible, not encoded only by color.
        for (final m in months)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 5),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(_monthLabel(m.month), style: theme.textTheme.labelLarge),
                if (m.comparable)
                  Text(
                    'Sales ${reportMoney(m.revenue)} · Result ${reportMoney(m.result)}',
                    style: theme.textTheme.bodySmall,
                  )
                else
                  Text(
                    !m.totals.reconciles
                        ? 'Journal does not reconcile'
                        : !m.coveredFromStart
                            ? 'History not established by month start'
                            : 'No posted operating entries',
                    style: theme.textTheme.bodySmall,
                  ),
              ],
            ),
          ),
      ],
    );
  }
}

class _TrendPainter extends CustomPainter {
  _TrendPainter(
    this.months,
    this.scale,
    this.sales,
    this.result,
    this.axis,
    this.loss,
  );
  final List<ClosedReportMonth> months;
  final ReportChartScale scale;
  final Color sales, result, axis, loss;
  @override
  void paint(Canvas canvas, Size size) {
    final zero = size.height * (1 - scale.fraction(BigInt.zero));
    final y0 = zero.clamp(.5, size.height - .5).toDouble();
    canvas.drawLine(
      Offset(0, y0),
      Offset(size.width, y0),
      Paint()
        ..color = axis
        ..strokeWidth = 1,
    );
    final group = size.width / months.length;
    for (var i = 0; i < months.length; i++) {
      final m = months[i];
      if (!m.comparable) continue;
      final width = (group * .28).clamp(1.0, 18.0).toDouble();
      for (final (index, value, color) in [
        (0, m.revenue, sales),
        (1, m.result, m.result < BigInt.zero ? loss : result),
      ]) {
        final end = size.height * (1 - scale.fraction(value)),
            x = i * group + group / 2 + (index == 0 ? -width - 1 : 1);
        canvas.drawRect(
          Rect.fromLTRB(
            x,
            end < zero ? end : zero,
            x + width,
            end > zero ? end : zero,
          ),
          Paint()..color = color,
        );
      }
    }
  }

  @override
  bool shouldRepaint(covariant _TrendPainter old) => true;
}
