import 'dart:convert';
import 'package:flutter/services.dart';
import 'financial_intelligence.dart';

class GeminiNanoService {
 static const _channel=MethodChannel('finance/geminiNano');
 Future<String> status() async {
  try { final r=await _channel.invokeMapMethod<String,Object?>('status'); return r?['status'] as String? ?? 'unavailable'; }
  on PlatformException { return 'unavailable'; }
 }
 Future<String> download() async { try { final r=await _channel.invokeMapMethod<String,Object?>('download'); return r?['status'] as String? ?? 'failed'; } on PlatformException { return 'failed'; } }
 Future<String?> explain(List<FinancialInsight> insights) async {
  final safe=insights.map((i)=>{'id':i.id,'title':i.title,'message':i.message,'severity':i.severity,'evidence':i.evidence}).toList();
  final prompt='You are a cautious personal finance explainer. Explain only these pre-calculated observations in simple English. Do not recalculate amounts, invent facts, assume missing data, recommend a payment amount, or claim to be a licensed adviser. State that figures reflect recorded data only. Context JSON: ${jsonEncode(safe)}';
  try {
   final r=await _channel.invokeMapMethod<String,Object?>('explain',{'prompt':prompt});
   if(r?['status']!='success') return null;
   return r?['text'] as String?;
  } on PlatformException { return null; }
 }
}
