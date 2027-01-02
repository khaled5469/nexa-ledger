import 'package:flutter/material.dart';
import 'package:sqflite/sqflite.dart';

import 'account_ledger.dart';
import 'ledger.dart';
import 'record_dates.dart';
import 'report_data.dart';
import 'workspace_ui.dart';
import 'cash_operations.dart';
import 'opening_balance.dart';
import 'manual_journal.dart';
import 'manual_journal_page.dart';
import 'custom_accounts_page.dart';

/// The chart is linked to real journal detail and existing audited posting
/// workflows. Direct journal editing and arbitrary control-account postings
/// remain unavailable; posted history is immutable.
class AccountingPage extends StatefulWidget {
  const AccountingPage({super.key, required this.db});
  final Database db;
  @override
  State<AccountingPage> createState() => _AccountingPageState();
}

class _AccountingPageState extends State<AccountingPage> {
  late Future<LedgerAccountOverview> overview = loadLedgerAccountOverview(
    widget.db,
  );
  final search = TextEditingController();
  @override
  void dispose() {
    search.dispose();
    super.dispose();
  }

  void refresh() {
    if (mounted)
      setState(() {
        overview = loadLedgerAccountOverview(widget.db);
      });
  }

  Future<void> open(Widget page) async {
    await Navigator.of(context)
        .push(MaterialPageRoute<void>(builder: (_) => page));
    refresh();
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(
          title: const Text('Accounting'),
          actions: [
            IconButton(
              onPressed: refresh,
              tooltip: 'Refresh accounts',
              icon: const Icon(Icons.refresh),
            ),
          ],
        ),
        floatingActionButton:
            nexaWorkspaceMenu(context, WorkspaceSection.finance),
        body: ListView(
          padding: nexaPagePadding(context),
          children: [
            const NexaPageIntro(
              kicker: 'Finance / general ledger',
              title: 'Chart of accounts',
              subtitle:
                  'Review posted balances and tap an account for its transaction history.',
            ),
            NexaSectionCard(
              title: 'Record a transaction',
              icon: Icons.edit_note_outlined,
              children: [
                OutlinedButton.icon(
                  onPressed: () =>
                      open(CashOperationsPage(ledger: Ledger(widget.db))),
                  icon: const Icon(Icons.account_balance_wallet_outlined),
                  label: const Text('Cash operations'),
                ),
                OutlinedButton.icon(
                  onPressed: () =>
                      open(OpeningBalancePage(ledger: Ledger(widget.db))),
                  icon: const Icon(Icons.playlist_add_outlined),
                  label: const Text('Opening balances'),
                ),
                OutlinedButton.icon(
                  key: const Key('new-manual-journal'),
                  onPressed: () => open(ManualJournalPage(db: widget.db)),
                  icon: const Icon(Icons.post_add_outlined),
                  label: const Text('New manual journal'),
                ),
                const Text(
                  'For sales, stock and contact balances use their existing modules. Posted journal entries are permanent.',
                ),
              ],
            ),
            const SizedBox(height: 12),
            TextField(
              key: const Key('account-search'),
              controller: search,
              onChanged: (_) => setState(() {}),
              decoration: const InputDecoration(
                prefixIcon: Icon(Icons.search),
                labelText: 'Search account or code',
              ),
            ),
            const SizedBox(height: 12),
            OutlinedButton.icon(
              key: const Key('manage-expense-accounts'),
              onPressed: () => open(CustomAccountsPage(db: widget.db)),
              icon: const Icon(Icons.category_outlined),
              label: const Text('Manage expense accounts'),
            ),
            const SizedBox(height: 12),
            FutureBuilder<LedgerAccountOverview>(
              future: overview,
              builder: (context, s) {
                if (s.connectionState != ConnectionState.done)
                  return const Center(child: CircularProgressIndicator());
                if (s.hasError || !s.hasData)
                  return OutlinedButton(
                    onPressed: refresh,
                    child: const Text('Ledger unavailable. Retry'),
                  );
                final o = s.data!,
                    colors = Theme.of(context).colorScheme,
                    q = search.text.trim().toLowerCase();
                final visible = o.accounts
                    .where(
                      (a) => '${a.code} ${a.name} ${a.group}'
                          .toLowerCase()
                          .contains(q),
                    )
                    .toList();
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Card(
                      color: colors.primaryContainer,
                      child: Padding(
                        padding: const EdgeInsets.all(14),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              o.balances
                                  ? 'Trial balance: balanced'
                                  : 'Warning: journal imbalance',
                              style: Theme.of(context)
                                  .textTheme
                                  .titleMedium
                                  ?.copyWith(
                                    color: o.balances
                                        ? colors.onPrimaryContainer
                                        : colors.error,
                                    fontWeight: FontWeight.w800,
                                  ),
                            ),
                            Text('Total debit ${reportMoney(o.totalDebit)}'),
                            Text('Total credit ${reportMoney(o.totalCredit)}'),
                            const Text(
                              'All posted activity. Balance does not prove that every business transaction was recorded.',
                            ),
                          ],
                        ),
                      ),
                    ),
                    const SizedBox(height: 8),
                    if (visible.isEmpty)
                      const Padding(
                        padding: EdgeInsets.all(12),
                        child: Text('No matching accounts'),
                      ),
                    for (final a in visible)
                      Card(
                        child: ListTile(
                          key: ValueKey('ledger-account-${a.code}'),
                          title: Text(
                            '${a.code} · ${a.name}',
                            style: const TextStyle(fontWeight: FontWeight.w700),
                          ),
                          subtitle: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                a.custom?.archived == true
                                    ? 'Expenses · Archived'
                                    : a.group,
                              ),
                              Text(
                                ledgerBalanceText(a.net),
                                style: Theme.of(context).textTheme.titleMedium,
                              ),
                              Text(
                                'Debit ${reportMoney(a.debit)} · Credit ${reportMoney(a.credit)}',
                              ),
                              Text(
                                a.lastDate == null
                                    ? 'No posted activity'
                                    : 'Last activity: ${recordDate(a.lastDate)}',
                              ),
                            ],
                          ),
                          trailing: const Icon(Icons.chevron_right),
                          onTap: () => open(
                            AccountHistoryPage(
                              db: widget.db,
                              code: a.code,
                              name: a.name,
                            ),
                          ),
                        ),
                      ),
                  ],
                );
              },
            ),
          ],
        ),
      );
}

