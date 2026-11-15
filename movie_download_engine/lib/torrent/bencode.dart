import 'dart:convert';
import 'dart:typed_data';

class BencodeException implements Exception {
  final String message;
  const BencodeException(this.message);
  @override
  String toString() => 'BencodeException: $message';
}

/// Robust Bencode Parser operating directly on raw bytes to preserve
/// binary integrity of 20-byte SHA-1 hashes and signatures.
class BencodeDecoder {
  final Uint8List _bytes;
  int _pos = 0;

  BencodeDecoder(this._bytes);

  static dynamic decode(Uint8List bytes) {
    return BencodeDecoder(bytes)._parseNext();
  }

  dynamic _parseNext() {
    if (_pos >= _bytes.length) {
      throw const BencodeException('Unexpected end of input');
    }

    final char = _bytes[_pos];

    if (char == 0x69) {
      // 'i' -> integer
      return _parseInteger();
    } else if (char == 0x6C) {
      // 'l' -> list
      return _parseList();
    } else if (char == 0x64) {
      // 'd' -> dictionary
      return _parseDictionary();
    } else if (char >= 0x30 && char <= 0x39) {
      // '0'..'9' -> byte string
      return _parseByteString();
    } else {
      throw BencodeException('Invalid bencode character code: $char at position $_pos');
    }
  }

  int _parseInteger() {
    _pos++; // skip 'i'
    final start = _pos;
    while (_pos < _bytes.length && _bytes[_pos] != 0x65) {
      _pos++;
    }
    if (_pos >= _bytes.length) throw const BencodeException('Unterminated integer');

    final numStr = ascii.decode(_bytes.sublist(start, _pos));
    _pos++; // skip 'e'
    return int.parse(numStr);
  }

  Uint8List _parseByteString() {
    final start = _pos;
    while (_pos < _bytes.length && _bytes[_pos] != 0x3A) {
      // ':'
      _pos++;
    }
    if (_pos >= _bytes.length) throw const BencodeException('Unterminated string length prefix');

    final lenStr = ascii.decode(_bytes.sublist(start, _pos));
    final len = int.parse(lenStr);
    _pos++; // skip ':'

    if (_pos + len > _bytes.length) {
      throw const BencodeException('Byte string exceeds available buffer length');
    }

    final result = _bytes.sublist(_pos, _pos + len);
    _pos += len;
    return result;
  }

  List<dynamic> _parseList() {
    _pos++; // skip 'l'
    final list = <dynamic>[];
    while (_pos < _bytes.length && _bytes[_pos] != 0x65) {
      // 'e'
      list.add(_parseNext());
    }
    if (_pos >= _bytes.length) throw const BencodeException('Unterminated list');
    _pos++; // skip 'e'
    return list;
  }

  Map<String, dynamic> _parseDictionary() {
    _pos++; // skip 'd'
    final dict = <String, dynamic>{};
    while (_pos < _bytes.length && _bytes[_pos] != 0x65) {
      // 'e'
      final keyBytes = _parseByteString();
      final key = utf8.decode(keyBytes, allowMalformed: true);
      final value = _parseNext();
      dict[key] = value;
    }
    if (_pos >= _bytes.length) throw const BencodeException('Unterminated dictionary');
    _pos++; // skip 'e'
    return dict;
  }
}

/// Helper to encode Dart objects back into canonical Bencode byte arrays
class BencodeEncoder {
  static Uint8List encode(dynamic obj) {
    final builder = BytesBuilder(copy: false);
    _encode(obj, builder);
    return builder.toBytes();
  }

  static void _encode(dynamic obj, BytesBuilder builder) {
    if (obj is int) {
      builder.add(ascii.encode('i${obj}e'));
    } else if (obj is String) {
      final bytes = utf8.encode(obj);
      builder.add(ascii.encode('${bytes.length}:'));
      builder.add(bytes);
    } else if (obj is Uint8List) {
      builder.add(ascii.encode('${obj.length}:'));
      builder.add(obj);
    } else if (obj is List) {
      builder.add(const [0x6C]); // 'l'
      for (final item in obj) {
        _encode(item, builder);
      }
      builder.add(const [0x65]); // 'e'
    } else if (obj is Map) {
      builder.add(const [0x64]); // 'd'
      final sortedKeys = obj.keys.map((k) => k.toString()).toList()..sort();
      for (final key in sortedKeys) {
        final keyBytes = utf8.encode(key);
        builder.add(ascii.encode('${keyBytes.length}:'));
        builder.add(keyBytes);
        _encode(obj[key], builder);
      }
      builder.add(const [0x65]); // 'e'
    } else {
      throw BencodeException('Unsupported type for bencoding: ${obj.runtimeType}');
    }
  }
}
