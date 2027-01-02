import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jidar/fake_backend.dart';
import 'package:jidar/models.dart';
import 'package:jidar/screens/vault_shell.dart';
import 'package:jidar/state/vault_controller.dart';
import 'package:jidar/theme.dart';
import 'package:material_ui/material_ui.dart';

class _FailingReminderBackend extends FakeVaultBackend {
  @override
  Future<VaultReminder> createReminder(
    int handle,
    String collectionId, {
    required String title,
    required String note,
    required int remindAt,
    required String itemType,
    required String itemId,
  }) async {
    throw StateError('cannot save right now');
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final recordedToasts = <(String, String)>[];
  setUpAll(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(const MethodChannel('jidar/platform'), (call) async {
      if (call.method == 'helloAvailable' || call.method == 'helloHasKey') return false;
      if (call.method == 'setCaptureProtection') return false;
      if (call.method == 'showToast') {
        final args = Map<String, dynamic>.from(call.arguments as Map);
        recordedToasts.add(('${args['title']}', '${args['body']}'));
        return null;
      }
      return null;
    });
  });

  Future<VaultController> pumpShell(
    WidgetTester tester,
    FakeVaultBackend backend, {
    VaultController? controller,
  }) async {
    final c = controller ?? VaultController(backend: backend, vaultPath: 'vault');
    if (controller == null) addTearDown(c.dispose);
    if (!c.unlocked) {
      await c.init();
      expect(await c.unlock('correct-secret'), isTrue);
    }
    await tester.pumpWidget(MaterialApp(
      theme: buildJidarTheme(Brightness.light),
      home: VaultShell(
        controller: c,
        thumbnailGenerator: (file, source) async => null,
      ),
    ));
    await tester.pumpAndSettle();
    return c;
  }

  Future<void> tapKey(WidgetTester tester, String key) async {
    final finder = find.byKey(Key(key));
    await tester.ensureVisible(finder);
    await tester.pumpAndSettle();
    await tester.tap(finder);
    await tester.pumpAndSettle();
  }

  testWidgets('reminders save, validate, link, edit, complete and delete', (tester) async {
    tester.view.physicalSize = const Size(1400, 1600);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final backend = FakeVaultBackend();
    await backend.createVault('vault', 'correct-secret');
    final controller = await pumpShell(tester, backend);
    final defaultCollection = controller.defaultCollection!;
    final backendHandle = await backend.unlock('vault', 'correct-secret');
    final expiry = DateTime.now().millisecondsSinceEpoch ~/ 1000 + 5 * 86400;
    await controller.createDocument(
      category: 'passport',
      title: 'Passport',
      number: 'P-1',
      issueDate: 0,
      expiry: expiry,
      notes: '',
      customFields: const [],
    );
    await tester.pumpAndSettle();
    final document = controller.documents.single;

    await tapKey(tester, 'section-expiring');
    expect(find.text('Reminders'), findsWidgets);
    expect(find.byKey(const Key('new-reminder-button')), findsOneWidget);
    expect(find.byKey(const Key('reminders-empty')), findsOneWidget);
    // Existing expiry reminders still appear in the same section.
    expect(find.byKey(const Key('expiring-document-Passport')), findsOneWidget);
    expect(
      find.text('IDs, cards and secrets expiring or overdue within 30 days in Default Storage.'),
      findsOneWidget,
    );

    // Validation: a reminder needs a title.
    await tapKey(tester, 'new-reminder-button');
    expect(find.text('New reminder'), findsWidgets);
    expect(find.byKey(const Key('reminder-date')), findsOneWidget);
    expect(find.byKey(const Key('reminder-time')), findsOneWidget);
    await tester.tap(find.byKey(const Key('reminder-save')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('reminder-error')), findsOneWidget);
    expect(find.text('Give the reminder a title.'), findsOneWidget);
    expect(find.byKey(const Key('reminder-title')), findsOneWidget);

    // Date and time pickers open and cancel without changing the draft.
    await tester.tap(find.byKey(const Key('reminder-date')));
    await tester.pumpAndSettle();
    expect(find.text('Remind me on'), findsOneWidget);
    await tester.tap(find.descendant(
      of: find.ancestor(of: find.text('Remind me on'), matching: find.byType(Dialog)),
      matching: find.text('Cancel'),
    ));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('reminder-time')));
    await tester.pumpAndSettle();
    expect(find.text('Remind me at'), findsOneWidget);
    await tester.tap(find.descendant(
      of: find.ancestor(of: find.text('Remind me at'), matching: find.byType(Dialog)),
      matching: find.text('Cancel'),
    ));
    await tester.pumpAndSettle();

