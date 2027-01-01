# Core

Shared base that every part of the app uses: the records database and its
encryption, app lock, design, the record model and file helpers.

`store.dart` still holds the database code for other parts (backup, matching,
bills, SMS queue). Move that code out when each part is moved, one at a time.
