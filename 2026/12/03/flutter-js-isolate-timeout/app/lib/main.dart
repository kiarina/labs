import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';

import 'experiments.dart';
import 'meter.dart';

/// LAB_RUN  "name:engine,name:engine" (engine: flutter_js | qjs), see
///          Experiments.names. Environment, or --dart-define on Android
/// LAB_OUT  where to write the JSON (also printed)
/// LAB_STAY keep the window open afterwards
void main() {
  runApp(const LabApp());
}

class LabApp extends StatefulWidget {
  const LabApp({super.key});

  @override
  State<LabApp> createState() => _LabAppState();
}

class _LabAppState extends State<LabApp> {
  final _meter = Meter();
  final _lines = <String>[];

  @override
  void initState() {
    super.initState();
    _meter.start();
    WidgetsBinding.instance.addPostFrameCallback((_) => _run());
  }

  void _log(String s) {
    // ignore: avoid_print
    print('[lab] $s');
    setState(() {
      _lines.add(s);
      if (_lines.length > 30) _lines.removeAt(0);
    });
  }

  Future<void> _run() async {
    final env = Platform.environment;
    // On Android there is no environment to set: --dart-define=LAB_RUN=...
    const defined = String.fromEnvironment('LAB_RUN');
    final plan = (env['LAB_RUN'] ?? defined)
        .split(',')
        .where((s) => s.isNotEmpty)
        .toList();
    if (plan.isEmpty) {
      _log('set LAB_RUN, e.g. basic:flutter_js,basic:qjs');
      return;
    }
    await Future<void>.delayed(const Duration(seconds: 2)); // let the app settle
    final ex = Experiments(_meter, _log);
    final results = <String, dynamic>{
      'os': '${Platform.operatingSystem} ${Platform.operatingSystemVersion}',
      'dart': Platform.version,
      'release_build': const bool.fromEnvironment('dart.vm.product'),
    };
    for (final item in plan) {
      final parts = item.split(':');
      final name = parts[0];
      final kind = parts.length > 1 ? parts[1] : 'flutter_js';
      _log('start $item');
      final sw = Stopwatch()..start();
      try {
        results[item] = await ex.run(name, kind);
      } catch (e, st) {
        results[item] = {'error': '$e', 'stack': '$st'};
      }
      _log('done $item in ${sw.elapsedMilliseconds} ms');
      // One line per finished item, in case a later one takes the app down.
      // ignore: avoid_print
      print('[lab-result] ${jsonEncode({item: results[item]})}');
    }
    final text = const JsonEncoder.withIndent('  ').convert(results);
    final path = env['LAB_OUT'];
    if (path != null && path.isNotEmpty) File(path).writeAsStringSync(text);
    // ignore: avoid_print
    print(text);
    _log('LAB_DONE');
    if (env['LAB_STAY'] == null && !Platform.isAndroid) exit(0);
  }

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      home: Scaffold(
        body: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // Keeps frames coming, so that a stalled UI isolate shows.
              const SizedBox(
                width: 32,
                height: 32,
                child: CircularProgressIndicator(),
              ),
              const SizedBox(height: 12),
              Expanded(
                child: Text(
                  _lines.join('\n'),
                  style: const TextStyle(fontFamily: 'Menlo', fontSize: 11),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
