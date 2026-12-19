import 'harness.dart';
import 'mock/http_client.dart' as client;
import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:polaris/core/authentication.dart' as authentication;
import 'package:polaris/core/connection.dart' as connection;
import 'package:polaris/core/servers.dart' as servers;
import 'package:polaris/main.dart' show PolarisApp;
import 'package:polaris/ui/collection/page.dart' show CollectionPage;
import 'package:polaris/ui/startup/page.dart' show StartupPage;
import 'package:polaris/ui/strings.dart';
import 'package:shared_preferences/shared_preferences.dart';

// Same mock server, different address: enough for the app to treat it as a second server.
const otherHostURI = '${client.goodHostURI}:8080';

final startupPage = find.byType(StartupPage);
final urlInputField = find.widgetWithText(TextFormField, serverURLFieldLabel);
final connectButton = find.widgetWithText(ElevatedButton, connectButtonLabel);
final usernameInputField = find.widgetWithText(TextFormField, usernameFieldLabel);
final passwordInputField = find.widgetWithText(TextFormField, passwordFieldLabel);
final loginButton = find.widgetWithText(ElevatedButton, loginButtonLabel);

// Tokens go in secure storage, the rest in preferences, as the app stores them.
Map<String, String> secureTokens(List<servers.SavedServer> list) =>
    {for (final s in list.where((s) => s.token != null)) servers.Store.tokenKey(s.url): s.token!};

String savedServersJson(List<servers.SavedServer> list) =>
    '[${list.map((s) => '{"url":"${s.url}","lastUsed":${s.lastUsed.millisecondsSinceEpoch}'
        '${s.username != null ? ',"username":"${s.username}"' : ''}'
        '${s.name != null ? ',"name":"${s.name}"' : ''}}').join(',')}]';

Future<void> openDrawer(WidgetTester tester) async {
  final ScaffoldState scaffold = tester.firstState(find.descendant(
    of: find.byType(CollectionPage),
    matching: find.byType(Scaffold),
  ));
  scaffold.openDrawer();
  await tester.pumpAndSettle();
}

