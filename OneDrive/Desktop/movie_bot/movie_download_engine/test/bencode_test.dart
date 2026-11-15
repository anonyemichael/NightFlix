import 'dart:convert';
import 'dart:typed_data';
import 'package:test/test.dart';
import 'package:movie_download_engine/torrent/bencode.dart';

void main() {
  group('Bencode Parser & Encoder Unit Tests', () {
    test('Encodes and decodes integers correctly', () {
      final encoded = BencodeEncoder.encode(42);
      expect(ascii.decode(encoded), 'i42e');

      final decoded = BencodeDecoder.decode(encoded);
      expect(decoded, 42);

      final negEncoded = BencodeEncoder.encode(-100);
      expect(ascii.decode(negEncoded), 'i-100e');
      expect(BencodeDecoder.decode(negEncoded), -100);
    });

    test('Encodes and decodes strings and byte arrays', () {
      final encoded = BencodeEncoder.encode('hello world');
      expect(ascii.decode(encoded), '11:hello world');

      final decoded = BencodeDecoder.decode(encoded);
      expect(utf8.decode(decoded as Uint8List), 'hello world');

      // Test raw byte preservation
      final raw = Uint8List.fromList([0x00, 0xFF, 0x12, 0x34]);
      final rawEncoded = BencodeEncoder.encode(raw);
      final rawDecoded = BencodeDecoder.decode(rawEncoded) as Uint8List;
      expect(rawDecoded, equals(raw));
    });

    test('Encodes and decodes lists', () {
      final list = ['spam', 42, 'eggs'];
      final encoded = BencodeEncoder.encode(list);
      expect(ascii.decode(encoded), 'l4:spami42e4:eggse');

      final decoded = BencodeDecoder.decode(encoded) as List<dynamic>;
      expect(decoded.length, 3);
      expect(utf8.decode(decoded[0] as Uint8List), 'spam');
      expect(decoded[1], 42);
      expect(utf8.decode(decoded[2] as Uint8List), 'eggs');
    });

    test('Encodes and decodes dictionaries with sorted keys', () {
      final dict = {
        'cow': 'moo',
        'spam': 'eggs',
        'count': 3,
      };

      final encoded = BencodeEncoder.encode(dict);
      // Keys must be lexicographically sorted: count, cow, spam
      expect(ascii.decode(encoded), 'd5:counti3e3:cow3:moo4:spam4:eggse');

      final decoded = BencodeDecoder.decode(encoded) as Map<String, dynamic>;
      expect(decoded['count'], 3);
      expect(utf8.decode(decoded['cow'] as Uint8List), 'moo');
      expect(utf8.decode(decoded['spam'] as Uint8List), 'eggs');
    });
  });
}
