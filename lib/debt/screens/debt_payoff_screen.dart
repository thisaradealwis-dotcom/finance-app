import 'package:flutter/material.dart';
import '../../records/models/entry.dart';
import '../debt_payoff/debt_payoff.dart';

/// Receives debt records from its caller; it never queries or writes the database.
class DebtPayoffScreen extends StatefulWidget {
  const DebtPayoffScreen({super.key,required this.debts,required this.onConfirmDebts,this.initialBudgetCents,this.firstMonth});
  final List<PayoffDebt> debts;
  final ValueChanged<List<PayoffDebt>> onConfirmDebts;
  final int? initialBudgetCents;
  final String? firstMonth;
  @override State<DebtPayoffScreen> createState()=>_DebtPayoffScreenState();
}
class _DebtPayoffScreenState extends State<DebtPayoffScreen>{
  late List<PayoffDebt> debts;
  late final TextEditingController budget;
  late final List<TextEditingController> rates,payments,dueDays;
  late final List<bool> extraAllowed;
  late final String firstMonth;
  DebtPayoffResult? result;
  String? error;
  @override void initState(){
    super.initState();
    debts=List.of(widget.debts);
    budget=TextEditingController(text:widget.initialBudgetCents==null?'':formatCents(widget.initialBudgetCents!));
    rates=debts.map((d)=>TextEditingController(text:d.annualRateBps==null?'':(d.annualRateBps!/100).toStringAsFixed(2))).toList();
    payments=debts.map((d)=>TextEditingController(text:d.requiredPaymentCents==null?'':formatCents(d.requiredPaymentCents!))).toList();
    dueDays=debts.map((d)=>TextEditingController(text:d.dueDay?.toString()??'')).toList();
    extraAllowed=debts.map((d)=>d.extraPaymentsAllowed).toList();
    final now=DateTime.now();
    firstMonth=widget.firstMonth??now.year.toString().padLeft(4,'0')+'-'+now.month.toString().padLeft(2,'0');
  }
  @override void dispose(){budget.dispose();for(final c in rates)c.dispose();for(final c in payments)c.dispose();for(final c in dueDays)c.dispose();super.dispose();}

  void calculate(){
    final available=parseCents(budget.text);
    if(available==null){
      setState(() { error='Enter a valid total monthly debt repayment budget.'; result=null; });
      return;
    }
    final confirmed=<PayoffDebt>[];
    for(var i=0;i<debts.length;i++){
      final d=debts[i];
      final rateText=rates[i].text.trim();
      final paymentText=payments[i].text.trim();
      final dueText=dueDays[i].text.trim();

      final rate=rateText.isEmpty?null:double.tryParse(rateText);
      if(rateText.isNotEmpty&&(rate==null||!rate.isFinite||rate<0||rate>1000)){
        setState(() { error='Enter a valid annual interest rate (0–1,000%) for '+d.name+'.'; result=null; });
        return;
      }
      final amount=paymentText.isEmpty?null:parseCents(paymentText);
      if(paymentText.isNotEmpty&&amount==null){
        setState(() { error='Enter a valid required monthly payment for '+d.name+'.'; result=null; });
        return;
      }
      final dueDay=dueText.isEmpty?null:int.tryParse(dueText);
      if(dueText.isNotEmpty&&(dueDay==null||dueDay<1||dueDay>31)){
        setState(() { error='Enter a valid due day from 1 to 31 for '+d.name+'.'; result=null; });
        return;
      }
      confirmed.add(PayoffDebt(
        id:d.id,
        name:d.name,
        kind:d.kind,
        balanceCents:d.balanceCents,
        annualRateBps:rate==null?null:(rate*100).round(),
        minimumPaymentCents:d.kind==DebtKind.creditCard?amount:null,
        fixedPaymentCents:d.kind==DebtKind.creditCard?null:amount,
        dueDay:dueDay,
        extraPaymentsAllowed:d.kind==DebtKind.creditCard?true:extraAllowed[i],
      ));
    }
    try{
      final calculated=const DebtPayoffCalculator().calculate(
        debts:confirmed,
        monthlyBudgetCents:available,
        firstMonth:firstMonth,
      );
      setState(() { result=calculated; error=null; });
      if(!calculated.needsInput){
        widget.onConfirmDebts(List.unmodifiable(confirmed));
      }
    }on ArgumentError catch(e){
      setState(() { error=e.message.toString(); result=null; });
    }
  }

