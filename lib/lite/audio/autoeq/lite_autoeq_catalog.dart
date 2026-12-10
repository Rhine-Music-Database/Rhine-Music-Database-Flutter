// [file] lite_autoeq_catalog.dart - 区块索引: [lite-auto-eq-entry]
library;

import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import '../lite_audio_models.dart';
import '../../debug/lite_perf.dart';

// [lite-auto-eq-entry] LiteAutoEqEntry
class LiteAutoEqEntry {
  const LiteAutoEqEntry({required this.profile, required this.searchText});

  final LiteAutoEqProfile profile;
  final String searchText;

  String get name => profile.name;

  factory LiteAutoEqEntry.fromJson(Object? value) {
    if (value is! Map) {
      throw const FormatException('Invalid AutoEQ catalog entry');
    }
    final Map<String, Object?> map = value.map<String, Object?>(
      (Object? key, Object? item) =>
          MapEntry<String, Object?>(key.toString(), item),
    );
    final Object? rawBands = map['g'];
    if (rawBands is! List || rawBands.isEmpty || rawBands.length > 31) {
      throw const FormatException('Invalid AutoEQ band count');
    }
    final List<LiteParametricEqBand> bands = <LiteParametricEqBand>[
      for (final Object? band in rawBands) _bandFromJson(band),
    ];
    final String id = _requiredString(map, 'id');
    final String brand = _requiredString(map, 'b');
    final String model = _requiredString(map, 'm');
    return LiteAutoEqEntry(
      profile: LiteAutoEqProfile(
        id: id,
        brand: brand,
        model: model,
        measurementType: _requiredString(map, 't'),
        source: _requiredString(map, 's'),
        preampDb: _finite(map['pa'], 'preamp', -24, 24),
        bands: List<LiteParametricEqBand>.unmodifiable(bands),
        displayName: _text(map['n']),
      ),
      searchText: _normalize('$brand $model ${_text(map['n'])}'),
    );
  }
}

class LiteAutoEqSearchResult {
  const LiteAutoEqSearchResult(this.entry, this.score);

  final LiteAutoEqEntry entry;
  final int score;
}

class LiteAutoEqCatalog {
  LiteAutoEqCatalog({AssetBundle? bundle, HttpClient? httpClient})
    : _bundle = bundle ?? rootBundle,
      _httpClient = httpClient ?? HttpClient();

  static const String catalogAsset =
      'third_party/Flick/assets/autoeq/autoeq_catalog.json';
  static const String brandsAsset =
      'third_party/Flick/assets/autoeq/autoeq_brands.json';

  static final LiteAutoEqCatalog instance = LiteAutoEqCatalog();

  final AssetBundle _bundle;
  final HttpClient _httpClient;
  List<LiteAutoEqEntry>? _entries;
  List<String>? _brands;
  _LiteAutoEqOnlineIndex? _onlineIndex;

  static const String upstreamRevision =
      '7ae0f56d53074872b028649617a22bbb4232feb7';

  Future<List<LiteAutoEqEntry>> load() async {
    final List<LiteAutoEqEntry>? cached = _entries;
    if (cached != null) return cached;
    final Stopwatch watch = Stopwatch()..start();
    final Object? decoded = jsonDecode(await _bundle.loadString(catalogAsset));
    if (decoded is! List) throw const FormatException('Invalid AutoEQ catalog');
    final List<LiteAutoEqEntry> entries = <LiteAutoEqEntry>[
      for (final Object? value in decoded) LiteAutoEqEntry.fromJson(value),
    ];
    if (entries.map((LiteAutoEqEntry item) => item.profile.id).toSet().length !=
        entries.length) {
      throw const FormatException('Duplicate AutoEQ catalog IDs');
    }
    watch.stop();
    if (kDebugMode) {
      LitePerfMonitor.duration('autoeq_catalog_load', watch.elapsed);
      LitePerfMonitor.event('autoeq_catalog_load', <String, Object?>{
        'entries': entries.length,
        'us': watch.elapsed.inMicroseconds,
      });
    }
    _entries = List<LiteAutoEqEntry>.unmodifiable(entries);
    return _entries!;
  }

  Future<List<String>> brands() async {
    final List<String>? cached = _brands;
    if (cached != null) return cached;
    final Object? decoded = jsonDecode(await _bundle.loadString(brandsAsset));
    if (decoded is! List) throw const FormatException('Invalid AutoEQ brands');
    _brands = List<String>.unmodifiable(decoded.cast<String>());
    return _brands!;
  }

