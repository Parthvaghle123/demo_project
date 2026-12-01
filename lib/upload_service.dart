import 'dart:async';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

import 'tenbox_api_client.dart';

class UploadException implements Exception {
  UploadException(this.message);
  final String message;

  @override
  String toString() => message;
}

class UploadCancelledException implements Exception {
  @override
  String toString() => 'Upload cancelled';
}

/// Lets the UI cancel an upload that is in progress.
class UploadCancelToken {
  final _completer = Completer<void>();
  bool get isCancelled => _completer.isCompleted;
  Future<void> get whenCancelled => _completer.future;

  void cancel() {
    if (!_completer.isCompleted) _completer.complete();
  }
}

/// Anything that can upload a picked file.
abstract interface class FileUploader {
  /// Uploads [file] and returns an id or name for what was uploaded.
  Future<String> upload(
    PlatformFile file, {
    void Function(double progress)? onProgress,
    UploadCancelToken? cancelToken,
  });
}

/// Direct multipart upload through the TenBox backend:
/// start -> presign -> PUT each part to its address -> complete.
class UploadService implements FileUploader {
  UploadService({required this._api, this._partClient});

  final TenBoxApiClient _api;

  /// Used only for part PUTs. It must not add an Authorization header,
  /// so it is separate from the API client.
  final http.Client? _partClient;

  static const _maxPresignBatch = 50;
  static const _maxAttemptsPerPart = 4;

  /// Refresh addresses this long before the backend says they expire.
  static const _expiryMargin = Duration(seconds: 30);

  /// Uploads [file] and returns the backend's fsObjectId.
  /// [onProgress] gets a value from 0.0 to 1.0.
  @override
  Future<String> upload(
    PlatformFile file, {
    String? parentFolderId,
    void Function(double progress)? onProgress,
    UploadCancelToken? cancelToken,
  }) async {
    final fileSize = await file.length();
    if (fileSize == null) throw UploadException('Could not read the file size.');

    // 1. Start
    final start = await _api.post('/app/upload-direct/start', {
      'filename': file.name,
      'fileSize': fileSize,
      'platform': defaultTargetPlatform == TargetPlatform.iOS ? 'IOS' : 'ANDROID',
      'parentFolderId': ?parentFolderId,
    });
    final fsObjectId = start['fsObjectId']?.toString();
    final partSize = (start['partSize'] as num?)?.toInt();
    final totalParts = (start['totalParts'] as num?)?.toInt();
    if (fsObjectId == null || partSize == null || partSize <= 0 || totalParts == null) {
      throw UploadException('Unexpected response from upload start.');
    }

    final client = _partClient ?? http.Client();
    final reader = _PartReader(file.readAsByteStream());
    // partNumber -> (address, when to stop trusting it)
    final urls = <int, (String, DateTime)>{};
    var uploadedBytes = 0;
    onProgress?.call(0);

    Future<void> presign(List<int> partNumbers) async {
      final res = await _api.post('/app/upload-direct/presign', {
        'fsObjectId': fsObjectId,
        'partNumbers': partNumbers,
      });
      final parts = res['parts'];
      if (parts is! List) throw UploadException('Unexpected response from presign.');
      final expiresIn = (res['expiresIn'] as num?)?.toInt() ?? 0;
      final expiresAt =
          DateTime.now().add(Duration(seconds: expiresIn)).subtract(_expiryMargin);
      for (final p in parts) {
        if (p is Map && p['partNumber'] != null && p['url'] != null) {
          urls[(p['partNumber'] as num).toInt()] = (p['url'].toString(), expiresAt);
        }
      }
    }

    try {
      for (var partNumber = 1; partNumber <= totalParts; partNumber++) {
        _throwIfCancelled(cancelToken);

        // Read only this part into memory. Every part except the last is
        // exactly partSize bytes.
        final isLast = partNumber == totalParts;
        final expected = isLast ? fileSize - partSize * (totalParts - 1) : partSize;
        final bytes = await reader.read(expected);
        if (bytes.length != expected) {
          throw UploadException('File changed while uploading. Please try again.');
        }

        // Get addresses in batches of up to 50, and refresh if they expired.
        final cached = urls[partNumber];
        if (cached == null || DateTime.now().isAfter(cached.$2)) {
          urls.clear();
          final last = (partNumber + _maxPresignBatch - 1).clamp(1, totalParts);
          await presign([for (var n = partNumber; n <= last; n++) n]);
        }

        await _putPartWithRetry(
          client: client,
          partNumber: partNumber,
          bytes: bytes,
          urlFor: () => urls[partNumber]?.$1,
          refreshUrl: () => presign([partNumber]),
          cancelToken: cancelToken,
        );

        uploadedBytes += bytes.length;
        if (fileSize > 0) onProgress?.call(uploadedBytes / fileSize);
      }

      _throwIfCancelled(cancelToken);

      // 4. Complete, only after every part succeeded.
      await _api.post('/app/upload-direct/complete', {'fsObjectId': fsObjectId});
      onProgress?.call(1);
      return fsObjectId;
    } catch (e) {
      // Cancelled or failed: tell the backend to drop the partial upload.
      try {
        await _api.post('/app/upload-direct/abort', {'fsObjectId': fsObjectId});
      } catch (_) {
        // Best effort; the original error matters more.
      }
      if (e is UploadCancelledException || cancelToken?.isCancelled == true) {
        throw UploadCancelledException();
      }
      rethrow;
    } finally {
      await reader.cancel();
      if (_partClient == null) client.close();
    }
  }

