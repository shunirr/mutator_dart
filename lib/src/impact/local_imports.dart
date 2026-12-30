// Local package and relative URI resolution shared by discovery and selection.
import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:yaml/yaml.dart';

class LocalImports {
  LocalImports(this.root, Iterable<String> paths, {String? configPath}) {
    final visited = <String>{};
    for (final path in ['pubspec.yaml', ...paths]) {
      var dir = p.dirname(p.join(root, path));
      while ((dir == root || p.isWithin(root, dir)) && visited.add(dir)) {
        final manifest = File(p.join(dir, 'pubspec.yaml'));
        if (manifest.existsSync()) {
          try {
            final yaml = loadYaml(manifest.readAsStringSync());
            if (yaml is Map && yaml['name'] is String) {
              _libs[yaml['name'] as String] = p.join(dir, 'lib');
              for (final field in [
                'dependencies',
                'dev_dependencies',
                'dependency_overrides',
              ]) {
                final dependencies = yaml[field];
                if (dependencies is! Map) continue;
                for (final entry in dependencies.entries) {
                  final name = entry.key;
                  if (name is! String) continue;
                  final spec = entry.value;
                  if (spec is Map && spec['path'] is String) {
                    _libs[name] = p.join(dir, spec['path'] as String, 'lib');
                  } else {
                    _declaredDependencies.add(name);
                  }
                }
              }
            }
          } on YamlException {
            // A partial manifest can still be resolved by package config.
          }
        }
        dir = p.dirname(dir);
      }
    }
    final config = File(
      configPath ?? p.join(root, '.dart_tool', 'package_config.json'),
    );
    if (!config.existsSync()) return;
    try {
      final data = jsonDecode(config.readAsStringSync());
      if (data is! Map || data['packages'] is! List) return;
      for (final entry in data['packages'] as List) {
        if (entry is! Map ||
            entry['name'] is! String ||
            entry['rootUri'] is! String) {
          continue;
        }
        final base = config.uri.resolve(entry['rootUri'] as String);
        if (base.scheme != 'file') continue;
        final packageUri = entry['packageUri'];
        if (packageUri != null && packageUri is! String) continue;
        final lib = Uri.directory(base.toFilePath())
            .resolve(packageUri as String? ?? '');
        _libs[entry['name'] as String] = lib.toFilePath();
      }
    } on FormatException {
      // Retain manifest-based resolution while pub configuration is stale.
    }
  }

  final String root;
  final _declaredDependencies = <String>{};
  final _libs = <String, String>{};

  String? resolve(String from, String raw) {
    final uri = Uri.tryParse(raw);
    if (uri == null) return null;
    late final String path;
    if (uri.scheme == 'package') {
      final parts = uri.pathSegments;
      if (parts.length < 2) return null;
      final lib = _libs[parts.first];
      if (lib == null) return null;
      path = p.joinAll([lib, ...parts.skip(1)]);
    } else if (!uri.hasScheme && !uri.hasAuthority) {
      path = p.joinAll([root, p.dirname(from), ...uri.pathSegments]);
    } else {
      return null;
    }
    final absolute = p.normalize(path);
    return p.isWithin(root, absolute)
        ? p.split(p.relative(absolute, from: root)).join('/')
        : null;
  }

  bool unknownPackage(String uri) {
    if (!uri.startsWith('package:')) return false;
    final name = uri.substring('package:'.length).split('/').first;
    return !_libs.containsKey(name) && !_declaredDependencies.contains(name);
  }
}
