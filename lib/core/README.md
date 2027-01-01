# Core

Owns shared infrastructure: encrypted database access, key handling, app lock, file helpers, design, navigation and application composition.

The Core source files and Core tests are grouped under `lib/core/` and `test/core/`. Original import paths are retained as compatibility exports where needed.

**Known boundary work remains:** `core/store.dart` still contains feature-specific schema and persistence logic and imports Records, Bills and Inbox types. The Core/feature dependency rule is therefore not yet fully satisfied. Extracting repositories and stable interfaces is a separate database-sensitive refactor; this file move does not complete it.