  @override Widget build(BuildContext context)=>Scaffold(
    appBar:AppBar(title:const Text('Debt payoff plan')),
    body:ListView(padding:const EdgeInsets.all(16),children:[
      const Text('Plan your repayments',style:TextStyle(fontSize:23,fontWeight:FontWeight.w800)),
      const SizedBox(height:6),
      const Text('Confirm the interest rate and required payment from each statement or agreement.'),
      const SizedBox(height:16),
      TextField(controller:budget,keyboardType:TextInputType.number,decoration:const InputDecoration(labelText:'Total monthly debt budget (LKR)')),
      const SizedBox(height:16),
      const Text('Your debts',style:TextStyle(fontSize:18,fontWeight:FontWeight.w700)),
      for(var i=0;i<debts.length;i++) Card(margin:const EdgeInsets.only(top:10),child:Padding(padding:const EdgeInsets.all(12),child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
        Text(debts[i].name,style:const TextStyle(fontWeight:FontWeight.w700)),
        Text('Outstanding: LKR '+formatCents(debts[i].balanceCents)),
        TextField(controller:rates[i],keyboardType:const TextInputType.numberWithOptions(decimal:true),decoration:const InputDecoration(labelText:'Annual interest rate (%)')),
        TextField(controller:payments[i],keyboardType:TextInputType.number,decoration:InputDecoration(labelText:debts[i].kind==DebtKind.creditCard?'Statement minimum payment (LKR)':'Contractual monthly instalment (LKR)',helperText:debts[i].kind==DebtKind.creditCard?'Assumed fixed at this amount every month. Actual card minimums are recalculated by the issuer.':null)),
        TextField(controller:dueDays[i],keyboardType:TextInputType.number,decoration:const InputDecoration(labelText:'Payment due day (1–31)')),
        if(debts[i].kind!=DebtKind.creditCard)CheckboxListTile(contentPadding:EdgeInsets.zero,value:extraAllowed[i],onChanged:(v)=>setState(()=>extraAllowed[i]=v??false),title:const Text('I confirmed extra/early payments are allowed without unmodelled fees.'),controlAffinity:ListTileControlAffinity.leading),
      ]))),
      const SizedBox(height:14),
      FilledButton.icon(onPressed:calculate,icon:const Icon(Icons.calculate_outlined),label:const Text('Calculate both plans')),
      if(error!=null)Padding(padding:const EdgeInsets.only(top:12),child:_Notice(error!)),
      if(result!=null)...[
        const SizedBox(height:16),
        if(result!.needsInput)_Notice('Missing rates: '+result!.missingRateDebtNames.join(', ')+'; missing payments: '+result!.missingPaymentDebtNames.join(', ')+'; missing due days: '+result!.missingDueDayDebtNames.join(', '))
        else ...[
          _PlanCard(title:'Highest interest first',plan:result!.avalanche!),
          const SizedBox(height:12),
          _PlanCard(title:'Smallest balance first',plan:result!.snowball!),
        ],
      ],
      const SizedBox(height:20),
      const Text('Estimate method: opening monthly balance × annual rate ÷ 12, rounded to cents. For credit cards, the statement minimum you enter is held fixed for every projected month; actual bank minimums are recalculated each statement and may change, so recheck them monthly. Actual lender calculations may also use daily balances, fees and billing-cycle rules. Confirm loan/lease early-settlement terms before paying extra.',style:TextStyle(fontSize:12)),
    ]),
  );
}

