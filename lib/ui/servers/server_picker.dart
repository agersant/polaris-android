import 'package:flutter/material.dart';
import 'package:get_it/get_it.dart';
import 'package:polaris/core/authentication.dart' as authentication;
import 'package:polaris/core/connection.dart' as connection;
import 'package:polaris/core/servers.dart' as servers;
import 'package:polaris/ui/strings.dart';

final getIt = GetIt.instance;

// Opens a sheet listing every saved server: tap one to switch to it, or add, rename and remove servers.
Future<void> showServerPicker(BuildContext context) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    builder: (context) => const ServerPicker(),
  );
}

// Connects to a saved or new server, leaving the current one if needed. Errors land on the connect screen.
Future<void> switchToServer(ScaffoldMessengerState? messenger, String url) async {
  final connectionManager = getIt<connection.Manager>();
  if (url == connectionManager.url && connectionManager.isConnected()) {
    return;
  }
  try {
    await connectionManager.switchTo(url);
  } on connection.Error catch (e) {
    messenger?.removeCurrentSnackBar();
    messenger?.showSnackBar(SnackBar(content: Text(connectionErrorText(e)), persist: false));
  }
}

String connectionErrorText(connection.Error error) {
  switch (error) {
    case connection.Error.unsupportedAPIVersion:
      return errorAPIVersion;
    case connection.Error.connectionAlreadyInProgress:
      return errorAlreadyConnecting;
    case connection.Error.networkError:
      return errorNetwork;
    case connection.Error.requestFailed:
      return errorRequestFailed;
    case connection.Error.requestTimeout:
      return errorTimeout;
    case connection.Error.unknownError:
      return errorUnknown;
  }
}

class ServerPicker extends StatelessWidget {
  const ServerPicker({super.key});

  @override
  Widget build(BuildContext context) {
    final connectionManager = getIt<connection.Manager>();
    final store = connectionManager.savedServers;
    return SafeArea(
      child: ListenableBuilder(
        listenable: Listenable.merge([store, connectionManager]),
        builder: (context, _) {
          final savedServers = store.servers;
          return Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(24, 0, 24, 8),
                child: Text(serversTitle, style: Theme.of(context).textTheme.titleLarge),
              ),
              Flexible(
                child: ListView(
                  shrinkWrap: true,
                  children: [
                    for (final server in savedServers)
                      SavedServerTile(
                        server: server,
                        isCurrent: server.url == connectionManager.url && connectionManager.isConnected(),
                        onTap: () {
                          final messenger = ScaffoldMessenger.maybeOf(context);
                          Navigator.of(context).pop();
                          switchToServer(messenger, server.url);
                        },
                      ),
                  ],
                ),
              ),
              const Divider(height: 1),
              ListTile(
                leading: const Icon(Icons.add),
                title: const Text(addServer),
                onTap: () {
                  Navigator.of(context).pop();
                  connectionManager.disconnect(forgetURL: true);
                },
              ),
            ],
          );
        },
      ),
    );
  }
}

class SavedServerTile extends StatelessWidget {
  final servers.SavedServer server;
  final bool isCurrent;
  final VoidCallback onTap;

  const SavedServerTile({super.key, required this.server, required this.isCurrent, required this.onTap});

  @override
  Widget build(BuildContext context) {
    final host = servers.displayHost(server.url);
    final login = server.hasCredentials ? loggedInAs(server.username!) : notLoggedIn;
    final details = [if (server.label != host) host, login].join(' · ');
    return ListTile(
      leading: Icon(isCurrent ? Icons.check_circle : Icons.dns,
          color: isCurrent ? Theme.of(context).colorScheme.primary : null),
      title: Text(server.label, overflow: TextOverflow.ellipsis),
      subtitle: Text(isCurrent ? '$currentServer · $details' : details, overflow: TextOverflow.ellipsis),
      selected: isCurrent,
      onTap: onTap,
      trailing: PopupMenuButton<_ServerAction>(
        tooltip: serverOptions,
        onSelected: (action) {
          switch (action) {
            case _ServerAction.rename:
              _rename(context);
              break;
            case _ServerAction.remove:
              _remove(context);
              break;
          }
        },
        itemBuilder: (context) => [
          const PopupMenuItem(value: _ServerAction.rename, child: Text(renameServer)),
          // The connected server cannot be removed out from under the app; switch or log out first.
          if (!isCurrent) const PopupMenuItem(value: _ServerAction.remove, child: Text(removeServer)),
        ],
      ),
    );
  }

  Future<void> _rename(BuildContext context) async {
    final controller = TextEditingController(text: server.name ?? '');
    final newName = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text(renameServer),
        content: TextField(
          controller: controller,
          autofocus: true,
          decoration: InputDecoration(labelText: serverNameFieldLabel, hintText: servers.displayHost(server.url)),
          onSubmitted: (value) => Navigator.of(context).pop(value),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.of(context).pop(), child: const Text(cancelButtonLabel)),
          TextButton(onPressed: () => Navigator.of(context).pop(controller.text), child: const Text(saveButtonLabel)),
        ],
      ),
    );
    controller.dispose();
    if (newName != null) {
      await getIt<connection.Manager>().savedServers.rename(server.url, newName);
    }
  }

  Future<void> _remove(BuildContext context) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        content: Text(removeServerQuestion(server.label)),
        actions: [
          TextButton(onPressed: () => Navigator.of(context).pop(false), child: const Text(cancelButtonLabel)),
          TextButton(onPressed: () => Navigator.of(context).pop(true), child: const Text(removeButtonLabel)),
        ],
      ),
    );
    if (confirmed == true) {
      await getIt<connection.Manager>().savedServers.remove(server.url);
    }
  }
}

enum _ServerAction { rename, remove }

// Logs out of the current server: its saved login is forgotten, the server stays in the list.
Future<void> logOut() async {
  await getIt<authentication.Manager>().logout();
  getIt<connection.Manager>().disconnect();
}
