import 'package:flutter/material.dart';
import '../due.dart'; import '../entry.dart'; import '../store.dart';
import '../ai/financial_intelligence.dart'; import '../ai/gemini_nano_service.dart';

class FinancialAdvisorScreen extends StatefulWidget {
 const FinancialAdvisorScreen({super.key,required this.store}); final Store store;
 @override State<FinancialAdvisorScreen> createState()=>_FinancialAdvisorScreenState();
}
class _FinancialAdvisorScreenState extends State<FinancialAdvisorScreen> {
 late Future<FinancialSnapshot> _data;
 late Future<String> _modelStatus;
 String? _explanation; bool _explaining=false; bool _downloading=false;
 final _nano=GeminiNanoService();
 @override void initState(){super.initState();_refresh();}
 void _refresh(){_data=_load();_modelStatus=_nano.status();}
 Future<FinancialSnapshot> _load() async {
  final d=await Future.wait([widget.store.all(),widget.store.unpaidDues(),widget.store.financialAccounts()]);
  return const FinancialIntelligenceEngine().analyse(entries:d[0] as List<Entry>,dues:d[1] as List<Due>,accounts:d[2] as List<Map<String,Object?>>,asOf:DateTime.now());
 }
 String _money(int c)=>'LKR ${formatCents(c)}';
 Future<void> _download() async { setState(()=>_downloading=true); final result=await _nano.download(); if(!mounted)return; setState(()=>{_downloading=false,_modelStatus=Future.value(result=='available'?'available':'unavailable')}); }
 Future<void> _explain(List<FinancialInsight> insights) async {
  setState(()=>_explaining=true);
  final text=await _nano.explain(insights);
  if(!mounted)return;
  setState(()=>{_explaining=false,_explanation=text??'Gemini Nano could not generate an explanation. The verified financial analysis remains available above.'});
 }
 @override Widget build(BuildContext context)=>Scaffold(appBar:AppBar(title:const Text('AI Financial Advisor')),body:FutureBuilder<FinancialSnapshot>(future:_data,builder:(context,s){
  if(s.connectionState==ConnectionState.waiting)return const Center(child:CircularProgressIndicator());
  if(s.hasError)return const Center(child:Text('Financial analysis is temporarily unavailable.'));
  final v=s.data!;
  return ListView(padding:const EdgeInsets.all(16),children:[
   Card(color:Theme.of(context).colorScheme.primaryContainer,child:const Padding(padding:EdgeInsets.all(16),child:Text('Private, on-device financial insights. Verified figures are calculated locally. A supported device may use Gemini Nano only to explain those findings. No cloud AI is used.'))),
   FutureBuilder<String>(future:_modelStatus,builder:(context,m){
    final status=m.data??'checking';
    final label=status=='available'?'Gemini Nano available on this device':status=='unsupported_android_version'?'Gemini Nano unavailable on this Android version':status=='downloadable'?'Gemini Nano is supported but needs its model downloaded':'Gemini Nano unavailable; built-in advisor active';
    return Column(children:[Card(child:ListTile(leading:const Icon(Icons.memory),title:const Text('On-device language model'),subtitle:Text(label))),if(status=='downloadable')Padding(padding:const EdgeInsets.only(bottom:8),child:OutlinedButton.icon(onPressed:_downloading?null:_download,icon:const Icon(Icons.download),label:Text(_downloading?'Downloading model…':'Download Gemini Nano on this device')))]);
   }),
   const SizedBox(height:12),const Text('Recorded financial position',style:TextStyle(fontSize:17,fontWeight:FontWeight.bold)),
   metric('Income',_money(v.incomeCents)),metric('Expenses',_money(v.expenseCents)),metric('Net cash flow',_money(v.netCents)),
   metric('Savings rate',v.savingsRate==null?'Unavailable':'${(v.savingsRate!*100).toStringAsFixed(1)}%'),
   metric('Recorded debt',_money(v.outstandingDebtCents)),metric('Overdue commitments',_money(v.overdueDuesCents)),metric('Due within 30 days',_money(v.upcomingDuesCents)),
   const SizedBox(height:16),const Text('Evidence-backed insights',style:TextStyle(fontSize:17,fontWeight:FontWeight.bold)),
   for(final i in v.insights)Card(child:Padding(padding:const EdgeInsets.all(14),child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
    Text(i.title,style:const TextStyle(fontWeight:FontWeight.bold)),const SizedBox(height:6),Text(i.message),
    if(i.evidence.isNotEmpty)Text('Evidence: ${i.evidence.entries.map((e)=>'${e.key}: ${e.value}').join(' · ')}',style:Theme.of(context).textTheme.bodySmall),
    Text('Confidence ${(i.confidence*100).toStringAsFixed(0)}%',style:Theme.of(context).textTheme.labelSmall)
   ]))),
   FutureBuilder<String>(future:_modelStatus,builder:(context,m)=>m.data=='available'?FilledButton.icon(onPressed:_explaining?null:()=>_explain(v.insights),icon:const Icon(Icons.auto_awesome),label:Text(_explaining?'Generating…':'Explain insights with Gemini Nano')):const SizedBox.shrink()),
   if(_explanation!=null)Card(child:Padding(padding:const EdgeInsets.all(14),child:Text(_explanation!))),
   Text('Coverage: ${v.monthsWithData} months contain records. This excludes deleted transactions and reflects only information entered or imported. Not a verified bank balance or full net-worth calculation.',style:Theme.of(context).textTheme.bodySmall)
  ]);
 }));
 Widget metric(String l,String v)=>Card(child:ListTile(dense:true,title:Text(l),trailing:Text(v,style:const TextStyle(fontWeight:FontWeight.bold))));
}
