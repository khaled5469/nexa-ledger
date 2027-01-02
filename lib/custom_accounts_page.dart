import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:sqflite/sqflite.dart';

import 'custom_accounts.dart';
import 'record_dates.dart';
import 'workspace_ui.dart';

class CustomAccountsPage extends StatefulWidget {
  const CustomAccountsPage({super.key, required this.db});
  final Database db;
  @override
  State<CustomAccountsPage> createState() => _CustomAccountsPageState();
}

class _CustomAccountsPageState extends State<CustomAccountsPage> {
  late final chart = CustomExpenseChart(widget.db);
  late Future<List<CustomExpenseAccount>> data = chart.load();
  final code = TextEditingController(), name = TextEditingController();
  bool busy = false;
  String? message;
  @override
  void dispose() {
    code.dispose();
    name.dispose();
    super.dispose();
  }

  Future<void> create() async {
    if (busy) return;
    FocusScope.of(context).unfocus();
    setState(() {
      busy = true;
      message = null;
    });
    try {
      final id = int.tryParse(code.text.trim());
      if (id == null || id < customExpenseFirst || id > customExpenseLast)
        throw ArgumentError('Choose a code from 6001 to 6099.');
      final plan = await chart.reviewCreate(code: id, name: name.text);
      if (!mounted) return;
      final normalized = plan.name;
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('Create expense account?'),
          content: Text(
            '$id · $normalized\nGroup: Operating expenses\n\nThe name, code and classification cannot be changed. You can archive the account later without deleting its history.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Cancel'),
            ),
            FilledButton(
              key: const Key('confirm-new-expense'),
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('Create'),
            ),
          ],
        ),
      );
      if (confirmed != true || !mounted) return;
      await plan.post();
      if (!mounted) return;
      setState(() {
        code.clear();
        name.clear();
        message = 'Expense account created.';
        data = chart.load();
      });
    } on ArgumentError catch (e) {
      if (mounted) setState(() => message = e.message.toString());
    } on StateError catch (e) {
      if (mounted) setState(() => message = e.message);
    } catch (_) {
      if (mounted)
        setState(() => message = 'Account not created. Refresh and try again.');
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> archive(CustomExpenseAccount account) async {
    if (busy) return;
    setState(() => busy = true);
    try {
      final next = !account.archived;
      final confirm = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: Text(
            next ? 'Archive expense account?' : 'Reactivate expense account?',
          ),
          content: Text(
            '${account.code} · ${account.name}\n\n${next ? 'New journal entries cannot use this account. Its previous postings, reports and reversals remain available.' : 'This account will again be available in the manual journal form.'}',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Cancel'),
            ),
            FilledButton(
              key: const Key('confirm-archive-expense'),
              onPressed: () => Navigator.pop(ctx, true),
              child: Text(next ? 'Archive' : 'Reactivate'),
            ),
          ],
        ),
      );
      if (confirm != true || !mounted) return;
      await chart.setArchived(account, next);
      if (mounted)
        setState(() {
          data = chart.load();
          message = next
              ? 'Account archived. History retained.'
              : 'Account reactivated.';
        });
    } catch (_) {
      if (mounted)
        setState(() {
          data = chart.load();
          message = 'Account changed or unavailable. Review again.';
        });
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => PopScope(
        canPop: !busy,
        child: Scaffold(
          appBar: AppBar(title: const Text('Expense accounts')),
          body: ListView(
            padding: nexaPagePadding(context),
            children: [
              const NexaPageIntro(
                kicker: 'Finance / chart of accounts',
                title: 'Custom expense accounts',
                subtitle:
                    'Separate rent, electricity, wages or other operating expenses. All roll up into the same profit and loss category.',
              ),
              NexaSectionCard(
                title: 'New expense account',
                children: [
                  const Text(
                    'Built-in accounts are protected. Use a unique code from 6001 to 6099 and an account name. Group: Operating expenses.',
                  ),
                  const SizedBox(height: 8),
                  TextField(
                    key: const Key('expense-code'),
                    controller: code,
                    enabled: !busy,
                    keyboardType: TextInputType.number,
                    inputFormatters: [
                      FilteringTextInputFormatter.digitsOnly,
                      LengthLimitingTextInputFormatter(4),
                    ],
                    decoration: const InputDecoration(
                      labelText: 'Account code (6001–6099)',
                    ),
                  ),
                  const SizedBox(height: 8),
                  TextField(
                    key: const Key('expense-name'),
                    controller: name,
                    enabled: !busy,
                    maxLength: 100,
                    decoration:
                        const InputDecoration(labelText: 'Account name'),
                  ),
                  FilledButton(
                    key: const Key('create-expense-account'),
                    onPressed: busy ? null : create,
                    child: const Text('Review new account'),
                  ),
                  if (message != null) Text(message!),
                ],
              ),
              FutureBuilder<List<CustomExpenseAccount>>(
                future: data,
                builder: (context, s) {
                  if (s.connectionState != ConnectionState.done)
                    return const Center(child: CircularProgressIndicator());
                  if (s.hasError || !s.hasData)
                    return OutlinedButton(
                      onPressed: busy
                          ? null
                          : () => setState(() => data = chart.load()),
                      child: const Text('Chart unavailable. Retry'),
                    );
                  final rows = s.data!;
                  if (rows.isEmpty)
                    return const Text('No custom expense accounts yet.');
                  return Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      for (final a in rows)
                        NexaSectionCard(
                          title: '${a.code} · ${a.name}',
                          children: [
                            Text(
                              a.archived
                                  ? 'Archived · history retained'
                                  : 'Active · manual journals',
                            ),
                            Text(
                              'Created ${recordDate(a.createdAt).split(' ').first} · Updated ${recordDate(a.updatedAt).split(' ').first}',
                            ),
                            OutlinedButton(
                              key: ValueKey('archive-expense-${a.code}'),
                              onPressed: busy ? null : () => archive(a),
                              child:
                                  Text(a.archived ? 'Reactivate' : 'Archive'),
                            ),
                          ],
                        ),
                    ],
                  );
                },
              ),
            ],
          ),
        ),
      );
}
