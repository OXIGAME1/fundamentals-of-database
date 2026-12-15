#!/bin/sh
# Создание БД с нуля и прогон всех скриптов этапа 5: sh run_all.sh <имя_базы>
# Скрипты 06 и 07 намеренно вызывают ошибки (проверки ограничений) — это ожидаемый результат.
DB=${1:-warehouse}
for f in 01_schema 02_logic 03_views_roles 04_seed; do
  psql -d "$DB" -v ON_ERROR_STOP=1 -q -f "$f.sql" || exit 1
done
psql -d "$DB" -q -f 05_queries.sql
psql -d "$DB" -q -f 06_constraint_checks.sql
psql -d "$DB" -q -f 07_dml_export.sql