    await tester.enterText(find.byKey(const Key('reminder-title')), 'Renew passport');
    await tester.enterText(find.byKey(const Key('reminder-note')), 'Bring the old passport');
    await tester.tap(find.byKey(const Key('reminder-item-link')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Document · Passport').last);
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('reminder-error')), findsNothing);
    await tester.tap(find.byKey(const Key('reminder-save')));
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('reminder-title')), findsNothing, reason: 'dialog closed on save');
    expect(find.text('Reminder saved.'), findsOneWidget);
    expect(find.text('Renew passport'), findsOneWidget);
    expect(find.text('Bring the old passport'), findsOneWidget);
    expect(find.text('Upcoming'), findsOneWidget);
    expect(find.text('Linked: Document · Passport'), findsOneWidget);
    final created = controller.reminders.single;
    expect(created.title, 'Renew passport');
    expect(created.note, 'Bring the old passport');
    expect(created.itemType, 'document');
    expect(created.itemId, document.id);
    expect(created.done, isFalse);
    expect(find.byKey(Key('reminder-status-${created.id}')), findsOneWidget);
    expect(
      tester.widget<Text>(find.descendant(
        of: find.byKey(Key('reminder-status-${created.id}')),
        matching: find.byType(Text),
      )).data,
      isNot('Overdue'),
    );

    // Saved to the backend and readable from a fresh session.
    var stored = await backend.listReminders(backendHandle, defaultCollection.id);
    expect(stored.single.title, 'Renew passport');
    expect(stored.single.note, 'Bring the old passport');
    expect(stored.single.itemType, 'document');
    expect(find.byKey(const Key('expiring-document-Passport')), findsOneWidget);

    // Open the linked item from the reminder menu.
    await tapKey(tester, 'reminder-menu-${created.id}');
    await tester.tap(find.text('Open linked item'));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('document-title')), findsOneWidget);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();

    // Edit the reminder in place.
    await tester.tap(find.byKey(Key('reminder-${created.id}')));
    await tester.pumpAndSettle();
    expect(find.text('Edit reminder'), findsOneWidget);
    expect(
      tester.widget<TextField>(find.byKey(const Key('reminder-title'))).controller!.text,
      'Renew passport',
    );
    expect(
      tester.widget<TextField>(find.byKey(const Key('reminder-note'))).controller!.text,
      'Bring the old passport',
    );
    await tester.enterText(find.byKey(const Key('reminder-title')), 'Renew passport (urgent)');
    await tester.tap(find.byKey(const Key('reminder-save')));
    await tester.pumpAndSettle();
    expect(find.text('Reminder updated.'), findsOneWidget);
    expect(find.text('Renew passport (urgent)'), findsOneWidget);
    expect(find.text('Renew passport'), findsNothing);
    stored = await backend.listReminders(backendHandle, defaultCollection.id);
    expect(stored.single.title, 'Renew passport (urgent)');
    expect(stored.single.note, 'Bring the old passport');
    expect(stored.single.itemId, document.id);

    // Mark done and back to upcoming.
    await tester.tap(find.byKey(Key('reminder-done-${created.id}')));
    await tester.pumpAndSettle();
    expect(controller.reminders.single.done, isTrue);
    expect(find.text('Done'), findsWidgets);
    expect(find.text('Upcoming'), findsNothing);
    stored = await backend.listReminders(backendHandle, defaultCollection.id);
    expect(stored.single.done, isTrue);
    await tester.tap(find.byKey(Key('reminder-done-${created.id}')));
    await tester.pumpAndSettle();
    expect(controller.reminders.single.done, isFalse);
    expect(find.text('Upcoming'), findsOneWidget);

    // Delete the reminder.
    await tapKey(tester, 'reminder-menu-${created.id}');
    await tester.tap(find.text('Delete'));
    await tester.pumpAndSettle();
    expect(find.text('Reminder deleted.'), findsOneWidget);
    expect(find.text('Renew passport (urgent)'), findsNothing);
    expect(find.byKey(const Key('reminders-empty')), findsOneWidget);
    expect(controller.reminders, isEmpty);
    stored = await backend.listReminders(backendHandle, defaultCollection.id);
    expect(stored, isEmpty);
    // The expiry list is unaffected by reminder changes.
    expect(find.byKey(const Key('expiring-document-Passport')), findsOneWidget);
    await backend.lock(backendHandle);
  });

  testWidgets('overdue, upcoming and done reminders are organised in groups', (tester) async {
    tester.view.physicalSize = const Size(1400, 1600);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final backend = FakeVaultBackend();
    await backend.createVault('vault', 'correct-secret');
    final controller = await pumpShell(tester, backend);
    await controller.createNote();
    await controller.updateNote(controller.notes.single.id, 'Call plumber', 'Wednesday');
    await tester.pumpAndSettle();
    final note = controller.notes.single;
    final now = DateTime.now().millisecondsSinceEpoch ~/ 1000;
    final overdue = await controller.createReminder(
      title: 'Pay electricity bill',
      note: 'Overdue task',
      remindAt: now - 7200,
    );
    final upcoming = await controller.createReminder(
      title: 'Dentist appointment',
      note: 'Bring insurance card',
      remindAt: now + 3 * 86400,
    );
    final linked = await controller.createReminder(
      title: 'Call back about sink',
      remindAt: now + 86400,
      itemType: 'note',
      itemId: note.id,
    );
    final done = await controller.createReminder(
      title: 'Already handled',
      remindAt: now + 2 * 86400,
    );
    await controller.setReminderDone(done!.id, true);
    await tester.pumpAndSettle();

    await tapKey(tester, 'section-expiring');
    expect(find.text('Overdue'), findsWidgets);
    expect(find.text('Upcoming'), findsOneWidget);
    expect(find.text('Done'), findsWidgets);
    expect(find.text('Overdue task'), findsOneWidget);
    expect(find.text('Bring insurance card'), findsOneWidget);
    expect(find.text('Linked: Note · Call plumber'), findsOneWidget);
    expect(
      tester.widget<Text>(find.descendant(
        of: find.byKey(Key('reminder-status-${overdue!.id}')),
        matching: find.byType(Text),
      )).data,
      'Overdue',
    );
    expect(
      tester.widget<Text>(find.descendant(
        of: find.byKey(Key('reminder-status-${done.id}')),
        matching: find.byType(Text),
      )).data,
      'Done',
    );
    expect(
      tester.widget<Text>(find.descendant(
        of: find.byKey(Key('reminder-status-${upcoming!.id}')),
        matching: find.byType(Text),
      )).data,
      'In 3 days',
    );
    expect(
      tester.widget<Text>(find.descendant(
        of: find.byKey(Key('reminder-status-${linked!.id}')),
        matching: find.byType(Text),
      )).data,
      'Tomorrow',
    );

    // Linked item opens from the reminder menu.
    await tapKey(tester, 'reminder-menu-${linked.id}');
    await tester.tap(find.text('Open linked item'));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('note-title')), findsOneWidget);
    await tester.tap(find.text('Close'));
    await tester.pumpAndSettle();
  });

  testWidgets('reminders persist across locking, restarting and unlocking the vault',
      (tester) async {
    tester.view.physicalSize = const Size(1400, 1600);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final backend = FakeVaultBackend();
    await backend.createVault('vault', 'correct-secret');
    final controller = await pumpShell(tester, backend);
    final now = DateTime.now().millisecondsSinceEpoch ~/ 1000;
    await controller.createReminder(
      title: 'Book flight',
      note: 'Window seat',
      remindAt: now + 4 * 86400,
    );
    await controller.createReminder(
      title: 'Water plants',
      remindAt: now - 3600,
    );
    await tester.pumpAndSettle();
    final plantId = controller.reminders.singleWhere((r) => r.title == 'Water plants').id;
    await controller.setReminderDone(plantId, true);
    await tester.pumpAndSettle();
    expect(controller.reminders.length, 2);

    await controller.lock();
    final reopened = VaultController(backend: backend, vaultPath: 'vault');
    addTearDown(reopened.dispose);
    await pumpShell(tester, backend, controller: reopened);

    await tapKey(tester, 'section-expiring');
    expect(find.text('Book flight'), findsOneWidget);
    expect(find.text('Window seat'), findsOneWidget);
    expect(find.text('Water plants'), findsOneWidget);
    expect(find.text('Upcoming'), findsOneWidget);
    expect(find.text('Done'), findsWidgets);
    expect(reopened.reminders.length, 2);
    final reopenedPlant = reopened.reminders.singleWhere((r) => r.id == plantId);
    expect(reopenedPlant.done, isTrue);

    // Editing after reopen also persists.
    final flight = reopened.reminders.singleWhere((r) => r.title == 'Book flight');
    await reopened.updateReminder(
      flight.id,
      title: 'Book flight and hotel',
      note: 'Window seat',
      remindAt: flight.remindAt,
      itemType: '',
      itemId: '',
      done: false,
    );
    await reopened.lock();
    final third = VaultController(backend: backend, vaultPath: 'vault');
    addTearDown(third.dispose);
    await pumpShell(tester, backend, controller: third);
    await tapKey(tester, 'section-expiring');
    expect(find.text('Book flight and hotel'), findsOneWidget);
    expect(find.text('Book flight'), findsNothing);
  });

  testWidgets('a save failure is shown in the reminder dialog without losing the draft',
      (tester) async {
    tester.view.physicalSize = const Size(1400, 1600);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final backend = _FailingReminderBackend();
    await backend.createVault('vault', 'correct-secret');
    await pumpShell(tester, backend);
    await tapKey(tester, 'section-expiring');
    await tapKey(tester, 'new-reminder-button');
    await tester.enterText(find.byKey(const Key('reminder-title')), 'Save me');
    await tester.enterText(find.byKey(const Key('reminder-note')), 'Keep this note');
    await tester.tap(find.byKey(const Key('reminder-save')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('reminder-error')), findsOneWidget);
    expect(find.text('cannot save right now'), findsOneWidget);
    expect(find.byKey(const Key('reminder-title')), findsOneWidget);
    expect(
      tester.widget<TextField>(find.byKey(const Key('reminder-note'))).controller!.text,
      'Keep this note',
    );
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('reminder-title')), findsNothing);
  });

  testWidgets('due reminders reuse the local notification path and respect title privacy',
      (tester) async {
    tester.view.physicalSize = const Size(1400, 1600);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final backend = FakeVaultBackend();
    await backend.createVault('vault', 'correct-secret');
    final controller = await pumpShell(tester, backend);
    recordedToasts.clear();
    final now = DateTime.now().millisecondsSinceEpoch ~/ 1000;
    await controller.createReminder(title: 'Private reminder', remindAt: now - 60);
    await tester.pumpAndSettle();
    final privateNotice = recordedToasts.where((t) => t.$1 == 'Jidar — reminder').toList();
    expect(privateNotice, hasLength(1));
    expect(privateNotice.single.$2, 'You have a reminder due.');
    expect(privateNotice.single.$2.contains('Private reminder'), isFalse);

    await controller.setNotificationTitles(true);
    recordedToasts.clear();
    await controller.createReminder(title: 'Visible reminder', remindAt: now - 30);
    await tester.pumpAndSettle();
    final visibleNotice = recordedToasts.where((t) => t.$1 == 'Jidar — reminder').toList();
    expect(visibleNotice, hasLength(1));
    expect(visibleNotice.single.$2, '“Visible reminder” is due.');
  });
}
