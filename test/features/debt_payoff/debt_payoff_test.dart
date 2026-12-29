import 'package:flutter_test/flutter_test.dart';
import 'package:finance_app/features/debt_payoff/debt_payoff.dart';
void main(){
 const calc=DebtPayoffCalculator();
 PayoffDebt card({String id='c',String name='Card',int balance=100000,int? rate=2400,int? min=10000,int? due=10})=>PayoffDebt(id:id,name:name,kind:DebtKind.creditCard,balanceCents:balance,annualRateBps:rate,minimumPaymentCents:min,dueDay:due);
 test('missing rate, minimum and due day are requested',(){final r=calc.calculate(debts:[card(rate:null,min:null,due:null)],monthlyBudgetCents:20000,firstMonth:'2027-01');expect(r.needsInput,isTrue);expect(r.missingRateDebtNames,['Card']);expect(r.missingPaymentDebtNames,['Card']);expect(r.missingDueDayDebtNames,['Card']);});
 test('avalanche targets highest rate; snowball targets smallest balance',(){final r=calc.calculate(debts:[card(id:'low',name:'Low',balance:50000,rate:1200,min:5000),card(id:'high',name:'High',rate:3600,min:5000)],monthlyBudgetCents:30000,firstMonth:'2027-01');expect(r.avalanche!.months.first.lines.singleWhere((x)=>x.debtId=='high').extraPaymentCents,20000);expect(r.avalanche!.months.first.lines.singleWhere((x)=>x.debtId=='high').dueDay,10);expect(r.snowball!.months.first.lines.singleWhere((x)=>x.debtId=='low').extraPaymentCents,20000);expect(r.avalanche!.debtFreeMonth,isNotNull);expect(r.avalanche!.totalPaidCents,150000+r.avalanche!.totalInterestCents);});
 test('shortfall identifies only minimum payments left unpaid and shows allocation',(){
  final r=calc.calculate(debts:[
    card(id:'later',name:'Later due',min:10000,due:20),
    card(id:'earlier',name:'Earlier due',min:12000,due:10),
  ],monthlyBudgetCents:15000,firstMonth:'2027-01');
  final plan=r.avalanche!;
  expect(plan.isFeasible,isFalse);
  expect(plan.minimumTotalCents,22000);
  expect(plan.budgetShortfallCents,7000);
  expect(plan.unmetDebtNames,['Later due']);
  expect(plan.months,hasLength(1));
  expect(plan.months.single.totalPaymentCents,15000);
  final lines=plan.months.single.lines;
  expect(lines.map((x)=>x.debtName).toList(),['Earlier due','Later due']);
  expect(lines[0].requiredPaymentCents,12000);
  expect(lines[0].unpaidRequiredCents,0);
  expect(lines[0].closingBalanceCents,lines[0].openingBalanceCents+lines[0].interestCents-12000);
  expect(lines[1].requiredPaymentCents,10000);
  expect(lines[1].unpaidRequiredCents,7000);
  expect(lines[0].totalPaymentCents,12000);
  expect(lines[1].totalPaymentCents,3000);
  expect(lines[1].closingBalanceCents,lines[1].openingBalanceCents+lines[1].interestCents-3000);
});
test('shortfall allocation uses debt ID as tie-break for equal due days',(){
  final r=calc.calculate(debts:[
    card(id:'b',name:'B',min:10000,due:10),
    card(id:'a',name:'A',min:10000,due:10),
  ],monthlyBudgetCents:10000,firstMonth:'2027-01');
  final lines=r.avalanche!.months.single.lines;
  expect(lines.map((x)=>x.debtId).toList(),['a','b']);
  expect(lines.map((x)=>x.unpaidRequiredCents).toList(),[0,10000]);
  expect(r.avalanche!.unmetDebtNames,['B']);
});
 test('payment equal to interest is rejected as a non-amortising plan',(){final r=calc.calculate(debts:[card(balance:120000,rate:10000,min:10000)],monthlyBudgetCents:10000,firstMonth:'2027-01');final plan=r.avalanche!;expect(plan.isFeasible,isFalse);expect(plan.debtFreeMonth,isNull);expect(plan.months,isEmpty);expect(plan.totalInterestCents,0);expect(plan.warnings.join(),contains('required payment does not exceed'));});
 test('payment below interest is rejected without publishing misleading totals',(){final r=calc.calculate(debts:[card(balance:120000,rate:24000,min:10000)],monthlyBudgetCents:10000,firstMonth:'2027-01');final plan=r.avalanche!;expect(plan.isFeasible,isFalse);expect(plan.debtFreeMonth,isNull);expect(plan.months,isEmpty);expect(plan.totalInterestCents,0);expect(plan.totalPaidCents,0);expect(plan.warnings.join(),contains('No debt balance is decreasing'));});
 test('last partial payment is capped exactly',(){final r=calc.calculate(debts:[card(balance:1000,rate:0,min:300)],monthlyBudgetCents:5000,firstMonth:'2027-01');expect(r.avalanche!.debtFreeMonth,'2027-01');expect(r.avalanche!.months.single.totalPaymentCents,1000);expect(r.avalanche!.totalPaidCents,1000);});
 test('loan instalment remains fixed and no unconfirmed extra is paid',(){const d=PayoffDebt(id:'l',name:'Loan',kind:DebtKind.loan,balanceCents:100000,annualRateBps:1200,fixedPaymentCents:10000,dueDay:10);final r=calc.calculate(debts:[d],monthlyBudgetCents:50000,firstMonth:'2027-01');final x=r.avalanche!.months.first.lines.single;expect(x.requiredPaymentCents,10000);expect(x.extraPaymentCents,0);expect(x.closingBalanceCents,91000);});
 test('confirmed loan extra payment is allocated',(){const d=PayoffDebt(id:'l',name:'Loan',kind:DebtKind.lease,balanceCents:100000,annualRateBps:1200,fixedPaymentCents:10000,dueDay:10,extraPaymentsAllowed:true);final r=calc.calculate(debts:[d],monthlyBudgetCents:50000,firstMonth:'2027-01');expect(r.avalanche!.months.first.lines.single.extraPaymentCents,40000);});
 test('monthly interest uses opening balance and cents',(){final r=calc.calculate(debts:[card(balance:10000,rate:1200,min:1000)],monthlyBudgetCents:1000,firstMonth:'2027-01');expect(r.avalanche!.months.first.totalInterestCents,100);});
 test('half-cent monthly interest rounds up to one cent',(){final r=calc.calculate(debts:[card(balance:1,rate:60000,min:2)],monthlyBudgetCents:2,firstMonth:'2027-01');expect(r.avalanche!.months.first.totalInterestCents,1);expect(r.avalanche!.months.first.totalPaymentCents,2);expect(r.avalanche!.debtFreeMonth,'2027-01');});
 test('zero balance does not require rate or minimum',(){final r=calc.calculate(debts:[card(balance:0,rate:null,min:null)],monthlyBudgetCents:0,firstMonth:'2027-01');expect(r.needsInput,isFalse);expect(r.avalanche!.debtFreeMonth,'2027-01');});
 test('rejects duplicate IDs, negative balances and invalid month',(){expect(()=>calc.calculate(debts:[card(),card()],monthlyBudgetCents:1,firstMonth:'2027-01'),throwsArgumentError);expect(()=>calc.calculate(debts:[card(balance:-1)],monthlyBudgetCents:1,firstMonth:'2027-01'),throwsArgumentError);expect(()=>calc.calculate(debts:[card()],monthlyBudgetCents:1,firstMonth:'2027-13'),throwsArgumentError);});

 test('non-amortising debt is infeasible and withholds misleading totals',(){
  final r=calc.calculate(debts:[card(balance:50000000,rate:2800,min:100000)],monthlyBudgetCents:100000,firstMonth:'2027-01');
  final plan=r.avalanche!;
  expect(plan.isFeasible,isFalse);
  expect(plan.debtFreeMonth,isNull);
  expect(plan.minimumTotalCents,100000);
  expect(plan.budgetShortfallCents,0);
  expect(plan.months,isEmpty);
  expect(plan.totalInterestCents,0);
  expect(plan.totalPaidCents,0);
  expect(plan.warnings.join(' '),contains('No debt balance is decreasing'));
 });
 test('feasible plan reports its actual first-month required minimum total',(){
  final r=calc.calculate(debts:[card(balance:100000,rate:2400,min:10000)],monthlyBudgetCents:10000,firstMonth:'2027-01');
  expect(r.avalanche!.isFeasible,isTrue);
  expect(r.avalanche!.minimumTotalCents,10000);
  expect(r.avalanche!.debtFreeMonth,isNotNull);
 });
}
