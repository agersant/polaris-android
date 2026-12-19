import 'dart:async';
import 'dart:developer' as developer;
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:polaris/core/client/api/api_client.dart';
import 'package:polaris/core/client/api/v8_dto.dart';
import 'package:polaris/core/client/guest_client.dart';
import 'package:polaris/core/connection.dart' as connection;
import 'package:polaris/core/servers.dart' as servers;

// Where older versions kept their single login; servers.Store migrates these.
const String authHostPreferenceKey = servers.legacyAuthHostPreferenceKey;
const String tokenPreferenceKey = servers.legacyTokenPreferenceKey;
const String usernamePreferenceKey = servers.legacyUsernamePreferenceKey;

enum Error {
  authenticationAlreadyInProgress,
  incorrectCredentials,
  requestFailed,
  requestTimeout,
  unknownError,
}

extension _ToAuthenticationError on APIError {
  Error toAuthenticationError() {
    switch (this) {
      case APIError.unauthorized:
        return Error.incorrectCredentials;
      case APIError.requestFailed:
      case APIError.networkError:
      case APIError.unspecifiedHost:
      case APIError.responseParseError:
      case APIError.unexpectedCacheMiss:
      case APIError.notImplemented:
        return Error.requestFailed;
      case APIError.timeout:
        return Error.requestTimeout;
    }
  }
}

enum State {
  unauthenticated,
  reauthenticating,
  authenticating,
  authenticated,
}

class Manager extends ChangeNotifier {
  final http.Client httpClient;
  final connection.Manager connectionManager;

  State _state = State.unauthenticated;
  State get state => _state;
  String? _token;
  String? get token => _token;
  String? _username;
  String? get username => _username;

  Manager({
    required this.httpClient,
    required this.connectionManager,
  }) {
    connectionManager.addListener(() async => await _onConnectionStateChanged());
    _onConnectionStateChanged();
  }

  Future _onConnectionStateChanged() async {
    if (connectionManager.isConnected()) {
      _setState(State.unauthenticated);
      try {
        await _reauthenticate();
      } catch (e) {
        developer.log("Error during reauthentication", error: e);
      }
    }
  }

  servers.Store get _savedServers => connectionManager.savedServers;

  Future _reauthenticate() async {
    assert(_state == State.unauthenticated);
    await _savedServers.ready;
    final url = connectionManager.url;
    final saved = _savedServers.find(url);
    _token = saved?.token;
    _username = saved?.username;
    if (url == null || saved == null || !saved.hasCredentials) {
      notifyListeners(); // the login form shows the saved username
      return;
    }

    _setState(State.reauthenticating);
    try {
      final guestClient = GuestClient(connectionManager: connectionManager, httpClient: httpClient);
      await guestClient.testConnection(_token);
    } on APIError catch (e) {
      await _clear(url);
      _setState(State.unauthenticated);
      throw e.toAuthenticationError();
    } catch (e) {
      await _clear(url);
      _setState(State.unauthenticated);
      throw Error.unknownError;
    }

    _setState(State.authenticated);
  }

  Future authenticate(String newUsername, String password) async {
    if (_state != State.unauthenticated) {
      throw Error.authenticationAlreadyInProgress;
    }

    _setState(State.authenticating);
    Authorization authorization;
    try {
      final guestClient = GuestClient(connectionManager: connectionManager, httpClient: httpClient);
      authorization = await guestClient.login(newUsername, password);
    } on APIError catch (e) {
      _setState(State.unauthenticated);
      throw e.toAuthenticationError();
    } catch (e) {
      _setState(State.unauthenticated);
      throw Error.unknownError;
    }

    _username = newUsername;
    _token = authorization.token;
    final url = connectionManager.url;
    if (url != null) {
      await _savedServers.saveCredentials(url, newUsername, authorization.token);
    }
    _setState(State.authenticated);
  }

  // Forgets the login for the current server. The server itself stays in the saved list.
  Future logout() async {
    final url = connectionManager.url;
    if (url != null) {
      await _clear(url);
    }
    _setState(State.unauthenticated);
  }

  bool isAuthenticated() {
    return state == State.authenticated;
  }

  void _setState(State newState) {
    if (_state == newState) {
      return;
    }
    _state = newState;
    notifyListeners();
  }

  Future _clear(String url) async {
    _token = null;
    await _savedServers.forgetCredentials(url);
  }
}
