# Core

Owns shared infrastructure: encrypted database access, key handling, app lock, file helpers, design, navigation and application composition.

Core source files and Core-specific tests are grouped under `lib/core/` and `test/core/`. The root `test/widget_test.dart` is retained as the Flutter scaffolding entry-point test; cross-module data-integrity coverage is grouped under `test/integration/`. Original import paths are retained as compatibility exports where needed.

**Known boundary work remains:** `core/store.dart` still contains feature-specific schema and persistence logic and imports Records, Bills and Inbox types. The Core/feature dependency rule is therefore not yet fully satisfied. Extracting repositories and stable interfaces is a separate database-sensitive refactor; this file move does not complete it.
