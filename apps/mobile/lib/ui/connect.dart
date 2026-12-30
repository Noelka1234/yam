import 'package:material_ui/material_ui.dart';

import '../data/client.dart';
import '../data/library.dart';
import '../data/models.dart';
import 'design.dart';

class ConnectPage extends StatefulWidget {
  const ConnectPage({super.key});
  @override
  State<ConnectPage> createState() => _ConnectPageState();
}

class _ConnectPageState extends State<ConnectPage> {
  final _server = TextEditingController(),
      _name = TextEditingController(),
      _password = TextEditingController(),
      _key = TextEditingController();
  bool _ready = false, _busy = false, _reveal = false;
  String? _error;
  @override
  void dispose() {
    for (final field in [_server, _name, _password, _key]) {
      field.dispose();
    }
    super.dispose();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!_ready && !context.library.loading) {
      _server.text = context.library.server;
      _error = context.library.error;
      _ready = true;
    }
  }

  Future<void> _submit() async {
    if (_busy) return;
    final library = context.library;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      if (library.status == null) {
        final uri = serverOrigin(_server.text);
        await library.inspect(uri);
      } else if (library.status?['setup'] == true &&
          library.status?['localSetupRequired'] == true) {
        await library.inspect(serverOrigin(library.server));
      } else {
        if (_name.text.trim().isEmpty || _password.text.length < 8) {
          throw const Failure(
            'Enter a username and at least 8 password characters.',
          );
        }
        await library.login(_name.text, _password.text, _key.text);
      }
    } catch (e) {
      if (mounted) setState(() => _error = describeFailure(e));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final library = context.library;
    final auth = library.status != null,
        setup = library.status?['setup'] == true,
        localSetup = setup && library.status?['localSetupRequired'] == true;
    return Scaffold(
      body: GlassBackdrop(child: SafeArea(
        child: Align(
          alignment: Alignment.topCenter,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 580),
            child: ListView(
              padding: const EdgeInsets.fromLTRB(24, 28, 24, 32),
              children: [
                const Mark(size: 36),
                const SizedBox(height: 30),
                if (!auth) ...[
                  ClipRRect(borderRadius: BorderRadius.circular(20), child: const AspectRatio(aspectRatio: 2.4, child: Sleeve(0))),
                  const SizedBox(height: 40),
                ] else ...[
                  Align(
                    alignment: Alignment.centerLeft,
                    child: TextButton.icon(
                      onPressed: _busy
                          ? null
                          : () {
                              _password.clear();
                              _key.clear();
                              setState(() => _error = null);
                              library.changeAddress();
                            },
                      icon: const Icon(Icons.arrow_back, size: 19),
                      label: Text(
                        library.server,
                        overflow: TextOverflow.ellipsis,
                        maxLines: 1,
                      ),
                    ),
                  ),
                  const SizedBox(height: 16),
                ],
                Text(
                  !auth
                      ? 'Connect to Yam'
                      : localSetup
                      ? 'Set up Yam privately'
                      : setup
                      ? 'Create your profile'
                      : 'Welcome back',
                  style: context.display(39),
                ),
                const SizedBox(height: 12),
                Text(
                  !auth
                      ? 'Enter the address of your music server. Include the port if you use one.'
                      : localSetup
                      ? 'Create the first profile in a browser using a private setup link from your server. On the Docker host run the command below, open its link, then return here.'
                      : setup
                      ? 'The first profile manages this library and its listeners.'
                      : 'Sign in to your music library.',
                  style: context.note,
                ),
                const SizedBox(height: 28),
                if (!auth)
                  TextField(
                    key: const ValueKey('address'),
                    controller: _server,
                    enabled: !_busy,
                    keyboardType: TextInputType.url,
                    autocorrect: false,
                    enableSuggestions: false,
                    decoration: const InputDecoration(
                      labelText: 'Server address',
                      hintText: '192.168.1.20:8080',
                      prefixIcon: Icon(Icons.dns_outlined),
                    ),
                    onSubmitted: (_) => _submit(),
                  )
                else if (localSetup)
                  const SelectableText(
                    'docker compose exec music python -m apps.server.bootstrap',
                  )
                else ...[
                  AutofillGroup(
                    child: Column(
                      children: [
                        TextField(
                          key: const ValueKey('name'),
                          controller: _name,
                          enabled: !_busy,
                          autocorrect: false,
                          textInputAction: TextInputAction.next,
                          autofillHints: const [AutofillHints.username],
                          decoration: const InputDecoration(
                            labelText: 'Username',
                            prefixIcon: Icon(Icons.person_outline),
                          ),
                        ),
                        const SizedBox(height: 20),
                        TextField(
                          key: const ValueKey('password'),
                          controller: _password,
                          enabled: !_busy,
                          obscureText: !_reveal,
                          autocorrect: false,
                          enableSuggestions: false,
                          autofillHints: [
                            setup
                                ? AutofillHints.newPassword
                                : AutofillHints.password,
                          ],
                          onSubmitted: library.status?['keyRequired'] == true
                              ? null
                              : (_) => _submit(),
                          decoration: InputDecoration(
                            labelText: 'Password',
                            prefixIcon: const Icon(Icons.lock_outline),
                            suffixIcon: IconButton(
                              tooltip: _reveal
                                  ? 'Hide password'
                                  : 'Show password',
                              onPressed: () =>
                                  setState(() => _reveal = !_reveal),
                              icon: Icon(
                                _reveal
                                    ? Icons.visibility_off_outlined
                                    : Icons.visibility_outlined,
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                  if (library.status?['keyRequired'] == true) ...[
                    const SizedBox(height: 20),
                    TextField(
                      controller: _key,
                      obscureText: true,
                      onSubmitted: (_) => _submit(),
                      decoration: const InputDecoration(
                        labelText: 'Setup key',
                        helperText:
                            'From SETUP_KEY in the server configuration.',
                      ),
                    ),
                  ],
                  if (library.api?.origin.scheme == 'http') ...[
                    const SizedBox(height: 18),
                    Text(
                      'HTTP sends your password and music without encryption. Continue only on a trusted network.',
                      style: context.note,
                    ),
                  ],
                ],
                if (_error != null)
                  Padding(
                    padding: const EdgeInsets.only(top: 16),
                    child: Semantics(
                      liveRegion: true,
                      child: Text(
                        _error!,
                        style: TextStyle(color: context.colors.error),
                      ),
                    ),
                  ),
                const SizedBox(height: 24),
                GlassAction.icon(
                  onPressed: _busy ? null : _submit,
                  label: Text(
                    _busy
                        ? 'Connecting…'
                        : !auth
                        ? 'Continue'
                        : localSetup
                        ? 'Check again'
                        : setup
                        ? 'Create profile'
                        : 'Sign in',
                  ),
                  icon: _busy
                      ? const SizedBox.square(
                          dimension: 17,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Icon(Icons.arrow_forward, size: 19),
                ),
                if (library.error != null && !auth)
                  TextButton(
                    onPressed: _busy ? null : library.initialize,
                    child: const Text('Retry saved session'),
                  ),
              ],
            ),
          ),
        ),
      )),
    );
  }
}
