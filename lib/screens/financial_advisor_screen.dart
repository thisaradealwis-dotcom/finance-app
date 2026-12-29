import 'package:flutter/material.dart';
import '../due.dart'; import '../entry.dart'; import '../store.dart'; import '../ai/financial_intelligence.dart';
class FinancialAdvisorScreen extends StatelessWidget {
 const FinancialAdvisorScreen({super.key,required this.store}); final Store store;
 Future<FinancialSnapshot> _load() async {final d=await Future.wait([store.all(),store.unpaidDues(),store.financialAccounts()]);return const FinancialIntelligenceEngine().analyse(entries:d[0] as List<Entry>,dues:d[1] as List<Due>,accounts:d[2] as List<Map<String,Object?>>,asOf:DateTime.now());}
 String money(int c)=>'LKR ${formatCents(c)}';
 @override Widget build(BuildContext context)=>Scaffold(appBar:AppBar(title:const Text('AI Financial Advisor')),body:FutureBuilder<FinancialSnapshot>(future:_load(),builder:(context,s){if(s.connectionState==ConnectionState.waiting)return const Center(child:CircularProgressIndicator());if(s.hasError)return const Center(child:Text('Financial analysis is temporarily unavailable.'));final v=s.data!;return ListView(padding:const EdgeInsets.all(16),children:[
 Card(color:Theme.of(context).colorScheme.primaryContainer,child:const Padding(padding:EdgeInsets.all(16),child:Text('Private, on-device financial insights. This version uses transparent financial rules. Gemini Nano or another local language model is an optional device-specific explanation layer. No cloud AI is used.'))),
 const SizedBox(height:12),const Text('Recorded financial position',style:TextStyle(fontSize:17,fontWeight:FontWeight.bold)),
 metric('Income',money(v.incomeCents)),metric('Expenses',money(v.expenseCents)),metric('Net cash flow',money(v.netCents)),metric('Savings rate',v.savingsRate==null?'Unavailable':'${(v.savingsRate!*100).toStringAsFixed(1)}%'),metric('Recorded debt',money(v.outstandingDebtCents)),metric('Overdue commitments',money(v.overdueDuesCents)),metric('Due within 30 days',money(v.upcomingDuesCents)),
 const SizedBox(height:16),const Text('Insights',style:TextStyle(fontSize:17,fontWeight:FontWeight.bold)),
 for(final i in v.insights)Card(child:Padding(padding:const EdgeInsets.all(14),child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[Text(i.title,style:const TextStyle(fontWeight:FontWeight.bold)),const SizedBox(height:6),Text(i.message),if(i.evidence.isNotEmpty)Text('Evidence: ${i.evidence.entries.map((e)=>'${e.key}: ${e.value}').join(' · ')}',style:Theme.of(context).textTheme.bodySmall),Text('Confidence ${(i.confidence*100).toStringAsFixed(0)}%',style:Theme.of(context).textTheme.labelSmall)]))),
 Text('Based only on saved records; excludes deleted transactions. Not a verified bank balance or full net-worth calculation.',style:Theme.of(context).textTheme.bodySmall)
]);}));
 Widget metric(String l,String v)=>Card(child:ListTile(dense:true,title:Text(l),trailing:Text(v,style:const TextStyle(fontWeight:FontWeight.bold))));
}