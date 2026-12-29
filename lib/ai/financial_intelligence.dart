import '../due.dart';
import '../entry.dart';
class FinancialInsight {
 const FinancialInsight({required this.id,required this.title,required this.message,required this.severity,required this.confidence,required this.evidence});
 final String id,title,message,severity; final double confidence; final Map<String,int> evidence;
}
class FinancialSnapshot {
 const FinancialSnapshot({required this.incomeCents,required this.expenseCents,required this.netCents,required this.savingsRate,required this.monthsWithData,required this.largestCategory,required this.largestCategoryCents,required this.upcomingDuesCents,required this.overdueDuesCents,required this.outstandingDebtCents,required this.accountsMissingInterestRate,required this.insights});
 final int incomeCents,expenseCents,netCents,monthsWithData,largestCategoryCents,upcomingDuesCents,overdueDuesCents,outstandingDebtCents,accountsMissingInterestRate;
 final double? savingsRate; final String? largestCategory; final List<FinancialInsight> insights;
}
class FinancialIntelligenceEngine {
 const FinancialIntelligenceEngine();
 FinancialSnapshot analyse({required List<Entry> entries,required List<Due> dues,required List<Map<String,Object?>> accounts,required DateTime asOf}) {
  final active=entries.where((e)=>!e.deleted).toList(); var income=0,expenses=0; final cats=<String,int>{}; final months=<String>{};
  for(final e in active){months.add(e.date.substring(0,7));if(e.isIncome){income+=e.amountCents;}else{expenses+=e.amountCents;cats[e.category]=(cats[e.category]??0)+e.amountCents;}}
  final ranked=cats.entries.toList()..sort((a,b)=>b.value.compareTo(a.value)); final net=income-expenses;
  final unpaid=dues.where((d)=>!d.deleted&&!d.paid);
  final upcoming=unpaid.where((d)=>d.daysLeft(asOf)>=0&&d.daysLeft(asOf)<=30).fold<int>(0,(s,d)=>s+d.amountCents);
  final overdue=unpaid.where((d)=>d.daysLeft(asOf)<0).fold<int>(0,(s,d)=>s+d.amountCents);
  final ac=accounts.where((a)=>a['active']==1).toList();
  final debt=ac.fold<int>(0,(s,a)=>s+((a['outstanding_cents'] as num?)?.toInt()??0));
  final missing=ac.where((a)=>a['outstanding_cents']!=0&&a['interest_rate_bps']==null).length;
  final insights=<FinancialInsight>[];
  if(active.isEmpty){insights.add(const FinancialInsight(id:'no-ledger-data',title:'Start with your records',message:'Add or import transactions before drawing conclusions.',severity:'info',confidence:1,evidence:{}));}
  else {
   if(net<0)insights.add(FinancialInsight(id:'negative-cash-flow',title:'Recorded spending exceeds income',message:'Recorded expenses exceed recorded income. Check missing income and large expenses.',severity:'high',confidence:1,evidence:{'income_cents':income,'expense_cents':expenses,'net_cents':net}));
   else if(income>0)insights.add(FinancialInsight(id:'positive-cash-flow',title:'Recorded cash flow is positive',message:'Recorded income exceeds expenses. Reserve upcoming commitments before treating the surplus as savings.',severity:'info',confidence:1,evidence:{'income_cents':income,'expense_cents':expenses,'net_cents':net}));
   if(ranked.isNotEmpty)insights.add(FinancialInsight(id:'largest-expense-category',title:'Largest recorded expense category',message:'${ranked.first.key} is the largest category. Review it; this does not mean the spending is unnecessary.',severity:'info',confidence:1,evidence:{'category_expense_cents':ranked.first.value}));
   if(months.length<3)insights.add(FinancialInsight(id:'limited-history',title:'More history will improve analysis',message:'Fewer than three months contain transactions. Trend and recurrence estimates are not reliable yet.',severity:'warning',confidence:1,evidence:{'months_with_data':months.length}));
  }
  if(overdue>0)insights.add(FinancialInsight(id:'overdue-commitments',title:'Overdue commitments recorded',message:'Review overdue bills and confirm whether they remain outstanding.',severity:'high',confidence:1,evidence:{'overdue_amount_cents':overdue}));
  if(upcoming>0)insights.add(FinancialInsight(id:'upcoming-commitments',title:'Payments due within 30 days',message:'Plan for these commitments before allocating money elsewhere.',severity:'warning',confidence:1,evidence:{'upcoming_due_cents':upcoming}));
  if(debt>0&&missing>0)insights.add(FinancialInsight(id:'missing-interest-rates',title:'Debt information is incomplete',message:'Add confirmed interest rates before comparing repayment strategies. No rate has been assumed.',severity:'warning',confidence:1,evidence:{'accounts_missing_interest_rate':missing}));
  return FinancialSnapshot(incomeCents:income,expenseCents:expenses,netCents:net,savingsRate:income==0?null:net/income,monthsWithData:months.length,largestCategory:ranked.isEmpty?null:ranked.first.key,largestCategoryCents:ranked.isEmpty?0:ranked.first.value,upcomingDuesCents:upcoming,overdueDuesCents:overdue,outstandingDebtCents:debt,accountsMissingInterestRate:missing,insights:List.unmodifiable(insights));
 }
}