  List<LiteAutoEqSearchResult> search(
    String query, {
    String? brand,
    int limit = 40,
  }) {
    if (limit <= 0) return const <LiteAutoEqSearchResult>[];
    final String queryNorm = _normalize(query);
    final String? brandNorm = brand == null || brand.trim().isEmpty
        ? null
        : _normalize(brand);
    final List<String> tokens = query
        .split(RegExp(r'\s+'))
        .map(_normalize)
        .where((String token) => token.isNotEmpty)
        .toList(growable: false);
    final List<LiteAutoEqSearchResult> results = <LiteAutoEqSearchResult>[];
    for (final LiteAutoEqEntry entry in _entries ?? const <LiteAutoEqEntry>[]) {
      if (brandNorm != null && _normalize(entry.profile.brand) != brandNorm) {
        continue;
      }
      if (queryNorm.isEmpty) {
        results.add(LiteAutoEqSearchResult(entry, 0));
        continue;
      }
      final String modelNorm = _normalize(entry.profile.model);
      final String brandNameNorm = _normalize(entry.profile.brand);
      int score = 0;
      if (modelNorm == queryNorm) {
        score = 800;
      } else if (entry.searchText == queryNorm) {
        score = 1000;
      } else if (modelNorm.contains(queryNorm)) {
        score = 500;
      } else if (entry.searchText.contains(queryNorm)) {
        score = 300;
      } else if (tokens.isNotEmpty && tokens.every(entry.searchText.contains)) {
        score = 50 * tokens.length;
      } else {
        continue;
      }
      if (brandNameNorm.isNotEmpty && queryNorm.contains(brandNameNorm)) {
        score += 25;
      }
      results.add(LiteAutoEqSearchResult(entry, score));
    }
    results.sort((LiteAutoEqSearchResult a, LiteAutoEqSearchResult b) {
      final int scoreOrder = b.score.compareTo(a.score);
      if (scoreOrder != 0) return scoreOrder;
      final int nameOrder = a.entry.name.toLowerCase().compareTo(
        b.entry.name.toLowerCase(),
      );
      return nameOrder != 0
          ? nameOrder
          : a.entry.profile.id.compareTo(b.entry.profile.id);
    });
    return results.take(limit).toList(growable: false);
  }

  Future<LiteAutoEqEntry?> fetchOnline(String brand, String model) async {
    final String modelNorm = _normalize(model);
    if (modelNorm.isEmpty) return null;
    final _LiteAutoEqOnlineIndex? index = await _loadOnlineIndex();
    if (index == null) return null;
    final String brandNorm = _normalize(brand);
    final String modelBody =
        brandNorm.isNotEmpty && modelNorm.startsWith(brandNorm)
        ? modelNorm.substring(brandNorm.length)
        : modelNorm;
    final Set<String> candidates = <String>{
      if (brandNorm.isEmpty || modelNorm.startsWith(brandNorm)) modelNorm,
    };
    void addCandidate(String normalizedBrand) {
      if (normalizedBrand.isNotEmpty && modelBody.isNotEmpty) {
        candidates.add('$normalizedBrand$modelBody');
      }
    }

    addCandidate(brandNorm);
    final String? canonicalBrand = index.manufacturers.canonicalBrand(brand);
    if (canonicalBrand != null) addCandidate(_normalize(canonicalBrand));
    final String combined = <String>[
      brand.trim(),
      model.trim(),
    ].where((String value) => value.isNotEmpty).join(' ');
    if (combined.isNotEmpty) {
      try {
        final (String resolvedBrand, String resolvedModel) = index.manufacturers
            .split(combined);
        candidates.add(_normalize('$resolvedBrand$resolvedModel'));
      } on FormatException {
        // The raw candidates may still identify a known model.
      }
    }

    final List<_LiteAutoEqRecommendation> matches = index.entries.where((
      _LiteAutoEqRecommendation entry,
    ) {
      if (candidates.contains(_normalize(entry.name))) return true;
      try {
        final (String resolvedBrand, String resolvedModel) = index.manufacturers
            .split(entry.name);
        return candidates.contains(_normalize('$resolvedBrand$resolvedModel'));
      } on FormatException {
        return false;
      }
    }).toList();
    if (matches.length != 1) return null;
    final _LiteAutoEqRecommendation match = matches.single;
    final Uri uri = Uri.https(
      'raw.githubusercontent.com',
      '/jaakkopasanen/AutoEq/${index.revision}/${match.path}',
    );
    final String? body = await _httpText(uri);
    if (body == null) return null;
    final (String resolvedBrand, String resolvedModel) = index.manufacturers
        .split(match.name);
    final (double preampDb, List<LiteParametricEqBand> bands) =
        _parseAutoEqText(body);
    return LiteAutoEqEntry(
      profile: LiteAutoEqProfile(
        id: 'online-${match.path.hashCode}',
        brand: resolvedBrand,
        model: resolvedModel,
        measurementType: match.type,
        source: match.source,
        displayName: match.name,
        preampDb: preampDb,
        bands: bands,
      ),
      searchText: _normalize(match.name),
    );
  }

