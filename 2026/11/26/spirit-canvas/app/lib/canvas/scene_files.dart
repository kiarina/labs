import 'dart:convert';
import 'dart:io';

import '../media.dart';
import 'host_link.dart';
import 'scenes.dart';

/// Pages and scripts as files (Part 21). A web element's `html` and a
/// script's code may be a reference instead of the text: `./page.html` (a
/// file in the screen's folder) or `host://apps/x.html` (the family's PC).
/// They are read into strings before the canvas is made, so the canvas works
/// as before; what changes is that the spirit edits a part of a file
/// ([read], [edit]) instead of sending a whole page again, and the canvas
/// reloads the page or script that came from it.
///
/// `SCENE_FILES=0` keeps the earlier form (everything inside the JSON), for
/// comparing.
class SceneFiles {
  SceneFiles(this.store);

  final SceneStore store;

  static bool get enabled => env('SCENE_FILES', '1') != '0';

  /// The screen whose folder `./` refers to: the one loaded or saved last.
  String? scene;
  String? dir;

  /// Where what is on the canvas came from: `element:<id>` / `script:<id>`
  /// -> `<scene>/<file>` or a `host://` URI.
  final sources = <String, String>{};

  /// For `host://` sources: the text as it came, so a save keeps the URI
  /// when it did not change.
  final _fetched = <String, String>{};

  static final _ref = RegExp(r'^(\./[A-Za-z0-9_\-./]+|host://\S+)$');

  static bool isRef(Object? v) => v is String && _ref.hasMatch(v);

  /// Lines longer than this make a page hard to find in and edit in part.
  static const longLine = 200;

  /// A note when [text] has long lines (CSS packed on one line, most
  /// often), so the spirit breaks them; empty when there are none.
  static String longLinesNote(String text) {
    final lines = text.split('\n');
    final long = [
      for (final (i, l) in lines.indexed)
        if (l.length > longLine) i + 1,
    ];
    if (long.isEmpty) return '';
    return ' (${long.length} line${long.length == 1 ? '' : 's'} over $longLine '
        'characters, like line ${long.first}: break them, one CSS rule or '
        'statement a line, so a part can be found and edited)';
  }

  void reset() {
    scene = null;
    dir = null;
    sources.clear();
    _fetched.clear();
  }

  void use(String name, String? folder) {
    reset();
    scene = name;
    dir = folder;
  }

  /// The text a reference points to, and the name it is shown by.
  Future<({String text, String source})> fetch(String ref) async {
    if (ref.startsWith('host://')) {
      final a = await HostLink.instance.send(
        'GET',
        '/${ref.substring(7)}',
        null,
        null,
      );
      if (a.status != 200) throw '$ref: ${a.status}';
      return (text: utf8.decode(a.bytes, allowMalformed: true), source: ref);
    }
    final d = dir;
    if (d == null) throw '$ref: no saved screen to read it from';
    final rel = _inFolder(ref.substring(2));
    final f = File('$d/$rel');
    if (!f.existsSync()) throw '$ref: no such file in "$scene"';
    return (text: f.readAsStringSync(), source: '$scene/$rel');
  }

  /// Reads the references in [items] (web elements' `html`) into text, in
  /// place. Returns problems; an element whose file cannot be read gets an
  /// empty page saying so.
  Future<List<String>> resolveElements(List<Map<String, dynamic>> items) async {
    final problems = <String>[];
    for (final e in items) {
      final id = '${e['id']}';
      final html = e['html'];
      if (!isRef(html)) {
        if (html is String) sources.remove('element:$id');
        continue;
      }
      try {
        final r = await fetch(html as String);
        e['html'] = r.text;
        sources['element:$id'] = r.source;
        if (r.source.startsWith('host://')) _fetched[r.source] = r.text;
      } on Object catch (err) {
        e['html'] = '<p>could not read $html</p>';
        problems.add('$id: $err');
      }
    }
    return problems;
  }

