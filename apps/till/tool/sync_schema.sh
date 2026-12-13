#!/bin/sh
# Copies packages/schema/schema.sql into lib/data/schema.dart. Run from apps/till.
set -e
{
  echo "// Generated from packages/schema/schema.sql by tool/sync_schema.sh. Do not edit: change the .sql file and run the script."
  echo "// test/schema_test.dart checks the two match."
  echo
  echo "const schemaVersion = 1;"
  echo
  echo "const schemaSql = r'''"
  cat ../../packages/schema/schema.sql
  echo "''';"
} > lib/data/schema.dart
