import 'dart:math' as math;
enum DebtKind { creditCard, loan, lease }
enum PayoffStrategy { highestInterestFirst, smallestBalanceFirst }

class PayoffDebt {
  const PayoffDebt({required this.id,required this.name,required this.kind,required this.balanceCents,this.annualRateBps,this.minimumPaymentCents,this.fixedPaymentCents,this.dueDay,this.extraPaymentsAllowed=false});
  final String id,name;
  final DebtKind kind;
  final int balanceCents;
  final int? annualRateBps,minimumPaymentCents,fixedPaymentCents,dueDay;
  final bool extraPaymentsAllowed;
  int? get requiredPaymentCents=>kind==DebtKind.creditCard?minimumPaymentCents:fixedPaymentCents;
}
class DebtPaymentLine {
  const DebtPaymentLine({required this.debtId,required this.debtName,required this.dueDay,required this.openingBalanceCents,required this.interestCents,required this.requiredPaymentCents,required this.extraPaymentCents,required this.closingBalanceCents,this.unpaidRequiredCents=0});
  final String debtId,debtName;
  final int dueDay;
  final int openingBalanceCents,interestCents,requiredPaymentCents,extraPaymentCents,closingBalanceCents,unpaidRequiredCents;
  /// Amount actually allocated, excluding any unpaid required amount.
  int get totalPaymentCents=>requiredPaymentCents-unpaidRequiredCents+extraPaymentCents;
}
class DebtPayoffMonth {
  const DebtPayoffMonth({required this.month,required this.lines,required this.totalInterestCents,required this.totalPaymentCents});
  final String month;
  final List<DebtPaymentLine> lines;
  final int totalInterestCents,totalPaymentCents;
}
class DebtPayoffPlan {
  const DebtPayoffPlan({required this.strategy,required this.months,required this.totalInterestCents,required this.totalPaidCents,required this.debtFreeMonth,required this.isFeasible,required this.minimumTotalCents,required this.budgetShortfallCents,required this.unmetDebtNames,required this.warnings});
  final PayoffStrategy strategy;
  final List<DebtPayoffMonth> months;
  final int totalInterestCents,totalPaidCents;
  final String? debtFreeMonth;
  final bool isFeasible;
  final int minimumTotalCents,budgetShortfallCents;
  final List<String> unmetDebtNames,warnings;
}
class DebtPayoffResult {
  const DebtPayoffResult({required this.missingRateDebtNames,required this.missingPaymentDebtNames,required this.missingDueDayDebtNames,required this.avalanche,required this.snowball});
  final List<String> missingRateDebtNames,missingPaymentDebtNames,missingDueDayDebtNames;
  final DebtPayoffPlan? avalanche,snowball;
  bool get needsInput=>missingRateDebtNames.isNotEmpty||missingPaymentDebtNames.isNotEmpty||missingDueDayDebtNames.isNotEmpty;
}
class DebtPayoffCalculator {
  const DebtPayoffCalculator();
  static const maxMonths=600;
  DebtPayoffResult calculate({required List<PayoffDebt> debts,required int monthlyBudgetCents,required String firstMonth}) {
    _validateMonth(firstMonth);
    if(monthlyBudgetCents<0) throw ArgumentError('Budget cannot be negative');
    final ids=<String>{};
    for(final d in debts){
      if(d.id.trim().isEmpty||!ids.add(d.id)) throw ArgumentError('Debt IDs must be non-empty and unique');
      if(d.name.trim().isEmpty||d.balanceCents<0) throw ArgumentError('Debt names and non-negative balances are required');
      if(d.annualRateBps!=null&&(d.annualRateBps!<0||d.annualRateBps!>100000)) throw ArgumentError('Annual rate must be between 0% and 1,000%');
      if(d.requiredPaymentCents!=null&&d.requiredPaymentCents!<0) throw ArgumentError('Required payment cannot be negative');
      if(d.dueDay!=null&&(d.dueDay!<1||d.dueDay!>31)) throw ArgumentError('Due day must be between 1 and 31');
      if((d.kind==DebtKind.creditCard&&d.fixedPaymentCents!=null)||(d.kind!=DebtKind.creditCard&&d.minimumPaymentCents!=null)) throw ArgumentError('Payment field does not match debt type');
    }
    final rates=debts.where((d)=>d.balanceCents>0&&d.annualRateBps==null).map((d)=>d.name).toList();
    final payments=debts.where((d)=>d.balanceCents>0&&d.requiredPaymentCents==null).map((d)=>d.name).toList();
    final dueDays=debts.where((d)=>d.balanceCents>0&&d.dueDay==null).map((d)=>d.name).toList();
    if(rates.isNotEmpty||payments.isNotEmpty||dueDays.isNotEmpty) return DebtPayoffResult(missingRateDebtNames:rates,missingPaymentDebtNames:payments,missingDueDayDebtNames:dueDays,avalanche:null,snowball:null);
    return DebtPayoffResult(missingRateDebtNames:const [],missingPaymentDebtNames:const [],missingDueDayDebtNames:const [],
      avalanche:_simulate(debts,monthlyBudgetCents,firstMonth,PayoffStrategy.highestInterestFirst),
      snowball:_simulate(debts,monthlyBudgetCents,firstMonth,PayoffStrategy.smallestBalanceFirst));
  }
  DebtPayoffPlan _simulate(List<PayoffDebt> debts,int budget,String firstMonth,PayoffStrategy strategy){
    final balances={for(final d in debts)d.id:d.balanceCents};
    final months=<DebtPayoffMonth>[];
    final warnings=<String>{};
    var totalInterest=0,totalPaid=0;
    var firstMinimumTotal=0;
    String? free=debts.every((d)=>d.balanceCents==0)?firstMonth:null;
    for(var index=0;index<maxMonths&&free==null;index++){
      final active=debts.where((d)=>balances[d.id]!>0).toList();
      if(active.isEmpty){free=_addMonths(firstMonth,index);break;}
      final interest=<String,int>{},due=<String,int>{},required=<String,int>{};
      var minimumTotal=0;
      for(final d in active){
        final charge=_interest(balances[d.id]!,d.annualRateBps!);
        final amountDue=balances[d.id]!+charge;
        final minimum=math.min(amountDue,d.requiredPaymentCents!);
        interest[d.id]=charge;due[d.id]=amountDue;required[d.id]=minimum;minimumTotal+=minimum;
        if(minimum<=charge&&amountDue>0) warnings.add(d.name+': required payment does not exceed estimated monthly interest; balance may not reduce.');
      }
      if(index==0) firstMinimumTotal=minimumTotal;
      if(budget<minimumTotal){
        // Deterministic shortfall policy: apply the available budget to minimums
        // in due-day order, then debt ID. This identifies exactly which minimums
        // remain unpaid; it does not claim this is the lender's preferred order.
        final byDueDay=[...active]..sort((a,b){
          final c=a.dueDay!.compareTo(b.dueDay!);
          return c!=0?c:a.id.compareTo(b.id);
        });
        var remainingBudget=budget,monthInterest=0,monthPaid=0;
        final shortfallLines=<DebtPaymentLine>[];
        final unmet=<String>[];
        for(final d in byDueDay){
          final requiredAmount=required[d.id]!;
          final paidAmount=math.min(requiredAmount,remainingBudget);
          remainingBudget-=paidAmount;
          final unpaid=requiredAmount-paidAmount;
          if(unpaid>0)unmet.add(d.name);
          final charge=interest[d.id]!;
          monthInterest+=charge;monthPaid+=paidAmount;
          shortfallLines.add(DebtPaymentLine(
            debtId:d.id,debtName:d.name,dueDay:d.dueDay!,
            openingBalanceCents:balances[d.id]!,interestCents:charge,
            requiredPaymentCents:requiredAmount,extraPaymentCents:0,
            closingBalanceCents:due[d.id]!-paidAmount,
            unpaidRequiredCents:unpaid,
          ));
        }
        final shortfallMonth=DebtPayoffMonth(
          month:_addMonths(firstMonth,index),lines:shortfallLines,
          totalInterestCents:monthInterest,totalPaymentCents:monthPaid,
        );
        return DebtPayoffPlan(strategy:strategy,months:[...months,shortfallMonth],
          totalInterestCents:totalInterest+monthInterest,
          totalPaidCents:totalPaid+monthPaid,debtFreeMonth:null,
          isFeasible:false,minimumTotalCents:minimumTotal,
          budgetShortfallCents:minimumTotal-budget,
          unmetDebtNames:unmet,warnings:warnings.toList());
      }
      final paid={for(final d in active)d.id:required[d.id]!};
      var extraBudget=budget-minimumTotal;
      final targets=[...active]..sort((a,b){
        if(strategy==PayoffStrategy.highestInterestFirst){final c=b.annualRateBps!.compareTo(a.annualRateBps!);if(c!=0)return c;}
        else {final c=balances[a.id]!.compareTo(balances[b.id]!);if(c!=0)return c;}
        return a.id.compareTo(b.id);
      });
      for(final d in targets){
        if(extraBudget==0)break;
        if(d.kind!=DebtKind.creditCard&&!d.extraPaymentsAllowed)continue;
        final remaining=due[d.id]!-paid[d.id]!;
        if(remaining<=0)continue;
        final extra=math.min(extraBudget,remaining);paid[d.id]=paid[d.id]!+extra;extraBudget-=extra;
      }
      final lines=<DebtPaymentLine>[];
      var monthInterest=0,monthPaid=0;
      for(final d in active){
        final opening=balances[d.id]!,charge=interest[d.id]!,payment=paid[d.id]!;
        final closing=due[d.id]!-payment;balances[d.id]=closing;
        lines.add(DebtPaymentLine(debtId:d.id,debtName:d.name,dueDay:d.dueDay!,openingBalanceCents:opening,interestCents:charge,requiredPaymentCents:required[d.id]!,extraPaymentCents:payment-required[d.id]!,closingBalanceCents:closing));
        monthInterest+=charge;monthPaid+=payment;
      }
      totalInterest+=monthInterest;totalPaid+=monthPaid;
      months.add(DebtPayoffMonth(month:_addMonths(firstMonth,index),lines:lines,totalInterestCents:monthInterest,totalPaymentCents:monthPaid));
      if(balances.values.every((v)=>v==0)){
        free=_addMonths(firstMonth,index);
      } else if(lines.every((line)=>line.closingBalanceCents>=line.openingBalanceCents)) {
        warnings.add('No debt balance is decreasing with the current required payments and budget. A debt-free plan cannot be calculated.');
        break;
      }
    }
    if(free==null){
      warnings.add('A debt-free date was not reached within the 50-year projection. Aggregate payoff totals are withheld because the plan is not feasible.');
      return DebtPayoffPlan(strategy:strategy,months:const [],totalInterestCents:0,totalPaidCents:0,debtFreeMonth:null,isFeasible:false,minimumTotalCents:firstMinimumTotal,budgetShortfallCents:0,unmetDebtNames:const [],warnings:warnings.toList());
    }
    return DebtPayoffPlan(strategy:strategy,months:months,totalInterestCents:totalInterest,totalPaidCents:totalPaid,debtFreeMonth:free,isFeasible:true,minimumTotalCents:firstMinimumTotal,budgetShortfallCents:0,unmetDebtNames:const [],warnings:warnings.toList());
  }
  /// Opening balance × annual rate ÷ 12; rounded half-up to cents.
  int _interest(int balance,int bps)=>(balance*bps+60000)~/120000;
  static void _validateMonth(String v){if(!RegExp(r'^\d{4}-(0[1-9]|1[0-2])$').hasMatch(v))throw ArgumentError.value(v,'firstMonth','Expected YYYY-MM');}
  static String _addMonths(String m,int offset){final p=m.split('-').map(int.parse).toList();final d=DateTime(p[0],p[1]+offset);return d.year.toString().padLeft(4,'0')+'-'+d.month.toString().padLeft(2,'0');}
}