  Future<void> _putPartWithRetry({
    required http.Client client,
    required int partNumber,
    required Uint8List bytes,
    required String? Function() urlFor,
    required Future<void> Function() refreshUrl,
    UploadCancelToken? cancelToken,
  }) async {
    Object? lastError;
    for (var attempt = 1; attempt <= _maxAttemptsPerPart; attempt++) {
      _throwIfCancelled(cancelToken);
      if (attempt > 1) {
        // Wait a little longer each time, e.g. while the network comes back.
        await Future.any([
          Future<void>.delayed(Duration(seconds: 1 << (attempt - 1))),
          if (cancelToken != null) cancelToken.whenCancelled,
        ]);
        _throwIfCancelled(cancelToken);
        // The address may have expired; ask for a fresh one for this part.
        try {
          await refreshUrl();
        } catch (e) {
          lastError = e;
          continue;
        }
      }

      final url = urlFor();
      if (url == null) {
        lastError = UploadException('No upload address for part $partNumber.');
        continue;
      }

      try {
        // Raw bytes, no Authorization header. Content-Length is set from
        // the body. The address is used exactly as the backend gave it.
        final request = http.AbortableRequest(
          'PUT',
          Uri.parse(url),
          abortTrigger: cancelToken?.whenCancelled,
        )..bodyBytes = bytes;
        final res = await client.send(request);
        final body = await res.stream.bytesToString();
        if (res.statusCode >= 200 && res.statusCode < 300) return;
        lastError = UploadException(
          'Part $partNumber failed (${res.statusCode})'
          '${body.isEmpty ? '' : ': ${body.length > 200 ? body.substring(0, 200) : body}'}',
        );
      } on http.RequestAbortedException {
        throw UploadCancelledException();
      } catch (e) {
        lastError = UploadException('Network error on part $partNumber: $e');
      }
    }
    throw lastError ?? UploadException('Part $partNumber failed.');
  }

  static void _throwIfCancelled(UploadCancelToken? token) {
    if (token?.isCancelled == true) throw UploadCancelledException();
  }
}

/// Reads a byte stream one part at a time, pulling only as much as needed,
/// so a large file is never fully loaded into memory.
class _PartReader {
  _PartReader(Stream<List<int>> stream) : _iterator = StreamIterator(stream);

  final StreamIterator<List<int>> _iterator;
  List<int> _leftover = const [];

  Future<Uint8List> read(int length) async {
    final builder = BytesBuilder(copy: false);
    if (_leftover.isNotEmpty) {
      final take = _leftover.length <= length ? _leftover.length : length;
      builder.add(_leftover.sublist(0, take));
      _leftover = _leftover.sublist(take);
    }
    while (builder.length < length && await _iterator.moveNext()) {
      final chunk = _iterator.current;
      final need = length - builder.length;
      if (chunk.length <= need) {
        builder.add(chunk);
      } else {
        builder.add(chunk.sublist(0, need));
        _leftover = chunk.sublist(need);
      }
    }
    return builder.takeBytes();
  }

  Future<void> cancel() => _iterator.cancel();
}
