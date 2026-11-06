import 'dart:async';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';

void main() => runApp(const Sample());
class Sample extends StatefulWidget { const Sample({super.key}); @override State<Sample> createState()=>_SampleState(); }
class _SampleState extends State<Sample> {
  final scroll=ScrollController(); bool checked=false; double value=.5;
  final timings=<FrameTiming>[]; late final TimingsCallback callback;
  @override void initState(){super.initState();callback=(batch)=>timings.addAll(batch);if((const bool.fromEnvironment('LIGHTUI_BENCH') || Platform.environment['LIGHTUI_BENCH']=='1')){
    SchedulerBinding.instance.addTimingsCallback(callback);
    WidgetsBinding.instance.addPostFrameCallback((_) async {await Future<void>.delayed(const Duration(seconds:2));await scroll.animateTo(4000,duration:const Duration(seconds:8),curve:Curves.linear);await Future<void>.delayed(const Duration(seconds:1));
      final ms=timings.map((e)=>e.totalSpan.inMicroseconds/1000).toList()..sort();if(ms.isNotEmpty)print('LIGHTUI_FLUTTER_BENCH frames=${ms.length} p95_ms=${ms[((ms.length-1)*.95).round()]} p99_ms=${ms[((ms.length-1)*.99).round()]}');});}}
  @override void dispose(){if((const bool.fromEnvironment('LIGHTUI_BENCH') || Platform.environment['LIGHTUI_BENCH']=='1'))SchedulerBinding.instance.removeTimingsCallback(callback);scroll.dispose();super.dispose();}
  @override Widget build(BuildContext context)=>MaterialApp(title:'Light UI Compare',home:Scaffold(backgroundColor:const Color(0xfff7f7f7),body:Padding(padding:const EdgeInsets.all(16),child:Column(crossAxisAlignment:CrossAxisAlignment.stretch,children:[
    const SizedBox(height:28,child:Text('Light UI core',style:TextStyle(fontSize:16))),const SizedBox(height:12),
    SizedBox(height:44,child:TextButton(onPressed:(){},style:TextButton.styleFrom(backgroundColor:const Color(0xffe4e4e4),foregroundColor:const Color(0xff202020),alignment:Alignment.centerLeft),child:const Text('Action'))),const SizedBox(height:12),
    const SizedBox(height:44,child:TextField(decoration:InputDecoration(hintText:'Native input',border:OutlineInputBorder(),contentPadding:EdgeInsets.symmetric(horizontal:8)))),const SizedBox(height:12),
    SizedBox(height:40,child:Row(children:[Checkbox(value:checked,onChanged:(v)=>setState(()=>checked=v??false)),const Text('Toggle')])),const SizedBox(height:12),
    SizedBox(height:40,child:Row(children:[const Text('Slider'),Expanded(child:Slider(value:value,onChanged:(v)=>setState(()=>value=v)))])),const SizedBox(height:12),
    Expanded(child:ListView.builder(controller:scroll,itemCount:1000,itemExtent:42,itemBuilder:(context,i)=>Padding(padding:const EdgeInsets.only(bottom:2),child:ColoredBox(color:const Color(0xffe4e4e4),child:Align(alignment:Alignment.centerLeft,child:Padding(padding:const EdgeInsets.only(left:8),child:Text('Item ${i+1}',style:const TextStyle(fontSize:16)))))))),
  ]))));
}
