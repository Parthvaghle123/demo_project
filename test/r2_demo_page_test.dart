import 'dart:typed_data';

import 'package:demo_project/r2_demo_page.dart';
import 'package:demo_project/upload_service.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

final class _FakeUploader implements FileUploader {
  int calls = 0;

  @override
  Future<String> upload(
    PlatformFile file, {
    void Function(double progress)? onProgress,
    UploadCancelToken? cancelToken,
  }) async {
    calls++;
    onProgress?.call(0.5);
    await Future<void>.delayed(Duration.zero);
    onProgress?.call(1.0);
    return file.name;
  }
}

final class _FakePlatformFile extends PlatformFile {
  _FakePlatformFile({this.fileName = 'clip.mp4', int size = 2048})
      : bytes = Uint8List(size);

  final String fileName;
  final Uint8List bytes;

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
  const uploadUrl = 'https://bucket.r2.cloudflarestorage.com/demo.mp4?sig=up';
  const downloadUrl =
      'https://bucket.r2.cloudflarestorage.com/demo.mp4?sig=down';

  PlatformFile fakeMp4({String name = 'clip.mp4', int size = 2048}) =>
      _FakePlatformFile(fileName: name, size: size);

  testWidgets('selects MP4, uploads, and verifies/opens download URL',
      (tester) async {
    final uploader = _FakeUploader();
    Uri? openedUri;
    String? verifiedUrl;

    await tester.pumpWidget(
      MaterialApp(
        home: R2DemoPage(
          uploadService: uploader,
          uploadUrl: uploadUrl,
          downloadUrl: downloadUrl,
          pickMp4File: () async => fakeMp4(),
          openDownloadUrl: (uri) async {
            openedUri = uri;
            return true;
          },
          verifyDownload: (url) async {
            verifiedUrl = url;
          },
        ),
      ),
    );

    // Select MP4 File
    await tester.tap(find.text('Select MP4 File'));
    await tester.pumpAndSettle();

    expect(find.text('clip.mp4'), findsOneWidget);
    expect(find.text('2.0 KB'), findsOneWidget);

    // Upload
    await tester.tap(find.text('Upload'));
    await tester.pumpAndSettle();

    expect(uploader.calls, 1);
    expect(find.text('Upload successful.'), findsOneWidget);
    expect(find.text('Open Download URL'), findsOneWidget);
    expect(find.text('Verify Download'), findsOneWidget);

    // Open Download URL without re-uploading
    await tester.tap(find.text('Open Download URL'));
    await tester.pumpAndSettle();
    expect(openedUri.toString(), downloadUrl);
    expect(uploader.calls, 1);

    // Verify Download without re-uploading
    await tester.tap(find.text('Verify Download'));
    await tester.pumpAndSettle();
    expect(verifiedUrl, downloadUrl);
    expect(find.text('Video is accessible at the download URL.'), findsOneWidget);
    expect(uploader.calls, 1);
  });

  testWidgets('rejects non-MP4 file selection', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: R2DemoPage(
          uploadService: _FakeUploader(),
          uploadUrl: uploadUrl,
          downloadUrl: downloadUrl,
          pickMp4File: () async => fakeMp4(name: 'notes.txt'),
        ),
      ),
    );

    await tester.tap(find.text('Select MP4 File'));
    await tester.pumpAndSettle();

    expect(find.text('Please select an MP4 (.mp4) file.'), findsOneWidget);
    expect(find.text('notes.txt'), findsNothing);
  });
}
