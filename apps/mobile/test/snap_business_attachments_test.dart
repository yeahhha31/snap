import 'dart:convert';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:snap_mobile/auth_client.dart';
import 'package:snap_mobile/l10n/app_localizations.dart';
import 'package:snap_mobile/snap_business_page.dart';
import 'package:snap_mobile/theme.dart';

final _contents = Uint8List.fromList(utf8.encode('%PDF-1.7'));

final class _Receipt extends PlatformFile {
  @override
  String get name => 'receipt.pdf';

  @override
  int lengthSync() => _contents.length;

  @override
  Stream<Uint8List> readAsByteStream() => Stream.value(_contents);

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _Picker extends FilePickerPlatform {
  Uint8List? saved;

  @override
  Future<PlatformFile?> pickFile({
    String? dialogTitle,
    String? initialDirectory,
    FileType type = FileType.any,
    List<String>? allowedExtensions,
    Function(FilePickerStatus)? onFileLoading,
    int compressionQuality = 0,
    AndroidOptions androidOptions = const AndroidOptions(),
    DarwinOptions darwinOptions = const DarwinOptions(),
    WindowsOptions windowsOptions = const WindowsOptions(),
    LinuxOptions linuxOptions = const LinuxOptions(),
    WebOptions webOptions = const WebOptions(),
  }) async {
    expect(type, FileType.custom);
    expect(allowedExtensions, contains('pdf'));
    return _Receipt();
  }

  @override
  Future<Uri?> saveFile({
    required String fileName,
    required Uint8List bytes,
    required String mimeType,
    String? dialogTitle,
    String? initialDirectory,
    List<String>? allowedExtensions,
    Function(FilePickerStatus)? onFileSaving,
    DarwinOptions darwinOptions = const DarwinOptions(),
    WindowsOptions windowsOptions = const WindowsOptions(),
    LinuxOptions linuxOptions = const LinuxOptions(),
    WebOptions webOptions = const WebOptions(),
  }) async {
    expect(fileName, 'receipt.pdf');
    expect(mimeType, 'application/pdf');
    saved = bytes;
    return Uri.file('/receipt.pdf');
  }
}

void main() {
  testWidgets('expense attachment retries, downloads and removes a receipt', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(430, 1000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final original = FilePickerPlatform.instance;
    final picker = _Picker();
    FilePickerPlatform.instance = picker;
    addTearDown(() => FilePickerPlatform.instance = original);

    const attachmentPath = 'business/entries/expense-id/attachments';
    String? uploadPath;
    Map<String, dynamic>? stored;
    Future<Map<String, dynamic>> request(
      String path, {
      String? method,
      Map<String, dynamic>? payload,
    }) async {
      if (path == 'business/overview') {
        return {
          'items': [
            {
              'id': 'expense-id',
              'kind': 'expense',
              'description': 'Hosting',
              'currency': 'EUR',
              'booked_on': '2026-12-01',
              'amount_minor': 950,
            },
          ],
          'totals': [],
          'has_more': false,
        };
      }
      if (path == attachmentPath) {
        return {
          'items': [?stored],
        };
      }
      expect(path, startsWith('$attachmentPath/'));
      if (method == 'PUT') {
        expect(payload, {
          'filename': 'receipt.pdf',
          'data': base64Encode(_contents),
        });
        if (uploadPath == null) {
          uploadPath = path;
          throw const AuthFailure(503);
        }
        expect(path, uploadPath);
        return stored = {
          'id': path.split('/').last,
          'filename': 'receipt.pdf',
          'content_type': 'application/pdf',
          'size': _contents.length,
        };
      }
      expect(path, uploadPath);
      if (method == 'DELETE') {
        stored = null;
        return {};
      }
      return {...stored!, 'data': base64Encode(_contents)};
    }

    await tester.pumpWidget(
      MaterialApp(
        theme: snapTheme(Brightness.dark),
        locale: const Locale('en'),
        supportedLocales: AppLocalizations.supportedLocales,
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        home: SnapBusinessPage(
          request: request,
          onBack: () {},
          onAccessExpired: () => fail('Unexpected access expiry'),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byType(PopupMenuButton<String>));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Receipts and documents'));
    await tester.pumpAndSettle();
    expect(find.text('No attachments yet'), findsOneWidget);

    await tester.tap(find.text('Attach file'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Retry'));
    await tester.pumpAndSettle();
    expect(find.text('receipt.pdf'), findsOneWidget);
    await tester.tap(find.byTooltip('Save file'));
    await tester.pumpAndSettle();
    expect(picker.saved, _contents);
    await tester.tap(find.byTooltip('Remove attachment'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(TextButton, 'Remove attachment'));
    await tester.pumpAndSettle();
    expect(find.text('No attachments yet'), findsOneWidget);
    expect(stored, isNull);
  });
}
