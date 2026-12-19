# Compatibility

| Version | Dart SDK | Runtime | Dependencies |
| --- | --- | --- | --- |
| 0.1.0 candidate | 3.13 through 3.x | Server-side Dart VM, JIT or native executable | `http` 1.7 and `crypto` 3.0.8, within their current major versions |

The default client uses `dart:io`. Run it on a server that can protect secrets. The [shop app](example/app.dart) illustrates the independent app side using only `package:http` and Dart core libraries. Distributed clients should communicate with their own authenticated server.

CI targets Dart 3.13.0 and 3.14.4 on Ubuntu. The latter runs analysis, formatting, documentation checks and installed examples. The candidate must compile in a fresh consumer before release.

We follow semantic versioning. Before 1.0, incompatible changes require a new minor release and migration notes. Patch releases preserve source compatibility. After 1.0, breaking changes require a new major release. Raising the minimum Dart SDK version requires an announced minor release and updated CI coverage. Deprecations include a replacement and remain available for at least one full minor release before removal in an eligible breaking release.

Added optional JSON fields remain available via `toJson()`. Future event names decode as `UnknownEvent`. Changes that break exhaustive switches, named parameters, result types or ownership behavior require a compatibility review.

The [reviewed public API](api/avatcado.api) contains signatures, named parameters, defaults, inheritance and enum values from the generated documentation. It complements the installed consumer and release review. Check against the latest published version before releasing. This first candidate has no previous published baseline.
