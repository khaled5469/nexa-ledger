import 'package:flutter/material.dart';
import 'ledger.dart';

class StatementPage extends StatefulWidget {
  const StatementPage({super.key,required this.ledger,required this.partyId,required this.name,required this.customer});
  final Ledger ledger;
  final int partyId;
  final String name;
  final bool customer;
  @override
  State<StatementPage> createState()=>_StatementPageState();
}
class _StatementPageState extends State<StatementPage>{
  final amount=TextEditingController();
  late Future<List<Map<String,Object?>>> data;
  bool busy=false;
  @override
  void initState(){super.initState();data=widget.ledger.statement(widget.partyId);}
  @override
  void dispose(){amount.dispose();super.dispose();}
  Future<void> pay() async {
    if(busy)return;
    setState(()=>busy=true);
    try{
      await widget.ledger.settle(partyId:widget.partyId,amount:parseMoney(amount.text));
      if(mounted){amount.clear();setState(()=>data=widget.ledger.statement(widget.partyId));}
    }catch(e){if(mounted)ScaffoldMessenger.of(context).showSnackBar(SnackBar(content:Text(e.toString())));}
    finally{if(mounted)setState(()=>busy=false);}
  }
  @override
  Widget build(BuildContext context)=>Scaffold(appBar:AppBar(title:Text(widget.name)),body:FutureBuilder<List<Map<String,Object?>>>(future:data,builder:(context,snapshot){
    if(snapshot.hasError)return Center(child:Text(snapshot.error.toString()));
    if(!snapshot.hasData)return const Center(child:CircularProgressIndicator());
    var balance=0;
    final entries=<Widget>[];
    for(final r in snapshot.data!){
      final charge=r['kind']==(widget.customer?'sale':'purchase');
      final value=r['total'] as int;
      balance+=charge?value:-value;
      entries.add(ListTile(title:Text("${r['kind']} #${r['id']}"),subtitle:Text("${r['created']} · Balance ${money(balance)}"),trailing:Text(money(charge?value:-value))));
    }
    return ListView(padding:const EdgeInsets.all(16),children:[
      Text('Outstanding: ${money(balance)}',style:Theme.of(context).textTheme.headlineSmall),
      TextField(controller:amount,enabled:!busy,keyboardType:const TextInputType.numberWithOptions(decimal:true),decoration:const InputDecoration(labelText:'Payment amount (RM)')),
      FilledButton(onPressed:busy||balance<=0?null:pay,child:Text(widget.customer?'Record receipt':'Record supplier payment')),
      const Divider(),...entries,
    ]);
  }));
}
