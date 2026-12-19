import 'package:flutter/material.dart';
import 'package:get_it/get_it.dart';
import 'package:polaris/core/cache/collection.dart';
import 'package:polaris/core/connection.dart' as connection;
import 'package:polaris/core/servers.dart' as servers;
import 'package:polaris/ui/servers/server_picker.dart';
import 'package:polaris/ui/strings.dart';
import 'package:provider/provider.dart';

final getIt = GetIt.instance;

class ConnectForm extends StatefulWidget {
  const ConnectForm({super.key});

  @override
  State<ConnectForm> createState() => _ConnectFormState();
}

class _ConnectFormState extends State<ConnectForm> {
  late TextEditingController _textEditingController;
  final connection.Manager _connectionManager = getIt<connection.Manager>();

  @override
  void initState() {
    super.initState();
    _textEditingController = TextEditingController(text: _connectionManager.url);
  }

  @override
  Widget build(BuildContext context) {
    return Form(
      child: Column(
        children: [
          _buildSavedServers(context),
          TextFormField(
            controller: _textEditingController,
            decoration: const InputDecoration(
                icon: Icon(Icons.desktop_windows), labelText: serverURLFieldLabel, hintText: "Polaris server address"),
          ),
          Padding(
              padding: const EdgeInsets.only(top: 32),
              child: Consumer<connection.Manager>(builder: (context, connectionManager, child) {
                if (connectionManager.state != connection.State.disconnected) {
                  return const CircularProgressIndicator();
                }
                return ElevatedButton(onPressed: _onConnectPressed, child: const Text(connectButtonLabel));
              })),
        ],
      ),
    );
  }

  // The most recent servers as one-tap chips; MANAGE opens the full list to rename or remove them.
  Widget _buildSavedServers(BuildContext context) {
    return ListenableBuilder(
      listenable: Listenable.merge([_connectionManager.savedServers, _connectionManager]),
      builder: (context, _) {
        final saved = _connectionManager.savedServers.servers;
        if (saved.isEmpty) {
          return const SizedBox.shrink();
        }
        final busy = _connectionManager.state != connection.State.disconnected;
        return Padding(
          padding: const EdgeInsets.only(bottom: 16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Text(savedServersLabel, style: Theme.of(context).textTheme.labelLarge),
                  const Spacer(),
                  TextButton(
                    onPressed: busy ? null : () => showServerPicker(context),
                    child: const Text(manageServersButtonLabel),
                  ),
                ],
              ),
              Wrap(
                spacing: 8,
                runSpacing: 4,
                children: [
                  for (final server in saved.take(3))
                    ActionChip(
                      avatar: const Icon(Icons.dns, size: 18),
                      label: Text(server.label),
                      tooltip: servers.displayHost(server.url),
                      onPressed: busy ? null : () => _connectTo(server.url),
                    ),
                ],
              ),
            ],
          ),
        );
      },
    );
  }

  Future _connectTo(String url) async {
    _textEditingController.text = url;
    await _onConnectPressed();
  }

  Future _onConnectPressed() async {
    try {
      await _connectionManager.connect(_textEditingController.text);
    } on connection.Error catch (e) {
      if (mounted) {
        _handleError(e);
      }
    }
  }

  void _handleError(connection.Error error) {
    ScaffoldMessenger.of(context).removeCurrentSnackBar();

    final collectionCache = getIt<CollectionCache>();
    final connectionManager = getIt<connection.Manager>();
    // TODO require some cached audio, not just collection cache
    final hasOfflineData = collectionCache.flattenDirectory(connectionManager.url ?? '', '')?.isNotEmpty == true;

    final SnackBarAction? offlineModeAction;
    if (hasOfflineData) {
      offlineModeAction = SnackBarAction(
        label: offlineModeButtonLabel,
        onPressed: connectionManager.startOffline,
      );
    } else {
      offlineModeAction = null;
    }

    final errorText = connectionErrorText(error);
    final action = error == connection.Error.connectionAlreadyInProgress ? null : offlineModeAction;

    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      content: Text(errorText),
      action: action,
      persist: false,
    ));
  }

  @override
  void dispose() {
    _textEditingController.dispose();
    super.dispose();
  }
}
