import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

import 'demo_upload_service.dart';
import 'upload_service.dart';

/// Signature for picking an MP4 file.
typedef PickMp4Callback = Future<PlatformFile?> Function();

/// Signature for launching the download URL in a browser.
typedef OpenUrlCallback = Future<bool> Function(Uri uri);

/// Signature for verifying the uploaded file is accessible at [downloadUrl].
typedef VerifyDownloadCallback = Future<void> Function(String downloadUrl);

/// Dedicated demo screen for uploading an MP4 directly to Cloudflare R2
/// using presigned URLs from `r2_demo.json`.
class R2DemoPage extends StatefulWidget {
  const R2DemoPage({
    super.key,
    this.uploadService,
    this.uploadUrl = DemoUploadService.uploadUrl,
    this.downloadUrl = DemoUploadService.downloadUrl,
    this.pickMp4File,
    this.openDownloadUrl,
    this.verifyDownload,
    this.onLogout,
  });

  final FileUploader? uploadService;
  final String uploadUrl;
  final String downloadUrl;
  final PickMp4Callback? pickMp4File;
  final OpenUrlCallback? openDownloadUrl;
  final VerifyDownloadCallback? verifyDownload;
  final VoidCallback? onLogout;

  @override
  State<R2DemoPage> createState() => _R2DemoPageState();
}

class _R2DemoPageState extends State<R2DemoPage> {
  final _uploadUrlController = TextEditingController();
  final _downloadUrlController = TextEditingController();
  PlatformFile? _selectedFile;
  UploadCancelToken? _cancelToken;
  double _progress = 0;
  bool _uploadSuccess = false;
  String? _error;
  bool _verifying = false;
  String? _verifyMessage;
  bool _verifySuccess = false;

  bool get _uploading => _cancelToken != null;

  bool _isConfigured(String value) =>
      value.isNotEmpty &&
      value != 'paste the UPLOAD_URL here' &&
      value != 'paste the DOWNLOAD_URL here';

  String get _effectiveUploadUrl => _isConfigured(widget.uploadUrl)
      ? widget.uploadUrl
      : _uploadUrlController.text.trim();

  String get _effectiveDownloadUrl => _isConfigured(widget.downloadUrl)
      ? widget.downloadUrl
      : _downloadUrlController.text.trim();

  @override
  void dispose() {
    _uploadUrlController.dispose();
    _downloadUrlController.dispose();
    super.dispose();
  }

  Future<void> _selectMp4File() async {
    if (_uploading) return;
    final picker = widget.pickMp4File ??
        () => FilePicker.pickFile(
              type: FileType.custom,
              allowedExtensions: const ['mp4'],
            );
    final file = await picker();
    if (file == null || !mounted) return;

    if (!file.name.toLowerCase().endsWith('.mp4')) {
      setState(() {
        _selectedFile = null;
        _uploadSuccess = false;
        _verifyMessage = null;
        _error = 'Please select an MP4 (.mp4) file.';
      });
      return;
    }

    setState(() {
      _selectedFile = file;
      _progress = 0;
      _uploadSuccess = false;
      _error = null;
      _verifyMessage = null;
      _verifySuccess = false;
    });
  }

  Future<void> _upload() async {
    final file = _selectedFile;
    if (file == null || _uploading) return;

    final cancelToken = UploadCancelToken();
    setState(() {
      _cancelToken = cancelToken;
      _progress = 0;
      _uploadSuccess = false;
      _error = null;
      _verifyMessage = null;
      _verifySuccess = false;
    });

    try {
      final uploader = widget.uploadService ??
          DemoUploadService(url: _effectiveUploadUrl);
      await uploader.upload(
        file,
        cancelToken: cancelToken,
        onProgress: (p) {
          if (mounted) setState(() => _progress = p);
        },
      );
      if (!mounted) return;
      setState(() {
        _progress = 1;
        _uploadSuccess = true;
      });
    } on UploadCancelledException {
      if (mounted) setState(() => _error = 'Upload cancelled.');
    } catch (e) {
      if (mounted) setState(() => _error = e.toString());
    } finally {
      if (mounted) setState(() => _cancelToken = null);
    }
  }

  Future<void> _openDownloadUrl() async {
    final raw = _effectiveDownloadUrl;
    final uri = Uri.tryParse(raw);
    if (uri == null || uri.scheme != 'https' || uri.host.isEmpty) {
      setState(() {
        _verifySuccess = false;
        _verifyMessage = 'DOWNLOAD_URL is not configured or invalid.';
      });
      return;
    }

    final launcher = widget.openDownloadUrl ??
        (target) => launchUrl(target, mode: LaunchMode.externalApplication);

    final launched = await launcher(uri);
    if (!launched && mounted) {
      setState(() {
        _verifySuccess = false;
        _verifyMessage = 'Could not open browser for the download URL.';
      });
    }
  }

