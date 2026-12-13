import 'dart:convert';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:material_ui/material_ui.dart';

import 'auth_client.dart';
import 'finance_page.dart';
import 'l10n/app_localizations.dart';
import 'snap_business_payouts.dart';

class BusinessAttachmentsDialog extends StatefulWidget {
  const BusinessAttachmentsDialog({
    super.key,
    required this.entryId,
    required this.request,
  });

  final String entryId;
  final BusinessRequest request;

  @override
  State<BusinessAttachmentsDialog> createState() =>
      _BusinessAttachmentsDialogState();
}

class _BusinessAttachmentsDialogState extends State<BusinessAttachmentsDialog> {
  static const _maxBytes = 5 * 1024 * 1024;
  static const _maxFiles = 10;
  List<Map<String, dynamic>>? _files;
  ({String id, String filename, String data})? _pending;
  bool _busy = false;
  String? _error;

  String get _path => 'business/entries/${widget.entryId}/attachments';

  @override
  void initState() {
    super.initState();
    _perform(_load);
  }

  Future<void> _perform(Future<void> Function() action) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await action();
    } on AuthFailure catch (error) {
      if (!mounted) return;
      if (error.status == 401 || error.status == 403) {
        Navigator.pop(context, true);
        return;
      }
      if (error.status >= 400 &&
          error.status < 500 &&
          error.status != 408 &&
          error.status != 429) {
        _pending = null;
      }
      final text = AppLocalizations.of(context)!;
      _error = switch (error.status) {
        413 => text.businessAttachmentTooLarge,
        415 || 422 => text.businessAttachmentInvalid,
        _ => text.financeSaveFailed,
      };
    } on Exception {
      if (mounted) _error = AppLocalizations.of(context)!.financeSaveFailed;
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _load() async {
    final result = await widget.request(_path);
    _files = (result['items'] as List).cast<Map<String, dynamic>>();
  }

  Future<void> _add() => _perform(() async {
    final file = await FilePicker.pickFile(
      type: FileType.custom,
      allowedExtensions: const ['pdf', 'jpg', 'jpeg', 'png'],
    );
    if (!mounted || file == null) return;
    if ((file.lengthSync() ?? 0) > _maxBytes) throw const AuthFailure(413);
    final bytes = BytesBuilder(copy: false);
    await for (final chunk in file.readAsByteStream()) {
      if (bytes.length + chunk.length > _maxBytes) {
        throw const AuthFailure(413);
      }
      bytes.add(chunk);
    }
    if (!mounted) return;
    _pending = (
      id: newLedgerId(),
      filename: file.name,
      data: base64Encode(bytes.takeBytes()),
    );
    await _sendPending();
  });

  Future<void> _sendPending() async {
    final pending = _pending!;
    final added = await widget.request(
      '$_path/${pending.id}',
      method: 'PUT',
      payload: {'filename': pending.filename, 'data': pending.data},
    );
    _files = [..._files!, added];
    _pending = null;
  }

  Future<void> _download(Map<String, dynamic> file) => _perform(() async {
    final result = await widget.request('$_path/${file['id']}');
    if (!mounted) return;
    await FilePicker.saveFile(
      fileName: result['filename'] as String,
      bytes: base64Decode(result['data'] as String),
      mimeType: result['content_type'] as String,
    );
  });

  Future<void> _remove(Map<String, dynamic> file) async {
    final text = AppLocalizations.of(context)!;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(text.businessAttachmentRemove),
        content: Text(file['filename'] as String),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: Text(MaterialLocalizations.of(context).cancelButtonLabel),
          ),
          TextButton(
            onPressed: () => Navigator.pop(context, true),
            child: Text(text.businessAttachmentRemove),
          ),
        ],
      ),
    );
    if (!mounted || confirmed != true) return;
    await _perform(() async {
      await widget.request('$_path/${file['id']}', method: 'DELETE');
      _files = _files!.where((item) => item['id'] != file['id']).toList();
    });
  }

  @override
  Widget build(BuildContext context) {
    final text = AppLocalizations.of(context)!;
    final files = _files;
    return AlertDialog(
      scrollable: true,
      title: Text(text.businessAttachments),
      content: SizedBox(
        width: 440,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (_busy) const LinearProgressIndicator(),
            if (files != null) ...[
              if (files.isEmpty) Text(text.businessAttachmentEmpty),
              for (final file in files)
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  title: Text(file['filename'] as String),
                  onTap: _busy || _pending != null
                      ? null
                      : () => _download(file),
                  leading: const Icon(Icons.attach_file),
                  trailing: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      IconButton(
                        tooltip: text.businessAttachmentDownload,
                        onPressed: _busy || _pending != null
                            ? null
                            : () => _download(file),
                        icon: const Icon(Icons.download_outlined),
                      ),
                      IconButton(
                        tooltip: text.businessAttachmentRemove,
                        onPressed: _busy || _pending != null
                            ? null
                            : () => _remove(file),
                        icon: const Icon(Icons.delete_outline),
                      ),
                    ],
                  ),
                ),
              const SizedBox(height: 8),
              Text(text.businessAttachmentLimits),
            ],
            if (_error case final error?)
              Text(
                error,
                style: TextStyle(color: Theme.of(context).colorScheme.error),
              ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: _busy ? null : () => Navigator.pop(context),
          child: Text(text.close),
        ),
        if (files == null && !_busy)
          TextButton(
            onPressed: () => _perform(_load),
            child: Text(text.businessAttachmentRetry),
          ),
        if (files != null && files.length < _maxFiles)
          FilledButton(
            onPressed: _busy
                ? null
                : _pending == null
                ? _add
                : () => _perform(_sendPending),
            child: Text(
              _pending == null
                  ? text.businessAttachmentAdd
                  : text.businessAttachmentRetry,
            ),
          ),
      ],
    );
  }
}
