/// The HtmlToMarkdown composition module (v8 migration issue #4).
///
/// A [ZfaModule] is a DESCRIPTOR, not a service locator: it contributes
/// descriptors, bootstrap configuration and an ordered async lifecycle, and
/// exposes its capability ports as constructor-injected fields. Service
/// wiring stays in the compile-time composition that constructs it.
library;

import 'package:zuraffa_core/zuraffa_core.dart';

import 'markdown_conversion_port.dart';

/// Composes the HTML-to-Markdown capability into the Zuraffa v8 substrate.
///
/// The module owns no global state: the [port] is injected by the composition
/// root, and [registerDescriptors] / [configure] are the extension points the
/// bootstrap drives before storage exists. This package registers no Zorphy
/// entity descriptors and contributes no store adapters, failure classifiers
/// or reactions, so both phases are intentionally empty.
class HtmlToMarkdownModule implements ZfaModule {
  /// Creates the module over an injected [port].
  HtmlToMarkdownModule({required this.port});

  /// The injected markdown conversion capability.
  final MarkdownConversionPort port;

  bool _started = false;
  bool _stopped = false;

  @override
  String get id => 'zuraffa_html_to_markdown';

  @override
  Set<String> get dependsOn => const <String>{};

  @override
  void registerDescriptors(ZfaTypeRegistry registry) {
    // This package owns no Zorphy entities.
  }

  @override
  void configure(ZfaBootstrapBuilder builder) {
    // No store adapters, failure classifiers or reactions to contribute.
  }

  @override
  Future<Result<void, AppFailure>> start(ZfaContext context) async {
    final abort = context.abortFailure;
    if (abort != null) return Err(abort);
    if (_stopped) {
      return Err(
        AppFailure.policyDenied(
          message: 'HtmlToMarkdownModule cannot start after it was stopped.',
          code: 'markdown_module_stopped',
        ),
      );
    }
    _started = true;
    return const Ok<void, AppFailure>(null);
  }

  /// Whether [start] ran successfully.
  bool get isStarted => _started;

  /// Whether [stop] already ran.
  bool get isStopped => _stopped;

  @override
  Future<void> stop() async {
    if (_stopped) return;
    _stopped = true;
    _started = false;
  }
}
