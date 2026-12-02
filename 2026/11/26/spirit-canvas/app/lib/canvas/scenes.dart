import 'dart:convert';
import 'dart:io';

/// Saved screens. Ready-made ones ship with the lab (SCENES_DIR, in Git);
/// the spirit's own go to SAVED_SCENES_DIR. A name in both is the spirit's.
///
/// A screen is a folder `<name>/scene.json` with its files beside it (Part
/// 21): each web element's HTML and each script are files, and the JSON
/// names them (`"html": "./page.html"`, `"scripts": {"game": "./game.js"}`);
/// loading reads them back into strings first ([SceneFiles]). A single
/// `<name>.json` with the strings inside still loads.
///
/// A scene: `{name, description, params: {key: {description, default}},
/// background, elements, state, timelines: {id: {steps, repeat, cycle_ms,
/// start}}, scripts: {id: code}, bgm: {src, volume}}`. Loading puts it on a
/// cleared canvas with `state` = its state, then the params' defaults, then
/// the values given; texts show them as {{key}} and scripts read them with
/// `sg.get(key)`.
class SceneStore {
  SceneStore({required this.builtinDir, required this.savedDir});

  final String builtinDir;
  final String savedDir;

  static final validName = RegExp(r'^[a-z0-9][a-z0-9_-]{0,63}$');

  Iterable<(File, String)> _files() sync* {
    for (final (dir, source) in [
      (builtinDir, 'ready-made'),
      (savedDir, 'saved'),
    ]) {
      final d = Directory(dir);
      if (dir.isEmpty || !d.existsSync()) continue;
      for (final f in d.listSync()) {
        if (f is File && f.path.endsWith('.json')) yield (f, source);
        if (f is Directory && File('${f.path}/scene.json').existsSync()) {
          yield (File('${f.path}/scene.json'), source);
        }
      }
    }
  }

  /// What the spirit sees to choose one: name, description, params, source.
  List<Map<String, dynamic>> list() {
    final byName = <String, Map<String, dynamic>>{};
    for (final (f, source) in _files()) {
      try {
        final m = jsonDecode(f.readAsStringSync()) as Map<String, dynamic>;
        final name =
            m['name'] as String? ??
            (f.path.endsWith('/scene.json')
                ? f.parent.uri.pathSegments.lastWhere((s) => s.isNotEmpty)
                : f.uri.pathSegments.last.replaceAll('.json', ''));
        byName[name] = {
          'name': name,
          'description': m['description'],
          'params': m['params'] ?? const {},
          'source': source,
          'bytes': f.lengthSync(),
        };
      } on Object catch (e) {
        byName[f.path] = {'name': f.uri.pathSegments.last, 'error': '$e'};
      }
    }
    return byName.values.toList()
      ..sort((a, b) => '${a['name']}'.compareTo('${b['name']}'));
  }

  Map<String, dynamic>? read(String name) => find(name)?.scene;

  /// The scene and the folder its files are in (null for a single JSON).
  ({Map<String, dynamic> scene, String? dir})? find(String name) {
    if (!validName.hasMatch(name)) return null;
    for (final dir in [savedDir, builtinDir]) {
      if (dir.isEmpty) continue;
      final folder = File('$dir/$name/scene.json');
      if (folder.existsSync()) {
        return (
          scene: jsonDecode(folder.readAsStringSync()) as Map<String, dynamic>,
          dir: '$dir/$name',
        );
      }
      final f = File('$dir/$name.json');
      if (f.existsSync()) {
        return (
          scene: jsonDecode(f.readAsStringSync()) as Map<String, dynamic>,
          dir: null,
        );
      }
    }
    return null;
  }

  /// The folder of a saved (writable) screen.
  String savedFolder(String name) {
    if (!validName.hasMatch(name)) {
      throw ArgumentError('name must be lowercase letters, digits, - or _');
    }
    if (savedDir.isEmpty) throw StateError('no SAVED_SCENES_DIR');
    return '$savedDir/$name';
  }

  /// Writes the spirit's scene as a folder: scene.json and [files] (paths
  /// in the folder -> text). Earlier page and script files no longer named
  /// are removed, and a single-file save of the same name too. Returns the
  /// bytes written.
  int writeFolder(
    String name,
    Map<String, dynamic> scene,
    Map<String, String> files,
  ) {
    final dir = Directory(savedFolder(name))..createSync(recursive: true);
    for (final f in dir.listSync().whereType<File>()) {
      final base = f.uri.pathSegments.last;
      if ((base.endsWith('.html') || base.endsWith('.js')) &&
          !files.containsKey(base)) {
        f.deleteSync();
      }
    }
    var bytes = 0;
    for (final MapEntry(:key, :value) in files.entries) {
      final f = File('${dir.path}/$key')..writeAsStringSync(value);
      bytes += f.lengthSync();
    }
    final j = File('${dir.path}/scene.json')
      ..writeAsStringSync(
        '${const JsonEncoder.withIndent(' ').convert(scene)}\n',
      );
    final single = File('$savedDir/$name.json');
    if (single.existsSync()) single.deleteSync();
    return bytes + j.lengthSync();
  }

  /// Writes the spirit's scene. Returns its size in bytes.
  int write(String name, Map<String, dynamic> scene) {
    if (!validName.hasMatch(name)) {
      throw ArgumentError('name must be lowercase letters, digits, - or _');
    }
    if (savedDir.isEmpty) throw StateError('no SAVED_SCENES_DIR');
    final f = File('$savedDir/$name.json');
    f.parent.createSync(recursive: true);
    final text = const JsonEncoder.withIndent(' ').convert(scene);
    f.writeAsStringSync('$text\n');
    return f.lengthSync();
  }
}
