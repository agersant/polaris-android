import 'dart:async';
import 'dart:developer' as developer;
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:polaris/core/client/api/api_client.dart';
import 'package:polaris/core/client/api/v8_dto.dart' as dto;
import 'package:polaris/core/client/guest_client.dart';
import 'package:polaris/core/servers.dart' as servers;
import 'package:shared_preferences/shared_preferences.dart';

const String hostPreferenceKey = servers.lastHostPreferenceKey;

abstract class ManagerInterface {
  String? get url;
  int? get apiVersion;
}

enum Error {
  connectionAlreadyInProgress,
  unsupportedAPIVersion,
  networkError,
  requestFailed,
  requestTimeout,
  unknownError,
}

extension _ToConnectionError on APIError {
  Error toConnectionError() {
    switch (this) {
      case APIError.unauthorized:
      case APIError.requestFailed:
      case APIError.responseParseError:
      case APIError.unexpectedCacheMiss:
        return Error.requestFailed;
      case APIError.networkError:
      case APIError.unspecifiedHost:
        return Error.networkError;
      case APIError.timeout:
        return Error.requestTimeout;
      case APIError.notImplemented:
        return Error.unsupportedAPIVersion;
    }
  }
}

enum State {
  disconnected,
  connecting,
  reconnecting,
  connected,
  offlineMode,
}

class Manager extends ChangeNotifier implements ManagerInterface {
  http.Client httpClient;

  // Every server this device has connected to, with the saved login for each.
  final servers.Store savedServers;

  State _state = State.disconnected;
  State get state => _state;

  String? _url;
  @override
  String? get url => _url;

  int? _apiVersion;
  @override
  int? get apiVersion => _apiVersion;

  State? _previousState;
  State? get previousState => _previousState;

  Manager({required this.httpClient, servers.Store? savedServers}) : savedServers = savedServers ?? servers.Store() {
    reconnect();
  }

  Future reconnect() async {
    assert(_state == State.disconnected);
    SharedPreferences prefs = await SharedPreferences.getInstance();
    _url = prefs.getString(hostPreferenceKey);
    if (_url?.isEmpty ?? true) {
      return;
    }

    _setState(State.reconnecting);
    try {
      await _tryConnect();
    } catch (e) {
      developer.log("Error during reconnect", error: e);
    }
  }

  Future connect(String newURL) async {
    if (_state != State.disconnected) {
      throw Error.connectionAlreadyInProgress;
    }

    _setURL(newURL);
    _setState(State.connecting);
    return await _tryConnect();
  }

  // Pass forgetURL to start from an empty server field, for example to add another server.
  void disconnect({bool forgetURL = false}) {
    if (forgetURL) {
      _url = null;
    }
    _setState(State.disconnected);
  }

  // Leaves the current server (which clears the queue) and connects to a saved or new one.
  Future switchTo(String newURL) async {
    if (_state == State.connecting || _state == State.reconnecting) {
      throw Error.connectionAlreadyInProgress;
    }
    if (_state != State.disconnected) {
      disconnect();
    }
    return await connect(newURL);
  }

  bool isConnected() {
    return state == State.connected;
  }

  void startOffline() {
    if (state == State.disconnected) {
      _setState(State.offlineMode);
    }
  }

  bool canToggleOfflineMode() {
    return state == State.connected || (state == State.offlineMode && _previousState == State.connected);
  }

  void toggleOfflineMode() {
    if (!canToggleOfflineMode()) {
      return;
    }
    if (state == State.connected) {
      _setState(State.offlineMode);
    } else if (state == State.offlineMode) {
      _setState(State.connected);
    }
  }

  Future _tryConnect() async {
    assert(state == State.connecting || state == State.reconnecting);

    dto.APIVersion serverAPIVersion;
    try {
      GuestClient guestClient = GuestClient(httpClient: httpClient, connectionManager: this);
      serverAPIVersion = await guestClient.getAPIVersion();
    } on APIError catch (e) {
      _setState(State.disconnected);
      throw e.toConnectionError();
    } catch (e) {
      _setState(State.disconnected);
      throw Error.unknownError;
    }

    if (serverAPIVersion.major < 6 || serverAPIVersion.major > 8) {
      _setState(State.disconnected);
      throw Error.unsupportedAPIVersion;
    }
    _apiVersion = serverAPIVersion.major;

    SharedPreferences prefs = await SharedPreferences.getInstance();
    String? currentURL = url;
    if (currentURL != null) {
      prefs.setString(hostPreferenceKey, currentURL);
      await savedServers.remember(currentURL);
    }

    _setState(State.connected);
  }

  void _setState(State newState) {
    if (_state == newState) {
      return;
    }
    _previousState = state;
    _state = newState;
    notifyListeners();
  }

  void _setURL(String? newURL) {
    if (newURL != null) {
      newURL = _cleanURL(newURL);
    }
    _url = newURL;
  }

  String _cleanURL(String url) {
    url = url.trim();
    if (!url.startsWith('http')) {
      url = 'http://$url';
    }
    while (url.endsWith('/')) {
      url = url.substring(0, url.length - 1);
    }
    return url;
  }
}