class _PlanCard extends StatelessWidget{
  const _PlanCard({required this.title,required this.plan});
  final String title;
  final DebtPayoffPlan plan;
  @override Widget build(BuildContext context){
    if(!plan.isFeasible){
      if(plan.budgetShortfallCents==0)return Card(color:Theme.of(context).colorScheme.errorContainer,child:Padding(padding:const EdgeInsets.all(14),child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
        Text(title+' has no feasible debt-free result',style:const TextStyle(fontWeight:FontWeight.w800)),
        Text('Required minimums/instalments in the first month: LKR '+formatCents(plan.minimumTotalCents)),
        const SizedBox(height:8),
        const Text('The current payments and budget do not reduce the outstanding debt, or the projection does not reach a debt-free result within 50 years. Aggregate interest and total-payment figures are withheld.'),
        for(final warning in plan.warnings)Padding(padding:const EdgeInsets.only(top:6),child:Text('Warning: '+warning)),
      ])));
      return Card(color:Theme.of(context).colorScheme.errorContainer,child:Padding(padding:const EdgeInsets.all(14),child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
        Text(title+' is not feasible',style:const TextStyle(fontWeight:FontWeight.w800)),
        Text('Required minimums/instalments: LKR '+formatCents(plan.minimumTotalCents)),
        Text('Monthly shortfall: LKR '+formatCents(plan.budgetShortfallCents)),
        const SizedBox(height:8),
        const Text('Available budget is allocated to minimum payments by earliest due day, then debt ID. This is an illustrative allocation, not a lender instruction.'),
        for(final line in plan.months.isEmpty?const <DebtPaymentLine>[]:plan.months.last.lines)
          Padding(padding:const EdgeInsets.only(top:8),child:Text(line.debtName+': required LKR '+formatCents(line.requiredPaymentCents)+', allocated LKR '+formatCents(line.requiredPaymentCents-line.unpaidRequiredCents)+', unpaid LKR '+formatCents(line.unpaidRequiredCents))),
        Text('Unpaid minimums: '+(plan.unmetDebtNames.isEmpty?'None':' '+plan.unmetDebtNames.join(', '))),
      ])));
    }
    return Card(child:Padding(padding:const EdgeInsets.all(14),child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
      Text(title,style:const TextStyle(fontSize:17,fontWeight:FontWeight.w800)),
      Text('Debt-free month: '+(plan.debtFreeMonth??'Not reached within 50 years')),
      Text('Estimated interest: LKR '+formatCents(plan.totalInterestCents)),
      Text('Total paid: LKR '+formatCents(plan.totalPaidCents)),
      for(final w in plan.warnings)Padding(padding:const EdgeInsets.only(top:6),child:Text('Warning: '+w,style:TextStyle(color:Theme.of(context).colorScheme.error))),
      const Divider(height:22),
      for(final month in plan.months)ExpansionTile(tilePadding:EdgeInsets.zero,title:Text(month.month),subtitle:Text('Pay LKR '+formatCents(month.totalPaymentCents)+' • Interest LKR '+formatCents(month.totalInterestCents)),children:[
        for(final line in month.lines)ListTile(dense:true,title:Text(line.debtName),subtitle:Text('Required LKR '+formatCents(line.requiredPaymentCents)+' + extra LKR '+formatCents(line.extraPaymentCents)+' • Due day '+line.dueDay.toString()+' • Interest LKR '+formatCents(line.interestCents)),trailing:Text('Left\nLKR '+formatCents(line.closingBalanceCents),textAlign:TextAlign.end)),
      ]),
    ])));
  }
}
class _Notice extends StatelessWidget{
  const _Notice(this.message);
  final String message;
  @override Widget build(BuildContext context)=>Card(color:Theme.of(context).colorScheme.errorContainer,child:Padding(padding:const EdgeInsets.all(14),child:Text(message)));
}
