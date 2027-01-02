import 'package:flutter/material.dart';
import 'package:sqflite/sqflite.dart';

import 'report_data.dart';
import 'record_dates.dart';
import 'workspace_ui.dart';

class DashboardSnapshot {
  const DashboardSnapshot(
    this.report,
    this.productCount,
    this.outOfStock,
    this.month, {this.recent=const []}
  );
  final ReportSnapshot report;
  final int productCount, outOfStock;
  final DateTime month;
  final List<Map<String,Object?>> recent;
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
    final recent=await tx.rawQuery("SELECT d.kind,d.created,d.total,d.credit,p.name AS party_name FROM documents d LEFT JOIN parties p ON p.id=d.party_id WHERE d.kind IN ('sale','purchase','sale_reversal','purchase_reversal') ORDER BY julianday(d.created) DESC,d.id DESC LIMIT 4");
    return DashboardSnapshot(
      report,
      counts['products'] as int,
      counts['empty'] as int,
      day, recent:recent,
    );
  }, exclusive: false);
}

class DashboardOverview extends StatelessWidget {
  const DashboardOverview({
    super.key,
    required this.snapshot,
    required this.onRefresh,
    required this.onInventory,
    required this.onReports,this.onRecent,this.quickActions,
  });
  final Future<DashboardSnapshot> snapshot;
  final VoidCallback onRefresh, onInventory, onReports;
  final ValueChanged<bool>? onRecent;
  final Widget? quickActions;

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
      final asOf = recordDate(d.month).split(" ").first;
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
            color:nexaHero,
            elevation:0,
            child:Padding(
              padding:const EdgeInsets.all(18),
              child:Column(crossAxisAlignment:CrossAxisAlignment.stretch,children:[
                const Text('POSTED CASH BALANCE',style:TextStyle(color:Color(0xffb9e8ff),fontWeight:FontWeight.w700,fontSize:11,letterSpacing:.8)),
                const SizedBox(height:6),
                Text(reportMoney(balances.balance('1000')),style:const TextStyle(color:Colors.white,fontSize:30,fontWeight:FontWeight.w800,letterSpacing:-.9)),
                Text('Cumulative through $asOf',style:const TextStyle(color:Color(0xffb9e8ff),fontSize:12)),
                const Divider(color:Color(0x66ffffff),height:24),
                Row(crossAxisAlignment:CrossAxisAlignment.start,children:[
                  for(final e in [('Receivables',balances.balance('1100')),('Payables',-balances.balance('2000'))])
                    Expanded(child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
                      Text(e.$1,style:const TextStyle(color:Color(0xffb9e8ff),fontSize:11)),
                      Text(reportMoney(e.$2),style:const TextStyle(color:Colors.white,fontSize:15,fontWeight:FontWeight.w700)),
                    ])),
                ])
              ]),
            ),
          ),
          if(quickActions!=null)...[const SizedBox(height:10),quickActions!],
          const SizedBox(height:10),
          Row(children:[
            Expanded(child:Text('This month',style:Theme.of(context).textTheme.titleLarge?.copyWith(fontWeight:FontWeight.w800))),
            TextButton(onPressed:onReports,child:const Text('Reports')),
          ]),
          LayoutBuilder(builder:(context,box){
            final width=box.maxWidth>=260?(box.maxWidth-8)/2:box.maxWidth;
            return Wrap(spacing:8,runSpacing:8,children:[
              for(final entry in <(String,BigInt,String)>[
                ('Sales',-r.period.balance('4000'),'$month to date'),
                ('Profit / loss',r.period.operatingResult,'Operating result · $month'),
                ('Inventory book value',balances.balance('1200'),'Posted stock'),
              ])
                SizedBox(width:width,child:Card(margin:EdgeInsets.zero,child:Padding(padding:const EdgeInsets.all(12),child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
                  Text(entry.$1,style:Theme.of(context).textTheme.bodySmall?.copyWith(color:colors.onSurfaceVariant)),
                  const SizedBox(height:6),Text(reportMoney(entry.$2),style:Theme.of(context).textTheme.titleLarge?.copyWith(fontWeight:FontWeight.w800,color:entry.$1=='Sales'?colors.primary:null)),
                  const SizedBox(height:4),Text(entry.$3,style:Theme.of(context).textTheme.labelSmall),
                ])))),
            ]);
          }),
          if(d.recent.isNotEmpty)...[
            const SizedBox(height:14),
            Text('Recent activity',style:Theme.of(context).textTheme.titleLarge?.copyWith(fontWeight:FontWeight.w800)),
            Card(child:Column(children:[
              for(final item in d.recent)
                ListTile(
                  leading:CircleAvatar(backgroundColor:colors.primaryContainer,child:Icon(item['kind'].toString().startsWith('sale')?Icons.point_of_sale_outlined:Icons.local_shipping_outlined,color:colors.primary,size:19)),
                  title:Text(item['kind'].toString().replaceAll('_',' ')),
                  subtitle:Text("${recordDate(item['created'])} · ${item['party_name']??(item['credit']==1?'Credit':'Cash')}"),
                  trailing:Text(reportMoney(BigInt.from(item['total'] as int)),style:const TextStyle(fontWeight:FontWeight.w700)),
                  onTap:onRecent==null?null:()=>onRecent!(item['kind'].toString().startsWith('sale')),
                ),
            ])),
          ],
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