  /// A script's code, read from its reference if it is one.
  Future<String> resolveScript(String id, String code) async {
    if (!isRef(code)) {
      sources.remove('script:$id');
      return code;
    }
    final r = await fetch(code);
    sources['script:$id'] = r.source;
    if (r.source.startsWith('host://')) _fetched[r.source] = r.text;
    return r.text;
  }

  /// Splits a screen into scene.json and files for a save: web elements'
  /// HTML and the scripts become files (a `host://` page that did not change
  /// stays a URI). Returns the JSON's elements and scripts and the files.
  ({
    List<Map<String, dynamic>> elements,
    Map<String, String> scripts,
    Map<String, String> files,
  })
  split(
    String name,
    List<Map<String, dynamic>> elements,
    Map<String, String> scripts,
  ) {
    final files = <String, String>{};
    final out = <Map<String, dynamic>>[];
    final newSources = <String, String>{};
    String fileFor(String id, String ext) {
      var base = id.replaceAll(RegExp(r'[^A-Za-z0-9_-]'), '_');
      if (base.isEmpty) base = 'file';
      var f = '$base.$ext';
      for (var i = 2; files.containsKey(f); i++) {
        f = '$base-$i.$ext';
      }
      return f;
    }

    for (final e in elements) {
      final id = '${e['id']}';
      final html = e['html'];
      if (e['type'] == 'web' && html is String && !isRef(html)) {
        final src = sources['element:$id'];
        if (src != null && src.startsWith('host://') && _fetched[src] == html) {
          out.add({...e, 'html': src});
          newSources['element:$id'] = src;
          continue;
        }
        final f = fileFor(id, 'html');
        files[f] = html;
        out.add({...e, 'html': './$f'});
        newSources['element:$id'] = '$name/$f';
      } else {
        out.add(e);
      }
    }
    final outScripts = <String, String>{};
    for (final MapEntry(key: id, value: code) in scripts.entries) {
      final src = sources['script:$id'];
      if (src != null && src.startsWith('host://') && _fetched[src] == code) {
        outScripts[id] = src;
        newSources['script:$id'] = src;
        continue;
      }
      final f = fileFor(id, 'js');
      files[f] = code;
      outScripts[id] = './$f';
      newSources['script:$id'] = '$name/$f';
    }
    sources
      ..clear()
      ..addAll(newSources);
    return (elements: out, scripts: outScripts, files: files);
  }

  /// `<scene>/<file>` -> the file, for reading (a ready-made screen too).
  File file(String path, {bool write = false}) {
    final i = path.indexOf('/');
    if (i <= 0) throw 'a path is <screen>/<file>, like quiz/page.html';
    final name = path.substring(0, i);
    final rel = _inFolder(path.substring(i + 1));
    if (write) {
      final folder = store.savedFolder(name);
      if (!File('$folder/scene.json').existsSync()) {
        throw '"$name" is not a screen you saved as a folder: canvas_save it '
            'first (a ready-made screen is saved as your own copy)';
      }
      return File('$folder/$rel');
    }
    final found = store.find(name);
    if (found == null) throw 'no screen "$name"';
    final d = found.dir;
    if (d == null) {
      throw '"$name" is saved as one JSON (the earlier form): canvas_load and '
          'canvas_save it to get its files';
    }
    return File('$d/$rel');
  }

  /// The files of a screen and their sizes.
  List<Map<String, Object>> list(String name) {
    final found = store.find(name);
    final d = found?.dir;
    if (d == null) return const [];
    return [
      for (final f in Directory(d).listSync().whereType<File>())
        {'path': '$name/${f.uri.pathSegments.last}', 'chars': f.lengthSync()},
    ]..sort((a, b) => '${a['path']}'.compareTo('${b['path']}'));
  }

  /// What on the canvas came from [path] (to reload after an edit).
  List<String> usersOf(String path) => [
    for (final MapEntry(:key, :value) in sources.entries)
      if (value == path) key,
  ];

  static String _inFolder(String rel) {
    final parts = rel.split('/');
    if (rel.isEmpty ||
        parts.any((p) => p.isEmpty || p == '.' || p == '..') ||
        rel.startsWith('/')) {
      throw 'a file in the screen\'s folder only ($rel)';
    }
    return rel;
  }
}
