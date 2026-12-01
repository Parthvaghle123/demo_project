import 'dart:convert';
import 'dart:typed_data';

import 'package:demo_project/tenbox_api_client.dart';
import 'package:demo_project/upload_service.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

/// In-memory file that hands out its bytes in small, uneven chunks.
final class _FakeFile extends PlatformFile {
  _FakeFile(this.bytes);
  final Uint8List bytes;

  @override
  String get name => 'video.mp4';
  @override
  Uri get uri => Uri.parse('memory://video.mp4');
  @override
  get xFile => throw UnimplementedError();
  @override
  int? lengthSync() => bytes.length;
  @override
  Future<int?> length() async => bytes.length;
  @override
  Future<Uint8List> readAsBytes() async => bytes;
  @override
  Stream<Uint8List> readAsByteStream() async* {
    for (var i = 0; i < bytes.length; i += 7) {
      yield bytes.sublist(i, (i + 7).clamp(0, bytes.length));
    }
  }
}

void main() {
  const partSize = 10;

  late List<String> apiCalls;
  late Map<int, List<int>> receivedParts;
  late List<Map<String, String>> putHeaders;
  late int failPartOnce;

  setUp(() {
    apiCalls = [];
    receivedParts = {};
    putHeaders = [];
    failPartOnce = -1;
  });

  UploadService buildService(Uint8List file) {
    final totalParts = (file.length / partSize).ceil();
    final api = MockClient((req) async {
      expect(req.headers['authorization'], 'Bearer user-token');
      final path = req.url.path.replaceFirst('/api/v1', '');
      apiCalls.add(path);
      final body = jsonDecode(req.body) as Map<String, dynamic>;
      Map<String, dynamic> data = {};
      if (path == '/app/upload-direct/start') {
        expect(body['fileSize'], file.length);
        data = {'fsObjectId': 'obj1', 'partSize': partSize, 'totalParts': totalParts};
      } else if (path == '/app/upload-direct/presign') {
        final nums = (body['partNumbers'] as List).cast<int>();
        expect(nums.length, lessThanOrEqualTo(50));
        data = {
          'parts': [
            for (final n in nums) {'partNumber': n, 'url': 'https://bucket.r2.cloudflarestorage.com/p$n?sig=x'},
          ],
          'expiresIn': 3600,
        };
      }
      return http.Response(jsonEncode({'data': data}), 200);
    });

    final parts = MockClient((req) async {
      putHeaders.add(req.headers);
      final n = int.parse(req.url.pathSegments.last.substring(1));
      if (n == failPartOnce) {
        failPartOnce = -1;
        return http.Response('expired', 403);
      }
      receivedParts[n] = req.bodyBytes;
      return http.Response('', 200);
    });

    return UploadService(
      api: TenBoxApiClient(
        baseUrl: 'https://api-staging.tenbox.app/api/v1',
        tokenProvider: () async => 'user-token',
        client: api,
      ),
      partClient: parts,
    );
  }

  Uint8List fileOf(int size) => Uint8List.fromList(List.generate(size, (i) => i % 256));

  test('uploads every part with exact sizes and then completes', () async {
    final file = fileOf(25);
    final id = await buildService(file).upload(_FakeFile(file));

    expect(id, 'obj1');
    expect(receivedParts.keys, [1, 2, 3]);
    expect(receivedParts[1]!.length, partSize);
    expect(receivedParts[2]!.length, partSize);
    expect(receivedParts[3]!.length, 5);
    expect([...receivedParts[1]!, ...receivedParts[2]!, ...receivedParts[3]!], file);
    expect(apiCalls.first, '/app/upload-direct/start');
    expect(apiCalls.last, '/app/upload-direct/complete');
    // Part PUTs must not carry the login token.
    for (final h in putHeaders) {
      expect(h.keys.map((k) => k.toLowerCase()), isNot(contains('authorization')));
    }
  });

  test('re-presigns and retries a part that fails', () async {
    failPartOnce = 2;
    final file = fileOf(25);
    await buildService(file).upload(_FakeFile(file));

    expect(receivedParts.keys, [1, 2, 3]);
    expect(apiCalls.where((c) => c == '/app/upload-direct/presign').length, 2);
    expect(apiCalls.last, '/app/upload-direct/complete');
  });

  test('presigns in batches of at most 50', () async {
    final file = fileOf(partSize * 120);
    await buildService(file).upload(_FakeFile(file));

    expect(receivedParts.length, 120);
    expect(apiCalls.where((c) => c == '/app/upload-direct/presign').length, 3);
  });

  test('cancel aborts the upload and does not complete', () async {
    final file = fileOf(25);
    final token = UploadCancelToken()..cancel();
    await expectLater(
      buildService(file).upload(_FakeFile(file), cancelToken: token),
      throwsA(isA<UploadCancelledException>()),
    );
    expect(apiCalls, contains('/app/upload-direct/abort'));
    expect(apiCalls, isNot(contains('/app/upload-direct/complete')));
  });
}