  Future<_LiteAutoEqOnlineIndex?> _loadOnlineIndex() async {
    final _LiteAutoEqOnlineIndex? cached = _onlineIndex;
    if (cached != null) return cached;
    final Uri indexUri = Uri.https(
      'raw.githubusercontent.com',
      '/jaakkopasanen/AutoEq/$upstreamRevision/results/README.md',
    );
    final Uri manufacturersUri = Uri.https(
      'raw.githubusercontent.com',
      '/jaakkopasanen/AutoEq/$upstreamRevision/dbtools/manufacturers.tsv',
    );
    final String? indexText = await _httpText(indexUri);
    final String? manufacturerText = await _httpText(manufacturersUri);
    if (indexText == null || manufacturerText == null) return null;
    try {
      return _onlineIndex = _LiteAutoEqOnlineIndex(
        revision: upstreamRevision,
        entries: _parseAutoEqIndex(indexText),
        manufacturers: _LiteAutoEqManufacturers(manufacturerText),
      );
    } on FormatException {
      return null;
    }
  }

  Future<String?> _httpText(Uri uri) async {
    final HttpClient client = _httpClient;
    try {
      final HttpClientRequest request = await client
          .getUrl(uri)
          .timeout(const Duration(seconds: 15));
      final HttpClientResponse response = await request.close().timeout(
        const Duration(seconds: 15),
      );
      if (response.statusCode != HttpStatus.ok) return null;
      return await utf8.decodeStream(response);
    } on Object {
      return null;
    }
  }
}

class _LiteAutoEqRecommendation {
  const _LiteAutoEqRecommendation({
    required this.name,
    required this.directory,
    required this.source,
    required this.type,
  });

  final String name;
  final String directory;
  final String source;
  final String type;

  String get path => '$directory/$name ParametricEQ.txt';
}

class _LiteAutoEqOnlineIndex {
  const _LiteAutoEqOnlineIndex({
    required this.revision,
    required this.entries,
    required this.manufacturers,
  });

  final String revision;
  final List<_LiteAutoEqRecommendation> entries;
  final _LiteAutoEqManufacturers manufacturers;
}

class _LiteAutoEqManufacturers {
  _LiteAutoEqManufacturers(String text) {
    for (final String line in const LineSplitter().convert(text)) {
      if (line.trim().isEmpty) continue;
      final List<String> names = line.trim().split('\t');
      for (final String name in names) {
        _aliases[name.toLowerCase()] = names.first;
      }
    }
  }

  final Map<String, String> _aliases = <String, String>{};

  String? canonicalBrand(String name) => _aliases[name.trim().toLowerCase()];

  (String, String) split(String name) {
    for (
      int end = name.lastIndexOf(' ');
      end > 0;
      end = name.lastIndexOf(' ', end - 1)
    ) {
      final String? brand = _aliases[name.substring(0, end).toLowerCase()];
      if (brand != null) return (brand, name.substring(end + 1));
    }
    throw FormatException('Unknown AutoEQ manufacturer: $name');
  }
}

