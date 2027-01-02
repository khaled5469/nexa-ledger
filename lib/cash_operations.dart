import 'package:flutter/material.dart';
import 'workspace_ui.dart';
import 'ledger.dart';

class CashOperationsPage extends StatefulWidget {
  const CashOperationsPage({super.key, required this.ledger});
  final Ledger ledger;
  @override
  State<CashOperationsPage> createState() => _CashOperationsPageState();
}

class _CashOperationsPageState extends State<CashOperationsPage> {
  final amount = TextEditingController(), memo = TextEditingController();
  final form = GlobalKey<FormState>();
  CashOperation operation = CashOperation.expense;
  late Future<List<Map<String, Object?>>> records;
  bool busy = false;
  static const names = {
    CashOperation.expense: 'Operating expense',
    CashOperation.ownerContribution: 'Owner contribution',
    CashOperation.ownerWithdrawal: 'Owner drawing',
  };
  static const kinds = {'expense':'Operating expense','capital':'Owner contribution','drawing':'Owner drawing'};

  @override
  void initState() { super.initState(); records = widget.ledger.cashOperations(); }
  @override
  void dispose() { amount.dispose(); memo.dispose(); super.dispose(); }

  Future<void> post() async {
    if (busy || !form.currentState!.validate()) return;
    final note = memo.text.trim(), value = parseMoney(amount.text), selected = operation;
    setState(() => busy = true);
    try {
      final yes = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: const Text('Post cash movement?'),
          content: Text('${names[selected]}\n${money(value)}\n$note\n\nA posted entry is permanent.'),
          actions: [
            TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Cancel')),
            FilledButton(onPressed: () => Navigator.pop(context, true), child: const Text('Post')),
          ],
        ),
      );
      if (yes != true || !mounted) return;
      final id = await widget.ledger.recordCash(operation: selected, amount: value, memo: note);
      if (!mounted) return;
      amount.clear(); memo.clear();
      final next=widget.ledger.cashOperations(); setState(() {records=next;});
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Posted #$id')));
    } catch (_) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Cash movement could not be posted.')));
    } finally { if(mounted) setState(() => busy = false); }
  }
  Future<void> reverse(Map<String,Object?> row) async {
    if(busy||row['kind']=='cash_reversal'||row['reversed_by']!=null)return;
    var reason='';
    final key=GlobalKey<FormState>();
    setState(()=>busy=true);
    try{
      final note=await showDialog<String>(context:context,builder:(context)=>AlertDialog(
        title:const Text('Reverse posted movement?'),
        content:Form(key:key,child:Column(mainAxisSize:MainAxisSize.min,children:[
          Text('#${row['id']} · ${money(row['total'] as int)}. This posts an equal opposite movement and preserves the original for audit.'),
          TextFormField(onChanged:(v)=>reason=v,maxLength:250,decoration:const InputDecoration(labelText:'Correction reason'),validator:(v)=>v==null||v.trim().isEmpty?'Reason required':null),
        ])),
        actions:[TextButton(onPressed:()=>Navigator.pop(context),child:const Text('Cancel')),FilledButton(onPressed:(){if(key.currentState!.validate())Navigator.pop(context,reason.trim());},child:const Text('Post reversal'))],
      ));
      if(note==null||!mounted)return;
      final id=await widget.ledger.reverseCash(originalId:row['id'] as int,reason:note);
      if(mounted){final next=widget.ledger.cashOperations();setState((){records=next;});ScaffoldMessenger.of(context).showSnackBar(SnackBar(content:Text('Reversal #$id posted')));}
    }catch(_){if(mounted)ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content:Text('Could not reverse movement. No records changed.')));}
    finally{if(mounted)setState(()=>busy=false);}
  }
  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Cash operations')),
        floatingActionButton:nexaWorkspaceMenu(context,WorkspaceSection.finance,enabled:!busy),
    body: ListView(padding: nexaPagePadding(context), children: [
      const NexaPageIntro(kicker:'Finance / cash operations',title:'Cash operations',subtitle:'Capital, expenses and owner drawings.'),
      const Text('Record actual cash movements only. Sales, stock purchases and customer/supplier settlements are posted in their own modules. Owner drawings are not business expenses.'),
      const SizedBox(height: 16),
      Card(child:Padding(padding:const EdgeInsets.all(14),child:Form(key: form, child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        DropdownButtonFormField<CashOperation>(
          initialValue: operation, isExpanded: true,
          decoration: const InputDecoration(labelText: 'Movement type', border: OutlineInputBorder()),
          items: names.entries.map((e) => DropdownMenuItem(value:e.key,child:Text(e.value))).toList(),
          onChanged: busy ? null : (v) { if(v != null) setState(() => operation = v); },
        ),
        const SizedBox(height: 12),
        TextFormField(controller: amount, enabled: !busy,
          keyboardType: const TextInputType.numberWithOptions(decimal: true),
          decoration: const InputDecoration(labelText:'Amount (RM)',border:OutlineInputBorder()),
          validator: (s) { try { final n = parseMoney(s ?? ''); if(n > 0 && n <= 999999999) return null; } catch (_) {} return 'Enter a positive amount up to RM 9,999,999.99'; },
        ),
        const SizedBox(height: 12),
        TextFormField(controller: memo, enabled: !busy, maxLength:250,
          decoration: const InputDecoration(labelText:'Description / reference',border:OutlineInputBorder()),
          validator: (s) => s == null || s.trim().isEmpty || s.trim().length > 250 ? 'Description required (1–250 characters)' : null,
        ),
        FilledButton(onPressed: busy ? null : post, child: Text(busy ? 'Please wait…' : 'Review & post')),
      ])))),
      const Divider(),
      Text('Posted cash movements',style:Theme.of(context).textTheme.titleLarge),
      FutureBuilder<List<Map<String,Object?>>>(future:records,builder:(context,snapshot){
        if(snapshot.hasError) return const Text('Could not read posted movements.');
        if(!snapshot.hasData) return const Center(child:CircularProgressIndicator());
        final data=snapshot.data!;
        if(data.isEmpty) return const Text('No cash movements yet.');
        return Column(children: [
          for(final row in data)
            ListTile(title:Text(row['kind']=='cash_reversal'?'Reversal of #${row['reverses_id']}':kinds[row['kind']] ?? 'Cash movement'),
              subtitle:Text('#${row['id']} · ${row['memo']}${row['reversed_by']!=null?' · Reversed by #${row['reversed_by']}':row['kind']=='cash_reversal'?'':' · Tap to reverse'}\n${DateTime.tryParse(row['created'].toString())?.toLocal().toString().split('.').first ?? row['created']}'),
              trailing:Text(money((row['kind']=='cash_reversal'?(row['original_kind']=='capital'?-1:1):(row['kind']=='capital'?1:-1))*(row['total'] as int))),
              onTap:busy||row['kind']=='cash_reversal'||row['reversed_by']!=null?null:()=>reverse(row)),
        ]);
      }),
    ]),
  );
}
