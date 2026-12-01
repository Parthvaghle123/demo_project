import 'dart:async';
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:http/http.dart' as http;

import 'upload_service.dart';

/// Uploads [file] directly to [uploadUrl] using an HTTP PUT with raw bytes.
Future<void> uploadDemo(
  File file,
  String uploadUrl, {
  http.Client? client,
}) async {
  if (!await file.exists()) {
    throw UploadException('Selected file does not exist.');
  }
  if (!file.path.toLowerCase().endsWith('.mp4')) {
    throw UploadException('Please select an MP4 (.mp4) file.');
  }

  final uri = _parseHttpsUri(uploadUrl, label: 'UPLOAD_URL');
  final httpClient = client ?? http.Client();
  try {
    final request = http.StreamedRequest('PUT', uri);
    request.headers['Content-Type'] = 'video/mp4';
    request.contentLength = await file.length();

    final sub = file.openRead().listen(
      request.sink.add,
      onError: (Object error, StackTrace stackTrace) {
        request.sink.addError(error, stackTrace);
        request.sink.close();
      },
      onDone: request.sink.close,
      cancelOnError: true,
    );

    try {
      final response = await httpClient.send(request);
      final body = await response.stream.bytesToString();
      if (response.statusCode != 200) {
        _throwIfErrorStatus(response.statusCode, body);
      }
    } finally {
      await sub.cancel();
    }
  } on SocketException {
    throw UploadException('Network error: Check internet connectivity.');
  } on http.ClientException {
    throw UploadException('Network error: Check internet connectivity.');
  } finally {
    if (client == null) httpClient.close();
  }
}

Uri _parseHttpsUri(String rawUrl, {required String label}) {
  final uri = Uri.tryParse(rawUrl);
  if (uri == null || uri.scheme != 'https' || uri.host.isEmpty) {
    throw UploadException('$label is not a valid HTTPS link.');
  }
  return uri;
}

Never _throwIfErrorStatus(int statusCode, String body) {
  if (statusCode == 403) {
    throw UploadException(
      'Presigned URL expired, modified, or request headers are incorrect (403).',
    );
  }
  if (statusCode == 404) {
    final isNoSuchKey = body.contains('NoSuchKey') || body.isEmpty;
    throw UploadException(
      isNoSuchKey
          ? 'File has not been uploaded or the object key is incorrect (404 NoSuchKey).'
          : 'Object or bucket not found (404).',
    );
  }
  if (statusCode == 400) {
    throw UploadException('Invalid upload request (400).');
  }
  if (statusCode == 413) {
    throw UploadException(
      'File is too large for this upload endpoint (413). Please try a smaller MP4 file.',
    );
  }
  if (statusCode >= 500) {
    throw UploadException(
      'R2/server-side error ($statusCode). Please try again.',
    );
  }
  throw UploadException('Upload failed ($statusCode).');
}

/// DEMO ONLY: uploads an MP4 without sign-in to one presigned R2 address.
///
/// The links live in r2_demo.json (ignored by git). Run with:
/// ```sh
/// flutter run --dart-define-from-file=r2_demo.json
/// ```
/// The address always points to the same object, so each upload replaces the
/// previous one. The file does not appear in any TenBox account.
class DemoUploadService implements FileUploader {
  DemoUploadService({this.url = uploadUrl, this._client});

  static const uploadUrl = String.fromEnvironment('UPLOAD_URL');
  static const downloadUrl = String.fromEnvironment('DOWNLOAD_URL');
  static bool get isEnabled => uploadUrl.isNotEmpty;

  final String url;
  final http.Client? _client;
  bool _isUploading = false;

  bool get isUploading => _isUploading;

  @override
  Future<String> upload(
    PlatformFile file, {
    void Function(double progress)? onProgress,
    UploadCancelToken? cancelToken,
  }) async {
    if (_isUploading) {
      throw UploadException('An upload is already in progress.');
    }

    _isUploading = true;
    final client = _client ?? http.Client();
    StreamSubscription<List<int>>? streamSub;

    try {
      final uri = _parseHttpsUri(url, label: 'UPLOAD_URL');

      if (!file.name.toLowerCase().endsWith('.mp4')) {
        throw UploadException('Please select an MP4 (.mp4) file.');
      }

      final filePath = file.path;
      File? diskFile;
      if (filePath != null) {
        diskFile = File(filePath);
        if (!await diskFile.exists()) {
          throw UploadException('Selected file does not exist.');
        }
      }

      final total =
          diskFile != null ? await diskFile.length() : await file.length();
      if (total == null) {
        throw UploadException('Could not read the file size.');
      }
      if (cancelToken?.isCancelled == true) {
        throw UploadCancelledException();
      }

      // Raw bytes, Content-Type: video/mp4, and no Authorization header:
      // the presigned URL carries permission.
      final request = http.AbortableStreamedRequest(
        'PUT',
        uri,
        abortTrigger: cancelToken?.whenCancelled,
      )
        ..headers['Content-Type'] = 'video/mp4'
        ..contentLength = total;

      var sent = 0;
      onProgress?.call(0);
      final responseFuture = client.send(request);

      final byteStream = diskFile != null
          ? diskFile.openRead()
          : file.readAsByteStream();

      streamSub = byteStream.listen(
        (chunk) {
          sent += chunk.length;
          request.sink.add(chunk);
          if (total > 0) onProgress?.call((sent / total).clamp(0.0, 1.0));
        },
        onError: (Object error, StackTrace stackTrace) {
          request.sink.addError(error, stackTrace);
          request.sink.close();
        },
        onDone: request.sink.close,
        cancelOnError: true,
      );

      final response = await responseFuture;
      final body = await response.stream.bytesToString();
      if (response.statusCode != 200 &&
          (response.statusCode < 200 || response.statusCode >= 300)) {
        _throwIfErrorStatus(response.statusCode, body);
      }
      return file.name;
    } on http.RequestAbortedException {
      throw UploadCancelledException();
    } on SocketException {
      throw UploadException('Network error: Check internet connectivity.');
    } on http.ClientException {
      // Never include the presigned URL in error messages.
      throw UploadException('Network error: Check internet connectivity.');
    } finally {
      await streamSub?.cancel();
      if (_client == null) client.close();
      _isUploading = false;
    }
  }

  /// Verifies that [downloadUrl] is accessible via a 1-byte ranged HTTP GET
  /// without calling any upload endpoint.
  static Future<void> verifyDownload(
    String downloadUrl, {
    http.Client? client,
  }) async {
    final uri = _parseHttpsUri(downloadUrl, label: 'DOWNLOAD_URL');
    final httpClient = client ?? http.Client();
    try {
      final request = http.Request('GET', uri)
        ..headers['Range'] = 'bytes=0-0';
      final response = await httpClient.send(request);
      if (response.statusCode >= 200 && response.statusCode < 300) {
        await response.stream.drain<void>();
        return;
      }
      final body = await response.stream.bytesToString();
      _throwIfErrorStatus(response.statusCode, body);
    } on SocketException {
      throw UploadException('Network error: Check internet connectivity.');
    } on http.ClientException {
      throw UploadException('Network error: Check internet connectivity.');
    } finally {
      if (client == null) httpClient.close();
    }
  }
}
