import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:demo_project/demo_upload_service.dart';
import 'package:demo_project/upload_service.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

final class _FakeFile extends PlatformFile {
  _FakeFile(this.bytes, {this.fileName = 'sample.mp4'});
  final Uint8List bytes;
  final String fileName;

  @override
  String get name => fileName;
  @override
  Uri get uri => Uri.parse('memory://$fileName');
  @override
  get xFile => throw UnimplementedError();
  @override
  int? lengthSync() => bytes.length;
  @override
  Future<int?> length() async => bytes.length;
  @override
  Future<Uint8List> readAsBytes() async => bytes;
  @override
  Stream<Uint8List> readAsByteStream() => Stream.value(bytes);
}

void main() {
  final file = _FakeFile(Uint8List.fromList([1, 2, 3, 4]));
  const uploadLink =
      'https://bucket.r2.cloudflarestorage.com/demo.mp4?X-Amz-Signature=secret';
  const downloadLink =
      'https://bucket.r2.cloudflarestorage.com/demo.mp4?X-Amz-Signature=dlsecret';

  test('PUTs raw bytes with video/mp4 Content-Type and no Authorization', () async {
    late http.Request seen;
    final service = DemoUploadService(
      url: uploadLink,
      client: MockClient((req) async {
        seen = req;
        return http.Response('', 200);
      }),
    );

    await service.upload(file);

    expect(seen.method, 'PUT');
    expect(seen.url.toString(), uploadLink);
    expect(seen.bodyBytes, file.bytes);
    expect(seen.headers['content-type'], 'video/mp4');
    expect(seen.headers.keys, isNot(contains('authorization')));
  });

  test('uploadDemo streams a real MP4 file from disk', () async {
    final tempDir = await Directory.systemTemp.createTemp('r2_demo_test_');
    addTearDown(() => tempDir.delete(recursive: true));
    final mp4 = File('${tempDir.path}/clip.mp4');
    final bytes = Uint8List.fromList(List.generate(256, (i) => i % 256));
    await mp4.writeAsBytes(bytes);

    late http.Request seen;
    await uploadDemo(
      mp4,
      uploadLink,
      client: MockClient((req) async {
        seen = req;
        return http.Response('', 200);
      }),
    );

    expect(seen.method, 'PUT');
    expect(seen.url.toString(), uploadLink);
    expect(seen.headers['content-type'], 'video/mp4');
    expect(seen.contentLength, bytes.length);
    expect(seen.bodyBytes, bytes);
    expect(seen.headers.keys, isNot(contains('authorization')));
  });

  test('rejects non-MP4 files', () async {
    final jpg = _FakeFile(Uint8List.fromList([1, 2, 3]), fileName: 'photo.jpg');
    final service = DemoUploadService(
      url: uploadLink,
      client: MockClient((_) async => http.Response('', 200)),
    );

    await expectLater(
      service.upload(jpg),
      throwsA(isA<UploadException>().having(
        (e) => e.message,
        'message',
        contains('MP4'),
      )),
    );
  });

  test('uploadDemo rejects missing files', () async {
    final missing = File('/nonexistent/path/missing.mp4');
    await expectLater(
      uploadDemo(missing, uploadLink),
      throwsA(isA<UploadException>().having(
        (e) => e.message,
        'message',
        contains('does not exist'),
      )),
    );
  });

  test('prevents duplicate concurrent uploads', () async {
    final gate = Completer<void>();
    final service = DemoUploadService(
      url: uploadLink,
      client: MockClient((_) async {
        await gate.future;
        return http.Response('', 200);
      }),
    );

    final first = service.upload(file);
    await expectLater(
      service.upload(file),
      throwsA(isA<UploadException>().having(
        (e) => e.message,
        'message',
        contains('already in progress'),
      )),
    );

    gate.complete();
    await first;
  });

  test('maps 403, 404 NoSuchKey, 400, 500, and network errors without leaking URL',
      () async {
    final cases = <(int, String, String)>[
      (403, 'denied', 'expired'),
      (404, '<Error><Code>NoSuchKey</Code></Error>', '404 NoSuchKey'),
      (400, 'bad request', '400'),
      (500, 'internal error', '500'),
    ];

    for (final (status, body, expected) in cases) {
      final service = DemoUploadService(
        url: uploadLink,
        client: MockClient((_) async => http.Response(body, status)),
      );
      await expectLater(
        service.upload(file),
        throwsA(isA<UploadException>().having(
          (e) => e.message,
          'message',
          allOf(contains(expected), isNot(contains('secret'))),
        )),
      );
    }

    final networkService = DemoUploadService(
      url: uploadLink,
      client: MockClient((_) => throw const SocketException('offline')),
    );
    await expectLater(
      networkService.upload(file),
      throwsA(isA<UploadException>().having(
        (e) => e.message,
        'message',
        allOf(contains('internet connectivity'), isNot(contains('secret'))),
      )),
    );
  });

  test('rejects the unfilled placeholder and invalid URLs', () async {
    await expectLater(
      DemoUploadService(url: 'paste the UPLOAD_URL here').upload(file),
      throwsA(isA<UploadException>()),
    );
    await expectLater(
      DemoUploadService(url: 'http://insecure.example.com/demo.mp4')
          .upload(file),
      throwsA(isA<UploadException>()),
    );
  });

  test('verifyDownload sends ranged GET to exact DOWNLOAD_URL and handles 404',
      () async {
    late http.Request seen;
    await DemoUploadService.verifyDownload(
      downloadLink,
      client: MockClient((req) async {
        seen = req;
        return http.Response('', 206);
      }),
    );
    expect(seen.method, 'GET');
    expect(seen.headers['range'], 'bytes=0-0');
    expect(seen.url.toString(), downloadLink);

    await expectLater(
      DemoUploadService.verifyDownload(
        downloadLink,
        client: MockClient((_) async => http.Response('', 404)),
      ),
      throwsA(isA<UploadException>().having(
        (e) => e.message,
        'message',
        contains('404 NoSuchKey'),
      )),
    );
  });
}
