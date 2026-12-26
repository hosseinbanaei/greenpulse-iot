import 'package:material_ui/material_ui.dart';

import '../api.dart';
import '../app.dart';
import '../demo.dart';
import '../widgets/logo.dart';

class SignInScreen extends StatefulWidget {
  const SignInScreen({super.key});
  @override
  State<SignInScreen> createState() => _SignInScreenState();
}

class _SignInScreenState extends State<SignInScreen> {
  final _form = GlobalKey<FormState>();
  late final _server = TextEditingController(text: AppScope.of(context).serverUrl);
  final _email = TextEditingController();
  final _password = TextEditingController();
  bool _register = false, _busy = false;
  String? _error;

  Future<void> _submit() async {
    if (_busy || !_form.currentState!.validate()) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await AppScope.of(context).signIn(_server.text, _email.text.trim(), _password.text, register: _register);
    } on ApiException catch (e) {
      if (mounted) setState(() => _error = e.message);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _useDemoAccount() {
    setState(() => _register = false);
    _email.text = demoEmail;
    _password.text = demoPassword;
    WidgetsBinding.instance.addPostFrameCallback((_) => _submit());
  }

  @override
  void dispose() {
    _server.dispose();
    _email.dispose();
    _password.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Scaffold(
      body: Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(24),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 380),
            child: Form(
              key: _form,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  const Align(alignment: Alignment.centerLeft, child: LogoMark(size: 64)),
                  const SizedBox(height: 16),
                  Text(
                    'GreenPulse',
                    style: theme.textTheme.displaySmall?.copyWith(fontWeight: FontWeight.w800, letterSpacing: -1),
                  ),
                  Text('Your greenhouse, measured.', style: theme.textTheme.titleMedium),
                  const SizedBox(height: 28),
                  if (isDemo) ...[
                    FilledButton.tonal(
                      onPressed: _busy ? null : _useDemoAccount,
                      child: const Text('Use the demo account'),
                    ),
                    const SizedBox(height: 6),
                    const Text('$demoEmail / $demoPassword', textAlign: TextAlign.center),
                    const SizedBox(height: 20),
                  ] else ...[
                    TextFormField(
                      controller: _server,
                      decoration: const InputDecoration(labelText: 'Server address'),
                      keyboardType: TextInputType.url,
                      validator: (v) => Uri.tryParse(v?.trim() ?? '')?.host.isNotEmpty == true
                          ? null
                          : 'Enter a full address, such as https://host',
                    ),
                    const SizedBox(height: 12),
                  ],
                  TextFormField(
                    key: const Key('email'),
                    controller: _email,
                    decoration: const InputDecoration(labelText: 'Email'),
                    keyboardType: TextInputType.emailAddress,
                    autofillHints: const [AutofillHints.email],
                    validator: (v) => v?.contains('@') == true ? null : 'Enter your email',
                  ),
                  const SizedBox(height: 12),
                  TextFormField(
                    key: const Key('password'),
                    controller: _password,
                    decoration: const InputDecoration(labelText: 'Password'),
                    obscureText: true,
                    autofillHints: const [AutofillHints.password],
                    onFieldSubmitted: (_) => _submit(),
                    validator: (v) => (v?.length ?? 0) >= 10 ? null : 'At least 10 characters',
                  ),
                  if (_error != null)
                    Padding(
                      padding: const EdgeInsets.only(top: 12),
                      child: Text(_error!, style: TextStyle(color: theme.colorScheme.error)),
                    ),
                  const SizedBox(height: 20),
                  FilledButton(
                    onPressed: _busy ? null : _submit,
                    child: Text(_register ? 'Create account' : 'Sign in'),
                  ),
                  TextButton(
                    onPressed: () => setState(() => _register = !_register),
                    child: Text(_register ? 'I already have an account' : 'Create an account'),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