enum _LedgerPeriod { all, month, year }

class AccountHistoryPage extends StatefulWidget {
  const AccountHistoryPage({
    super.key,
    required this.db,
    required this.code,
    this.name,
  });
  final String? name;
  final Database db;
  final String code;
  @override
  State<AccountHistoryPage> createState() => _AccountHistoryPageState();
}

class _AccountHistoryPageState extends State<AccountHistoryPage> {
  _LedgerPeriod period = _LedgerPeriod.all;
  late Future<AccountHistory> history = loadAccountHistory(
    widget.db,
    widget.code,
  );
  void change(_LedgerPeriod next) {
    final now = DateTime.now();
    final range = switch (next) {
      _LedgerPeriod.all => null,
      _LedgerPeriod.month => ReportRange.month(now),
      _LedgerPeriod.year => ReportRange.year(now),
    };
    setState(() {
      period = next;
      history = loadAccountHistory(widget.db, widget.code, range: range);
    });
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(
          title: Text(widget.name ?? accounts[widget.code] ?? 'Account'),
          actions: [
            IconButton(
              tooltip: 'Refresh account',
              onPressed: () => change(period),
              icon: const Icon(Icons.refresh),
            ),
          ],
        ),
        floatingActionButton:
            nexaWorkspaceMenu(context, WorkspaceSection.finance),
        body: FutureBuilder<AccountHistory>(
          future: history,
          builder: (context, s) {
            final h = s.connectionState == ConnectionState.done ? s.data : null;
            final entries = h?.entries ?? const <AccountPosting>[];
            return CustomScrollView(
              slivers: [
                SliverPadding(
                  padding: nexaPagePadding(context).copyWith(bottom: 0),
                  sliver: SliverList.list(
                    children: [
                      NexaPageIntro(
                        kicker: 'Ledger / ${widget.code}',
                        title: h?.custom?.name ??
                            widget.name ??
                            accounts[widget.code] ??
                            'Account',
                        subtitle:
                            'Posted debit, credit and running balance by actual posting date.',
                      ),
                      Wrap(
                        spacing: 8,
                        runSpacing: 4,
                        children: [
                          for (final option in _LedgerPeriod.values)
                            ChoiceChip(
                              key: ValueKey('ledger-period-${option.name}'),
                              label: Text(switch (option) {
                                _LedgerPeriod.all => 'All dates',
                                _LedgerPeriod.month => 'This month',
                                _LedgerPeriod.year => 'This year',
                              }),
                              selected: period == option,
                              onSelected: (_) => change(option),
                            ),
                        ],
                      ),
                      if (h != null)
                        NexaSectionCard(
                          title: 'Account balance',
                          children: [
                            Text('Opening ${ledgerBalanceText(h.opening)}'),
                            Text('Debit ${reportMoney(h.debit)}'),
                            Text('Credit ${reportMoney(h.credit)}'),
                            Text(
                              'Closing ${ledgerBalanceText(h.closing)}',
                              style: Theme.of(context).textTheme.titleLarge,
                            ),
                          ],
                        ),
                      if (s.connectionState != ConnectionState.done)
                        const Center(child: CircularProgressIndicator())
                      else if (s.hasError || !s.hasData)
                        OutlinedButton(
                          onPressed: () => change(period),
                          child: const Text('Account unavailable. Retry'),
                        )
                      else if (entries.isEmpty)
                        const Padding(
                          padding: EdgeInsets.all(12),
                          child: Text('No posted activity in this period.'),
                        ),
                      if (entries.isNotEmpty)
                        const Padding(
                          padding: EdgeInsets.symmetric(vertical: 12),
                          child: Text(
                            'Posted journal history',
                            style: TextStyle(fontWeight: FontWeight.w800),
                          ),
                        ),
                    ],
                  ),
                ),
                SliverPadding(
                  padding: nexaPagePadding(context).copyWith(top: 0),
                  sliver: SliverList(
                    delegate: SliverChildBuilderDelegate((context, i) {
                      final p = entries[i];
                      return Card(
                        child: ListTile(
                          key: ValueKey('ledger-posting-${p.documentId}'),
                          title: Text(
                            ledgerDocumentLabel(p.kind),
                            style: const TextStyle(fontWeight: FontWeight.w700),
                          ),
                          subtitle: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                manualJournalKinds.contains(p.kind)
                                    ? manualDate(p.date)
                                    : recordDate(p.date),
                              ),
                              if (p.party != null) Text(p.party!),
                              if (p.memo.isNotEmpty)
                                Text(
                                  p.memo,
                                  maxLines: 2,
                                  overflow: TextOverflow.ellipsis,
                                ),
                              if (p.debit != BigInt.zero)
                                Text('Debit ${reportMoney(p.debit)}'),
                              if (p.credit != BigInt.zero)
                                Text('Credit ${reportMoney(p.credit)}'),
                              Text(
                                'Running balance ${ledgerBalanceText(p.running)}',
                              ),
                            ],
                          ),
                          trailing: const Icon(Icons.chevron_right),
                          onTap: () async {
                            await Navigator.of(context).push(
                              MaterialPageRoute<void>(
                                builder: (_) => JournalDocumentPage(
                                  db: widget.db,
                                  id: p.documentId,
                                ),
                              ),
                            );
                            if (mounted) change(period);
                          },
                        ),
                      );
                    }, childCount: entries.length),
                  ),
                ),
              ],
            );
          },
        ),
      );
}

