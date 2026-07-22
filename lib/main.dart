import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:powersync/powersync.dart' as ps;

/// Minimal repro: package:powersync (Dart) + powersync-kotlin in the same
/// Android process.
///
/// Sequence (runs automatically on launch):
///  1. Open a Dart PowerSyncDatabase and use it — works.
///  2. Construct a Kotlin PowerSyncDatabase over a MethodChannel — works.
///  3. Use the Dart PowerSyncDatabase again — native SIGSEGV (or, on some
///     runs, SqliteException "SQL logic error" first, then SIGSEGV in the
///     teardown steps below).
const _channel = MethodChannel('repro');

final schema = ps.Schema([
  ps.Table('customers', [ps.Column.text('name')]),
]);

void main() => runApp(const ReproApp());

class ReproApp extends StatelessWidget {
  const ReproApp({super.key});

  @override
  Widget build(BuildContext context) => const MaterialApp(home: ReproScreen());
}

class ReproScreen extends StatefulWidget {
  const ReproScreen({super.key});

  @override
  State<ReproScreen> createState() => _ReproScreenState();
}

class _ReproScreenState extends State<ReproScreen> {
  final _lines = <String>[];

  @override
  void initState() {
    super.initState();
    _run();
  }

  void _log(String line) {
    debugPrint('REPRO: $line');
    if (mounted) setState(() => _lines.add(line));
  }

  Future<void> _attempt(String label, Future<Object?> Function() fn) async {
    try {
      await fn();
      _log('   $label: OK');
    } catch (e) {
      _log('   $label: $e');
    }
  }

  Future<void> _run() async {
    final dir = await getApplicationSupportDirectory();

    _log('1. Opening Dart PowerSyncDatabase…');
    final db = ps.PowerSyncDatabase(
      schema: schema,
      path: p.join(dir.path, 'dart.db'),
    );
    await db.initialize();
    final version = await db.get('SELECT powersync_rs_version() AS v');
    _log('   Dart PowerSync OK — core ${version['v']}');
    await _attempt(
      'insert',
      () => db.execute(
        "INSERT INTO customers(id, name) VALUES(uuid(), 'before-kotlin')",
      ),
    );

    await Future<void>.delayed(const Duration(seconds: 1));

    _log('2. Constructing Kotlin PowerSyncDatabase in the same process…');
    try {
      final kotlinVersion = await _channel.invokeMethod<String>(
        'initKotlinPowerSync',
      );
      _log('   Kotlin PowerSync OK — core $kotlinVersion');
    } catch (e) {
      _log('   Kotlin PowerSync failed: $e');
    }

    await Future<void>.delayed(const Duration(seconds: 1));

    _log('3. Using the Dart PowerSyncDatabase again…');
    await _attempt(
      'select powersync_rs_version()',
      () => db.get('SELECT powersync_rs_version()'),
    );
    await _attempt(
      'insert',
      () => db.execute(
        "INSERT INTO customers(id, name) VALUES(uuid(), 'after-kotlin')",
      ),
    );
    await _attempt(
      'select rows',
      () => db.getAll('SELECT name FROM customers'),
    );

    _log('4. Tearing down the Dart PowerSyncDatabase…');
    await _attempt('disconnectAndClear', () => db.disconnectAndClear());
    await _attempt('close', () => db.close());

    _log('Unexpectedly still alive.');
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('powersync SONAME repro')),
    body: ListView(
      padding: const EdgeInsets.all(16),
      children: [
        for (final line in _lines)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 2),
            child: Text(line, style: const TextStyle(fontSize: 13)),
          ),
      ],
    ),
  );
}