List<_LiteAutoEqRecommendation> _parseAutoEqIndex(String markdown) {
  final List<_LiteAutoEqRecommendation> entries = <_LiteAutoEqRecommendation>[];
  final Set<String> paths = <String>{};
  final RegExp link = RegExp(r'^- \[(.+)\]\(\./(.+)\)$');
  final RegExp category = RegExp(r'(?:^| )(in-ear|over-ear|earbud)$');
  for (final String line in const LineSplitter().convert(markdown)) {
    if (!line.startsWith('- [')) continue;
    final RegExpMatch? match = link.firstMatch(line.trimRight());
    if (match == null) {
      throw FormatException('Invalid AutoEQ index line: $line');
    }
    final String name = match[1]!;
    final String directory = 'results/${Uri.decodeComponent(match[2]!)}';
    final List<String> parts = directory.split('/');
    if (parts.length != 4 ||
        parts.last != name ||
        parts.any(
          (String part) =>
              part.isEmpty ||
              part == '.' ||
              part == '..' ||
              part.contains('\\'),
        )) {
      throw FormatException('Invalid AutoEQ path: $directory');
    }
    final RegExpMatch? typeMatch = category.firstMatch(parts[2]);
    if (typeMatch == null) {
      throw FormatException('Unknown AutoEQ headphone type: ${parts[2]}');
    }
    if (!paths.add(directory)) {
      throw FormatException('Duplicate AutoEQ result: $directory');
    }
    entries.add(
      _LiteAutoEqRecommendation(
        name: name,
        directory: directory,
        source: parts[1],
        type: typeMatch[1]!,
      ),
    );
  }
  if (entries.isEmpty) throw const FormatException('Empty AutoEQ index');
  return List<_LiteAutoEqRecommendation>.unmodifiable(entries);
}

(double, List<LiteParametricEqBand>) _parseAutoEqText(String text) {
  final List<String> lines = const LineSplitter()
      .convert(text)
      .map((String line) => line.trim())
      .where((String line) => line.isNotEmpty)
      .toList();
  if (lines.isEmpty) throw const FormatException('Empty AutoEQ profile');
  final RegExp preampPattern = RegExp(
    r'^Preamp:\s*([+-]?\d+(?:\.\d+)?)\s*dB$',
    caseSensitive: false,
  );
  final RegExp filterPattern = RegExp(
    r'^Filter\s+(\d+):\s+(ON|OFF)\s+([A-Za-z]+)\s+Fc\s+'
    r'([+-]?\d+(?:\.\d+)?)\s+Hz\s+Gain\s+'
    r'([+-]?\d+(?:\.\d+)?)\s+dB\s+Q\s+([+-]?\d+(?:\.\d+)?)$',
    caseSensitive: false,
  );
  final RegExpMatch? preamp = preampPattern.firstMatch(lines.first);
  if (preamp == null) {
    throw const FormatException('AutoEQ profile is missing preamp');
  }
  final List<LiteParametricEqBand> bands = <LiteParametricEqBand>[];
  for (final String line in lines.skip(1)) {
    final RegExpMatch? match = filterPattern.firstMatch(line);
    if (match == null) throw FormatException('Invalid AutoEQ filter: $line');
    if (match[2]!.toUpperCase() == 'OFF') continue;
    bands.add(
      _bandFromJson(<Object?>[
        double.parse(match[4]!),
        double.parse(match[5]!),
        double.parse(match[6]!),
        match[3]!,
      ]),
    );
  }
  if (bands.isEmpty || bands.length > 31) {
    throw const FormatException('Unsupported AutoEQ band count');
  }
  return (
    double.parse(preamp[1]!),
    List<LiteParametricEqBand>.unmodifiable(bands),
  );
}

LiteParametricEqBand _bandFromJson(Object? value) {
  if (value is! List || value.length != 4 || value[3] is! String) {
    throw const FormatException('Invalid AutoEQ filter');
  }
  final String rawType = (value[3]! as String).toUpperCase();
  final LiteEqBandType type = switch (rawType) {
    'PK' => LiteEqBandType.peaking,
    'LS' || 'LSC' => LiteEqBandType.lowShelf,
    'HS' || 'HSC' => LiteEqBandType.highShelf,
    _ => throw FormatException('Unsupported AutoEQ filter: $rawType'),
  };
  return LiteParametricEqBand(
    frequencyHz: _finite(value[0], 'frequency', 10, 24000),
    gainDb: _finite(value[1], 'gain', -24, 24),
    q: _finite(value[2], 'Q', .1, 20),
    type: type,
  );
}

String _requiredString(Map<String, Object?> map, String key) {
  final String value = _text(map[key]);
  if (value.isEmpty) throw FormatException('Missing AutoEQ field: $key');
  return value;
}

double _finite(Object? value, String field, double min, double max) {
  if (value is! num || !value.isFinite || value < min || value > max) {
    throw FormatException('AutoEQ $field outside $min..$max: $value');
  }
  return value.toDouble();
}

String _text(Object? value) => value is String ? value.trim() : '';

String _normalize(String value) => value.toLowerCase().replaceAll(
  RegExp(r'[^\p{L}\p{N}+]', unicode: true),
  '',
);
