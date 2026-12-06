#!/bin/sh
# Полная пересборка и проверка: sh run_all.sh <имя_базы>
DB=${1:-warehouse}
for f in 01_schema 02_logic 03_views_roles 04_seed 05_tests; do
  psql -d "$DB" -v ON_ERROR_STOP=1 -q -f "$f.sql" || exit 1
done
