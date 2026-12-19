part of '../avatcado.dart';

/// A JSON object including any future fields returned by the API.
typedef JsonMap = Map<String, Object?>;

/// A decoded response or authenticated event. Data can contain sensitive fields.
abstract base class ApiModel {
  const ApiModel._(this._json);
  final JsonMap _json;

  /// A deeply immutable copy of the complete JSON object, including unknown fields.
  JsonMap toJson() => _json;
}

Never _malformed() => throw const FormatException('Invalid response');

Object? _freeze(Object? value, [int depth = 0]) {
  if (depth > 64) _malformed();
  if (value is JsonMap) {
    return Map<String, Object?>.unmodifiable(
      value.map((key, item) => MapEntry(key, _freeze(item, depth + 1))),
    );
  }
  if (value is List<Object?>) {
    return List<Object?>.unmodifiable(
      value.map((item) => _freeze(item, depth + 1)),
    );
  }
  if (value is num && !value.isFinite) _malformed();
  return value;
}

JsonMap _decode(List<int> body) {
  // The decoder visits every supplied key before coalescing repeated names.
  // Compare that count with the final objects, including nested objects.
  var unmatched = 0;
  final parsed = jsonDecode(
    utf8.decode(body),
    reviver: (key, value) {
      if (key is String) unmatched++;
      if (value is JsonMap) {
        unmatched -= value.length;
        final names = <String>{};
        for (final name in value.keys) {
          if (!names.add(name.toLowerCase())) _malformed();
        }
      }
      return value;
    },
  );
  if (unmatched != 0) _malformed();
  return _object(_freeze(parsed));
}

void _exclude(JsonMap object, String key) {
  if (object.keys.any((name) => name.toLowerCase() == key)) _malformed();
}

String _text(Object? value) {
  final text = _string(value);
  return text.trim().isNotEmpty ? text : _malformed();
}

String _uuid(Object? value) {
  final id = _string(value);
  return Webhooks._id.hasMatch(id) ? id : _malformed();
}

String _country(Object? value) {
  final code = _string(value);
  return RegExp(r'^[A-Z]{2}$').hasMatch(code) ? code : _malformed();
}

String _mode(Object? value) => value == 'test' ? 'test' : _malformed();

String _clean(String raw) =>
    raw.toUpperCase().replaceAll(RegExp(r'[\s.-]'), '');
String _vatNumber(String raw) {
  final normalized = _clean(raw)
      .replaceFirst(RegExp(r'(MWST|TVA|IVA|MVA)$'), '');
  return normalized
      .replaceFirst(RegExp(r'^(CHE|LI)(?=\d)'), 'CH')
      .replaceFirst(RegExp(r'^ABN(?=\d)'), 'AU');
}

String _eoriNumber(String raw) =>
    _clean(raw).replaceFirst(RegExp(r'^EL(?=\d)'), 'GR');

void _checkRegistration(String number, String country, String? expected) {
  if (!number.startsWith(country) ||
      !RegExp(r'^[A-Z]{2}[A-Z0-9]+$').hasMatch(number) ||
      expected != null && number != expected) {
    _malformed();
  }
}

JsonMap _object(Object? value) => value is JsonMap ? value : _malformed();
String _string(Object? value) => value is String ? value : _malformed();
bool _flag(Object? value) => value is bool ? value : _malformed();
int _count(Object? value) => value is int && value >= 0 ? value : _malformed();
num _amount(Object? value) =>
    value is num && value.isFinite && value >= 0 ? value : _malformed();
Duration _duration(Object? value) {
  final n = _count(value);
  if (n > 9223372036854775) _malformed();
  return Duration(milliseconds: n);
}

Map<String, String> _stringMap(Object? value) =>
    Map<String, String>.unmodifiable(
      _object(value).map((key, v) => MapEntry(key, _string(v))),
    );
List<T> _items<T>(Object? value, T Function(JsonMap) parse) =>
    value is List<Object?>
    ? List<T>.unmodifiable(value.map((e) => parse(_object(e))))
    : _malformed();
T? _optional<T>(JsonMap json, String name, T Function(Object?) parse) =>
    json[name] == null ? null : parse(json[name]);
T? _nullable<T>(JsonMap json, String name, T Function(Object?) parse) =>
    json.containsKey(name) ? _optional(json, name, parse) : _malformed();

final _rfc3339 = RegExp(
  r'^(\d{4})-(\d{2})-(\d{2})T([01]\d|2[0-3]):[0-5]\d:[0-5]\d(?:\.\d+)?(?:Z|[+-](?:[01]\d|2[0-3]):[0-5]\d)$',
);

DateTime _date(Object? value) {
  final text = _string(value);
  final match = _rfc3339.firstMatch(text);
  if (match == null) _malformed();
  final year = int.parse(match[1]!);
  final month = int.parse(match[2]!);
  final day = int.parse(match[3]!);
  final date = DateTime.utc(year, month, day);
  if (date.year != year || date.month != month || date.day != day) _malformed();
  return DateTime.parse(text).toUtc();
}