  Future<void> _verifyDownload() async {
    if (_verifying) return;
    setState(() {
      _verifying = true;
      _verifyMessage = null;
      _verifySuccess = false;
    });

    try {
      final verifier = widget.verifyDownload ?? DemoUploadService.verifyDownload;
      await verifier(_effectiveDownloadUrl);
      if (!mounted) return;
      setState(() {
        _verifySuccess = true;
        _verifyMessage = 'Video is accessible at the download URL.';
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _verifySuccess = false;
        _verifyMessage = e.toString();
      });
    } finally {
      if (mounted) setState(() => _verifying = false);
    }
  }

  String _formatSize(int? bytes) {
    if (bytes == null) return 'Unknown size';
    if (bytes < 1024) return '$bytes B';
    if (bytes < 1024 * 1024) return '${(bytes / 1024).toStringAsFixed(1)} KB';
    return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final file = _selectedFile;
    final needsManualUrls = !_isConfigured(widget.uploadUrl);
    final hasDownloadUrl = _isConfigured(_effectiveDownloadUrl);

    return Scaffold(
      appBar: AppBar(
        backgroundColor: colors.inversePrimary,
        title: const Text('R2 MP4 Upload Demo'),
        actions: [
          if (widget.onLogout != null)
            IconButton(
              onPressed: _uploading ? null : widget.onLogout,
              icon: const Icon(Icons.logout),
              tooltip: 'Log out',
            ),
        ],
      ),
      body: Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(24),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 480),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  'Select a small MP4 video and upload it directly to Cloudflare R2.',
                  style: Theme.of(context).textTheme.bodyMedium,
                  textAlign: TextAlign.center,
                ),
                if (needsManualUrls) ...[
                  const SizedBox(height: 16),
                  TextField(
                    controller: _uploadUrlController,
                    enabled: !_uploading,
                    autocorrect: false,
                    decoration: const InputDecoration(
                      labelText: 'UPLOAD_URL',
                      hintText: 'Paste presigned UPLOAD_URL (or pass r2_demo.json)',
                      border: OutlineInputBorder(),
                    ),
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    controller: _downloadUrlController,
                    enabled: !_uploading,
                    autocorrect: false,
                    onChanged: (_) => setState(() {}),
                    decoration: const InputDecoration(
                      labelText: 'DOWNLOAD_URL',
                      hintText: 'Paste presigned DOWNLOAD_URL',
                      border: OutlineInputBorder(),
                    ),
                  ),
                ],
                const SizedBox(height: 20),
                OutlinedButton.icon(
                  onPressed: _uploading ? null : _selectMp4File,
                  icon: const Icon(Icons.upload_file),
                  label: const Text('Select MP4 File'),
                ),
                if (file != null) ...[
                  const SizedBox(height: 16),
                  Card(
                    child: ListTile(
                      leading: const Icon(Icons.movie_outlined),
                      title: Text(file.name),
                      subtitle: Text(_formatSize(file.lengthSync())),
                      trailing: _uploadSuccess
                          ? const Icon(Icons.check_circle, color: Colors.green)
                          : _error != null
                              ? Icon(Icons.error, color: colors.error)
                              : null,
                    ),
                  ),
                ],
                const SizedBox(height: 16),
                FilledButton.icon(
                  onPressed: file == null || _uploading ? null : _upload,
                  icon: const Icon(Icons.cloud_upload),
                  label: Text(_uploading ? 'Uploading...' : 'Upload'),
                ),
                if (_uploading) ...[
                  const SizedBox(height: 16),
                  LinearProgressIndicator(value: _progress),
                  const SizedBox(height: 8),
                  Text(
                    '${(_progress * 100).toStringAsFixed(0)}%',
                    textAlign: TextAlign.center,
                  ),
                  TextButton(
                    onPressed: _cancelToken?.cancel,
                    child: const Text('Cancel'),
                  ),
                ],
                if (_uploadSuccess) ...[
                  const SizedBox(height: 16),
                  const Text(
                    'Upload successful.',
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      color: Colors.green,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  if (hasDownloadUrl) ...[
                    const SizedBox(height: 12),
                    FilledButton.icon(
                      onPressed: _openDownloadUrl,
                      icon: const Icon(Icons.open_in_browser),
                      label: const Text('Open Download URL'),
                    ),
                    const SizedBox(height: 8),
                    OutlinedButton.icon(
                      onPressed: _verifying ? null : _verifyDownload,
                      icon: const Icon(Icons.verified_outlined),
                      label: Text(
                        _verifying ? 'Verifying...' : 'Verify Download',
                      ),
                    ),
                  ],
                ],
                if (_verifyMessage != null) ...[
                  const SizedBox(height: 12),
                  Text(
                    _verifyMessage!,
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      color: _verifySuccess ? Colors.green : colors.error,
                    ),
                  ),
                ],
                if (_error != null) ...[
                  const SizedBox(height: 16),
                  Text(
                    _error!,
                    textAlign: TextAlign.center,
                    style: TextStyle(color: colors.error),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}
