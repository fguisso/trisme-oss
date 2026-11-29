import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'app_state.dart';
import 'app_version.dart';
import 'network_access.dart';
import 'main.dart' show ConnectionSheet;

class SettingsScreen extends ConsumerWidget {
  const SettingsScreen({super.key});
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    ref.watch(chatRevisionProvider);
    final store = ref.read(chatStoreProvider);
    final mode = ref.watch(themeModeProvider);
    return Scaffold(
      appBar: AppBar(title: const Text('Configurações')),
      body: ListView(
        padding: const EdgeInsets.all(20),
        children: [
          ListTile(
            leading: const Icon(Icons.dns_outlined),
            title: const Text('Conexão com o Hermes'),
            subtitle: Text(store.settings?.url ?? 'Nenhum servidor conectado'),
            onTap: () => showModalBottomSheet<void>(
              context: context,
              isScrollControlled: true,
              useSafeArea: true,
              builder: (_) => ConnectionSheet(store: store),
            ),
          ),
          ListTile(
            leading: const Icon(Icons.vpn_lock_outlined),
            title: const Text('VPN (opcional)'),
            subtitle: const Text(
              'Fora de casa, use uma VPN se ela for necessária para alcançar seu servidor.',
            ),
            onTap: AndroidNetwork.openVpnSettings,
          ),
          const Divider(height: 32),
          for (final item in [
            (Icons.hub_outlined, 'MCP', 'mcp'),
            (Icons.forum_outlined, 'Channels', 'channels'),
            (Icons.monitor_heart_outlined, 'System', 'system'),
          ])
            ListTile(
              leading: Icon(item.$1),
              title: Text(item.$2),
              trailing: const Icon(Icons.chevron_right),
              onTap: () => context.push('/settings/${item.$3}'),
            ),
          const SizedBox(height: 22),
          DropdownButtonFormField<ThemeMode>(
            key: const Key('theme_mode'),
            initialValue: mode,
            decoration: const InputDecoration(labelText: 'Tema'),
            items: [
              for (final value in ThemeMode.values)
                DropdownMenuItem(
                  value: value,
                  child: Text(switch (value) {
                    ThemeMode.system => 'Usar tema do Android',
                    ThemeMode.light => 'Claro',
                    ThemeMode.dark => 'Escuro',
                  }),
                ),
            ],
            onChanged: (value) {
              if (value != null) {
                ref.read(themeModeProvider.notifier).select(value);
              }
            },
          ),
          if (store.configured) ...[
            const SizedBox(height: 20),
            DropdownButtonFormField<String>(
              key: ValueKey('profile-${store.settings!.profile}'),
              initialValue: store.settings!.profile,
              decoration: const InputDecoration(labelText: 'Perfil do Hermes'),
              items: {
                store.settings!.profile,
                ...store.profiles,
              }.map((p) => DropdownMenuItem(value: p, child: Text(p))).toList(),
              onChanged: store.connecting
                  ? null
                  : (value) async {
                      if (value == null || value == store.settings!.profile) {
                        return;
                      }
                      try {
                        await store.switchProfile(value);
                      } catch (_) {
                        /* Store shows the scoped connection error. */
                      }
                    },
            ),
            const SizedBox(height: 20),
            Text(
              'Hermes ${store.version ?? '-'}',
              style: Theme.of(context).textTheme.bodySmall,
            ),
          ],
          ListTile(
            leading: const Icon(Icons.description_outlined),
            title: const Text('Licenças de código aberto'),
            onTap: () => showLicensePage(
              context: context,
              applicationName: 'Trisme',
              applicationVersion: appVersion,
            ),
          ),
          const SizedBox(height: 28),
          const Text(
            'As credenciais ficam no armazenamento seguro do Android. Histórico e sessões permanecem no seu Hermes; o app salva rascunhos e a posição de navegação.',
          ),
        ],
      ),
    );
  }
}
