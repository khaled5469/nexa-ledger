import 'package:flutter/material.dart';
import 'package:sqflite/sqflite.dart';
import 'ledger.dart';

class ReportsPage extends StatelessWidget {
  const ReportsPage({super.key,required this.db});
  final Database db;
  @override
  Widget build(BuildContext context)=>Scaffold(
    appBar:AppBar(title:const Text('Financial reports')),
    body:FutureBuilder<List<Map<String,Object?>>>(
      future:Ledger(db).balances(),
      builder:(context,snapshot){
        if(snapshot.hasError)return Center(child:Text('Report error: ${snapshot.error}'));
        if(!snapshot.hasData)return const Center(child:CircularProgressIndicator());
        final rows=snapshot.data!;
        final net=<String,int>{for(final r in rows)r['account'] as String:(r['debit'] as int)-(r['credit'] as int)};
        int b(String code)=>net[code]??0;
        final debit=rows.fold<int>(0,(s,r)=>s+(r['debit'] as int));
        final credit=rows.fold<int>(0,(s,r)=>s+(r['credit'] as int));
        final revenue=-b('4000'),cost=b('5000');
        final grossProfit=revenue-cost,expenses=b('6000'),profit=grossProfit-expenses;
        final assets=b('1000')+b('1100')+b('1200');
        final liabilities=-b('2000'),equity=-b('3000')-b('3100')+profit;
        Widget line(String label,int value)=>ListTile(dense:true,title:Text(label),trailing:Text(money(value)));
        Widget heading(String label)=>Padding(padding:const EdgeInsets.all(12),child:Text(label,style:Theme.of(context).textTheme.titleLarge));
        return ListView(padding:const EdgeInsets.all(16),children:[
          const Text('All posted transactions · MYR · Development preview'),
          heading('Trial balance'),
          for(final a in accounts.entries)line(a.value,b(a.key)),
          line('Journal debits',debit),line('Journal credits',credit),
          Text(debit==credit?'Journal balanced':'WARNING: Journal imbalance'),
          const Divider(),heading('Profit and loss'),
          line('Sales revenue',revenue),line('Cost of goods sold',cost),line('Gross profit',grossProfit),
          line('Operating expenses',expenses),line('Net operating result (before tax)',profit),
          const Text('All-time posted amounts. No tax calculation or accrual adjustments.'),
          const Divider(),heading('Balance sheet preview'),
          line('Cash',b('1000')),line('Receivables',b('1100')),line('Inventory',b('1200')),line('Total assets',assets),
          line('Payables',liabilities),line('Owner capital',-b('3000')),line('Owner drawings (deduction)',-b('3100')),line('Accumulated operating result',profit),
          line('Liabilities and equity',liabilities+equity),
          Text(assets==liabilities+equity?'Balance sheet reconciles':'WARNING: Balance sheet imbalance'),
          const Text('Capital contributions can be recorded directly; full opening balance migration and period closing are not implemented. Not suitable for statutory reporting.'),
        ]);
      },
    ),
  );
}
