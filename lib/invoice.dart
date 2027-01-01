import 'dart:io';
import 'package:pdf/widgets.dart' as pw;
import 'package:share_plus/share_plus.dart';
import 'package:sqflite/sqflite.dart';
import 'package:path/path.dart' as p;
import 'ledger.dart';

Future<void> shareInvoice(Database db,int id) async {
  final doc=(await db.query('documents',where:'id=? AND kind=?',whereArgs:[id,'sale'])).single;
  if((await db.query('trade_reversals',where:'original_id=?',whereArgs:[id])).isNotEmpty)throw StateError('This sale was reversed. An active invoice cannot be shared.');
  final company=await db.query('company',where:'id=1');
  final party=doc['party_id']==null?<Map<String,Object?>>[]:await db.query('parties',where:'id=?',whereArgs:[doc['party_id']]);
  final lines=await db.rawQuery('SELECT l.*, p.name, p.sku FROM document_lines l JOIN products p ON p.id=l.product_id WHERE l.document_id=? ORDER BY l.id',[id]);
  final pdf=pw.Document();
  pdf.addPage(pw.MultiPage(build:(_)=>[
    pw.Text(company.isEmpty?'NexaLedger':company.first['name'].toString(),style:pw.TextStyle(fontSize:22,fontWeight:pw.FontWeight.bold)),
    pw.Text('Sales invoice #$id',style:const pw.TextStyle(fontSize:18)),
    pw.Text('Date (UTC): ${doc['created']}'),
    pw.Text('Customer: ${party.isEmpty?'Cash customer':party.first['name']}'),
    pw.Text(doc['credit']==1?'Credit sale':'Cash sale'),
    pw.SizedBox(height:16),
    pw.TableHelper.fromTextArray(headers:['SKU / Product','Qty','Unit price','Amount'],data:lines.map((r)=>['${r['sku']} / ${r['name']}',r['qty'].toString(),money(r['unit_price'] as int),money((r['qty'] as int)*(r['unit_price'] as int))]).toList()),
    pw.SizedBox(height:16),
    pw.Align(alignment:pw.Alignment.centerRight,child:pw.Text('Total: ${money(doc['total'] as int)}',style:pw.TextStyle(fontWeight:pw.FontWeight.bold,fontSize:16))),
    pw.SizedBox(height:12),
    pw.Text('Development preview. Not an SST tax invoice or validated MyInvois e-Invoice.'),
  ]));
  final dir=await Directory.systemTemp.createTemp('nexaledger-invoice-');
  final file=File(p.join(dir.path,'invoice-$id.pdf'));
  await file.writeAsBytes(await pdf.save(),flush:true);
  await Share.shareXFiles([XFile(file.path)],subject:'NexaLedger invoice #$id');
}
