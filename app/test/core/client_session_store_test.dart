import 'package:ai_radio/src/core/session/session.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{});
  });

  test('generates and persists a UUID v4 when none exists', () async {
    final prefs = await SharedPreferences.getInstance();
    final store = ClientSessionStore(prefs);

    expect(store.peek(), isNull);
    final id = await store.getOrCreate();
    expect(isValidUuidV4(id), isTrue);
    expect(id[14], '4');
    expect('89ab'.contains(id[19]), isTrue);
    expect(prefs.getString(ClientSessionStore.storageKey), id);
    expect(await store.getOrCreate(), id);
  });

  test('reuses an existing valid session id', () async {
    const existing = '123e4567-e89b-42d3-a456-426614174000';
    SharedPreferences.setMockInitialValues(<String, Object>{
      ClientSessionStore.storageKey: existing,
    });
    final prefs = await SharedPreferences.getInstance();
    final store = ClientSessionStore(prefs);
    expect(store.peek(), existing);
    expect(await store.getOrCreate(), existing);
  });

  test('replaces an invalid stored id with a fresh UUID v4', () async {
    SharedPreferences.setMockInitialValues(<String, Object>{
      ClientSessionStore.storageKey: 'not-a-uuid',
    });
    final prefs = await SharedPreferences.getInstance();
    final store = ClientSessionStore(prefs);
    expect(store.peek(), isNull);
    final id = await store.getOrCreate();
    expect(isValidUuidV4(id), isTrue);
    expect(id, isNot('not-a-uuid'));
    expect(prefs.getString(ClientSessionStore.storageKey), id);
  });

  test('generates distinct valid UUID v4 values', () {
    final values = <String>{for (var i = 0; i < 200; i++) generateUuidV4()};
    expect(values, hasLength(200));
    for (final value in values) {
      expect(isValidUuidV4(value), isTrue);
      expect(value, hasLength(36));
    }
    expect(isValidUuidV4('123e4567-e89b-12d3-a456-426614174000'), isFalse);
    expect(isValidUuidV4(''), isFalse);
  });

  test('providers load and persist the session id', () async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    final container = ProviderContainer();
    addTearDown(container.dispose);

    final id = await container.read(clientSessionIdProvider.future);
    expect(isValidUuidV4(id), isTrue);
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getString(ClientSessionStore.storageKey), id);
    expect(await container.read(clientSessionIdProvider.future), id);
  });
}
