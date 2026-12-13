#!/bin/sh
# Copies the numbered steps in packages/schema/migrations into lib/data/schema.dart. Run from apps/till.
set -e
{
  echo "// Generated from packages/schema/migrations by tool/sync_schema.sh. Do not edit: add or change a .sql step and run"
  echo "// the script. test/schema_test.dart checks the two match."
  echo
  echo "/// The steps that build the database, in order. A new install runs them all; an older one runs the ones it lacks."
  echo "const migrations = <String>["
  for f in ../../packages/schema/migrations/*.sql; do
    echo "  // $(basename "$f")"
    echo "  r'''"
    cat "$f"
    echo "''',"
  done
  echo "];"
  echo
  echo "/// The data version a database is at after every step (PRAGMA user_version)."
  echo "const schemaVersion = 2;"
} > lib/data/schema.dart
n=$(ls ../../packages/schema/migrations/*.sql | wc -l | tr -d ' ')
sed -i "s/^const schemaVersion = .*/const schemaVersion = $n;/" lib/data/schema.dart