class JournalDocumentPage extends StatefulWidget {
  const JournalDocumentPage({super.key, required this.db, required this.id});
  final Database db;
  final int id;
  @override
  State<JournalDocumentPage> createState() => _JournalDocumentPageState();
}

class _JournalDocumentPageState extends State<JournalDocumentPage> {
  late Future<JournalDocument> document = loadJournalDocument(
    widget.db,
    widget.id,
  );
  bool busy = false;
  String? error;
  Future<void> reverse(JournalDocument d) async {
    if (busy) return;
    final controller = TextEditingController();
    final reason = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Reverse manual journal'),
        content: TextField(
          key: const Key('manual-reversal-reason'),
          controller: controller,
          maxLength: 250,
          decoration: const InputDecoration(labelText: 'Reason'),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, controller.text),
            child: const Text('Review reversal'),
          ),
        ],
      ),
    );
    WidgetsBinding.instance.addPostFrameCallback((_) => controller.dispose());
    if (reason == null || !mounted) return;
    setState(() {
      busy = true;
      error = null;
    });
    try {
      final plan = await ManualJournalReview.prepareReversal(
        widget.db,
        originalId: widget.id,
        reason: reason,
        expectedDate: d.date,
        expectedMemo: d.memo,
        expectedLines: [
          for (final line in d.lines)
            ManualJournalLine(line.account, line.debit, line.credit),
        ],
      );
      if (!mounted) return;
      if (!await confirmManualJournal(context, plan) || !mounted) return;
      await plan.post();
      if (!mounted) return;
      setState(() => document = loadJournalDocument(widget.db, widget.id));
    } on ArgumentError catch (e) {
      if (mounted) setState(() => error = e.message.toString());
    } catch (_) {
      if (mounted)
        setState(
          () =>
              error = 'Reversal stopped. Refresh and review the journal again.',
        );
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => PopScope(
        canPop: !busy,
        child: Scaffold(
          appBar: AppBar(title: const Text('Posted journal')),
          floatingActionButton: nexaWorkspaceMenu(
            context,
            WorkspaceSection.finance,
            enabled: !busy,
          ),
          body: FutureBuilder<JournalDocument>(
            future: document,
            builder: (context, s) {
              if (s.connectionState != ConnectionState.done)
                return const Center(child: CircularProgressIndicator());
              if (s.hasError || !s.hasData)
                return Center(
                  child: OutlinedButton(
                    onPressed: () => setState(() {
                      document = loadJournalDocument(widget.db, widget.id);
                    }),
                    child: const Text('Posting unavailable. Retry'),
                  ),
                );
              final d = s.data!;
              return ListView(
                padding: nexaPagePadding(context),
                children: [
                  NexaPageIntro(
                    kicker: 'Ledger / posted journal',
                    title: ledgerDocumentLabel(d.kind),
                    subtitle: manualJournalKinds.contains(d.kind)
                        ? manualDate(d.date)
                        : recordDate(d.date),
                  ),
                  if (d.party != null) Text(d.party!),
                  if (d.memo.isNotEmpty) Text(d.memo),
                  const SizedBox(height: 8),
                  NexaSectionCard(
                    title: 'Journal entries',
                    children: [
                      for (final line in d.lines)
                        ListTile(
                          contentPadding: EdgeInsets.zero,
                          title: Text(
                              '${line.account} · ${d.names[line.account]}'),
                          subtitle: Text(
                            line.debit != 0
                                ? 'Debit ${money(line.debit)}'
                                : 'Credit ${money(line.credit)}',
                          ),
                        ),
                      const Divider(),
                      Text('Total debit ${reportMoney(d.debits)}'),
                      Text('Total credit ${reportMoney(d.credits)}'),
                      Text(
                        d.balances
                            ? 'Journal balanced'
                            : 'Warning: posting is not balanced',
                        style: TextStyle(
                          fontWeight: FontWeight.w800,
                          color: d.balances
                              ? Theme.of(context).colorScheme.primary
                              : Theme.of(context).colorScheme.error,
                        ),
                      ),
                    ],
                  ),
                  if (d.reversedByDate != null)
                    Text('Reversed on ${recordDate(d.reversedByDate)}'),
                  if (d.originalDate != null)
                    Text(
                        'Reverses posting dated ${recordDate(d.originalDate)}'),
                  if (d.kind == 'manual_journal' &&
                      d.reversedByDate == null &&
                      d.balances)
                    OutlinedButton(
                      key: const Key('reverse-manual-journal'),
                      onPressed: busy ? null : () => reverse(d),
                      child: const Text('Reverse manual journal'),
                    ),
                  if (error != null)
                    Text(
                      error!,
                      style:
                          TextStyle(color: Theme.of(context).colorScheme.error),
                    ),
                  const Text(
                    'Posted records cannot be edited here. Use the relevant transaction module to correct a posting through its audited reversal workflow.',
                  ),
                ],
              );
            },
          ),
        ),
      );
}