void main() {
  group('Store', () {
    test('moves the old single login into the saved list', () async {
      SharedPreferences.setMockInitialValues({
        servers.lastHostPreferenceKey: client.goodHostURI,
        authentication.authHostPreferenceKey: client.goodHostURI,
        authentication.tokenPreferenceKey: 'auth-token',
        authentication.usernamePreferenceKey: 'good-username',
      });

      FlutterSecureStorage.setMockInitialValues({});

      final store = servers.Store();
      await store.ready;

      final saved = store.find(client.goodHostURI);
      expect(saved?.username, 'good-username');
      expect(saved?.token, 'auth-token');
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getString(authentication.tokenPreferenceKey), isNull);
      expect(prefs.getString(authentication.authHostPreferenceKey), isNull);
      expect(prefs.getString(servers.serversPreferenceKey), isNot(contains('auth-token')));
      expect(await const FlutterSecureStorage().read(key: servers.Store.tokenKey(client.goodHostURI)), 'auth-token');
    });

    test('keeps tokens in secure storage, never in preferences', () async {
      SharedPreferences.setMockInitialValues({});
      FlutterSecureStorage.setMockInitialValues({});
      const secure = FlutterSecureStorage();

      final store = servers.Store();
      await store.saveCredentials('http://a', 'user', 'secret-token');
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getString(servers.serversPreferenceKey), isNot(contains('secret-token')));
      expect(await secure.read(key: servers.Store.tokenKey('http://a')), 'secret-token');

      final reloaded = servers.Store();
      await reloaded.ready;
      expect(reloaded.find('http://a')?.hasCredentials, isTrue);

      await reloaded.forgetCredentials('http://a');
      expect(await secure.read(key: servers.Store.tokenKey('http://a')), isNull);
      await reloaded.saveCredentials('http://a', 'user', 'secret-token');
      await reloaded.remove('http://a');
      expect(await secure.read(key: servers.Store.tokenKey('http://a')), isNull);
    });

    test('moves a token saved in the server list into secure storage', () async {
      SharedPreferences.setMockInitialValues({
        servers.serversPreferenceKey: '[{"url":"http://a","username":"u","token":"plain-token","lastUsed":1}]',
      });
      FlutterSecureStorage.setMockInitialValues({});

      final store = servers.Store();
      await store.ready;
      expect(store.find('http://a')?.token, 'plain-token');
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getString(servers.serversPreferenceKey), isNot(contains('plain-token')));
      expect(await const FlutterSecureStorage().read(key: servers.Store.tokenKey('http://a')), 'plain-token');
    });

    test('lists the most recently used server first and renames and removes', () async {
      SharedPreferences.setMockInitialValues({});
      FlutterSecureStorage.setMockInitialValues({});
      final store = servers.Store();
      await store.remember('http://a');
      await Future<void>.delayed(const Duration(milliseconds: 2));
      await store.remember('http://b');
      expect(store.servers.map((s) => s.url), ['http://b', 'http://a']);

      await store.rename('http://a', '  Living room  ');
      expect(store.find('http://a')?.label, 'Living room');
      await store.rename('http://a', '');
      expect(store.find('http://a')?.label, 'a');

      await store.remove('http://b');
      expect(store.servers.map((s) => s.url), ['http://a']);

      final reloaded = servers.Store();
      await reloaded.ready;
      expect(reloaded.servers.map((s) => s.url), ['http://a']);
    });

    test('shows the host and port, not the scheme', () {
      expect(servers.displayHost('http://music.local:5050'), 'music.local:5050');
      expect(servers.displayHost('https://example.com/polaris'), 'example.com/polaris');
    });
  });

  testWidgets('Connecting and logging in saves the server and its login', (WidgetTester tester) async {
    await Harness.create();
    await tester.pumpWidget(const PolarisApp());

    await tester.enterText(urlInputField, client.goodHostURI);
    await tester.tap(connectButton);
    await tester.pumpAndSettle();
    await tester.enterText(usernameInputField, 'good-username');
    await tester.enterText(passwordInputField, 'good-password');
    await tester.tap(loginButton);
    await tester.pumpAndSettle();
    expect(startupPage, findsNothing);

    final saved = getIt<connection.Manager>().savedServers.find(client.goodHostURI);
    expect(saved?.username, 'good-username');
    expect(saved?.hasCredentials, isTrue);
  });

  testWidgets('Connect screen offers saved servers and logs straight in', (WidgetTester tester) async {
    final saved = [
      servers.SavedServer(
          url: client.goodHostURI,
          name: 'Home',
          username: 'good-username',
          token: 'auth-token',
          lastUsed: DateTime(2026)),
    ];
    await Harness.create(
      preferences: {servers.serversPreferenceKey: savedServersJson(saved)},
      secureValues: secureTokens(saved),
    );
    await tester.pumpWidget(const PolarisApp());
    await tester.pumpAndSettle();

    expect(find.text(savedServersLabel), findsOneWidget);
    await tester.tap(find.widgetWithText(ActionChip, 'Home'));
    await tester.pumpAndSettle();
    expect(startupPage, findsNothing);
  });

  testWidgets('Switching servers from the drawer keeps each login', (WidgetTester tester) async {
    final saved = [
      servers.SavedServer(
          url: client.goodHostURI,
          name: 'Home',
          username: 'good-username',
          token: 'auth-token',
          lastUsed: DateTime(2026, 2)),
      servers.SavedServer(
          url: otherHostURI, name: 'Cabin', username: 'cabin-user', token: 'other-token', lastUsed: DateTime(2026, 1)),
    ];
    await Harness.create(
      preferences: {
        connection.hostPreferenceKey: client.goodHostURI,
        servers.serversPreferenceKey: savedServersJson(saved),
      },
      secureValues: secureTokens(saved),
    );
    await tester.pumpWidget(const PolarisApp());
    await tester.pumpAndSettle();
    expect(startupPage, findsNothing);

    await openDrawer(tester);
    await tester.tap(find.text(drawerSwitchServer));
    await tester.pumpAndSettle();
    expect(find.text(serversTitle), findsOneWidget);
    expect(find.textContaining(currentServer), findsOneWidget);

    await tester.tap(find.text('Cabin'));
    await tester.pumpAndSettle();
    expect(startupPage, findsNothing);
    expect(getIt<connection.Manager>().url, otherHostURI);
    expect(getIt<authentication.Manager>().username, 'cabin-user');
  });

  testWidgets('Add a server opens an empty connect screen', (WidgetTester tester) async {
    await Harness.reconnect();
    await tester.pumpWidget(const PolarisApp());
    await tester.pumpAndSettle();

    await openDrawer(tester);
    await tester.tap(find.text(drawerSwitchServer));
    await tester.pumpAndSettle();
    await tester.tap(find.text(addServer));
    await tester.pumpAndSettle();

    final inputField = urlInputField.evaluate().single.widget as TextFormField;
    expect(inputField.controller?.text, isEmpty);
    expect(find.widgetWithText(ActionChip, client.goodHost), findsOneWidget);
  });

  testWidgets('Log out forgets the login but keeps the server', (WidgetTester tester) async {
    await Harness.reconnect();
    await tester.pumpWidget(const PolarisApp());
    await tester.pumpAndSettle();

    await openDrawer(tester);
    await tester.tap(find.text(drawerLogOut));
    await tester.pumpAndSettle();
    expect(connectButton, findsOneWidget);

    final saved = getIt<connection.Manager>().savedServers.find(client.goodHostURI);
    expect(saved, isNotNull);
    expect(saved?.hasCredentials, isFalse);
    expect(saved?.username, 'good-username');

    await tester.tap(find.widgetWithText(ActionChip, client.goodHost));
    await tester.pumpAndSettle();
    expect(loginButton, findsOneWidget);
    final usernameField = usernameInputField.evaluate().single.widget as TextFormField;
    expect(usernameField.controller?.text, 'good-username');
  });
}
