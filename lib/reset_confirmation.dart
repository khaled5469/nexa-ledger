import 'dart:async';
import 'package:flutter/material.dart';

/// Closing this dialog always cancels its independent five-second timer.
class ResetCompanyConfirmDialog extends StatefulWidget {
  const ResetCompanyConfirmDialog(
      {super.key,
      required this.company,
      required this.products,
      required this.contacts,
      required this.documents,
      required this.backupName});
  final String company, backupName;
  final int products, contacts, documents;
  @override
  State<ResetCompanyConfirmDialog> createState() =>
      _ResetCompanyConfirmDialogState();
}

class _ResetCompanyConfirmDialogState extends State<ResetCompanyConfirmDialog> {
  final phrase = TextEditingController();
  Timer? timer;
  int remaining = 5;
  bool get ready => remaining == 0 && phrase.text == 'RESET';
  @override
  void initState() {
    super.initState();
    timer = Timer.periodic(const Duration(seconds: 1), (t) {
      if (!mounted) {
        t.cancel();
        return;
      }
      setState(() => remaining--);
      if (remaining <= 0) t.cancel();
    });
  }

  @override
  void dispose() {
    timer?.cancel();
    phrase.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return AlertDialog(
      scrollable: true,
      title: const Text('Permanently reset this company?'),
      content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(widget.company,
                style: const TextStyle(fontWeight: FontWeight.w800)),
            const SizedBox(height: 8),
            Text(
                '${widget.products} products · ${widget.contacts} customers/suppliers · ${widget.documents} posted documents'),
            const SizedBox(height: 8),
            const Text(
                'All company records, stock, contacts and accounting transactions will be removed from this workspace. Your app lock, theme and existing backups are kept.'),
            const SizedBox(height: 8),
            const Text(
                'A fresh restorable backup was verified and kept privately. Export it to trusted storage if you need an off-device copy.'),
            Text(widget.backupName,
                style: Theme.of(context).textTheme.bodySmall),
            const SizedBox(height: 12),
            Text(
                remaining > 0
                    ? 'Wait ${remaining}s before confirming.'
                    : 'Countdown complete. Reset will not run unless you confirm.',
                key: const Key('reset-countdown')),
            const SizedBox(height: 8),
            TextField(
                key: const Key('reset-confirm-phrase'),
                controller: phrase,
                onChanged: (_) => setState(() {}),
                decoration: const InputDecoration(
                    labelText: 'Type RESET exactly to confirm'),
                autocorrect: false,
                enableSuggestions: false),
          ]),
      actions: [
        TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Cancel')),
        FilledButton(
            key: const Key('reset-confirm-button'),
            style: FilledButton.styleFrom(
                backgroundColor: colors.error, foregroundColor: colors.onError),
            onPressed: ready ? () => Navigator.pop(context, phrase.text) : null,
            child: Text(remaining > 0
                ? 'Reset company (${remaining}s)'
                : 'Reset company')),
      ],
    );
  }
}
